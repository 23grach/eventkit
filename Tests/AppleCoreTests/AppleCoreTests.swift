import XCTest
@testable import AppleCore

final class AppleCoreTests: XCTestCase {
    func testDateParserKeepsDateOnlySemantics() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Europe/Moscow"))
        let now = try XCTUnwrap(DateParser(timeZone: zone).parse("2026-08-11T12:00:00+03:00").date as Date?)
        let parser = DateParser(timeZone: zone, now: now)

        let tomorrow = try parser.parse("tomorrow")
        XCTAssertTrue(tomorrow.isDateOnly)
        XCTAssertEqual(tomorrow.components.hour, nil)

        let timed = try parser.parse("tomorrow 10:00")
        XCTAssertFalse(timed.isDateOnly)
        XCTAssertEqual(timed.components.hour, 10)
        XCTAssertEqual(timed.components.minute, 0)
    }

    func testDateParserSupportsISOOffsetsAndNextWeekday() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Europe/Amsterdam"))
        let parser = DateParser(timeZone: zone, now: try XCTUnwrap(DateParser(timeZone: zone).parse("2026-08-11T12:00:00+02:00").date as Date?))
        let nextMonday = try parser.parse("next monday 15:30")
        XCTAssertFalse(nextMonday.isDateOnly)
        XCTAssertEqual(nextMonday.components.hour, 15)
        XCTAssertEqual(nextMonday.components.minute, 30)
        XCTAssertEqual(Calendar(identifier: .gregorian).component(.weekday, from: nextMonday.date), 2)

        let offset = try parser.parse("2026-08-12T14:00:00+02:00")
        XCTAssertEqual(offset.timeZone?.secondsFromGMT(), 7200)
    }

    func testDurationPriorityAndURLValidation() throws {
        XCTAssertEqual(try parseDurationSeconds("1h30m"), 5400)
        XCTAssertEqual(try parseDurationSeconds("90"), 5400)
        XCTAssertEqual(try PriorityParser.parse("high"), PriorityDTO(name: "high", rawValue: 1))
        XCTAssertEqual(try PriorityParser.parse("7"), PriorityDTO(name: "low", rawValue: 7))
        XCTAssertEqual(try validatedURL("https://figma.com/file/abc").scheme, "https")
        XCTAssertThrowsError(try validatedURL("not a url"))
    }

    func testRecurrenceAndAlarmParsing() throws {
        let parser = DateParser(timeZone: try XCTUnwrap(TimeZone(identifier: "Europe/Moscow")))
        let options = try ParsedArguments(["--repeat-days", "mon,wed", "--repeat-count", "4"])
        let recurrence = try parseRecurrenceSpec("every 2 weeks", options: options, dateParser: parser)
        XCTAssertEqual(recurrence.frequency, "weekly")
        XCTAssertEqual(recurrence.interval, 2)
        XCTAssertEqual(recurrence.daysOfTheWeek.map(\.dayOfWeek), [2, 4])
        XCTAssertEqual(recurrence.occurrenceCount, 4)

        let alarm = try parseAlarm("-15m", dateParser: parser)
        XCTAssertEqual(alarm.relativeOffsetSeconds, -900)
    }

    func testJSONValueAndErrorSerialization() throws {
        let value = try JSONValue.from(PriorityDTO(name: "high", rawValue: 1))
        XCTAssertEqual(value.objectValue?["name"], .string("high"))
        let error = CLIError(code: "event_not_found", message: "Missing")
        let decoded = try JSONDecoder().decode(CLIError.self, from: JSONEncoder().encode(error))
        XCTAssertEqual(decoded, error)
    }

    func testConfigurationRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CodexAppleTests-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try ConfigStore(fileURL: url)
        try store.setDefaultCalendar("calendar-id")
        try store.setDefaultReminderList("list-id")
        let reloaded = try ConfigStore(fileURL: url)
        XCTAssertEqual(reloaded.value.defaultCalendar, "calendar-id")
        XCTAssertEqual(reloaded.value.defaultReminderList, "list-id")
    }

    func testCapabilityCatalogMarksUnsupportedModernReminderFields() {
        let tags = CapabilityCatalog.entriesFor(domain: "reminders").first { $0.feature == "tags" }
        XCTAssertEqual(tags?.read, false)
        XCTAssertEqual(tags?.write, false)
        XCTAssertEqual(tags?.status, "unsupported")
    }
}
