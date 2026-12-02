import Foundation
import XCTest
@testable import PowerHelperProtocol
@testable import StatusTrioPowerHelper

final class FanControlServiceTests: XCTestCase {
    func testSameTargetForAllFansAndNoWritesOutsideCommonRange() throws {
        let fixture = Fixture()
        XCTAssertThrowsError(try fixture.service.setTarget(2_400, owner: fixture.owner)) {
            XCTAssertEqual($0 as? FanControlFailure, .invalidTarget)
        }
        XCTAssertEqual(fixture.hardware.modes, [0, 0])
        XCTAssertEqual(fixture.hardware.targets, [0, 0])
        XCTAssertTrue(fixture.journal.keys.isEmpty)

        XCTAssertEqual(try fixture.service.setTarget(3_200, owner: fixture.owner), 3_200)
        XCTAssertEqual(fixture.hardware.targets, [3_200, 3_200])
        XCTAssertEqual(try fixture.service.setTarget(4_400, owner: fixture.owner), 4_400)
        XCTAssertEqual(fixture.hardware.targets, [4_400, 4_400])
        XCTAssertEqual(try fixture.service.target(owner: fixture.owner), 4_400)
        XCTAssertEqual(try fixture.service.setTarget(FanControlContract.automatic, owner: fixture.owner), -1)
        XCTAssertEqual(fixture.hardware.modes, [0, 0])
        XCTAssertTrue(fixture.journal.keys.isEmpty)
    }

    func testFailedSecondFanReleasesBothFans() {
        let fixture = Fixture()
        fixture.hardware.rejectTargetFor = 1
        XCTAssertThrowsError(try fixture.service.setTarget(3_200, owner: fixture.owner)) {
            XCTAssertEqual($0 as? FanControlFailure, .writeFailed)
        }
        XCTAssertEqual(fixture.hardware.modes, [0, 0])
        XCTAssertTrue(fixture.journal.keys.isEmpty)
    }

    func testPartialWriteWithDelayedModePublishesAReversal() {
        let fixture = Fixture()
        fixture.hardware.delayManualMode = true
        fixture.hardware.rejectTargetFor = 1
        XCTAssertThrowsError(try fixture.service.setTarget(3_200, owner: fixture.owner))
        XCTAssertEqual(fixture.hardware.automaticWrites, ["F0md", "F1md"])
        XCTAssertEqual(fixture.hardware.modes, [0, 0])
    }

    func testOwnershipAndConnectionLoss() throws {
        let fixture = Fixture()
        try fixture.service.setTarget(3_200, owner: fixture.owner)
        let other = UUID()
        XCTAssertThrowsError(try fixture.service.setTarget(4_000, owner: other)) {
            XCTAssertEqual($0 as? FanControlFailure, .busy)
        }
        fixture.service.connectionEnded(owner: other)
        XCTAssertEqual(fixture.hardware.modes, [1, 1])
        fixture.service.connectionEnded(owner: fixture.owner)
        XCTAssertEqual(fixture.hardware.modes, [0, 0])
        XCTAssertEqual(try fixture.service.target(owner: fixture.owner), FanControlContract.automatic)
    }

    func testSystemReclaimLeavesTheSystemOwnedFanAlone() throws {
        let fixture = Fixture()
        try fixture.service.setTarget(3_200, owner: fixture.owner)
        fixture.hardware.modes[0] = 3
        XCTAssertThrowsError(try fixture.service.target(owner: fixture.owner)) {
            XCTAssertEqual($0 as? FanControlFailure, .systemControl)
        }
        XCTAssertEqual(fixture.hardware.modes, [3, 0])
        XCTAssertEqual(fixture.hardware.automaticWrites, ["F1md"])
    }

    func testSleepRestoresAndBlocksManualUntilWake() throws {
        let fixture = Fixture()
        try fixture.service.setTarget(3_200, owner: fixture.owner)
        fixture.service.setSleeping(true)
        XCTAssertEqual(fixture.hardware.modes, [0, 0])
        XCTAssertThrowsError(try fixture.service.setTarget(3_200, owner: fixture.owner))
        fixture.service.setSleeping(false)
        XCTAssertEqual(try fixture.service.target(owner: fixture.owner), FanControlContract.automatic)
    }

    func testStartupRecoversOnlyRecordedKeysAndKeepsJournalOnFailure() {
        let fixture = Fixture()
        fixture.journal.keys = ["F1md"]
        fixture.hardware.modes = [1, 1]
        fixture.hardware.rejectAutomatic = true
        fixture.service.recoverOnStartup()
        XCTAssertEqual(fixture.journal.keys, ["F1md"])
        fixture.hardware.rejectAutomatic = false
        XCTAssertTrue(fixture.service.shutdown())
        XCTAssertEqual(fixture.hardware.modes, [1, 0])
        XCTAssertTrue(fixture.journal.keys.isEmpty)
    }

    func testSMCModeAndTargetWritesUseTheFanKeyAndAdvertisedEncoding() {
        var requests: [[UInt8]] = []
        let hardware = SMCFanHardware { request in
            requests.append(request)
            return [UInt8](repeating: 0, count: 80)
        }
        XCTAssertTrue(hardware.setMode(1, key: "F0md"))
        let floatFan = SMCFan(modeKey: "F0md", targetKey: "F0Tg", targetType: 0x666c7420,
                             minimum: 2_317, maximum: 7_826)
        XCTAssertTrue(hardware.setTarget(3_000, fan: floatFan))
        let fixedFan = SMCFan(modeKey: "F1Md", targetKey: "F1Tg", targetType: 0x66706532,
                             minimum: 2_000, maximum: 6_000)
        XCTAssertTrue(hardware.setTarget(3_000, fan: fixedFan))

        XCTAssertEqual(requests.map { Array($0[0..<4]) }, [[0x64, 0x6d, 0x30, 0x46], [0x67, 0x54, 0x30, 0x46], [0x67, 0x54, 0x31, 0x46]])
        XCTAssertEqual(requests.map { $0[42] }, [6, 6, 6])
        XCTAssertEqual(requests.map { $0[28] }, [1, 4, 2])
        XCTAssertEqual(requests.map { Array($0[48..<(48 + Int($0[28]))]) }, [[1], [0, 0x80, 0x3b, 0x45], [0x2e, 0xe0]])
    }

    private final class Fixture {
        let owner = UUID()
        let hardware = FakeHardware()
        let journal = Journal()
        let service: FanControlService

        init() {
            let hardware = self.hardware
            let journal = self.journal
            service = FanControlService(openHardware: { hardware }, thermalAllowsManual: { true }, recovery: .init(
                load: { journal.keys }, store: { journal.keys = $0 }, clear: { journal.keys = [] }
            ))
            service.setSleepObservationAvailable(true)
        }

        deinit { _ = service.shutdown() }
    }

    private final class Journal { var keys: [String] = [] }

    private final class FakeHardware: FanControlHardware {
        var modes = [0, 0]
        var targets: [Double] = [0, 0]
        var rejectTargetFor: Int?
        var rejectAutomatic = false
        var delayManualMode = false
        var automaticWrites: [String] = []

        func fans() -> [SMCFan]? {
            [SMCFan(modeKey: "F0md", targetKey: "F0Tg", targetType: 0x666c7420, minimum: 2_000, maximum: 7_000),
             SMCFan(modeKey: "F1md", targetKey: "F1Tg", targetType: 0x666c7420, minimum: 2_500, maximum: 6_500)]
        }

        func mode(_ key: String) -> Int? { modes[index(key)] }
        func target(_ fan: SMCFan) -> Double? { targets[index(fan.targetKey)] }

        func setMode(_ mode: UInt8, key: String) -> Bool {
            if mode == 0 {
                automaticWrites.append(key)
                if rejectAutomatic { return false }
            }
            if !(delayManualMode && mode == 1) { modes[index(key)] = Int(mode) }
            return true
        }

        func setTarget(_ rpm: Int, fan: SMCFan) -> Bool {
            let index = index(fan.targetKey)
            guard rejectTargetFor != index else { return false }
            targets[index] = Double(rpm)
            return true
        }

        private func index(_ key: String) -> Int { key.hasPrefix("F0") ? 0 : 1 }
    }
}
