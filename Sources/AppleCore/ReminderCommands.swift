import Foundation
import CoreLocation
@preconcurrency import EventKit

extension CommandRunner {
    func remindersCommand(_ args: ParsedArguments) throws -> CommandResult {
        try rejectUnsupportedReminderOptions(args)
        let subcommand = args.positionals.count > 1 ? args.positionals[1].lowercased() : "help"
        switch subcommand {
        case "lists": return try reminderLists(args)
        case "list-info": return try reminderListInfo(args)
        case "all": return try reminderAll(args)
        case "today": return try reminderToday(args)
        case "overdue": return try reminderOverdue(args)
        case "upcoming": return try reminderUpcoming(args)
        case "completed": return try reminderCompleted(args)
        case "incomplete": return try reminderIncomplete(args)
        case "list": return try reminderList(args)
        case "get": return try reminderGet(args)
        case "search": return try reminderSearch(args)
        case "add": return try reminderAdd(args)
        case "update": return try reminderUpdate(args)
        case "complete": return try reminderComplete(args, completed: true)
        case "reopen": return try reminderComplete(args, completed: false)
        case "delete": return try reminderDelete(args)
        case "help": return success(.object(["help": .string(helpText(for: args.positionals))]), human: helpText(for: args.positionals))
        default: throw CLIError(code: "unknown_command", message: "Unknown reminders command '\(subcommand)'. Use apple reminders --help.")
        }
    }

    private func reminderLists(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help"])
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let defaultID = service.defaultCalendar(for: .reminders)?.calendarIdentifier
        let values = service.reminderLists().map { service.reminderListDTO($0, isDefault: $0.calendarIdentifier == defaultID) }
        return success(try JSONValue.from(values), human: values.map { "\($0.title) [\($0.id ?? "")]" }.joined(separator: "\n"))
    }

    private func reminderListInfo(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help"])
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let token = try args.requirePositional(2, description: "reminder list id or name")
        let list = try service.resolveCalendar(token, for: .reminders)
        return success(try JSONValue.from(service.reminderListDTO(list, isDefault: service.defaultCalendar(for: .reminders)?.calendarIdentifier == list.calendarIdentifier)),
                       human: "\(list.title) [\(list.calendarIdentifier)]")
    }

    private func reminderAll(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: reminderReadOptions)
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let values = try filteredReminders(service.allReminders(in: try reminderListFilter(service, args)), args: args)
        return try reminderListResult(values, service: service)
    }

    private func reminderToday(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: reminderReadOptions)
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let parser = try dateParser(for: args)
        let start = parser.calendarStart(Date())
        let end = parser.calendarAddingDays(start, 1)
        let values = try filteredReminders(service.incompleteReminders(from: start, to: end, calendars: try reminderListFilter(service, args)), args: args)
        return try reminderListResult(values, service: service)
    }

    private func reminderOverdue(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: reminderReadOptions)
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let values = try filteredReminders(service.incompleteReminders(from: nil, to: Date(), calendars: try reminderListFilter(service, args)), args: args)
        return try reminderListResult(values, service: service)
    }

    private func reminderUpcoming(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: reminderReadOptions.union(["days"]))
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let days = try args.int("days", default: 7) ?? 7
        guard days > 0 else { throw CLIError(code: "invalid_number", message: "--days must be positive.") }
        let parser = try dateParser(for: args)
        let start = Date()
        let end = parser.calendarAddingDays(start, days)
        let values = try filteredReminders(service.incompleteReminders(from: start, to: end, calendars: try reminderListFilter(service, args)), args: args)
        return try reminderListResult(values, service: service)
    }

    private func reminderCompleted(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: reminderReadOptions)
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let parser = try dateParser(for: args)
        let from = try args.value("from").map { try parser.parse($0).date }
        let to = try args.value("to").map { input -> Date in
            let value = try parser.parse(input)
            return value.isDateOnly ? parser.calendarAddingDays(value.date, 1) : value.date
        }
        let values = try filteredReminders(service.completedReminders(from: from, to: to, calendars: try reminderListFilter(service, args)), args: args)
        return try reminderListResult(values, service: service)
    }

    private func reminderIncomplete(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: reminderReadOptions)
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let values = try filteredReminders(service.incompleteReminders(from: nil, to: nil, calendars: try reminderListFilter(service, args)), args: args)
        return try reminderListResult(values, service: service)
    }

    private func reminderList(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: reminderReadOptions)
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        guard args.value("list") != nil else { throw CLIError(code: "missing_option", message: "Reminder list reads require --list <id-or-name>.") }
        let values = try filteredReminders(service.allReminders(in: try reminderListFilter(service, args)), args: args)
        return try reminderListResult(values, service: service)
    }

    private func reminderGet(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help"])
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let token = try args.requirePositional(2, description: "reminder identifier")
        let reminder = try service.resolveReminder(token)
        return success(try JSONValue.from(service.reminderDTO(reminder)), human: reminderHuman(service.reminderDTO(reminder)))
    }

    private func reminderSearch(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: reminderReadOptions)
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let query = try args.requirePositional(2, description: "reminder search query").lowercased()
        let values = try filteredReminders(service.allReminders(in: try reminderListFilter(service, args)).filter {
            [$0.title, $0.notes ?? "", $0.url?.absoluteString ?? "", $0.calendar?.title ?? ""].contains { $0.lowercased().contains(query) }
        }, args: args)
        return try reminderListResult(values, service: service)
    }

    private func reminderAdd(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: reminderMutationOptions)
        let service = try service(for: args)
        try requireWritable(service, kind: .reminders, allowWriteOnly: false)
        let parser = try dateParser(for: args)
        let title = try nonEmpty(args.value("title"), option: "title")
        let list = try resolveDestinationCalendar(service, args: args, kind: .reminders)
        let reminder = EKReminder(eventStore: service.store)
        reminder.title = title
        reminder.calendar = list
        try applyReminderFields(reminder, args: args, parser: parser, service: service)
        let before: JSONValue = .null
        let after = try JSONValue.from(service.reminderDTO(reminder))
        if args.has("dry-run") { return mutationResult(action: "add", before: before, after: after, dryRun: true, human: "Dry run: would add reminder \(title).") }
        try service.saveReminder(reminder)
        let id = reminder.calendarItemIdentifier
        guard !id.isEmpty else { throw CLIError(code: "reminder_write_failed", message: "EventKit saved the reminder without returning an identifier.") }
        let persisted = try service.resolveReminder(id)
        let dto = service.reminderDTO(persisted)
        return mutationResult(action: "add", before: before, after: try JSONValue.from(dto), dryRun: false, human: "Added \(dto.title) [\(dto.id ?? id)].")
    }

    private func reminderUpdate(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: reminderMutationOptions.union(["clear-due", "clear-start", "clear-url", "clear-notes", "clear-alarms", "clear-recurrence", "clear-location"]))
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let token = try args.requirePositional(2, description: "reminder identifier")
        let reminder = try service.resolveReminder(token)
        guard reminder.calendar?.allowsContentModifications ?? false else { throw CLIError(code: "read_only_list", message: "The reminder's list does not allow modifications.") }
        let beforeDTO = service.reminderDTO(reminder)
        let parser = try dateParser(for: args)
        if args.has("clear-url") && args.value("url") != nil { throw CLIError(code: "invalid_option", message: "Use either --url or --clear-url, not both.") }
        if args.has("clear-notes") && (args.value("notes") != nil || args.has("notes-stdin")) { throw CLIError(code: "invalid_option", message: "Use either notes input or --clear-notes, not both.") }
        if args.has("clear-due") && args.value("due") != nil { throw CLIError(code: "invalid_option", message: "Use either --due or --clear-due, not both.") }
        if args.has("clear-start") && args.value("start") != nil { throw CLIError(code: "invalid_option", message: "Use either --start or --clear-start, not both.") }
        if args.has("clear-alarms") && (args.has("alarm") || args.has("add-alarm") || hasReminderLocationOptions(args)) { throw CLIError(code: "invalid_option", message: "Use either alarm input or --clear-alarms, not both.") }
        if args.has("clear-recurrence") && args.value("repeat") != nil { throw CLIError(code: "invalid_option", message: "Use either --repeat or --clear-recurrence, not both.") }
        if let rawList = args.value("list") { reminder.calendar = try service.resolveCalendar(rawList, for: .reminders) }
        try applyReminderFields(reminder, args: args, parser: parser, service: service)
        let afterDTO = service.reminderDTO(reminder)
        if args.has("dry-run") { return mutationResult(action: "update", before: try JSONValue.from(beforeDTO), after: try JSONValue.from(afterDTO), dryRun: true, human: "Dry run: would update \(beforeDTO.title).") }
        try service.saveReminder(reminder)
        let persisted = try service.resolveReminder(reminder.calendarItemIdentifier)
        let dto = service.reminderDTO(persisted)
        return mutationResult(action: "update", before: try JSONValue.from(beforeDTO), after: try JSONValue.from(dto), dryRun: false, human: "Updated \(dto.title) [\(dto.id ?? token)].")
    }

    private func reminderComplete(_ args: ParsedArguments, completed: Bool) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "dry-run"])
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let token = try args.requirePositional(2, description: "reminder identifier")
        let reminder = try service.resolveReminder(token)
        guard reminder.calendar?.allowsContentModifications ?? false else { throw CLIError(code: "read_only_list", message: "The reminder's list does not allow modifications.") }
        let before = try JSONValue.from(service.reminderDTO(reminder))
        reminder.isCompleted = completed
        let after = try JSONValue.from(service.reminderDTO(reminder))
        let title = reminder.title ?? "(untitled reminder)"
        if args.has("dry-run") { return mutationResult(action: completed ? "complete" : "reopen", before: before, after: after, dryRun: true, human: "Dry run: would \(completed ? "complete" : "reopen") \(title).") }
        try service.saveReminder(reminder)
        let persisted = try service.resolveReminder(reminder.calendarItemIdentifier)
        return mutationResult(action: completed ? "complete" : "reopen", before: before, after: try JSONValue.from(service.reminderDTO(persisted)), dryRun: false, human: "\(completed ? "Completed" : "Reopened") \(persisted.title ?? title) [\(persisted.calendarItemIdentifier)].")
    }

    private func reminderDelete(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "dry-run"])
        let service = try service(for: args)
        try requireReadable(service, kind: .reminders)
        let token = try args.requirePositional(2, description: "reminder identifier")
        let reminder = try service.resolveReminder(token)
        guard reminder.calendar?.allowsContentModifications ?? false else { throw CLIError(code: "read_only_list", message: "The reminder's list does not allow deletion.") }
        let before = try JSONValue.from(service.reminderDTO(reminder))
        let title = reminder.title ?? "(untitled reminder)"
        if args.has("dry-run") { return mutationResult(action: "delete", before: before, after: .null, dryRun: true, human: "Dry run: would delete \(title).") }
        try service.removeReminder(reminder)
        return mutationResult(action: "delete", before: before, after: .null, dryRun: false, human: "Deleted \(title) [\(token)].")
    }
}

private let reminderReadOptions: Set<String> = [
    "json", "help", "timezone", "list", "completed", "incomplete", "from", "to", "priority", "limit"
]

private let reminderMutationOptions: Set<String> = [
    "json", "help", "dry-run", "timezone", "title", "list", "notes", "notes-stdin", "url", "priority", "start", "due",
    "alarm", "add-alarm", "repeat", "repeat-frequency", "repeat-interval", "repeat-days", "repeat-days-of-month", "repeat-months",
    "repeat-weeks", "repeat-days-of-year", "repeat-set-positions", "repeat-first-day", "repeat-until", "repeat-count",
    "location", "latitude", "longitude", "radius", "proximity", "alarm-location", "alarm-latitude", "alarm-longitude",
    "alarm-radius", "alarm-proximity", "alarm-sound", "alarm-email"
]
