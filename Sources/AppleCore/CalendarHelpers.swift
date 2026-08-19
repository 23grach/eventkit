import Foundation
import CoreGraphics
import CoreLocation
@preconcurrency import EventKit

extension CommandRunner {
    func requireReadable(_ service: EventKitService, kind: EntityKind) throws {
        let status = service.authorizationStatus(for: kind)
        guard status == .fullAccess else {
            throw CLIError(code: "permission_denied", message: service.entityStatus(for: kind).readableReason ?? "Full access is required to read this data.")
        }
    }

    func requireWritable(_ service: EventKitService, kind: EntityKind, allowWriteOnly: Bool) throws {
        let status = service.authorizationStatus(for: kind)
        if allowWriteOnly && kind == .calendar && status == .writeOnly { return }
        guard status == .fullAccess else {
            throw CLIError(code: "permission_denied", message: service.entityStatus(for: kind).writableReason ?? "Write access is required for this operation.")
        }
        guard service.calendars(for: kind).contains(where: { $0.allowsContentModifications }) else {
            throw CLIError(code: kind == .calendar ? "read_only_calendar" : "read_only_list", message: "No writable \(kind == .calendar ? "calendar" : "reminder list") is available.")
        }
    }

    func eventCalendarFilter(_ service: EventKitService, _ args: ParsedArguments) throws -> [EKCalendar]? {
        guard let token = args.value("calendar") else { return nil }
        return [try service.resolveCalendar(token, for: .calendar)]
    }

    func filteredEvents(_ events: [EKEvent], args: ParsedArguments) throws -> [EKEvent] {
        guard !(args.has("include-all-day") && args.has("exclude-all-day")) else {
            throw CLIError(code: "invalid_option", message: "Use either --include-all-day or --exclude-all-day, not both.")
        }
        var values = args.has("exclude-all-day") ? events.filter { !$0.isAllDay } : events
        if let limit = try args.int("limit") {
            guard limit >= 0 else { throw CLIError(code: "invalid_number", message: "--limit cannot be negative.") }
            values = Array(values.prefix(limit))
        }
        return values
    }

    func eventListResult(_ events: [EKEvent], service: EventKitService) throws -> CommandResult {
        let values = events.map { service.eventDTO($0) }
        let human = values.isEmpty ? "No events." : values.map { eventHuman($0) }.joined(separator: "\n")
        return success(try JSONValue.from(values), human: human)
    }

    func eventHuman(_ event: CalendarEventDTO) -> String {
        let range = [event.start, event.end].compactMap { $0 }.joined(separator: " – ")
        return "\(range) \(event.title) [\(event.id ?? "unsaved")]"
    }

    func eventRange(_ args: ParsedArguments) throws -> (Date, Date) {
        let parser = try dateParser(for: args)
        let from = try args.value("from").map { try parser.parse($0) }
        let to = try args.value("to").map { try parser.parse($0) }
        let start: Date
        let end: Date
        if let from {
            start = from.isDateOnly ? parser.calendarStart(from.date) : from.date
        } else {
            start = parser.calendarStart(Date())
        }
        if let to {
            end = to.isDateOnly ? parser.calendarAddingDays(to.date, 1) : to.date
        } else if from != nil {
            end = parser.calendarAddingDays(start, 7)
        } else {
            end = parser.calendarAddingDays(start, 1)
        }
        guard end > start else { throw CLIError(code: "invalid_date", message: "Event range end must be after its start.") }
        return (start, end)
    }

    func boundedSearchRange(_ args: ParsedArguments) throws -> (Date, Date) {
        let parser = try dateParser(for: args)
        let from = try args.value("from").map { try parser.parse($0) }
        let to = try args.value("to").map { try parser.parse($0) }
        let start = from.map { $0.isDateOnly ? parser.calendarStart($0.date) : $0.date } ?? Date().addingTimeInterval(-365 * 86400)
        let end = to.map { $0.isDateOnly ? parser.calendarAddingDays($0.date, 1) : $0.date } ?? Date().addingTimeInterval(730 * 86400)
        guard end > start else { throw CLIError(code: "invalid_date", message: "Search end must be after search start.") }
        let maxHorizon: TimeInterval = 4 * 365 * 86400
        guard end.timeIntervalSince(start) <= maxHorizon else {
            throw CLIError(code: "invalid_date", message: "Calendar searches cannot span more than four years because EventKit bounds its predicate range.")
        }
        return (start, end)
    }

    func freeSlotRange(_ args: ParsedArguments, parser: DateParser) throws -> (Date, Date) {
        if let dateRaw = args.value("date") {
            let date = try parser.parse(dateRaw)
            let start = parser.calendarStart(date.date)
            return (start, parser.calendarAddingDays(start, 1))
        }
        return try eventRange(args)
    }

    func freeSlots(from start: Date, to end: Date, workingHours: (Int, Int), duration: TimeInterval, events: [EKEvent], timeZone: TimeZone) -> [(Date, Date)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var result: [(Date, Date)] = []
        var day = calendar.startOfDay(for: start)
        let lastDay = calendar.startOfDay(for: end)
        while day < end && day <= lastDay {
            var components = calendar.dateComponents([.year, .month, .day], from: day)
            components.hour = workingHours.0 / 60
            components.minute = workingHours.0 % 60
            components.second = 0
            components.timeZone = timeZone
            guard let workStart = calendar.date(from: components) else { break }
            components.hour = workingHours.1 / 60
            components.minute = workingHours.1 % 60
            guard let workEnd = calendar.date(from: components) else { break }
            let slotStart = max(start, workStart)
            let slotEnd = min(end, workEnd)
            if slotEnd > slotStart {
                let intervals: [(Date, Date)] = events.compactMap { event in
                    let eventStart = event.isAllDay ? day : (event.startDate ?? day)
                    let eventEnd = event.isAllDay ? calendar.date(byAdding: .day, value: 1, to: day)! : (event.endDate ?? eventStart)
                    let overlapStart = max(slotStart, eventStart)
                    let overlapEnd = min(slotEnd, eventEnd)
                    return overlapEnd > overlapStart ? (overlapStart, overlapEnd) : nil
                }.sorted { $0.0 < $1.0 }
                var merged: [(Date, Date)] = []
                for interval in intervals {
                    if let last = merged.last, interval.0 <= last.1 {
                        merged[merged.count - 1] = (last.0, max(last.1, interval.1))
                    } else { merged.append(interval) }
                }
                var cursor = slotStart
                for interval in merged {
                    if interval.0.timeIntervalSince(cursor) >= duration { result.append((cursor, interval.0)) }
                    cursor = max(cursor, interval.1)
                }
                if slotEnd.timeIntervalSince(cursor) >= duration { result.append((cursor, slotEnd)) }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    func applyEventFields(_ event: EKEvent, args: ParsedArguments, parser: DateParser, existing: CalendarEventDTO?, service: EventKitService) throws {
        if let title = args.value("title") { event.title = try nonEmpty(title, option: "title") }
        if args.has("notes-stdin") {
            event.notes = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
        } else if let notes = args.value("notes") { event.notes = notes }
        if args.has("clear-notes") { event.notes = nil }
        if args.has("clear-url") { event.url = nil }
        if let rawURL = args.value("url") { event.url = try validatedURL(rawURL) }
        if args.has("clear-location") {
            event.location = nil
            event.structuredLocation = nil
        } else if args.value("latitude") != nil || args.value("longitude") != nil {
            guard let lat = try args.double("latitude"), let lon = try args.double("longitude"), (-90...90).contains(lat), (-180...180).contains(lon) else {
                throw CLIError(code: "invalid_location", message: "Latitude must be -90..90 and longitude must be -180..180; provide both.")
            }
            let structured = EKStructuredLocation(title: args.value("location") ?? "")
            structured.geoLocation = CLLocation(latitude: lat, longitude: lon)
            event.structuredLocation = structured
        } else if let location = args.value("location") {
            event.location = location
        }
        if let rawAvailability = args.value("availability") {
            let availability = try parseAvailability(rawAvailability)
            guard availability != .notSupported else { throw CLIError(code: "unsupported_operation", message: "notSupported is a read-only availability value.") }
            let supported = Int(event.calendar?.supportedEventAvailabilities.rawValue ?? 0)
            if supported & (1 << availability.rawValue) == 0 {
                throw CLIError(code: "provider_limitation", message: "The destination calendar does not support availability '\(rawAvailability)'.")
            }
            event.availability = availability
        }

        let startInput = try args.value("start").map { try parser.parse($0) }
        let endInput = try args.value("end").map { try parser.parse($0) }
        let duration = try args.value("duration").map(parseDurationSeconds)
        if let duration, duration <= 0 { throw CLIError(code: "invalid_duration", message: "Duration must be positive.") }
        if endInput != nil && duration != nil { throw CLIError(code: "invalid_option", message: "Use either --end or --duration, not both.") }
        if startInput != nil || endInput != nil || duration != nil || args.has("all-day") || args.has("timed") || (args.value("timezone") != nil && existing != nil) {
            try applyEventDates(event, startInput: startInput, endInput: endInput, duration: duration, forceAllDay: args.has("all-day"), forceTimed: args.has("timed"), parser: parser, existing: existing)
        }

        if args.has("clear-alarms") { event.alarms = nil }
        if args.has("alarm") || args.has("add-alarm") || hasAlarmLocationOptions(args) {
            let replacement = try parseAlarms(args, parser: parser)
            if args.has("alarm") || hasAlarmLocationOptions(args) { event.alarms = replacement }
            else { event.alarms = (event.alarms ?? []) + replacement }
        }
        if args.has("clear-recurrence") { event.recurrenceRules = nil }
        if let repeatValue = args.value("repeat") {
            let spec = try parseRecurrenceSpec(repeatValue, options: args, dateParser: parser)
            event.recurrenceRules = [try service.recurrenceRule(from: spec)]
        } else if recurrenceOptionWasProvided(args) {
            throw CLIError(code: "invalid_recurrence", message: "Recurrence detail options require --repeat.")
        }
    }

    func applyEventDates(_ event: EKEvent, startInput: DateInput?, endInput: DateInput?, duration: Int?, forceAllDay: Bool, forceTimed: Bool, parser: DateParser, existing: CalendarEventDTO?) throws {
        guard !(forceAllDay && forceTimed) else { throw CLIError(code: "invalid_option", message: "Use either --all-day or --timed, not both.") }
        let originalStart = event.startDate ?? Date()
        let originalEnd = event.endDate ?? originalStart.addingTimeInterval(3600)
        let originalDuration = max(1, originalEnd.timeIntervalSince(originalStart))
        let allDay: Bool
        if forceAllDay { allDay = true }
        else if forceTimed { allDay = false }
        else if existing == nil { allDay = startInput?.isDateOnly == true && (endInput?.isDateOnly ?? true) }
        else { allDay = event.isAllDay }

        if allDay {
            if let endInput, !endInput.isDateOnly { throw CLIError(code: "invalid_date", message: "All-day event end must be date-only.") }
            let startDate = parser.calendarStart(startInput?.date ?? originalStart)
            let endDate: Date
            if let endInput {
                endDate = parser.calendarAddingDays(parser.calendarStart(endInput.date), 1)
            } else if let duration {
                endDate = startDate.addingTimeInterval(TimeInterval(duration))
            } else if startInput != nil || forceAllDay {
                endDate = startDate.addingTimeInterval(originalDuration)
            } else {
                endDate = originalEnd
            }
            guard endDate > startDate else { throw CLIError(code: "invalid_date", message: "All-day event end must be after start.") }
            event.isAllDay = true
            event.startDate = startDate
            event.endDate = endDate
            event.timeZone = nil
        } else {
            if existing != nil && startInput?.isDateOnly == true && !forceTimed {
                throw CLIError(code: "invalid_date", message: "A timed event update requires a time in --start or --end, or explicit --all-day.")
            }
            let startDate = startInput?.date ?? originalStart
            let endDate: Date
            if let endInput { endDate = endInput.date }
            else if let duration { endDate = startDate.addingTimeInterval(TimeInterval(duration)) }
            else if startInput != nil { endDate = startDate.addingTimeInterval(originalDuration) }
            else { endDate = originalEnd }
            guard endDate > startDate else { throw CLIError(code: "invalid_date", message: "Event end must be after start.") }
            event.isAllDay = false
            event.startDate = startDate
            event.endDate = endDate
            event.timeZone = parser.timeZone
        }
    }

    func parseAlarms(_ args: ParsedArguments, parser: DateParser) throws -> [EKAlarm] {
        var alarms: [EKAlarm] = []
        for raw in args.values("alarm") + args.values("add-alarm") {
            let spec = try parseAlarm(raw, dateParser: parser)
            let alarm: EKAlarm
            if let offset = spec.relativeOffsetSeconds { alarm = EKAlarm(relativeOffset: offset) }
            else if let date = spec.absoluteDate { alarm = EKAlarm(absoluteDate: date.date) }
            else { throw CLIError(code: "invalid_alarm", message: "Alarm has no trigger.") }
            if let sound = args.value("alarm-sound") { alarm.soundName = sound }
            if let email = args.value("alarm-email") { alarm.emailAddress = email }
            alarms.append(alarm)
        }
        if hasAlarmLocationOptions(args) {
            let structured = try structuredLocationFromOptions(args, titleOption: "alarm-location")
            let alarm = EKAlarm(relativeOffset: 0)
            alarm.structuredLocation = structured
            alarm.proximity = try parseProximity(args.value("alarm-proximity") ?? "enter")
            alarms.append(alarm)
        }
        return alarms
    }

    func structuredLocationFromOptions(_ args: ParsedArguments, titleOption: String) throws -> EKStructuredLocation {
        let title = args.value(titleOption) ?? ""
        let structured = EKStructuredLocation(title: title)
        if args.value("alarm-latitude") != nil || args.value("alarm-longitude") != nil {
            guard let latitude = try args.double("alarm-latitude"), let longitude = try args.double("alarm-longitude"), (-90...90).contains(latitude), (-180...180).contains(longitude) else {
                throw CLIError(code: "invalid_location", message: "Alarm latitude and longitude must both be supplied within valid ranges.")
            }
            structured.geoLocation = CLLocation(latitude: latitude, longitude: longitude)
        }
        if let radius = try args.double("alarm-radius") {
            guard radius >= 0 else { throw CLIError(code: "invalid_location", message: "Alarm radius cannot be negative.") }
            structured.radius = radius
        }
        return structured
    }

    func resolveDestinationCalendar(_ service: EventKitService, args: ParsedArguments, kind: EntityKind) throws -> EKCalendar {
        let token: String?
        switch kind {
        case .calendar: token = args.value("calendar") ?? config.value.defaultCalendar
        case .reminders: token = args.value("list") ?? config.value.defaultReminderList
        }
        if let token { return try service.resolveCalendar(token, for: kind) }
        if let calendar = service.defaultCalendar(for: kind), calendar.allowsContentModifications { return calendar }
        let option = kind == .calendar ? "calendar" : "list"
        throw CLIError(code: kind == .calendar ? "calendar_required" : "reminder_list_required", message: "Specify a destination with --\(option), configure a default, or create a writable system default.")
    }

    func resolveSource(_ service: EventKitService, token: String) throws -> EKSource {
        if let source = service.store.source(withIdentifier: token) { return source }
        let exact = service.store.sources.filter { $0.title == token }
        if exact.count == 1 { return exact[0] }
        if exact.count > 1 { throw CLIError(code: "ambiguous_source", message: "More than one source is named '\(token)'.") }
        throw CLIError(code: "source_not_found", message: "Source '\(token)' was not found.")
    }

    func entityKind(_ raw: String) throws -> EntityKind {
        switch raw.lowercased() {
        case "event", "events", "calendar": return .calendar
        case "reminder", "reminders", "list", "lists": return .reminders
        default: throw CLIError(code: "invalid_argument", message: "Entity must be events or reminders.")
        }
    }

    func eventSpan(_ raw: String?) throws -> EKSpan {
        switch raw?.lowercased() {
        case nil, "this", "this-event": return .thisEvent
        case "future", "future-events": return .futureEvents
        default: throw CLIError(code: "invalid_argument", message: "Scope must be this or future.")
        }
    }

    func parseAvailability(_ raw: String) throws -> EKEventAvailability {
        switch raw.lowercased() {
        case "busy": return .busy
        case "free": return .free
        case "tentative": return .tentative
        case "unavailable": return .unavailable
        case "notsupported", "not-supported": return .notSupported
        default: throw CLIError(code: "invalid_argument", message: "Availability must be busy, free, tentative, or unavailable.")
        }
    }

    func parseProximity(_ raw: String) throws -> EKAlarmProximity {
        switch raw.lowercased() {
        case "enter": return .enter
        case "leave", "exit": return .leave
        case "none": return .none
        default: throw CLIError(code: "invalid_argument", message: "Alarm proximity must be enter, leave, or none.")
        }
    }

    func parseCGColor(_ raw: String) throws -> CGColor {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let integer = UInt64(value, radix: 16) else {
            throw CLIError(code: "invalid_color", message: "Color must be a six-digit hex value such as #3366CC.")
        }
        let red = CGFloat((integer >> 16) & 0xff) / 255
        let green = CGFloat((integer >> 8) & 0xff) / 255
        let blue = CGFloat(integer & 0xff) / 255
        return CGColor(red: red, green: green, blue: blue, alpha: 1)
    }

    func nonEmpty(_ value: String?, option: String) throws -> String {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIError(code: "missing_option", message: "Option --\(option) requires a non-empty value.")
        }
        return value
    }

    func validateEventClearingOptions(_ args: ParsedArguments) throws {
        if args.has("clear-url") && args.value("url") != nil { throw CLIError(code: "invalid_option", message: "Use either --url or --clear-url, not both.") }
        if args.has("clear-notes") && (args.value("notes") != nil || args.has("notes-stdin")) { throw CLIError(code: "invalid_option", message: "Use either notes input or --clear-notes, not both.") }
        if args.has("clear-location") && args.value("location") != nil { throw CLIError(code: "invalid_option", message: "Use either --location or --clear-location, not both.") }
        if args.has("clear-alarms") && (args.has("alarm") || args.has("add-alarm") || hasAlarmLocationOptions(args)) { throw CLIError(code: "invalid_option", message: "Use either alarm input or --clear-alarms, not both.") }
        if args.has("clear-recurrence") && args.value("repeat") != nil { throw CLIError(code: "invalid_option", message: "Use either --repeat or --clear-recurrence, not both.") }
    }

    func hasAlarmLocationOptions(_ args: ParsedArguments) -> Bool {
        args.value("alarm-location") != nil || args.value("alarm-latitude") != nil || args.value("alarm-longitude") != nil
    }

    func recurrenceOptionWasProvided(_ args: ParsedArguments) -> Bool {
        ["repeat-frequency", "repeat-interval", "repeat-days", "repeat-days-of-month", "repeat-months", "repeat-weeks", "repeat-days-of-year", "repeat-set-positions", "repeat-first-day", "repeat-until", "repeat-count"].contains { args.has($0) }
    }
}

extension DateParser {
    func calendarStart(_ date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.startOfDay(for: date)
    }

    func calendarAddingDays(_ date: Date, _ days: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(byAdding: .day, value: days, to: date) ?? date.addingTimeInterval(TimeInterval(days) * 86400)
    }
}

func mutationResult(action: String, before: JSONValue, after: JSONValue, dryRun: Bool, human: String) -> CommandResult {
    let payload: JSONValue = .object(["action": .string(action), "dryRun": .bool(dryRun), "before": before, "after": after])
    return CommandResult(json: .object(["ok": .bool(true), "result": payload]), human: human)
}
