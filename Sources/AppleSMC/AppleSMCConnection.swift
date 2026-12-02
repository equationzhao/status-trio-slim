import IOKit

/// The shared AppleSMC transport. Callers constrain the commands and keys they expose.
package final class AppleSMCConnection {
    private let connection: io_connect_t

    package init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        self.connection = connection
    }

    deinit { IOServiceClose(connection) }

    package func exchange(_ request: [UInt8]) -> [UInt8]? {
        guard request.count == 80 else { return nil }
        var response = [UInt8](repeating: 0, count: request.count)
        var size = response.count
        let result = request.withUnsafeBytes { input in
            response.withUnsafeMutableBytes { output in
                IOConnectCallStructMethod(connection, 2, input.baseAddress, input.count, output.baseAddress, &size)
            }
        }
        return result == KERN_SUCCESS && size == request.count ? response : nil
    }
}
