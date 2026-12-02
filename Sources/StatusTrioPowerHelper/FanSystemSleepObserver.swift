import IOKit
import IOKit.pwr_mgt

/// Leaves the fans with the system before acknowledging sleep to IOKit.
final class FanSystemSleepObserver {
    private let service: FanControlService
    private var connection: io_connect_t = 0
    private var notifier: io_object_t = 0
    private var port: IONotificationPortRef?
    private let queue = DispatchQueue(label: "StatusTrio.PowerHelper.FanSleep")

    init(service: FanControlService) {
        self.service = service
        connection = IORegisterForSystemPower(Unmanaged.passUnretained(self).toOpaque(), &port, { context, _, message, argument in
            guard let context else { return }
            let observer = Unmanaged<FanSystemSleepObserver>.fromOpaque(context).takeUnretainedValue()
            observer.receive(message, notification: Int(bitPattern: argument))
        }, &notifier)
        if let port, connection != 0 { IONotificationPortSetDispatchQueue(port, queue) }
        service.setSleepObservationAvailable(connection != 0 && port != nil)
    }

    deinit {
        if notifier != 0 { IODeregisterForSystemPower(&notifier) }
        if let port { IONotificationPortDestroy(port) }
        if connection != 0 { IOServiceClose(connection) }
    }

    private func receive(_ message: UInt32, notification: Int) {
        // IOKit message constants are C macros and are not imported into Swift.
        switch message {
        case 0xe0000270: // kIOMessageCanSystemSleep
            IOAllowPowerChange(connection, notification)
        case 0xe0000280: // kIOMessageSystemWillSleep
            service.setSleeping(true)
            IOAllowPowerChange(connection, notification)
        case 0xe0000300: // kIOMessageSystemHasPoweredOn
            service.setSleeping(false)
        default: break
        }
    }
}
