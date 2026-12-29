//
//  AgentHookServer.swift
//  Notchyard
//
//  Loopback HTTP listener the hook script posts to. The app owns it (not the helper):
//  the app is what shows the event and holds a permission request open until the user
//  answers, and the helper is an XPC service whose lifetime launchd manages, so it cannot
//  promise to be listening. `com.apple.security.network.server` is already granted and the
//  listener binds 127.0.0.1 only.
//
//  Every request must carry the per-install token; requests that look like they come from
//  a web page (an `Origin` header or a non-loopback `Host`) are refused before the body is
//  read.
//

import Foundation
import Network
import os

/// Receives authorised hook events. `connectionID` identifies the request so the handler
/// can stop waiting when the hook goes away.
protocol AgentHookServerDelegate: AnyObject, Sendable {
    func handleHook(_ event: AgentHookEvent, connectionID: UUID) async -> Data
    func hookConnectionClosed(_ connectionID: UUID) async
    func handleStatusLine(_ payload: AgentStatusLinePayload) async
}

actor AgentHookServer {
    enum StartError: Error { case invalidConfiguration, listenerFailed(String) }

    private final class Client: @unchecked Sendable {
        let id = UUID()
        let connection: NWConnection
        var buffer = Data()
        var answered = false
        init(connection: NWConnection) { self.connection = connection }
    }

    private static let logger = Logger(subsystem: "dev.lovinmaxwell.notchyard", category: "AgentHooks")
    private static let maximumConnections = 32

    private let port: Int
    private let token: String
    private weak var delegate: AgentHookServerDelegate?
    private var listener: NWListener?
    private var clients: [UUID: Client] = [:]
    private let queue = DispatchQueue(label: "dev.lovinmaxwell.notchyard.agenthooks", qos: .userInitiated)
    private var onFailure: (@Sendable (String) -> Void)?

    init(port: Int, token: String, delegate: AgentHookServerDelegate) {
        self.port = port
        self.token = token
        self.delegate = delegate
    }

    func start(onFailure: @escaping @Sendable (String) -> Void) throws {
        guard listener == nil else { return }
        guard AgentHookConfig.isValidPort(port), AgentHookConfig.isValidToken(token),
              let endpointPort = NWEndpoint.Port(rawValue: UInt16(port))
        else { throw StartError.invalidConfiguration }
        self.onFailure = onFailure
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: endpointPort)
        let newListener: NWListener
        do {
            newListener = try NWListener(using: parameters)
        } catch {
            throw StartError.listenerFailed(error.localizedDescription)
        }
        newListener.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                Self.logger.error("Agent hook listener failed: \(error.localizedDescription, privacy: .public)")
                Task { await self?.listenerFailed(error.localizedDescription) }
            }
        }
        newListener.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection) }
        }
        listener = newListener
        newListener.start(queue: queue)
    }

    func stop() {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        for client in clients.values { client.connection.cancel() }
        let closed = Array(clients.keys)
        clients.removeAll()
        let delegate = delegate
        Task { for id in closed { await delegate?.hookConnectionClosed(id) } }
    }

    private func listenerFailed(_ message: String) {
        listener?.cancel()
        listener = nil
        onFailure?(message)
    }

    private func accept(_ connection: NWConnection) {
        guard clients.count < Self.maximumConnections else {
            connection.cancel()
            return
        }
        let client = Client(connection: connection)
        clients[client.id] = client
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                Task { await self?.receive(client) }
            case .failed, .cancelled:
                Task { await self?.closed(client) }
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receive(_ client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            Task { await self?.received(client, data: data, isComplete: isComplete, error: error) }
        }
    }

    private func received(_ client: Client, data: Data?, isComplete: Bool, error: NWError?) async {
        guard clients[client.id] != nil else { return }
        if client.answered {
            // Anything after the request (normally only the end of the stream) means the
            // hook is gone; stop waiting for the user on its behalf.
            if isComplete || error != nil { client.connection.cancel() } else { receive(client) }
            return
        }
        if let data { client.buffer.append(data) }
        switch AgentHTTP.parse(client.buffer) {
        case .incomplete:
            if isComplete || error != nil { client.connection.cancel() } else { receive(client) }
        case .invalid:
            send(AgentHTTP.response(status: 400), to: client)
        case .complete(let request):
            client.answered = true
            client.buffer = Data()
            guard AgentHookAuth.authorize(request, token: token, port: port) else {
                send(AgentHTTP.response(status: 401), to: client)
                return
            }
            if AgentHookAuth.route(for: request.path) == .statusLine {
                guard let payload = AgentStatusLinePayload.parse(request.body, now: Date()) else {
                    send(AgentHTTP.response(status: 400), to: client)
                    return
                }
                send(AgentHTTP.response(status: 200), to: client)
                await delegate?.handleStatusLine(payload)
                return
            }
            guard case .hook(let agent, let eventName)? = AgentHookAuth.route(for: request.path),
                  let event = AgentHookEvent.parse(
                      agent: agent, eventName: eventName, body: request.body,
                      host: AgentHookAuth.host(from: request.headers)
                  )
            else {
                send(AgentHTTP.response(status: 400), to: client)
                return
            }
            // Keep reading so a hook that is killed while it waits is noticed.
            receive(client)
            let body = await delegate?.handleHook(event, connectionID: client.id) ?? Data()
            guard clients[client.id] != nil else { return }
            send(AgentHTTP.response(status: 200, body: body), to: client)
        }
    }

    private func send(_ data: Data, to client: Client) {
        client.answered = true
        client.connection.send(content: data, completion: .contentProcessed { _ in
            client.connection.cancel()
        })
    }

    private func closed(_ client: Client) async {
        guard clients.removeValue(forKey: client.id) != nil else { return }
        await delegate?.hookConnectionClosed(client.id)
    }
}
