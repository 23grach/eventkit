import Foundation
import CoreGraphics
import CoreLocation
@preconcurrency import EventKit

extension CommandRunner {
    func calendarCommand(_ args: ParsedArguments) throws -> CommandResult {
        let subcommand = args.positionals.count > 1 ? args.positionals[1].lowercased() : "help"
        switch subcommand {
        case "calendars": return try calendarCalendars(args)
        case "calendar": return try calendarInfo(args)
        case "sources": return try calendarSources(args)
        case "today": return try calendarDay(args, offset: 0)
        case "tomorrow": return try calendarDay(args, offset: 1)
        case "upcoming": return try calendarUpcoming(args)
        case "list": return try calendarList(args)
        case "get": return try calendarGet(args)
        case "search": return try calendarSearch(args)
        case "add": return try calendarAddEvent(args)
        case "update": return try calendarUpdateEvent(args)
        case "delete": return try calendarDeleteEvent(args)
        case "conflicts": return try calendarConflicts(args)
        case "free-slots": return try calendarFreeSlots(args)
        case "container-add", "calendar-add": return try calendarContainerAdd(args)
        case "container-update", "calendar-update": return try calendarContainerUpdate(args)
        case "container-delete", "calendar-delete": return try calendarContainerDelete(args)
        case "help": return success(.object(["help": .string(helpText(for: args.positionals))]), human: helpText(for: args.positionals))
        default: throw CLIError(code: "unknown_command", message: "Unknown calendar command '\(subcommand)'. Use apple calendar --help.")
        }
    }

    private func calendarCalendars(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help"])
        let service = try service(for: args)
        try requireReadable(service, kind: .calendar)
        let defaultID = service.defaultCalendar(for: .calendar)?.calendarIdentifier
        let values = service.eventCalendars().map { service.calendarDTO($0, isDefault: $0.calendarIdentifier == defaultID) }
        return success(try JSONValue.from(values), human: values.map { "\($0.title) [\($0.id ?? "")]" }.joined(separator: "\n"))
    }

    private func calendarInfo(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help"])
        let service = try service(for: args)
        try requireReadable(service, kind: .calendar)
        let token = try args.requirePositional(2, description: "calendar id or name")
        let calendar = try service.resolveCalendar(token, for: .calendar)
        return success(try JSONValue.from(service.calendarDTO(calendar, isDefault: service.defaultCalendar(for: .calendar)?.calendarIdentifier == calendar.calendarIdentifier)),
                       human: "\(calendar.title) [\(calendar.calendarIdentifier)]")
    }

    private func calendarSources(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help"])
        let service = try service(for: args)
        try requireReadable(service, kind: .calendar)
        let values = service.sourceDTOs()
        return success(.array(values.map { .object($0) }), human: values.map { "\($0["title"]?.stringValue ?? "") [\($0["id"]?.stringValue ?? "")]" }.joined(separator: "\n"))
    }

    private func calendarDay(_ args: ParsedArguments, offset: Int) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "calendar", "include-all-day", "exclude-all-day", "limit"])
        let service = try service(for: args)
        try requireReadable(service, kind: .calendar)
        let parser = try dateParser(for: args)
        let start = parser.calendarAddingDays(parser.calendarStart(Date()), offset)
        let end = parser.calendarAddingDays(start, 1)
        let events = try filteredEvents(service.events(from: start, to: end, calendars: try eventCalendarFilter(service, args)), args: args)
        return try eventListResult(events, service: service)
    }

    private func calendarUpcoming(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "calendar", "include-all-day", "exclude-all-day", "limit", "days"])
        let service = try service(for: args)
        try requireReadable(service, kind: .calendar)
        let days = try args.int("days", default: 7) ?? 7
        guard days > 0 else { throw CLIError(code: "invalid_number", message: "--days must be positive.") }
        let parser = try dateParser(for: args)
        let start = Date()
        let end = parser.calendarAddingDays(start, days)
        let events = try filteredEvents(service.events(from: start, to: end, calendars: try eventCalendarFilter(service, args)), args: args)
        return try eventListResult(events, service: service)
    }

    private func calendarList(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "calendar", "include-all-day", "exclude-all-day", "limit", "from", "to"])
        let service = try service(for: args)
        try requireReadable(service, kind: .calendar)
        let (start, end) = try eventRange(args)
        let events = try filteredEvents(service.events(from: start, to: end, calendars: try eventCalendarFilter(service, args)), args: args)
        return try eventListResult(events, service: service)
    }

    private func calendarGet(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help"])
        let service = try service(for: args)
        try requireReadable(service, kind: .calendar)
        let token = try args.requirePositional(2, description: "event identifier")
        let event = try service.resolveEvent(token)
        return success(try JSONValue.from(service.eventDTO(event)), human: eventHuman(service.eventDTO(event)))
    }

    private func calendarSearch(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "calendar", "from", "to", "limit", "include-all-day", "exclude-all-day"])
        let service = try service(for: args)
        try requireReadable(service, kind: .calendar)
        let query = try args.requirePositional(2, description: "event search query").lowercased()
        let (start, end) = try boundedSearchRange(args)
        let events = try filteredEvents(service.events(from: start, to: end, calendars: try eventCalendarFilter(service, args)).filter {
            let fields: [String] = [$0.title, $0.notes ?? "", $0.location ?? "", $0.url?.absoluteString ?? "", $0.calendar?.title ?? "", $0.calendar?.source.title ?? ""]
            return fields.contains { $0.lowercased().contains(query) }
        }, args: args)
        return try eventListResult(events, service: service)
    }

    private func calendarConflicts(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "calendar", "start", "end", "duration", "include-all-day", "exclude-all-day", "limit"])
        let service = try service(for: args)
        try requireReadable(service, kind: .calendar)
        let parser = try dateParser(for: args)
        let start = try parser.parse(args.requireValue("start")).date
        let end: Date
        if let rawEnd = args.value("end") {
            end = try parser.parse(rawEnd).date
        } else if let duration = args.value("duration") {
            end = start.addingTimeInterval(TimeInterval(try parseDurationSeconds(duration)))
        } else {
            throw CLIError(code: "missing_option", message: "Conflicts requires --end or --duration.")
        }
        guard end > start else { throw CLIError(code: "invalid_date", message: "Conflict range end must be after start.") }
        let events = try filteredEvents(service.events(from: start, to: end, calendars: try eventCalendarFilter(service, args)).filter {
            $0.endDate > start && $0.startDate < end
        }, args: args)
        return try eventListResult(events, service: service)
    }

    private func calendarFreeSlots(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "date", "from", "to", "calendar", "duration", "working-hours"])
        let service = try service(for: args)
        try requireReadable(service, kind: .calendar)
        let parser = try dateParser(for: args)
        let duration = TimeInterval(try parseDurationSeconds(args.requireValue("duration")))
        let (queryStart, queryEnd) = try freeSlotRange(args, parser: parser)
        let work = try parseWorkingHours(args.value("working-hours") ?? "09:00-17:00")
        let events = try service.events(from: queryStart, to: queryEnd, calendars: try eventCalendarFilter(service, args))
            .filter { $0.availability != .free }
        let slots = freeSlots(from: queryStart, to: queryEnd, workingHours: work, duration: duration, events: events, timeZone: parser.timeZone)
        let values = slots.map { FreeSlotDTO(start: formatISO($0.0, timeZone: parser.timeZone), end: formatISO($0.1, timeZone: parser.timeZone), durationSeconds: Int($0.1.timeIntervalSince($0.0).rounded())) }
        return success(try JSONValue.from(values), human: values.map { "\($0.start) – \($0.end) (\($0.durationSeconds / 60)m)" }.joined(separator: "\n"))
    }

    private func calendarAddEvent(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: eventMutationOptions)
        let service = try service(for: args)
        try requireWritable(service, kind: .calendar, allowWriteOnly: true)
        let parser = try dateParser(for: args)
        let title = try nonEmpty(args.value("title"), option: "title")
        let calendar = try resolveDestinationCalendar(service, args: args, kind: .calendar)
        let event = EKEvent(eventStore: service.store)
        event.title = title
        event.calendar = calendar
        try applyEventFields(event, args: args, parser: parser, existing: nil, service: service)
        let before: JSONValue = .null
        let after = try JSONValue.from(service.eventDTO(event))
        if args.has("dry-run") {
            return mutationResult(action: "add", before: before, after: after, dryRun: true, human: "Dry run: would add \(title).")
        }
        try service.saveEvent(event)
        guard let id = event.eventIdentifier else { throw CLIError(code: "calendar_write_failed", message: "EventKit saved the event without returning an identifier.") }
        let persisted = try service.resolveEvent(id)
        let dto = service.eventDTO(persisted)
        return mutationResult(action: "add", before: before, after: try JSONValue.from(dto), dryRun: false, human: "Added \(dto.title) [\(dto.id ?? id)].")
    }

    private func calendarUpdateEvent(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: eventMutationOptions.union(["scope", "clear-url", "clear-notes", "clear-location", "clear-alarms", "clear-recurrence", "timed"]))
        let service = try service(for: args)
        try requireReadable(service, kind: .calendar)
        let token = try args.requirePositional(2, description: "event identifier")
        let event = try service.resolveEvent(token)
        guard event.calendar?.allowsContentModifications ?? false else { throw CLIError(code: "read_only_calendar", message: "The event's calendar does not allow modifications.") }
        let beforeDTO = service.eventDTO(event)
        let parser = try dateParser(for: args)
        try validateEventClearingOptions(args)
        if args.value("calendar") != nil {
            event.calendar = try resolveDestinationCalendar(service, args: args, kind: .calendar)
        }
        try applyEventFields(event, args: args, parser: parser, existing: beforeDTO, service: service)
        let afterDTO = service.eventDTO(event)
        let scope = try eventSpan(args.value("scope"))
        if args.has("dry-run") {
            return mutationResult(action: "update", before: try JSONValue.from(beforeDTO), after: try JSONValue.from(afterDTO), dryRun: true, human: "Dry run: would update \(beforeDTO.title).")
        }
        try service.saveEvent(event, span: scope)
        guard let id = event.eventIdentifier else { throw CLIError(code: "calendar_write_failed", message: "EventKit saved the event without returning an identifier.") }
        let persisted = try service.resolveEvent(id)
        let dto = service.eventDTO(persisted)
        return mutationResult(action: "update", before: try JSONValue.from(beforeDTO), after: try JSONValue.from(dto), dryRun: false, human: "Updated \(dto.title) [\(dto.id ?? id)].")
    }

    private func calendarDeleteEvent(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "scope", "dry-run"])
        let service = try service(for: args)
        try requireReadable(service, kind: .calendar)
        let token = try args.requirePositional(2, description: "event identifier")
        let event = try service.resolveEvent(token)
        guard event.calendar?.allowsContentModifications ?? false else { throw CLIError(code: "read_only_calendar", message: "The event's calendar does not allow deletion.") }
        let before = try JSONValue.from(service.eventDTO(event))
        let scope = try eventSpan(args.value("scope"))
        let title = event.title ?? "(untitled event)"
        if args.has("dry-run") { return mutationResult(action: "delete", before: before, after: .null, dryRun: true, human: "Dry run: would delete \(title).") }
        try service.removeEvent(event, span: scope)
        return mutationResult(action: "delete", before: before, after: .null, dryRun: false, human: "Deleted \(title) [\(token)].")
    }

    private func calendarContainerAdd(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "title", "source", "entity", "color", "dry-run"])
        let service = try service(for: args)
        let title = try nonEmpty(args.value("title"), option: "title")
        let entity = try entityKind(args.value("entity") ?? "events")
        try requireWritable(service, kind: entity, allowWriteOnly: false)
        let sourceToken = try args.requireValue("source")
        let source = try resolveSource(service, token: sourceToken)
        let calendar = EKCalendar(for: entity.eventKitType, eventStore: service.store)
        calendar.title = title
        calendar.source = source
        if let rawColor = args.value("color") { calendar.cgColor = try parseCGColor(rawColor) }
        let after: JSONValue
        if entity == .calendar { after = try JSONValue.from(service.calendarDTO(calendar)) }
        else { after = try JSONValue.from(service.reminderListDTO(calendar)) }
        if args.has("dry-run") { return mutationResult(action: "calendar-add", before: .null, after: after, dryRun: true, human: "Dry run: would add calendar \(title).") }
        try service.saveCalendar(calendar)
        let id = calendar.calendarIdentifier
        let persisted = try service.resolveCalendar(id, for: entity)
        let dto: JSONValue = try entity == .calendar ? JSONValue.from(service.calendarDTO(persisted)) : JSONValue.from(service.reminderListDTO(persisted))
        return mutationResult(action: "calendar-add", before: .null, after: dto, dryRun: false, human: "Added calendar \(persisted.title) [\(persisted.calendarIdentifier)].")
    }

    private func calendarContainerUpdate(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "title", "color", "entity", "dry-run"])
        let service = try service(for: args)
        let entity = try entityKind(args.value("entity") ?? "events")
        try requireWritable(service, kind: entity, allowWriteOnly: false)
        let token = try args.requirePositional(2, description: "calendar identifier or name")
        let calendar = try service.resolveCalendar(token, for: entity)
        guard !calendar.isImmutable else { throw CLIError(code: "read_only_calendar", message: "The calendar is immutable.") }
        let before: JSONValue
        if entity == .calendar { before = try JSONValue.from(service.calendarDTO(calendar)) }
        else { before = try JSONValue.from(service.reminderListDTO(calendar)) }
        if let title = args.value("title") { calendar.title = try nonEmpty(title, option: "title") }
        if let rawColor = args.value("color") { calendar.cgColor = try parseCGColor(rawColor) }
        let after: JSONValue
        if entity == .calendar { after = try JSONValue.from(service.calendarDTO(calendar)) }
        else { after = try JSONValue.from(service.reminderListDTO(calendar)) }
        if args.has("dry-run") { return mutationResult(action: "calendar-update", before: before, after: after, dryRun: true, human: "Dry run: would update calendar \(calendar.title).") }
        try service.saveCalendar(calendar)
        let persisted = try service.resolveCalendar(calendar.calendarIdentifier, for: entity)
        let dto: JSONValue
        if entity == .calendar { dto = try JSONValue.from(service.calendarDTO(persisted)) }
        else { dto = try JSONValue.from(service.reminderListDTO(persisted)) }
        return mutationResult(action: "calendar-update", before: before, after: dto, dryRun: false, human: "Updated calendar \(persisted.title).")
    }

    private func calendarContainerDelete(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "entity", "dry-run", "confirm-delete"])
        let service = try service(for: args)
        let entity = try entityKind(args.value("entity") ?? "events")
        try requireWritable(service, kind: entity, allowWriteOnly: false)
        let token = try args.requirePositional(2, description: "calendar identifier or name")
        let calendar = try service.resolveCalendar(token, for: entity)
        guard token == calendar.calendarIdentifier else {
            throw CLIError(code: "stable_id_required", message: "Container deletion requires the exact stable calendar or list identifier.", details: ["resolvedID": calendar.calendarIdentifier])
        }
        let before: JSONValue
        if entity == .calendar { before = try JSONValue.from(service.calendarDTO(calendar)) }
        else { before = try JSONValue.from(service.reminderListDTO(calendar)) }
        guard !calendar.isImmutable else { throw CLIError(code: "read_only_calendar", message: "The calendar is immutable.") }
        if args.has("dry-run") { return mutationResult(action: "calendar-delete", before: before, after: .null, dryRun: true, human: "Dry run: would delete calendar \(calendar.title).") }
        guard args.has("confirm-delete") else {
            throw CLIError(code: "confirmation_required", message: "Container deletion can remove all contained data. Repeat with --confirm-delete after reviewing the target.")
        }
        try service.removeCalendar(calendar)
        return mutationResult(action: "calendar-delete", before: before, after: .null, dryRun: false, human: "Deleted calendar \(calendar.title).")
    }
}

private let eventMutationOptions: Set<String> = [
    "json", "help", "dry-run", "title", "calendar", "start", "end", "duration", "all-day", "timed", "timezone",
    "notes", "notes-stdin", "url", "location", "latitude", "longitude", "availability", "alarm", "add-alarm",
    "repeat", "repeat-frequency", "repeat-interval", "repeat-days", "repeat-days-of-month", "repeat-months",
    "repeat-weeks", "repeat-days-of-year", "repeat-set-positions", "repeat-first-day", "repeat-until", "repeat-count",
    "alarm-location", "alarm-latitude", "alarm-longitude", "alarm-radius", "alarm-proximity", "alarm-sound", "alarm-email"
]
