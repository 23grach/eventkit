import Foundation

enum AppleFileSecurity {
    static func ensurePrivateDirectory(_ url: URL) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path) {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw CLIError(code: "unsafe_local_state", message: "Expected a private directory at \(url.path).")
            }
        } else {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        try fileManager.setAttributes([.posixPermissions: NSNumber(value: 0o700)], ofItemAtPath: url.path)
    }

    static func regularFileExists(_ url: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw CLIError(code: "unsafe_local_state", message: "Expected a regular file at \(url.path).")
        }
        return true
    }

    static func protectFile(_ url: URL) throws {
        guard try regularFileExists(url) else {
            throw CLIError(code: "unsafe_local_state", message: "Expected an existing file at \(url.path).")
        }
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: url.path)
    }
}

public struct StoredConfig: Codable, Equatable {
    public var defaultCalendar: String?
    public var defaultReminderList: String?
    public var lastCalendarWriteProbe: PermissionProbeDTO?
    public var lastReminderWriteProbe: PermissionProbeDTO?

    public init(defaultCalendar: String? = nil, defaultReminderList: String? = nil,
                lastCalendarWriteProbe: PermissionProbeDTO? = nil,
                lastReminderWriteProbe: PermissionProbeDTO? = nil) {
        self.defaultCalendar = defaultCalendar
        self.defaultReminderList = defaultReminderList
        self.lastCalendarWriteProbe = lastCalendarWriteProbe
        self.lastReminderWriteProbe = lastReminderWriteProbe
    }

    public var dto: ConfigDTO {
        ConfigDTO(defaultCalendar: defaultCalendar,
                  defaultReminderList: defaultReminderList,
                  lastCalendarWriteProbe: lastCalendarWriteProbe,
                  lastReminderWriteProbe: lastReminderWriteProbe)
    }
}

public final class ConfigStore {
    public private(set) var value: StoredConfig
    public let fileURL: URL

    public init(fileURL: URL = ApplePaths.configFile) throws {
        self.fileURL = fileURL
        if try AppleFileSecurity.regularFileExists(fileURL) {
            do {
                try AppleFileSecurity.protectFile(fileURL)
                let data = try Data(contentsOf: fileURL)
                self.value = try JSONDecoder().decode(StoredConfig.self, from: data)
            } catch {
                throw CLIError(code: "config_invalid", message: "Could not read configuration at \(fileURL.path).", details: ["reason": error.localizedDescription])
            }
        } else {
            self.value = StoredConfig()
        }
    }

    public func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let directory = fileURL.deletingLastPathComponent()
            if directory.standardizedFileURL == ApplePaths.supportDirectory.standardizedFileURL {
                try AppleFileSecurity.ensurePrivateDirectory(directory)
            } else {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            _ = try AppleFileSecurity.regularFileExists(fileURL)
            try encoder.encode(value).write(to: fileURL, options: .atomic)
            try AppleFileSecurity.protectFile(fileURL)
        }
        catch { throw CLIError(code: "config_write_failed", message: "Could not write configuration at \(fileURL.path).", details: ["reason": error.localizedDescription]) }
    }

    public func setDefaultCalendar(_ value: String?) throws {
        self.value.defaultCalendar = value
        try save()
    }

    public func setDefaultReminderList(_ value: String?) throws {
        self.value.defaultReminderList = value
        try save()
    }

    public func setProbe(_ probe: PermissionProbeDTO, for kind: EntityKind) throws {
        switch kind {
        case .calendar: value.lastCalendarWriteProbe = probe
        case .reminders: value.lastReminderWriteProbe = probe
        }
        try save()
    }

    public func dto() -> ConfigDTO {
        ConfigDTO(defaultCalendar: value.defaultCalendar,
                  defaultReminderList: value.defaultReminderList,
                  lastCalendarWriteProbe: value.lastCalendarWriteProbe,
                  lastReminderWriteProbe: value.lastReminderWriteProbe)
    }
}

public enum CapabilityCatalog {
    public static func document() -> CapabilityDocumentDTO {
        CapabilityDocumentDTO(
            platform: "macOS \(runtimePlatformVersion())",
            sdk: AppleCLIInfo.sdkVersion,
            architecture: runtimeArchitecture(),
            auditedAt: formatISO(Date()),
            frameworks: ["EventKit", "Foundation", "CoreLocation", "AppIntents (schema audit only)", "CalendarStore (deprecated; not used)"],
            capabilities: entries
        )
    }

    public static func entriesFor(domain: String?) -> [CapabilityDTO] {
        guard let domain else { return entries }
        return entries.filter { $0.domain.caseInsensitiveCompare(domain) == .orderedSame }
    }

    private static let entries: [CapabilityDTO] = [
        CapabilityDTO(domain: "calendar", feature: "calendar containers", read: true, write: true, framework: "EventKit", status: "supported", notes: "Enumerate, create, update, and remove EKCalendar objects where the source permits it."),
        CapabilityDTO(domain: "calendar", feature: "calendar metadata and source", read: true, write: false, framework: "EventKit", status: "readOnly", notes: "Identifier, title, type, source, color, delegate state, mutability, subscription state, and allowed entity types."),
        CapabilityDTO(domain: "calendar", feature: "default event calendar", read: true, write: false, framework: "EventKit", status: "readOnly", notes: "Read EKEventStore.defaultCalendarForNewEvents; no public setter."),
        CapabilityDTO(domain: "calendar", feature: "events", read: true, write: true, framework: "EventKit", status: "supported", notes: "Full CRUD with EKSpanThisEvent and EKSpanFutureEvents."),
        CapabilityDTO(domain: "calendar", feature: "event title, notes, URL, location", read: true, write: true, framework: "EventKit", status: "supported", notes: "Native EKCalendarItem properties."),
        CapabilityDTO(domain: "calendar", feature: "event dates, duration, all-day, timezone", read: true, write: true, framework: "EventKit", status: "supported", notes: "All-day end dates are represented as an exclusive boundary."),
        CapabilityDTO(domain: "calendar", feature: "structured location and coordinates", read: true, write: true, framework: "EventKit", status: "providerDependent", notes: "EKStructuredLocation; EventKit may reject it for a source that does not support it."),
        CapabilityDTO(domain: "calendar", feature: "availability", read: true, write: true, framework: "EventKit", status: "providerDependent", notes: "Read supportedEventAvailabilities and reject unsupported values."),
        CapabilityDTO(domain: "calendar", feature: "event status", read: true, write: false, framework: "EventKit", status: "readOnly", notes: "EKEvent.status cannot be set; cancellation is represented by removing the event."),
        CapabilityDTO(domain: "calendar", feature: "organizer and attendees", read: true, write: false, framework: "EventKit", status: "readOnly", notes: "EKParticipant metadata is readable; public macOS EventKit has no safe attendee mutation API."),
        CapabilityDTO(domain: "calendar", feature: "alarms", read: true, write: true, framework: "EventKit", status: "supported", notes: "Relative, absolute, audio, email, and structured-location metadata where the provider permits it; procedure alarms are not writable on macOS."),
        CapabilityDTO(domain: "calendar", feature: "recurrence rules", read: true, write: true, framework: "EventKit", status: "supported", notes: "Daily, weekly, monthly, yearly, BYDAY, BYMONTHDAY, BYMONTH, BYWEEKNO, BYYEARDAY, BYSETPOS, end date, count."),
        CapabilityDTO(domain: "calendar", feature: "recurrence occurrence and detached state", read: true, write: true, framework: "EventKit", status: "supported", notes: "Read occurrenceDate/isDetached and select this occurrence or future occurrences with EKSpan."),
        CapabilityDTO(domain: "calendar", feature: "creation and modification dates", read: true, write: false, framework: "EventKit", status: "readOnly", notes: "EKCalendarItem.creationDate and lastModifiedDate."),
        CapabilityDTO(domain: "calendar", feature: "birthday/contact-generated metadata", read: true, write: false, framework: "EventKit", status: "readOnly", notes: "EKEvent.birthdayContactIdentifier."),
        CapabilityDTO(domain: "calendar", feature: "attachments", read: false, write: false, framework: "EventKit", status: "unsupported", notes: "No public EKEvent or EKCalendarItem attachment property exists in SDK 27.0."),
        CapabilityDTO(domain: "calendar", feature: "invitee mutation", read: false, write: false, framework: "EventKit", status: "unsupported", notes: "Attendees and organizer are exposed as read-only EKParticipant objects."),
        CapabilityDTO(domain: "calendar", feature: "virtual conference fields", read: false, write: false, framework: "EventKit", status: "unsupported", notes: "EKVirtualConferenceDescriptor/Provider support extension registration, not event-store conference field CRUD."),
        CapabilityDTO(domain: "reminders", feature: "reminder lists", read: true, write: true, framework: "EventKit", status: "supported", notes: "EKCalendar objects with the reminder entity type."),
        CapabilityDTO(domain: "reminders", feature: "default reminder list", read: true, write: false, framework: "EventKit", status: "readOnly", notes: "Read EKEventStore.defaultCalendarForNewReminders; no public setter."),
        CapabilityDTO(domain: "reminders", feature: "reminders", read: true, write: true, framework: "EventKit", status: "supported", notes: "Full CRUD with stable and external identifiers."),
        CapabilityDTO(domain: "reminders", feature: "title, notes, URL", read: true, write: true, framework: "EventKit", status: "supported", notes: "Native EKCalendarItem properties."),
        CapabilityDTO(domain: "reminders", feature: "priority", read: true, write: true, framework: "EventKit", status: "supported", notes: "Raw RFC 5545 values 0 through 9 with human names."),
        CapabilityDTO(domain: "reminders", feature: "start and due date components", read: true, write: true, framework: "EventKit", status: "supported", notes: "Preserves date-only values and optional timezone components."),
        CapabilityDTO(domain: "reminders", feature: "completion state and completion date", read: true, write: true, framework: "EventKit", status: "supported", notes: "Complete and reopen preserve other fields."),
        CapabilityDTO(domain: "reminders", feature: "alarms and geofence triggers", read: true, write: true, framework: "EventKit", status: "providerDependent", notes: "EKAlarm structuredLocation/proximity are public; accounts can reject location alarms."),
        CapabilityDTO(domain: "reminders", feature: "recurrence rules", read: true, write: true, framework: "EventKit", status: "supported", notes: "Uses the same EKRecurrenceRule model as events; recurring reminders require a due date."),
        CapabilityDTO(domain: "reminders", feature: "tags", read: false, write: false, framework: "EventKit", status: "unsupported", notes: "No public EventKit tag property in SDK 27.0; AppSchema only declares app intent contracts."),
        CapabilityDTO(domain: "reminders", feature: "subtasks and parent/child hierarchy", read: false, write: false, framework: "EventKit", status: "unsupported", notes: "No public EventKit hierarchy property in SDK 27.0."),
        CapabilityDTO(domain: "reminders", feature: "sections", read: false, write: false, framework: "EventKit", status: "unsupported", notes: "AppSchema exposes a section intent/entity schema but no public EventKit store object."),
        CapabilityDTO(domain: "reminders", feature: "list groups/folders", read: false, write: false, framework: "EventKit", status: "unsupported", notes: "No public EventKit group/folder API in SDK 27.0."),
        CapabilityDTO(domain: "reminders", feature: "Smart Lists", read: false, write: false, framework: "EventKit", status: "unsupported", notes: "No public EventKit Smart List API in SDK 27.0."),
        CapabilityDTO(domain: "reminders", feature: "shared-list assignment and participants", read: false, write: false, framework: "EventKit", status: "unsupported", notes: "No public EventKit collaboration or assignment API for reminders in SDK 27.0."),
        CapabilityDTO(domain: "reminders", feature: "grocery categorization", read: false, write: false, framework: "EventKit", status: "unsupported", notes: "No public EventKit grocery metadata API in SDK 27.0."),
        CapabilityDTO(domain: "reminders", feature: "flagged state", read: false, write: false, framework: "EventKit", status: "unsupported", notes: "No public EventKit flagged property in SDK 27.0."),
        CapabilityDTO(domain: "reminders", feature: "attachments", read: false, write: false, framework: "EventKit", status: "unsupported", notes: "No public EKReminder attachment property in SDK 27.0."),
        CapabilityDTO(domain: "reminders", feature: "macOS 27 AppSchema reminder actions", read: false, write: false, framework: "AppIntents", status: "schemaOnly", notes: "Public schema names include lists, sections, groups, reminders, and location triggers, but a schema is not a database API and requires an app-defined AppIntent implementation."),
        CapabilityDTO(domain: "reminders", feature: "legacy CalendarStore", read: false, write: false, framework: "CalendarStore", status: "unsupported", notes: "Deprecated since macOS 10.8; not used or relied upon."),
    ]
}

public func runtimeArchitecture() -> String {
    #if arch(arm64)
    return "arm64"
    #elseif arch(x86_64)
    return "x86_64"
    #else
    return "unknown"
    #endif
}

public func runtimePlatformVersion() -> String {
    ProcessInfo.processInfo.operatingSystemVersionString.replacingOccurrences(of: "Version ", with: "")
}
