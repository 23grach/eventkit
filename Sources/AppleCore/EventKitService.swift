import Foundation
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
