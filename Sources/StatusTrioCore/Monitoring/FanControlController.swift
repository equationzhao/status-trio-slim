import Foundation
import Combine
import PowerHelperProtocol

/// Keeps an XPC connection alive only while the app owns a manual override.
/// The daemon observes invalidation, so cleanup also runs after app termination.
@MainActor
final class FanControlController: ObservableObject {
    enum HelperStatus: Equatable { case checking, ready, needsUpdate, unavailable }

    @Published private(set) var helperStatus = HelperStatus.checking
    @Published private(set) var targetRPM: Int?
    @Published private(set) var isApplying = false
    @Published private(set) var failure: FanControlFailure?

    private let versionClient = XPCPrivilegedHighPowerClient()
    private var session: FanControlConnection?
    private var monitor: Task<Void, Never>?

    func refreshHelper(_ isReady: Bool) async {
        guard isReady else {
            if session != nil { endSession() }
            helperStatus = .unavailable
            return
        }
        guard session == nil else { return }
        helperStatus = .checking
        let version = try? await versionClient.protocolVersion()
        guard !Task.isCancelled else { return }
        if let version {
            helperStatus = version >= PowerHelperProtocolVersion.fanControl ? .ready : .needsUpdate
        } else {
            helperStatus = .unavailable
        }
    }

    func setTarget(_ rpm: Int?) {
        guard helperStatus == .ready, !isApplying else { return }
        let requested = rpm ?? FanControlContract.automatic
        if rpm == targetRPM && failure == nil { return }
        let connection = session ?? FanControlConnection()
        session = connection
        isApplying = true
        failure = nil
        monitor?.cancel()
        monitor = nil
        Task { [weak self] in
            do {
                let result = try await connection.set(requested)
                guard let self, self.session === connection else { return }
                guard result == requested else { throw FanControlFailure.writeFailed }
                self.isApplying = false
                if result == FanControlContract.automatic {
                    self.endSession()
                } else {
                    self.targetRPM = result
                    self.watch(connection)
                }
            } catch {
                guard let self, self.session === connection else { return }
                self.endSession()
                self.failure = error as? FanControlFailure ?? .restoreFailed
            }
        }
    }

    func endSession() {
        monitor?.cancel()
        monitor = nil
        session?.close()
        session = nil
        targetRPM = nil
        isApplying = false
    }

    private func watch(_ connection: FanControlConnection) {
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(2))
                    let observed = try await connection.read()
                    guard let self, !Task.isCancelled, self.session === connection else { return }
                    if observed != self.targetRPM {
                        self.endSession()
                        self.failure = .systemControl
                        return
                    }
                } catch {
                    guard let self, !Task.isCancelled, self.session === connection else { return }
                    self.endSession()
                    self.failure = error as? FanControlFailure ?? .restoreFailed
                    return
                }
            }
        }
    }
}

@MainActor
private final class FanControlConnection {
    private let connection: NSXPCConnection
    private let timeoutQueue = DispatchQueue(label: "StatusTrio.PowerHelper.Fans")

    init() {
        connection = NSXPCConnection(machServiceName: PowerHelperConstants.machServiceName, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: PowerHelperXPCProtocol.self)
        connection.resume()
    }

    func close() { connection.invalidate() }

    func set(_ rpm: Int) async throws -> Int {
        try await request { proxy, reply in proxy.setFanControlTarget(rpm, withReply: reply) }
    }

    func read() async throws -> Int {
        try await request { proxy, reply in proxy.readFanControlTarget(withReply: reply) }
    }

    private func request(_ operation: (any PowerHelperXPCProtocol, @escaping (Int, String?) -> Void) -> Void) async throws -> Int {
        let response: (Int, String?) = try await withCheckedThrowingContinuation { continuation in
            let finish = OneShotReply(continuation: continuation, connection: connection,
                                     timeout: PowerHelperTiming.clientRequestTimeout, queue: timeoutQueue,
                                     keepsConnectionOnSuccess: true)
            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ error in
                finish.resolve(.failure(error))
            }) as? any PowerHelperXPCProtocol else {
                finish.resolve(.failure(FanControlFailure.unavailable))
                return
            }
            operation(proxy) { rpm, error in finish.resolve(.success((rpm, error))) }
        }
        if let error = response.1 { throw FanControlFailure(rawValue: error) ?? .unavailable }
        return response.0
    }
}
