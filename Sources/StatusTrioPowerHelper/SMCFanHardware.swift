import AppleSMC
import Foundation
import PowerHelperProtocol

struct SMCFan {
    let modeKey: String
    let targetKey: String
    let targetType: UInt32
    let minimum: Double
    let maximum: Double
}

protocol FanControlHardware: AnyObject {
    func fans() -> [SMCFan]?
    func mode(_ key: String) -> Int?
    func target(_ fan: SMCFan) -> Double?
    func setMode(_ mode: UInt8, key: String) -> Bool
    func setTarget(_ rpm: Int, fan: SMCFan) -> Bool
}

final class SMCFanHardware: FanControlHardware {
    private let exchange: SMCReadOnlyClient.Exchange

    convenience init?() {
        guard let connection = AppleSMCConnection() else { return nil }
        self.init(exchange: connection.exchange)
    }

    init(exchange: @escaping SMCReadOnlyClient.Exchange) {
        self.exchange = exchange
    }

    func fans() -> [SMCFan]? {
        guard let count = mode("FNum"), (1...9).contains(count) else { return nil }
        var fans: [SMCFan] = []
        for index in 0..<count {
            let prefix = "F\(index)"
            guard let modeKey = [prefix + "md", prefix + "Md"].first(where: { mode($0) != nil }),
                  let target = read(prefix + "Tg"),
                  Self.canEncodeTarget(type: target.type, size: target.size),
                  let minimum = read(prefix + "Mn").flatMap({ SMCReadOnlyClient.decode($0) }),
                  let maximum = read(prefix + "Mx").flatMap({ SMCReadOnlyClient.decode($0) }) else { return nil }
            fans.append(SMCFan(modeKey: modeKey, targetKey: prefix + "Tg", targetType: target.type,
                               minimum: minimum, maximum: maximum))
        }
        return fans
    }

    func mode(_ key: String) -> Int? {
        guard let value = read(key), value.type == 0x75693820, value.size == 1,
              let byte = value.payload.first else { return nil }
        return Int(byte)
    }

    func target(_ fan: SMCFan) -> Double? {
        read(fan.targetKey).flatMap { SMCReadOnlyClient.decode($0) }
    }

    func setMode(_ mode: UInt8, key: String) -> Bool {
        write(key, type: 0x75693820, bytes: [mode])
    }

    func setTarget(_ rpm: Int, fan: SMCFan) -> Bool {
        let bytes: [UInt8]
        switch fan.targetType {
        case 0x666c7420: // flt : little-endian IEEE Float32
            let bits = Float(rpm).bitPattern
            bytes = (0..<4).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) }
        case 0x66706532: // fpe2: big-endian unsigned fixed point
            guard (0...16_383).contains(rpm) else { return false }
            let bits = UInt16(rpm * 4)
            bytes = [UInt8(bits >> 8), UInt8(truncatingIfNeeded: bits)]
        default: return false
        }
        return write(fan.targetKey, type: fan.targetType, bytes: bytes)
    }

    private static func canEncodeTarget(type: UInt32, size: UInt32) -> Bool {
        (type == 0x666c7420 && size == 4) || (type == 0x66706532 && size == 2)
    }

    private func read(_ key: String) -> SMCReadOnlyClient.Value? {
        guard let code = SMCReadOnlyClient.key(key) else { return nil }
        return SMCReadOnlyClient.read(key: code, exchange: exchange)
    }

    private func write(_ key: String, type: UInt32, bytes: [UInt8]) -> Bool {
        guard let code = SMCReadOnlyClient.key(key) else { return false }
        var request = [UInt8](repeating: 0, count: 80)
        for offset in 0..<4 {
            request[offset] = UInt8(truncatingIfNeeded: code >> (offset * 8))
            request[32 + offset] = UInt8(truncatingIfNeeded: type >> (offset * 8))
        }
        request[28] = UInt8(bytes.count)
        request[42] = 6
        request.replaceSubrange(48..<(48 + bytes.count), with: bytes)
        guard let response = exchange(request), response.count == request.count else { return false }
        return response[40] == 0
    }
}
