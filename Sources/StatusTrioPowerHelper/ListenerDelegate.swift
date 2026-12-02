import Foundation
import PowerHelperProtocol

/// Accepts XPC connections from the app and exports the power-mode service.
///
/// The listener itself carries the code-signing requirement
/// (`setConnectionCodeSigningRequirement`), so a mismatched peer is rejected by
/// Foundation before this delegate runs. The delegate re-checks the caller as
/// defense in depth and logs any rejection.
final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let fanControl: FanControlService
    private let idleExit: IdleExitMonitor?

    init(fanControl: FanControlService, idleExit: IdleExitMonitor? = nil) {
        self.fanControl = fanControl
        self.idleExit = idleExit
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard ClientAuthorization.isCallerAllowed(connection) else {
            NSLog(
                "StatusTrioPowerHelper rejected connection from pid %d",
                connection.processIdentifier
            )
            return false
        }
        connection.exportedInterface = NSXPCInterface(with: PowerHelperXPCProtocol.self)
        let owner = UUID()
        let fanControl = self.fanControl
        let idleExit = self.idleExit
        idleExit?.connectionOpened()
        let lifetime = ConnectionLifetime {
            fanControl.connectionEnded(owner: owner)
            idleExit?.connectionClosed()
        }
        connection.exportedObject = PowerModeService(fanControl: fanControl, fanOwner: owner, lifetime: lifetime)
        connection.invalidationHandler = { lifetime.end() }
        connection.interruptionHandler = { lifetime.end() }
        connection.resume()
        return true
    }
}
