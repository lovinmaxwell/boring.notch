//
//  AgentsXPCClient.swift
//  Notchyard
//
//  App-side wrappers for the Agents helper methods.
//

import AsyncXPCConnection
import Foundation

/// The outcome of a helper call that either works or explains why not.
enum AgentHelperOutcome: Sendable, Equatable {
    case done
    case failed(String)

    var message: String? {
        if case .failed(let message) = self { return message }
        return nil
    }

    static let helperUnavailable = AgentHelperOutcome.failed("Notchyard's helper is not available.")
}

extension XPCHelperClient {
    func installAgentHooks(_ agent: AgentHookAgent, port: Int, token: String) async -> AgentHelperOutcome {
        await agentCall { service, done in
            service.installAgentHooks(agent.rawValue, port: port, token: token) { ok, message in
                done(ok ? .done : .failed(message ?? "Could not connect \(agent.displayName)."))
            }
        } ?? .helperUnavailable
    }

    func removeAgentHooks(_ agent: AgentHookAgent) async -> AgentHelperOutcome {
        await agentCall { service, done in
            service.removeAgentHooks(agent.rawValue) { ok, message in
                done(ok ? .done : .failed(message ?? "Could not disconnect \(agent.displayName)."))
            }
        } ?? .helperUnavailable
    }

    func agentHooksStatus(_ agent: AgentHookAgent) async -> AgentHookStatusCode? {
        let raw: Int? = await agentCall { service, done in
            service.agentHooksStatus(agent.rawValue) { done($0) }
        }
        return raw.flatMap(AgentHookStatusCode.init(rawValue:))
    }

    func deliverAgentReply(_ text: String, tty: String, bundleIdentifier: String) async -> AgentHelperOutcome {
        await agentCall { service, done in
            service.deliverAgentReply(text, toTTY: tty, inApp: bundleIdentifier) { ok, message in
                done(ok ? .done : .failed(message ?? "The reply could not be delivered."))
            }
        } ?? .helperUnavailable
    }

    /// Runs one helper call; nil when the helper could not be reached.
    func agentCall<T: Sendable>(
        _ body: @escaping (BoringNotchXPCHelperProtocol, @escaping @Sendable (T) -> Void) -> Void
    ) async -> T? {
        do {
            let service = ensureRemoteService()
            let value: T = try await service.withContinuation { service, continuation in
                body(service) { continuation.resume(returning: $0) }
            }
            return value
        } catch {
            recordTransportError(error)
            return nil
        }
    }
}
