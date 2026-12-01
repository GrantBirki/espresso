@testable import Espresso
import Foundation
import XCTest

final class MenuBarStateTests: XCTestCase {
    private let startDate = Date(timeIntervalSince1970: 1_800_000_000)
    private let startUptime: TimeInterval = 1000

    func testInactiveState() {
        let state = MenuBarState(session: nil, errorMessage: nil, now: startDate, sessionTime: startUptime)

        XCTAssertFalse(state.isActive)
        XCTAssertEqual(state.statusTitle, "Espresso is off")
        XCTAssertEqual(state.tooltip, "Espresso: Off")
        XCTAssertTrue(state.stopItemHidden)
        XCTAssertEqual(state.statusSymbolName, "cup.and.saucer")
        XCTAssertNil(state.statusSymbolColor)
    }

    func testActiveFiniteState() {
        let session = AwakeSession(duration: .oneHour, startTime: startUptime)
        let state = MenuBarState(
            session: session, errorMessage: nil, now: startDate.addingTimeInterval(60), sessionTime: startUptime + 60
        )

        XCTAssertTrue(state.isActive)
        XCTAssertEqual(state.selectedDuration, .oneHour)
        XCTAssertEqual(state.statusTitle, "On: 59m remaining")
        XCTAssertTrue(state.tooltip.hasPrefix("Espresso: On until "))
        XCTAssertFalse(state.stopItemHidden)
        XCTAssertEqual(state.statusSymbolName, "cup.and.saucer.fill")
        XCTAssertNil(state.statusSymbolColor)
    }

    func testActiveIndefiniteState() {
        let session = AwakeSession(duration: .indefinitely, startTime: startUptime)
        let state = MenuBarState(
            session: session, errorMessage: nil, now: startDate.addingTimeInterval(60), sessionTime: startUptime + 60
        )

        XCTAssertTrue(state.isActive)
        XCTAssertEqual(state.statusTitle, "On indefinitely")
        XCTAssertEqual(state.tooltip, "Espresso: On indefinitely")
        XCTAssertFalse(state.stopItemHidden)
    }

    func testClockChangesOnlyAdjustProjectedEndTime() {
        let session = AwakeSession(duration: .oneHour, startTime: startUptime)
        let state = MenuBarState(session: session, errorMessage: nil, now: startDate, sessionTime: startUptime + 60)
        let laterClock = MenuBarState(
            session: session, errorMessage: nil, now: startDate.addingTimeInterval(3600), sessionTime: startUptime + 60
        )

        XCTAssertEqual(state.statusTitle, laterClock.statusTitle)
        XCTAssertEqual(state.selectedDuration, laterClock.selectedDuration)
        XCTAssertNotEqual(state.tooltip, laterClock.tooltip)
    }

    func testErrorState() {
        let state = MenuBarState(
            session: nil, errorMessage: "Unable to start", now: startDate, sessionTime: startUptime
        )

        XCTAssertEqual(state.statusTitle, "Unable to start")
        XCTAssertEqual(state.tooltip, "Espresso: Off")
        XCTAssertTrue(state.stopItemHidden)
    }

    func testMenuLabelsStayShort() {
        for duration in AwakeDuration.allCases {
            XCTAssertLessThanOrEqual(duration.menuTitle.count, 30)
        }
    }
}
