import Darwin
import Foundation
import AppleCore

@main
struct AppleCoreValidation {
    static func main() {
        do {
            let count = try run()
            print("apple-validation: \(count) checks passed")
        } catch {
            let message = error.localizedDescription + "\n"
            FileHandle.standardError.write(Data(message.utf8))
            exit(1)
        }
    }

    private static func run() throws -> Int {
        var checks = 0
        func check(_ condition: Bool, _ message: String) throws {
            guard condition else {
                throw CLIError(code: "validation_failed", message: message)
            }
            checks += 1
        }

        try check(AppleCLIInfo.sdkVersion == "27.0", "The CLI is not pinned to SDK 27.0.")

        let zone = try require(TimeZone(identifier: "Europe/Moscow"), "Could not create test timezone.")
        let seed = try DateParser(timeZone: zone).parse("2026-08-11T12:00:00+03:00").date
        let parser = DateParser(timeZone: zone, now: seed)
        let tomorrow = try parser.parse("tomorrow")
        try check(tomorrow.isDateOnly, "Date-only input lost its date-only state.")
        try check(tomorrow.components.hour == nil, "Date-only input unexpectedly contains an hour.")

        let timed = try parser.parse("tomorrow 10:00")
        try check(!timed.isDateOnly && timed.components.hour == 10 && timed.components.minute == 0,
                  "Clock input did not preserve its time components.")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try require(TimeZone(identifier: "Europe/Amsterdam"), "Could not create Amsterdam timezone.")
        let amsterdamParser = DateParser(timeZone: calendar.timeZone, now: seed)
        let monday = try amsterdamParser.parse("next monday 15:30")
        try check(calendar.component(.weekday, from: monday.date) == 2, "Next weekday parsing returned the wrong weekday.")
        try check(monday.components.hour == 15 && monday.components.minute == 30, "Next weekday parsing lost its time.")
        let offset = try amsterdamParser.parse("2026-08-12T14:00:00+02:00")
        try check(offset.timeZone?.secondsFromGMT() == 7200, "ISO offset timezone was not preserved.")

        let compositeDuration = try parseDurationSeconds("1h30m")
        let bareDuration = try parseDurationSeconds("90")
        try check(compositeDuration == 5400, "Composite duration parsing failed.")
        try check(bareDuration == 5400, "Bare duration minutes parsing failed.")
        let priority = try PriorityParser.parse("high")
        try check(priority.name == "high" && priority.rawValue == 1, "Priority parsing failed.")
        let url = try validatedURL("https://figma.com/file/abc")
        try check(url.scheme == "https", "URL validation failed.")
        try expectError({ _ = try validatedURL("not a url") })

        let recurrenceOptions = try ParsedArguments(["--repeat-days", "mon,wed", "--repeat-count", "4"])
        let recurrence = try parseRecurrenceSpec("every 2 weeks", options: recurrenceOptions, dateParser: parser)
        try check(recurrence.frequency == "weekly" && recurrence.interval == 2, "Recurrence frequency parsing failed.")
        try check(recurrence.daysOfTheWeek.map(\.dayOfWeek) == [2, 4] && recurrence.occurrenceCount == 4,
                  "Recurrence weekday or count parsing failed.")
        let alarm = try parseAlarm("-15m", dateParser: parser)
        try check(alarm.relativeOffsetSeconds == -900, "Relative alarm parsing failed.")

        let json = try JSONValue.from(priority)
        try check(json.objectValue?["name"] == .string("high"), "JSON value encoding failed.")
        let error = CLIError(code: "event_not_found", message: "Missing")
        let decodedError = try JSONDecoder().decode(CLIError.self, from: JSONEncoder().encode(error))
        try check(decodedError == error, "CLI error serialization failed.")

        let configURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppleEventKitCLIValidation-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: configURL) }
        let config = try ConfigStore(fileURL: configURL)
        try config.setDefaultCalendar("calendar-id")
        try config.setDefaultReminderList("list-id")
        let reloaded = try ConfigStore(fileURL: configURL)
        try check(reloaded.value.defaultCalendar == "calendar-id" && reloaded.value.defaultReminderList == "list-id",
                  "Configuration round trip failed.")

        let tags = CapabilityCatalog.entriesFor(domain: "reminders").first { $0.feature == "tags" }
        try check(tags?.status == "unsupported" && tags?.read == false && tags?.write == false,
                  "Modern Reminder tags were not marked unsupported.")
        return checks
    }

    private static func expectError(_ operation: () throws -> Void) throws {
        do {
            try operation()
        } catch {
            return
        }
        throw CLIError(code: "validation_failed", message: "An invalid input unexpectedly succeeded.")
    }

    private static func require<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw CLIError(code: "validation_failed", message: message) }
        return value
    }
}
