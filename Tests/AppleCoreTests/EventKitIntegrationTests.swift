import XCTest
@testable import AppleCore
@preconcurrency import EventKit

final class EventKitIntegrationTests: XCTestCase {
    func testControlledWriteProbesRoundTrip() throws {
        guard ProcessInfo.processInfo.environment["CODEX_APPLE_RUN_E2E"] == "1" else {
            throw XCTSkip("Set CODEX_APPLE_RUN_E2E=1 to run controlled EventKit write probes.")
        }
        let service = EventKitService()
        guard service.authorizationStatus(for: .calendar) == .fullAccess else {
            throw XCTSkip("Calendar full access is not granted.")
        }
        guard service.authorizationStatus(for: .reminders) == .fullAccess else {
            throw XCTSkip("Reminders full access is not granted.")
        }
        let calendarProbe = service.writeProbe(for: .calendar)
        let reminderProbe = service.writeProbe(for: .reminders)
        XCTAssertTrue(calendarProbe.succeeded, calendarProbe.error ?? "Calendar probe failed")
        XCTAssertTrue(reminderProbe.succeeded, reminderProbe.error ?? "Reminders probe failed")
    }
}
