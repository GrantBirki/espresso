import AppKit
@testable import Espresso
import Foundation
import XCTest

@MainActor
final class AwaySessionTests: XCTestCase {
    private let assertions = FakeSleepAssertionClient()
    private let brightness = FakeBrightness()
    private var uptime: TimeInterval = 100
    private var wallClock = Date(timeIntervalSince1970: 1_800_000_000)
    private let eightHours: TimeInterval = 8 * 3600

    private func controller() -> EspressoController {
        EspressoController(
            assertionClient: assertions, brightness: brightness, now: { self.wallClock },
            uptime: { self.uptime }, thermalState: { .nominal }, notificationCenter: NotificationCenter()
        )
    }

    func testAwayDimsOnceAndRestoresExactBrightnessAtDeadline() {
        let controller = controller()
        controller.start(duration: .away)
        XCTAssertEqual(assertions.createdDurations, [.away])
        XCTAssertEqual(brightness.writes, [0])
        XCTAssertEqual(controller.menuBarState().statusTitle, "Away: 8h remaining")
        XCTAssertEqual(controller.menuBarState().statusSymbolName, "cup.and.saucer.fill")
        XCTAssertEqual(controller.menuBarState().statusSymbolColor, .systemIndigo)

        uptime += eightHours - 60
        brightness.level = 0.5 // The user can raise brightness during Away.
        controller.expireIfNeeded()
        XCTAssertEqual(controller.menuBarState().statusTitle, "Away: 1m remaining")
        XCTAssertEqual(brightness.level, 0.5)

        uptime += 60
        controller.expireIfNeeded()
        controller.expireIfNeeded()
        XCTAssertEqual(brightness.writes, [0, 0.73])
        XCTAssertEqual(assertions.releasedAssertions, [1])
        XCTAssertNil(controller.session)
        XCTAssertNil(controller.menuBarState().statusSymbolColor)
    }

    func testAwayAndEightHoursCountOnlyAwakeTime() {
        let controller = controller()

        for duration in [AwakeDuration.away, .eightHours] {
            controller.start(duration: duration)
            let deadline = uptime + eightHours

            uptime += eightHours / 2
            wallClock.addTimeInterval(eightHours / 2)
            // While the Mac sleeps, only the wall clock advances.
            wallClock.addTimeInterval(eightHours)
            controller.retryBrightnessRestore()
            controller.expireIfNeeded()

            XCTAssertEqual(controller.session?.deadline, deadline)
            let prefix = duration == .away ? "Away" : "On"
            XCTAssertEqual(controller.menuBarState().statusTitle, "\(prefix): 4h remaining")
            XCTAssertEqual(brightness.level, duration == .away ? 0 : 0.73)

            uptime += eightHours / 2
            controller.expireIfNeeded()
            XCTAssertNil(controller.session)
        }

        XCTAssertEqual(brightness.writes, [0, 0.73])
        XCTAssertEqual(assertions.releasedAssertions, [1, 2])
    }

    func testReplacementAndStopRestoreTheOriginalLevel() {
        let controller = controller()
        controller.start(duration: .away)
        controller.start(duration: .away)
        uptime += eightHours / 2
        controller.start(duration: .eightHours)
        uptime += eightHours / 2
        controller.expireIfNeeded()
        XCTAssertEqual(controller.session?.duration, .eightHours)
        XCTAssertEqual(brightness.writes, [0, 0.73, 0, 0.73])

        brightness.level = 0.25
        controller.start(duration: .away)
        controller.stop()
        controller.stop()
        XCTAssertEqual(brightness.writes.suffix(2), [0, 0.25])
        XCTAssertEqual(assertions.releasedAssertions, [1, 2, 3, 4])
    }

    func testMissingPanelAndFailedWritesReleaseAssertion() {
        let controller = controller()
        brightness.level = nil
        controller.start(duration: .away)
        XCTAssertTrue(brightness.writes.isEmpty)
        XCTAssertNil(controller.session)
        XCTAssertEqual(controller.menuBarState().statusTitle, "Couldn't dim the built-in display")

        brightness.level = 0.73
        brightness.canWrite = false
        controller.start(duration: .away)
        XCTAssertNil(controller.session)
        XCTAssertEqual(assertions.releasedAssertions, [1, 2])
        XCTAssertEqual(controller.menuBarState().statusTitle, "Couldn't dim the built-in display")
    }

    func testRestoreFailureIsVisibleAndDoesNotHoldTheMacAwake() {
        let controller = controller()
        controller.start(duration: .away)
        brightness.canWrite = false
        controller.stop()
        XCTAssertEqual(assertions.releasedAssertions, [1])
        XCTAssertFalse(controller.menuBarState().isActive)
        XCTAssertNotNil(controller.menuBarState().brightnessWarning)

        brightness.canWrite = true
        controller.retryBrightnessRestore()
        XCTAssertEqual(brightness.writes, [0, 0.73])
        XCTAssertEqual(controller.menuBarState().statusTitle, "Espresso is off")
        XCTAssertNil(controller.menuBarState().brightnessWarning)
    }

    func testPanelReturningRestoresBrightnessDuringAReplacementSession() {
        let controller = controller()
        controller.start(duration: .away)
        controller.retryBrightnessRestore()
        XCTAssertEqual(brightness.writes, [0])

        brightness.canWrite = false
        controller.start(duration: .indefinitely)
        controller.retryBrightnessRestore()
        XCTAssertEqual(controller.menuBarState().statusTitle, "On indefinitely")
        XCTAssertNotNil(controller.menuBarState().brightnessWarning)

        brightness.canWrite = true
        controller.retryBrightnessRestore()
        controller.retryBrightnessRestore()
        XCTAssertNil(controller.menuBarState().brightnessWarning)
        XCTAssertEqual(brightness.writes, [0, 0.73])
        XCTAssertEqual(controller.session?.duration, .indefinitely)
        XCTAssertEqual(assertions.releasedAssertions, [1])
    }

    func testBrightnessRecoveryPreservesAnAssertionError() {
        let controller = controller()
        controller.start(duration: .away)
        brightness.canWrite = false
        assertions.nextResult = .failure(SleepAssertionError(code: -1))
        controller.start(duration: .oneHour)
        XCTAssertNotNil(controller.menuBarState().brightnessWarning)

        brightness.canWrite = true
        controller.retryBrightnessRestore()
        XCTAssertNil(controller.menuBarState().brightnessWarning)
        XCTAssertEqual(controller.menuBarState().statusTitle, "Unable to start")
    }
}

final class FakeBrightness: DisplayBrightness {
    var level: Float? = 0.73
    var canWrite = true
    private(set) var writes: [Float] = []

    func read() -> Float? {
        level
    }

    func set(_ level: Float) -> Bool {
        guard canWrite else { return false }
        writes.append(level)
        self.level = level
        return true
    }
}
