import Foundation
@preconcurrency import EventKit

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
