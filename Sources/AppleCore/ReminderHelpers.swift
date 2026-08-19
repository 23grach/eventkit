import Foundation
import CoreLocation
@preconcurrency import EventKit

extension CommandRunner {
    func reminderListFilter(_ service: EventKitService, _ args: ParsedArguments) throws -> [EKCalendar]? {
        guard let token = args.value("list") else { return nil }
        return [try service.resolveCalendar(token, for: .reminders)]
    }

    func filteredReminders(_ reminders: [EKReminder], args: ParsedArguments) throws -> [EKReminder] {
        guard !(args.has("completed") && args.has("incomplete")) else {
            throw CLIError(code: "invalid_option", message: "Use either --completed or --incomplete, not both.")
        }
        var values = reminders
        if args.has("completed") { values = values.filter(\.isCompleted) }
        if args.has("incomplete") { values = values.filter { !$0.isCompleted } }
        if let rawPriority = args.value("priority") {
            let priority = try PriorityParser.parse(rawPriority)
            values = values.filter { Int($0.priority) == priority.rawValue }
        }
        if let limit = try args.int("limit") {
            guard limit >= 0 else { throw CLIError(code: "invalid_number", message: "--limit cannot be negative.") }
            values = Array(values.prefix(limit))
        }
        return values
    }

    func reminderListResult(_ reminders: [EKReminder], service: EventKitService) throws -> CommandResult {
        let values = reminders.map { service.reminderDTO($0) }
        let human = values.isEmpty ? "No reminders." : values.map { reminderHuman($0) }.joined(separator: "\n")
        return success(try JSONValue.from(values), human: human)
    }

    func reminderHuman(_ reminder: ReminderDTO) -> String {
        let due = reminder.dueDate.map { " due \($0)" } ?? ""
        let state = reminder.completed ? "completed" : "incomplete"
        return "\(reminder.title)\(due) [\(state)] [\(reminder.id ?? "unsaved")]"
    }

    func applyReminderFields(_ reminder: EKReminder, args: ParsedArguments, parser: DateParser, service: EventKitService) throws {
        if let title = args.value("title") { reminder.title = try nonEmpty(title, option: "title") }
        if args.has("notes-stdin") {
            reminder.notes = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
        } else if let notes = args.value("notes") { reminder.notes = notes }
        if args.has("clear-notes") { reminder.notes = nil }
        if args.has("clear-url") { reminder.url = nil }
        if let rawURL = args.value("url") { reminder.url = try validatedURL(rawURL) }
        if let rawPriority = args.value("priority") { reminder.priority = try PriorityParser.parse(rawPriority).rawValue }

        if args.has("clear-start") { reminder.startDateComponents = nil }
        if args.has("clear-due") { reminder.dueDateComponents = nil }
        if let rawStart = args.value("start") { reminder.startDateComponents = try reminderDateComponents(parser.parse(rawStart)) }
        if let rawDue = args.value("due") { reminder.dueDateComponents = try reminderDateComponents(parser.parse(rawDue)) }

        if args.has("clear-alarms") {
            reminder.alarms = nil
        } else if args.has("alarm") || args.has("add-alarm") || hasReminderLocationOptions(args) {
            let newAlarms = try parseReminderAlarms(args, parser: parser)
            if args.has("alarm") || hasReminderLocationOptions(args) {
                let existingTemporal = (reminder.alarms ?? []).filter { $0.structuredLocation == nil }
                let locationAlarms = newAlarms.filter { $0.structuredLocation != nil }
                reminder.alarms = args.has("alarm") ? newAlarms : existingTemporal + locationAlarms
            } else {
                reminder.alarms = (reminder.alarms ?? []) + newAlarms
            }
        }
        if args.has("clear-location") {
            reminder.alarms = (reminder.alarms ?? []).filter { $0.structuredLocation == nil }
        }

        if args.has("clear-recurrence") { reminder.recurrenceRules = nil }
        if let repeatValue = args.value("repeat") {
            guard args.value("due") != nil || reminder.dueDateComponents != nil else {
                throw CLIError(code: "invalid_recurrence", message: "A recurring reminder must have a due date.")
            }
            let spec = try parseRecurrenceSpec(repeatValue, options: args, dateParser: parser)
            reminder.recurrenceRules = [try service.recurrenceRule(from: spec)]
        } else if recurrenceOptionWasProvided(args) {
            throw CLIError(code: "invalid_recurrence", message: "Recurrence detail options require --repeat.")
        }
    }

    func reminderDateComponents(_ input: DateInput) throws -> DateComponents {
        var components = input.components
        components.calendar = Calendar(identifier: .gregorian)
        if input.isDateOnly {
            components.hour = nil
            components.minute = nil
            components.second = nil
            components.timeZone = nil
        } else {
            components.timeZone = input.timeZone ?? .current
        }
        guard components.year != nil, components.month != nil, components.day != nil else {
            throw CLIError(code: "invalid_date", message: "Reminder date must include year, month, and day.")
        }
        return components
    }

    func parseReminderAlarms(_ args: ParsedArguments, parser: DateParser) throws -> [EKAlarm] {
        var result: [EKAlarm] = []
        for raw in args.values("alarm") + args.values("add-alarm") {
            let spec = try parseAlarm(raw, dateParser: parser)
            let alarm: EKAlarm
            if let offset = spec.relativeOffsetSeconds { alarm = EKAlarm(relativeOffset: offset) }
            else if let date = spec.absoluteDate { alarm = EKAlarm(absoluteDate: date.date) }
            else { throw CLIError(code: "invalid_alarm", message: "Alarm has no trigger.") }
            if let sound = args.value("alarm-sound") { alarm.soundName = sound }
            if let email = args.value("alarm-email") { alarm.emailAddress = email }
            result.append(alarm)
        }

        if hasReminderLocationOptions(args) {
            let location = try reminderStructuredLocation(args)
            let alarm = EKAlarm(relativeOffset: 0)
            alarm.structuredLocation = location
            alarm.proximity = try parseProximity(args.value("proximity") ?? args.value("alarm-proximity") ?? "enter")
            if let sound = args.value("alarm-sound") { alarm.soundName = sound }
            if let email = args.value("alarm-email") { alarm.emailAddress = email }
            result.append(alarm)
        }
        return result
    }

    func reminderStructuredLocation(_ args: ParsedArguments) throws -> EKStructuredLocation {
        let title = args.value("location") ?? args.value("alarm-location") ?? ""
        let structured = EKStructuredLocation(title: title)
        let latitude = try args.double("latitude") ?? (try args.double("alarm-latitude"))
        let longitude = try args.double("longitude") ?? (try args.double("alarm-longitude"))
        if let latitude, let longitude {
            guard (-90...90).contains(latitude), (-180...180).contains(longitude) else {
                throw CLIError(code: "invalid_location", message: "Location coordinates are outside valid ranges.")
            }
            structured.geoLocation = CLLocation(latitude: latitude, longitude: longitude)
        } else if (latitude != nil) != (longitude != nil) {
            throw CLIError(code: "invalid_location", message: "Provide both latitude and longitude for a reminder location.")
        }
        let radius = try args.double("radius") ?? (try args.double("alarm-radius"))
        if let radius {
            guard radius >= 0 else { throw CLIError(code: "invalid_location", message: "Location radius cannot be negative.") }
            structured.radius = radius
        }
        return structured
    }

    func hasReminderLocationOptions(_ args: ParsedArguments) -> Bool {
        args.value("location") != nil || args.value("latitude") != nil || args.value("longitude") != nil || args.value("alarm-location") != nil || args.value("alarm-latitude") != nil || args.value("alarm-longitude") != nil
    }

    func rejectUnsupportedReminderOptions(_ args: ParsedArguments) throws {
        let unsupported = ["tag", "add-tag", "remove-tag", "parent", "children", "section", "attachment", "assignment", "flagged", "unflagged", "grocery", "smart-list", "group", "list-group", "template"]
        if let name = unsupported.first(where: { args.has($0) }) {
            throw CLIError(code: "unsupported_operation", message: "Reminders feature '--\(name)' is not available through the public EventKit API in SDK \(AppleCLIInfo.sdkVersion).")
        }
    }
}
