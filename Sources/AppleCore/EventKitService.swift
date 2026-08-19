import Foundation
import CoreGraphics
import CoreLocation
@preconcurrency import EventKit

public enum EntityKind: String {
    case calendar
    case reminders

    public var eventKitType: EKEntityType {
        switch self {
        case .calendar: return .event
        case .reminders: return .reminder
        }
    }
}

public final class EventKitService {
    public let store: EKEventStore
    public let defaultTimeZone: TimeZone

    public init(store: EKEventStore = EKEventStore(), timeZone: TimeZone = .current) {
        self.store = store
        self.defaultTimeZone = timeZone
    }

    public func authorizationStatus(for kind: EntityKind) -> EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: kind.eventKitType)
    }

    public func authorizationName(for status: EKAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "notDetermined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .fullAccess: return "fullAccess"
        case .writeOnly: return "writeOnly"
        @unknown default: return "unsupported"
        }
    }

    public func requestFullAccess(for kind: EntityKind) throws -> Bool {
        let semaphore = DispatchSemaphore(value: 0)
        var granted = false
        var callbackError: Error?

        if #available(macOS 14.0, *) {
            switch kind {
            case .calendar:
                store.requestFullAccessToEvents { value, error in
                    granted = value
                    callbackError = error
                    semaphore.signal()
                }
            case .reminders:
                store.requestFullAccessToReminders { value, error in
                    granted = value
                    callbackError = error
                    semaphore.signal()
                }
            }
        } else {
            throw CLIError(code: "unsupported_operation", message: "Full EventKit access requires macOS 14 or newer.")
        }

        guard waitForEventKitCompletion(semaphore, timeout: 120) else {
            throw CLIError(code: "permission_request_timeout", message: "The macOS privacy permission request did not finish within 120 seconds.")
        }
        if let callbackError { throw mapEventKitError(callbackError, fallbackCode: "permission_denied") }
        return granted
    }

    public func entityStatus(for kind: EntityKind, probe: PermissionProbeDTO? = nil) -> EntityStatusDTO {
        let status = authorizationStatus(for: kind)
        let name = authorizationName(for: status)
        switch kind {
        case .calendar:
            let readable = status == .fullAccess && !store.calendars(for: .event).isEmpty
            let writable = (status == .fullAccess || status == .writeOnly)
                && (status == .writeOnly || store.calendars(for: .event).contains(where: { $0.allowsContentModifications }))
            return EntityStatusDTO(
                authorization: name,
                authorizationRawValue: status.rawValue,
                readable: readable,
                writable: writable,
                readableReason: readable ? nil : reasonForRead(status: status, entity: "Calendar"),
                writableReason: writable ? nil : reasonForWrite(status: status, entity: "Calendar"),
                writeProbe: probe
            )
        case .reminders:
            let lists = store.calendars(for: .reminder)
            let readable = status == .fullAccess && !lists.isEmpty
            let writable = status == .fullAccess && lists.contains(where: { $0.allowsContentModifications })
            return EntityStatusDTO(
                authorization: name,
                authorizationRawValue: status.rawValue,
                readable: readable,
                writable: writable,
                readableReason: readable ? nil : reasonForRead(status: status, entity: "Reminders"),
                writableReason: writable ? nil : reasonForWrite(status: status, entity: "Reminders"),
                writeProbe: probe
            )
        }
    }

    public func calendars(for kind: EntityKind) -> [EKCalendar] {
        store.calendars(for: kind.eventKitType)
    }

    public func eventCalendars() -> [EKCalendar] { calendars(for: .calendar) }
    public func reminderLists() -> [EKCalendar] { calendars(for: .reminders) }

    public func defaultCalendar(for kind: EntityKind) -> EKCalendar? {
        switch kind {
        case .calendar: return store.defaultCalendarForNewEvents
        case .reminders: return store.defaultCalendarForNewReminders()
        }
    }

    public func resolveCalendar(_ token: String, for kind: EntityKind) throws -> EKCalendar {
        let calendars = calendars(for: kind)
        if let byID = calendars.first(where: { $0.calendarIdentifier == token }) { return byID }

        let exact = calendars.filter { $0.title == token }
        if exact.count == 1 { return exact[0] }
        if exact.count > 1 {
            let noun = kind == .calendar ? "calendar" : "reminder list"
            throw CLIError(code: "ambiguous_calendar", message: "More than one \(noun) is named '\(token)'.", details: candidateDetails(exact))
        }

        let folded = token.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let insensitive = calendars.filter {
            $0.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) == folded
        }
        if insensitive.count == 1 { return insensitive[0] }
        if insensitive.count > 1 {
            let noun = kind == .calendar ? "calendar" : "reminder list"
            throw CLIError(code: "ambiguous_calendar", message: "More than one \(noun) matches '\(token)'.", details: candidateDetails(insensitive))
        }
        let noun = kind == .calendar ? "calendar" : "reminder list"
        throw CLIError(code: kind == .calendar ? "calendar_not_found" : "reminder_list_not_found",
                       message: "No \(noun) named or identified '\(token)' was found.")
    }

    public func resolveEvent(_ token: String) throws -> EKEvent {
        if let event = store.event(withIdentifier: token) { return event }
        let candidates = store.calendarItems(withExternalIdentifier: token).compactMap { $0 as? EKEvent }
        if candidates.count == 1 { return candidates[0] }
        if candidates.count > 1 {
            throw CLIError(code: "ambiguous_event", message: "External event identifier '\(token)' matches multiple events.", details: eventCandidateDetails(candidates))
        }
        throw CLIError(code: "event_not_found", message: "Event '\(token)' was not found.")
    }

    public func resolveReminder(_ token: String) throws -> EKReminder {
        if let reminder = store.calendarItem(withIdentifier: token) as? EKReminder { return reminder }
        let candidates = store.calendarItems(withExternalIdentifier: token).compactMap { $0 as? EKReminder }
        if candidates.count == 1 { return candidates[0] }
        if candidates.count > 1 {
            throw CLIError(code: "ambiguous_reminder", message: "External reminder identifier '\(token)' matches multiple reminders.", details: reminderCandidateDetails(candidates))
        }
        throw CLIError(code: "reminder_not_found", message: "Reminder '\(token)' was not found.")
    }

    public func events(from start: Date, to end: Date, calendars: [EKCalendar]? = nil) throws -> [EKEvent] {
        guard end > start else {
            throw CLIError(code: "invalid_date", message: "Event range end must be after its start.")
        }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        return store.events(matching: predicate).sorted {
            if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    public func reminders(matching predicate: NSPredicate) throws -> [EKReminder] {
        let semaphore = DispatchSemaphore(value: 0)
        var result: [EKReminder] = []
        var completed = false
        store.fetchReminders(matching: predicate) { reminders in
            result = reminders ?? []
            completed = true
            semaphore.signal()
        }
        guard waitForEventKitCompletion(semaphore, timeout: 120) else {
            throw CLIError(code: "reminder_fetch_timeout", message: "Fetching reminders did not finish within 120 seconds.")
        }
        if !completed {
            throw CLIError(code: "reminder_fetch_failed", message: "EventKit did not return reminder data.")
        }
        return result.sorted {
            let lhs = reminderSortDate($0)
            let rhs = reminderSortDate($1)
            if lhs != rhs { return (lhs ?? .distantFuture) < (rhs ?? .distantFuture) }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    public func allReminders(in calendars: [EKCalendar]? = nil) throws -> [EKReminder] {
        try reminders(matching: store.predicateForReminders(in: calendars))
    }

    public func incompleteReminders(from start: Date?, to end: Date?, calendars: [EKCalendar]? = nil) throws -> [EKReminder] {
        try reminders(matching: store.predicateForIncompleteReminders(withDueDateStarting: start, ending: end, calendars: calendars))
    }

    public func completedReminders(from start: Date?, to end: Date?, calendars: [EKCalendar]? = nil) throws -> [EKReminder] {
        try reminders(matching: store.predicateForCompletedReminders(withCompletionDateStarting: start, ending: end, calendars: calendars))
    }

    public func calendarDTO(_ calendar: EKCalendar, isDefault: Bool = false) -> CalendarDTO {
        let source = calendar.source
        let allowedRaw = Int(calendar.allowedEntityTypes.rawValue)
        let availabilityRaw = Int(calendar.supportedEventAvailabilities.rawValue)
        return CalendarDTO(
            id: calendar.calendarIdentifier,
            title: calendar.title,
            type: calendarTypeName(calendar.type),
            typeRawValue: calendar.type.rawValue,
            sourceID: source?.sourceIdentifier,
            sourceTitle: source?.title,
            sourceType: source.map { sourceTypeName($0.sourceType) },
            sourceTypeRawValue: source?.sourceType.rawValue,
            sourceIsDelegate: source?.isDelegate,
            color: colorHex(calendar.cgColor),
            allowsContentModifications: calendar.allowsContentModifications,
            immutable: calendar.isImmutable,
            subscribed: calendar.isSubscribed,
            allowedEntityTypes: entityNames(rawValue: allowedRaw),
            allowedEntityTypesRawValue: allowedRaw,
            supportedEventAvailabilities: availabilityNames(rawValue: availabilityRaw),
            supportedEventAvailabilitiesRawValue: availabilityRaw,
            isDefault: isDefault
        )
    }

    public func reminderListDTO(_ calendar: EKCalendar, isDefault: Bool = false) -> ReminderListDTO {
        let source = calendar.source
        let allowedRaw = Int(calendar.allowedEntityTypes.rawValue)
        return ReminderListDTO(
            id: calendar.calendarIdentifier,
            title: calendar.title,
            type: calendarTypeName(calendar.type),
            typeRawValue: calendar.type.rawValue,
            sourceID: source?.sourceIdentifier,
            sourceTitle: source?.title,
            sourceType: source.map { sourceTypeName($0.sourceType) },
            sourceTypeRawValue: source?.sourceType.rawValue,
            sourceIsDelegate: source?.isDelegate,
            color: colorHex(calendar.cgColor),
            allowsContentModifications: calendar.allowsContentModifications,
            immutable: calendar.isImmutable,
            subscribed: calendar.isSubscribed,
            allowedEntityTypes: entityNames(rawValue: allowedRaw),
            allowedEntityTypesRawValue: allowedRaw,
            isDefault: isDefault
        )
    }

    public func eventDTO(_ event: EKEvent) -> CalendarEventDTO {
        let zone = event.timeZone ?? defaultTimeZone
        return CalendarEventDTO(
            id: event.eventIdentifier,
            externalID: event.calendarItemExternalIdentifier,
            title: event.title,
            calendar: event.calendar.map { calendarDTO($0) },
            start: event.startDate.map { formatISO($0, timeZone: zone) },
            end: event.endDate.map { formatISO($0, timeZone: zone) },
            durationSeconds: event.startDate.flatMap { start in event.endDate.map { Int($0.timeIntervalSince(start).rounded()) } },
            allDay: event.isAllDay,
            timeZone: event.timeZone?.identifier,
            notes: event.notes,
            url: event.url?.absoluteString,
            location: event.location,
            structuredLocation: locationDTO(event.structuredLocation),
            availability: availabilityName(event.availability),
            availabilityRawValue: event.availability.rawValue,
            status: eventStatusName(event.status),
            statusRawValue: event.status.rawValue,
            organizer: participantDTO(event.organizer),
            attendees: (event.attendees ?? []).compactMap { participantDTO($0) },
            alarms: (event.alarms ?? []).map { alarmDTO($0) },
            recurrenceRules: (event.recurrenceRules ?? []).map { recurrenceDTO($0) },
            isDetached: event.isDetached,
            occurrenceDate: event.occurrenceDate.map { formatISO($0, timeZone: zone) },
            creationDate: event.creationDate.map { formatISO($0, timeZone: zone) },
            lastModifiedDate: event.lastModifiedDate.map { formatISO($0, timeZone: zone) },
            birthdayContactIdentifier: event.birthdayContactIdentifier,
            mutable: event.calendar?.allowsContentModifications ?? false
        )
    }

    public func reminderDTO(_ reminder: EKReminder) -> ReminderDTO {
        let start = formatDateComponents(reminder.startDateComponents, defaultTimeZone: defaultTimeZone)
        let due = formatDateComponents(reminder.dueDateComponents, defaultTimeZone: defaultTimeZone)
        let timeZone = reminder.dueDateComponents?.timeZone?.identifier ?? reminder.startDateComponents?.timeZone?.identifier
        return ReminderDTO(
            id: reminder.calendarItemIdentifier,
            externalID: reminder.calendarItemExternalIdentifier,
            title: reminder.title,
            list: reminder.calendar.map { reminderListDTO($0) },
            notes: reminder.notes,
            url: reminder.url?.absoluteString,
            priority: PriorityParser.fromRaw(Int(reminder.priority)),
            startDate: start.value,
            startDateOnly: start.dateOnly,
            dueDate: due.value,
            dueDateOnly: due.dateOnly,
            timeZone: timeZone,
            completed: reminder.isCompleted,
            completionDate: reminder.completionDate.map { formatISO($0, timeZone: defaultTimeZone) },
            alarms: (reminder.alarms ?? []).map { alarmDTO($0) },
            recurrenceRules: (reminder.recurrenceRules ?? []).map { recurrenceDTO($0) },
            creationDate: reminder.creationDate.map { formatISO($0, timeZone: defaultTimeZone) },
            lastModifiedDate: reminder.lastModifiedDate.map { formatISO($0, timeZone: defaultTimeZone) },
            mutable: reminder.calendar?.allowsContentModifications ?? false
        )
    }

    public func sourceDTOs() -> [[String: JSONValue]] {
        store.sources.map { source in
            [
                "id": .string(source.sourceIdentifier),
                "title": .string(source.title),
                "type": .string(sourceTypeName(source.sourceType)),
                "typeRawValue": .number(Double(source.sourceType.rawValue)),
                "isDelegate": .bool(source.isDelegate),
                "eventCalendarCount": .number(Double(source.calendars(for: .event).count)),
                "reminderListCount": .number(Double(source.calendars(for: .reminder).count))
            ]
        }
    }

    public func writeProbe(for kind: EntityKind) -> PermissionProbeDTO {
        let timestamp = formatISO(Date(), timeZone: defaultTimeZone)
        do {
            switch kind {
            case .calendar:
                guard let calendar = eventCalendars().first(where: { $0.allowsContentModifications }) else {
                    return PermissionProbeDTO(attempted: true, succeeded: false, timestamp: timestamp, error: "No writable event calendar is available.")
                }
                let event = EKEvent(eventStore: store)
                event.title = "[AppleEventKitCLI Permission Probe: \(UUID().uuidString)]"
                event.calendar = calendar
                event.startDate = Date().addingTimeInterval(3600)
                event.endDate = Date().addingTimeInterval(3660)
                return try withProbeCleanup(cleanup: {
                    guard event.eventIdentifier != nil else { return }
                    if let id = event.eventIdentifier,
                       let persisted = self.store.event(withIdentifier: id) {
                        try self.store.remove(persisted, span: .thisEvent)
                    } else {
                        try self.store.remove(event, span: .thisEvent)
                    }
                }, operation: {
                    try self.store.save(event, span: .thisEvent)
                    guard let id = event.eventIdentifier,
                          self.store.event(withIdentifier: id) != nil else {
                        throw CLIError(code: "write_probe_failed", message: "Calendar probe save returned no persisted identifier.")
                    }
                    return PermissionProbeDTO(attempted: true, succeeded: true, timestamp: timestamp, error: nil)
                })
            case .reminders:
                guard let list = reminderLists().first(where: { $0.allowsContentModifications }) else {
                    return PermissionProbeDTO(attempted: true, succeeded: false, timestamp: timestamp, error: "No writable reminder list is available.")
                }
                let reminder = EKReminder(eventStore: store)
                reminder.title = "[AppleEventKitCLI Permission Probe: \(UUID().uuidString)]"
                reminder.calendar = list
                return try withProbeCleanup(cleanup: {
                    let id = reminder.calendarItemIdentifier
                    guard !id.isEmpty else { return }
                    if let persisted = self.store.calendarItem(withIdentifier: id) as? EKReminder {
                        try self.store.remove(persisted, commit: true)
                    } else {
                        try self.store.remove(reminder, commit: true)
                    }
                }, operation: {
                    try self.store.save(reminder, commit: true)
                    let id = reminder.calendarItemIdentifier
                    guard !id.isEmpty,
                          self.store.calendarItem(withIdentifier: id) as? EKReminder != nil else {
                        throw CLIError(code: "write_probe_failed", message: "Reminders probe save returned no persisted identifier.")
                    }
                    return PermissionProbeDTO(attempted: true, succeeded: true, timestamp: timestamp, error: nil)
                })
            }
        } catch {
            return PermissionProbeDTO(attempted: true, succeeded: false, timestamp: timestamp, error: mapEventKitError(error, fallbackCode: "write_probe_failed").message)
        }
    }

    private func withProbeCleanup<T>(cleanup: @escaping () throws -> Void, operation: () throws -> T) throws -> T {
        var cleanedUp = false
        defer {
            // If any error occurs after save, make a best-effort cleanup attempt
            // before returning the original error. A failed cleanup is not allowed
            // to hide the permission or provider error that caused the probe to fail.
            if !cleanedUp { try? cleanup() }
        }

        let result = try operation()
        try cleanup()
        cleanedUp = true
        return result
    }

    public func saveEvent(_ event: EKEvent, span: EKSpan = .thisEvent) throws {
        guard event.calendar?.allowsContentModifications ?? false else {
            throw CLIError(code: "read_only_calendar", message: "The destination calendar does not allow content modifications.")
        }
        do { try store.save(event, span: span) }
        catch { throw mapEventKitError(error, fallbackCode: "calendar_write_failed") }
    }

    public func removeEvent(_ event: EKEvent, span: EKSpan = .thisEvent) throws {
        do { try store.remove(event, span: span) }
        catch { throw mapEventKitError(error, fallbackCode: "calendar_delete_failed") }
    }

    public func saveReminder(_ reminder: EKReminder) throws {
        guard reminder.calendar?.allowsContentModifications ?? false else {
            throw CLIError(code: "read_only_list", message: "The destination reminder list does not allow content modifications.")
        }
        do { try store.save(reminder, commit: true) }
        catch { throw mapEventKitError(error, fallbackCode: "reminder_write_failed") }
    }

    public func removeReminder(_ reminder: EKReminder) throws {
        do { try store.remove(reminder, commit: true) }
        catch { throw mapEventKitError(error, fallbackCode: "reminder_delete_failed") }
    }

    public func saveCalendar(_ calendar: EKCalendar) throws {
        do { try store.saveCalendar(calendar, commit: true) }
        catch { throw mapEventKitError(error, fallbackCode: "calendar_write_failed") }
    }

    public func removeCalendar(_ calendar: EKCalendar) throws {
        do { try store.removeCalendar(calendar, commit: true) }
        catch { throw mapEventKitError(error, fallbackCode: "calendar_delete_failed") }
    }

    public func recurrenceRule(from spec: RecurrenceSpec) throws -> EKRecurrenceRule {
        let frequency: EKRecurrenceFrequency
        switch spec.frequency.lowercased() {
        case "daily": frequency = .daily
        case "weekly": frequency = .weekly
        case "monthly": frequency = .monthly
        case "yearly": frequency = .yearly
        default: throw CLIError(code: "invalid_recurrence", message: "Unsupported recurrence frequency '\(spec.frequency)'.")
        }
        guard spec.interval > 0 else { throw CLIError(code: "invalid_recurrence", message: "Recurrence interval must be positive.") }
        let days = spec.daysOfTheWeek.map { EKRecurrenceDayOfWeek(dayOfTheWeek: EKWeekday(rawValue: $0.dayOfWeek)!, weekNumber: $0.weekNumber) }
        let end = try recurrenceEnd(from: spec)
        return EKRecurrenceRule(
            recurrenceWith: frequency,
            interval: spec.interval,
            daysOfTheWeek: days.isEmpty ? nil : days,
            daysOfTheMonth: spec.daysOfTheMonth.isEmpty ? nil : spec.daysOfTheMonth.map(NSNumber.init),
            monthsOfTheYear: spec.monthsOfTheYear.isEmpty ? nil : spec.monthsOfTheYear.map(NSNumber.init),
            weeksOfTheYear: spec.weeksOfTheYear.isEmpty ? nil : spec.weeksOfTheYear.map(NSNumber.init),
            daysOfTheYear: spec.daysOfTheYear.isEmpty ? nil : spec.daysOfTheYear.map(NSNumber.init),
            setPositions: spec.setPositions.isEmpty ? nil : spec.setPositions.map(NSNumber.init),
            end: end
        )
    }

    private func recurrenceEnd(from spec: RecurrenceSpec) throws -> EKRecurrenceEnd? {
        if let count = spec.occurrenceCount {
            guard count > 0 else { throw CLIError(code: "invalid_recurrence", message: "Recurrence occurrence count must be positive.") }
            guard spec.endDate == nil else { throw CLIError(code: "invalid_recurrence", message: "Use either a recurrence end date or occurrence count, not both.") }
            return EKRecurrenceEnd(occurrenceCount: count)
        }
        if let date = spec.endDate { return EKRecurrenceEnd(end: date.date) }
        return nil
    }

    private func candidateDetails(_ calendars: [EKCalendar]) -> [String: String] {
        ["candidates": calendars.map { "\($0.title) [\($0.calendarIdentifier)]" }.joined(separator: "; ")]
    }

    private func eventCandidateDetails(_ events: [EKEvent]) -> [String: String] {
        ["candidates": events.map { "\($0.title ?? "(untitled event)") [\($0.eventIdentifier ?? "no-id")]" }.joined(separator: "; ")]
    }

    private func reminderCandidateDetails(_ reminders: [EKReminder]) -> [String: String] {
        ["candidates": reminders.map { "\($0.title ?? "(untitled reminder)") [\($0.calendarItemIdentifier)]" }.joined(separator: "; ")]
    }

    private func waitForEventKitCompletion(_ semaphore: DispatchSemaphore, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while semaphore.wait(timeout: .now()) == .timedOut {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return false }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(min(remaining, 0.05)))
        }
        return true
    }

    private func reminderSortDate(_ reminder: EKReminder) -> Date? {
        if let due = reminder.dueDateComponents, let date = dateFromComponents(due) { return date }
        if let start = reminder.startDateComponents, let date = dateFromComponents(start) { return date }
        return reminder.creationDate
    }

    private func dateFromComponents(_ components: DateComponents) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = components.timeZone ?? defaultTimeZone
        return calendar.date(from: components)
    }

    private func reasonForRead(status: EKAuthorizationStatus, entity: String) -> String {
        switch status {
        case .notDetermined: return "\(entity) access has not been requested. Run apple setup."
        case .denied: return "\(entity) access was denied. Change it in System Settings > Privacy & Security."
        case .restricted: return "\(entity) access is restricted by macOS policy."
        case .writeOnly: return "\(entity) access is write-only and cannot be read."
        default: return "No readable \(entity.lowercased()) were returned by EventKit."
        }
    }

    private func reasonForWrite(status: EKAuthorizationStatus, entity: String) -> String {
        switch status {
        case .notDetermined: return "\(entity) access has not been requested. Run apple setup."
        case .denied: return "\(entity) access was denied. Change it in System Settings > Privacy & Security."
        case .restricted: return "\(entity) access is restricted by macOS policy."
        default: return "No writable \(entity.lowercased()) were returned by EventKit."
        }
    }
}

public func mapEventKitError(_ error: Error, fallbackCode: String) -> CLIError {
    if let cliError = error as? CLIError { return cliError }
    let nsError = error as NSError
    if nsError.domain == EKErrorDomain {
        switch EKError.Code(rawValue: nsError.code) {
        case EKError.eventNotMutable: return CLIError(code: "event_not_mutable", message: "The event cannot be modified.")
        case EKError.calendarReadOnly, EKError.calendarIsImmutable: return CLIError(code: "read_only_calendar", message: "The calendar does not allow this change.")
        case EKError.datesInverted: return CLIError(code: "invalid_date", message: "Event end must be after event start.")
        case EKError.noCalendar: return CLIError(code: "calendar_not_found", message: "The item has no calendar.")
        case EKError.noStartDate: return CLIError(code: "invalid_date", message: "The item has no start date.")
        case EKError.noEndDate: return CLIError(code: "invalid_date", message: "The event has no end date.")
        case EKError.invitesCannotBeMoved: return CLIError(code: "provider_limitation", message: "Invited events cannot be moved to another calendar.")
        case EKError.calendarHasNoSource: return CLIError(code: "invalid_calendar", message: "The calendar has no source account.")
        case EKError.calendarSourceCannotBeModified: return CLIError(code: "provider_limitation", message: "A calendar cannot be moved to another source.")
        case EKError.sourceDoesNotAllowCalendarAddDelete: return CLIError(code: "provider_limitation", message: "This account does not allow calendar creation or deletion.")
        case EKError.recurringReminderRequiresDueDate: return CLIError(code: "invalid_recurrence", message: "A recurring reminder must have a due date.")
        case EKError.structuredLocationsNotSupported, EKError.reminderLocationsNotSupported, EKError.alarmProximityNotSupported: return CLIError(code: "provider_limitation", message: "This account or calendar does not support structured reminder locations.")
        case EKError.priorityIsInvalid: return CLIError(code: "invalid_priority", message: "Reminder priority must be between 0 and 9.")
        case EKError.procedureAlarmsNotMutable: return CLIError(code: "unsupported_operation", message: "Procedure alarms cannot be created or modified on macOS.")
        case EKError.eventStoreNotAuthorized: return CLIError(code: "permission_denied", message: "EventKit access is not authorized for this operation.")
        default: break
        }
    }
    return CLIError(code: fallbackCode, message: nsError.localizedDescription.isEmpty ? "EventKit operation failed." : nsError.localizedDescription, details: ["domain": nsError.domain, "code": String(nsError.code)])
}

private func entityNames(rawValue: Int) -> [String] {
    var result: [String] = []
    if rawValue & (1 << Int(EKEntityType.event.rawValue)) != 0 { result.append("events") }
    if rawValue & (1 << Int(EKEntityType.reminder.rawValue)) != 0 { result.append("reminders") }
    return result
}

private func availabilityNames(rawValue: Int) -> [String] {
    var result: [String] = []
    if rawValue & (1 << EKEventAvailability.busy.rawValue) != 0 { result.append("busy") }
    if rawValue & (1 << EKEventAvailability.free.rawValue) != 0 { result.append("free") }
    if rawValue & (1 << EKEventAvailability.tentative.rawValue) != 0 { result.append("tentative") }
    if rawValue & (1 << EKEventAvailability.unavailable.rawValue) != 0 { result.append("unavailable") }
    return result
}

private func calendarTypeName(_ value: EKCalendarType) -> String {
    switch value {
    case .local: return "local"
    case .calDAV: return "calDAV"
    case .exchange: return "exchange"
    case .subscription: return "subscription"
    case .birthday: return "birthday"
    @unknown default: return "unknown"
    }
}

private func sourceTypeName(_ value: EKSourceType) -> String {
    switch value {
    case .local: return "local"
    case .exchange: return "exchange"
    case .calDAV: return "calDAV"
    case .mobileMe: return "mobileMe"
    case .subscribed: return "subscribed"
    case .birthdays: return "birthdays"
    @unknown default: return "unknown"
    }
}

private func availabilityName(_ value: EKEventAvailability) -> String {
    switch value {
    case .notSupported: return "notSupported"
    case .busy: return "busy"
    case .free: return "free"
    case .tentative: return "tentative"
    case .unavailable: return "unavailable"
    @unknown default: return "unknown"
    }
}

private func eventStatusName(_ value: EKEventStatus) -> String {
    switch value {
    case .none: return "none"
    case .confirmed: return "confirmed"
    case .tentative: return "tentative"
    case .canceled: return "canceled"
    @unknown default: return "unknown"
    }
}

private func participantDTO(_ participant: EKParticipant?) -> ParticipantDTO? {
    guard let participant else { return nil }
    return ParticipantDTO(
        id: nil,
        url: participant.url.absoluteString,
        name: participant.name,
        status: participantStatusName(participant.participantStatus),
        statusRawValue: participant.participantStatus.rawValue,
        role: participantRoleName(participant.participantRole),
        roleRawValue: participant.participantRole.rawValue,
        type: participantTypeName(participant.participantType),
        typeRawValue: participant.participantType.rawValue,
        currentUser: participant.isCurrentUser
    )
}

private func participantStatusName(_ value: EKParticipantStatus) -> String {
    switch value {
    case .unknown: return "unknown"
    case .pending: return "pending"
    case .accepted: return "accepted"
    case .declined: return "declined"
    case .tentative: return "tentative"
    case .delegated: return "delegated"
    case .completed: return "completed"
    case .inProcess: return "inProcess"
    @unknown default: return "unknown"
    }
}

private func participantRoleName(_ value: EKParticipantRole) -> String {
    switch value {
    case .unknown: return "unknown"
    case .required: return "required"
    case .optional: return "optional"
    case .chair: return "chair"
    case .nonParticipant: return "nonParticipant"
    @unknown default: return "unknown"
    }
}

private func participantTypeName(_ value: EKParticipantType) -> String {
    switch value {
    case .unknown: return "unknown"
    case .person: return "person"
    case .room: return "room"
    case .resource: return "resource"
    case .group: return "group"
    @unknown default: return "unknown"
    }
}

private func locationDTO(_ location: EKStructuredLocation?) -> LocationDTO? {
    guard let location else { return nil }
    return LocationDTO(title: location.title,
                       latitude: location.geoLocation?.coordinate.latitude,
                       longitude: location.geoLocation?.coordinate.longitude,
                       radiusMeters: location.radius > 0 ? location.radius : nil)
}

private func alarmDTO(_ alarm: EKAlarm) -> AlarmDTO {
    AlarmDTO(
        type: alarmTypeName(alarm.type),
        typeRawValue: alarm.type.rawValue,
        relativeOffsetSeconds: alarm.absoluteDate == nil ? alarm.relativeOffset : nil,
        absoluteDate: alarm.absoluteDate.map { formatISO($0) },
        proximity: proximityName(alarm.proximity),
        proximityRawValue: alarm.proximity.rawValue,
        structuredLocation: locationDTO(alarm.structuredLocation),
        emailAddress: alarm.emailAddress,
        soundName: alarm.soundName
    )
}

private func recurrenceDTO(_ rule: EKRecurrenceRule) -> RecurrenceDTO {
    RecurrenceDTO(
        frequency: frequencyName(rule.frequency),
        frequencyRawValue: rule.frequency.rawValue,
        interval: rule.interval,
        firstDayOfWeek: rule.firstDayOfTheWeek,
        daysOfTheWeek: (rule.daysOfTheWeek ?? []).map {
            RecurrenceDayDTO(dayOfWeek: weekdayName($0.dayOfTheWeek), dayOfWeekRawValue: $0.dayOfTheWeek.rawValue, weekNumber: $0.weekNumber)
        },
        daysOfTheMonth: (rule.daysOfTheMonth ?? []).map(\.intValue),
        daysOfTheYear: (rule.daysOfTheYear ?? []).map(\.intValue),
        weeksOfTheYear: (rule.weeksOfTheYear ?? []).map(\.intValue),
        monthsOfTheYear: (rule.monthsOfTheYear ?? []).map(\.intValue),
        setPositions: (rule.setPositions ?? []).map(\.intValue),
        endDate: rule.recurrenceEnd?.endDate.map { formatISO($0) },
        occurrenceCount: rule.recurrenceEnd?.occurrenceCount == 0 ? nil : rule.recurrenceEnd?.occurrenceCount
    )
}

private func alarmTypeName(_ value: EKAlarmType) -> String {
    switch value {
    case .display: return "display"
    case .audio: return "audio"
    case .procedure: return "procedure"
    case .email: return "email"
    @unknown default: return "unknown"
    }
}

private func proximityName(_ value: EKAlarmProximity) -> String? {
    switch value {
    case .none: return nil
    case .enter: return "enter"
    case .leave: return "leave"
    @unknown default: return "unknown"
    }
}

private func frequencyName(_ value: EKRecurrenceFrequency) -> String {
    switch value {
    case .daily: return "daily"
    case .weekly: return "weekly"
    case .monthly: return "monthly"
    case .yearly: return "yearly"
    @unknown default: return "unknown"
    }
}

private func weekdayName(_ value: EKWeekday) -> String {
    switch value {
    case .sunday: return "sunday"
    case .monday: return "monday"
    case .tuesday: return "tuesday"
    case .wednesday: return "wednesday"
    case .thursday: return "thursday"
    case .friday: return "friday"
    case .saturday: return "saturday"
    @unknown default: return "unknown"
    }
}

private func colorHex(_ color: CGColor?) -> String? {
    guard let color else { return nil }
    let converted = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil) ?? color
    guard let components = converted.components else { return nil }
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat
    if components.count >= 3 {
        red = components[0]; green = components[1]; blue = components[2]
    } else if components.count == 2 {
        red = components[0]; green = components[0]; blue = components[0]
    } else { return nil }
    return String(format: "#%02X%02X%02X", Int((max(0, min(1, red)) * 255).rounded()), Int((max(0, min(1, green)) * 255).rounded()), Int((max(0, min(1, blue)) * 255).rounded()))
}
