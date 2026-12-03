import Foundation
import CoreGraphics
import CoreLocation
@preconcurrency import EventKit

public extension EventKitService {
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
