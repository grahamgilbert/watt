import IOKit.pwr_mgt
import XCTest
@testable import Watt

final class KeepAwakeTests: XCTestCase {
    private let idleSleep = "PreventUserIdleSystemSleep"
    private let systemSleep = "PreventSystemSleep"
    private let displaySleep = "PreventUserIdleDisplaySleep"

    @MainActor func testMacModeHoldsCaffeinateAssertionsUntilTurnedOff() {
        let assertions = PowerAssertions()
        let keepAwake = KeepAwake(createAssertion: assertions.create, releaseAssertion: assertions.release)
        XCTAssertEqual(keepAwake.mode, .off)
        XCTAssertTrue(assertions.active.isEmpty)

        keepAwake.setMode(.system)
        XCTAssertEqual(keepAwake.mode, .system)
        XCTAssertNil(keepAwake.error)
        XCTAssertEqual(assertions.active.values.sorted(), [systemSleep, idleSleep])

        let held = assertions.active
        keepAwake.setMode(.system)
        XCTAssertEqual(assertions.active, held)

        keepAwake.setMode(.off)
        XCTAssertEqual(keepAwake.mode, .off)
        XCTAssertTrue(assertions.active.isEmpty)
    }

    @MainActor func testSwitchingModesKeepsIdleAssertionAndReplacesModeAssertion() {
        let assertions = PowerAssertions()
        let keepAwake = KeepAwake(createAssertion: assertions.create, releaseAssertion: assertions.release)

        keepAwake.setMode(.display)
        XCTAssertEqual(keepAwake.mode, .display)
        XCTAssertEqual(assertions.active.values.sorted(), [displaySleep, idleSleep])
        let idleAssertion = assertions.active.filter { $0.value == idleSleep }

        keepAwake.setMode(.system)
        XCTAssertEqual(keepAwake.mode, .system)
        XCTAssertEqual(assertions.active.values.sorted(), [systemSleep, idleSleep])
        XCTAssertEqual(assertions.active.filter { $0.value == idleSleep }, idleAssertion)

        keepAwake.setMode(.display)
        XCTAssertEqual(keepAwake.mode, .display)
        XCTAssertEqual(assertions.active.values.sorted(), [displaySleep, idleSleep])
        XCTAssertEqual(assertions.active.filter { $0.value == idleSleep }, idleAssertion)

        keepAwake.setMode(.off)
        XCTAssertTrue(assertions.active.isEmpty)
    }

    @MainActor func testFailedIdleAssertionRollsBackAndAllowsRetry() {
        let assertions = PowerAssertions()
        let keepAwake = KeepAwake(createAssertion: assertions.create, releaseAssertion: assertions.release)
        assertions.rejectedType = idleSleep

        keepAwake.setMode(.system)
        XCTAssertEqual(keepAwake.mode, .off)
        XCTAssertNotNil(keepAwake.error)
        XCTAssertTrue(assertions.active.isEmpty)

        assertions.rejectedType = nil
        keepAwake.setMode(.system)
        XCTAssertEqual(keepAwake.mode, .system)
        XCTAssertNil(keepAwake.error)
        XCTAssertEqual(assertions.active.values.sorted(), [systemSleep, idleSleep])
    }

    @MainActor func testFailedModeSwitchPreservesPreviousAssertions() {
        let assertions = PowerAssertions()
        let keepAwake = KeepAwake(createAssertion: assertions.create, releaseAssertion: assertions.release)
        keepAwake.setMode(.display)
        let previous = assertions.active
        assertions.rejectedType = systemSleep

        keepAwake.setMode(.system)
        XCTAssertEqual(keepAwake.mode, .display)
        XCTAssertNotNil(keepAwake.error)
        XCTAssertEqual(assertions.active, previous)
    }

    private final class PowerAssertions {
        var rejectedType: String?
        private(set) var active: [IOPMAssertionID: String] = [:]
        private var nextID: IOPMAssertionID = 1

        func create(_ type: String, _ id: inout IOPMAssertionID) -> IOReturn {
            guard type != rejectedType else { return kIOReturnError }
            id = nextID
            nextID += 1
            active[id] = type
            return kIOReturnSuccess
        }

        func release(_ id: IOPMAssertionID) -> IOReturn {
            XCTAssertNotNil(active.removeValue(forKey: id))
            return kIOReturnSuccess
        }
    }
}
