import Foundation
@preconcurrency import EventKit

public extension EventKitService {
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
}
