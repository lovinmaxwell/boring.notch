//
//  main.swift
//  BoringNotchXPCHelper
//
//  Created by Alexander on 2025-11-16.
//

import Darwin
import Foundation

/// Path of the executable behind `pid`, or nil.
private func executablePath(of pid: pid_t) -> URL? {
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
    let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
    guard length > 0 else { return nil }
    return URL(fileURLWithPath: String(cString: buffer))
}

class ServiceDelegate: NSObject, NSXPCListenerDelegate {
    /// Computed once from this helper's own signature.
    private let callerPolicy = XPCPeerRequirement.peerPolicy(
        forPeer: XPCPeerRequirement.appIdentifier,
        own: XPCPeerRequirement.ownSigningInfo(),
        ownExpectedIdentifier: XPCPeerRequirement.helperIdentifier
    )

    /// This method is where the NSXPCListener configures, accepts, and resumes a new incoming NSXPCConnection.
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        // Caller authentication (defense in depth on top of launchd's per-app scoping): same
        // user, the caller's executable must live in the app bundle that embeds this helper,
        // and in signed builds the caller must satisfy the code-signing requirement, which is
        // set on each connection before it is resumed. (A service listener has no connection
        // of its own, so a requirement cannot be set on it: that crashed the helper at launch.)
        guard callerPolicy != .refuse,
              newConnection.effectiveUserIdentifier == geteuid(),
              let peer = executablePath(of: newConnection.processIdentifier),
              let own = Bundle.main.executableURL,
              XPCPeerRequirement.isSameAppBundle(peerExecutable: peer, ownExecutable: own)
        else {
            newConnection.invalidate()
            return false
        }
        if case .require(let requirement) = callerPolicy {
            newConnection.setCodeSigningRequirement(requirement)
        }
        // Configure the connection.
        // First, set the interface that the exported object implements.
        newConnection.exportedInterface = NSXPCInterface(with: (any BoringNotchXPCHelperProtocol).self)

        // Configure the interface for callbacks from the helper to the app.
        let listenerInterface = NSXPCInterface(with: (any BoringNotchXPCAppDelegate).self)
        listenerInterface.setClasses(
            NSSet(array: [BNLunarBrightnessEvent.self]) as! Set<AnyHashable>,
            for: #selector(BoringNotchXPCHelperLunarListener.lunarEventDidUpdate(_:)),
            argumentIndex: 0,
            ofReply: false
        )
        newConnection.remoteObjectInterface = listenerInterface

        // Next, set the object that the connection exports. All messages sent on the connection to this service will be sent to the exported object to handle. The connection retains the exported object.
        let exportedObject = BoringNotchXPCHelper(connection: newConnection)
        newConnection.exportedObject = exportedObject

        newConnection.invalidationHandler = {
            BoringNotchXPCHelper.appConnectionDidInvalidate()
        }

        // Resuming the connection allows the system to deliver more incoming messages.
        newConnection.resume()

        // Returning true from this method tells the system that you have accepted this connection. If you want to reject the connection for some reason, call invalidate() on the connection and return false.
        return true
    }
}

// Create the delegate for the service.
let delegate = ServiceDelegate()

// Set up the one NSXPCListener for this service. It will handle all incoming connections.
let listener = NSXPCListener.service()
listener.delegate = delegate

// Resuming the serviceListener starts this service. This method does not return.
listener.resume()
