import Foundation

public enum JSONValue: Codable, Equatable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .number(Double(value))
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    public static func from<T: Encodable>(_ value: T) throws -> JSONValue {
        let encoder = JSONEncoder()
        return try JSONDecoder().decode(JSONValue.self, from: encoder.encode(value))
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}

public struct CLIError: Error, Codable, Equatable, LocalizedError {
    public let code: String
    public let message: String
    public let details: [String: String]?

    public init(code: String, message: String, details: [String: String]? = nil) {
        self.code = code
        self.message = message
        self.details = details
    }

    public var errorDescription: String? { message }
}

public struct CommandResult {
    public let json: JSONValue
    public let human: String

    public init(json: JSONValue, human: String) {
        self.json = json
        self.human = human
    }
}

public struct CalendarDTO: Codable, Equatable {
    public let id: String?
    public let title: String
    public let type: String
    public let typeRawValue: Int
    public let sourceID: String?
    public let sourceTitle: String?
    public let sourceType: String?
    public let sourceTypeRawValue: Int?
    public let sourceIsDelegate: Bool?
    public let color: String?
    public let allowsContentModifications: Bool
    public let immutable: Bool
    public let subscribed: Bool
    public let allowedEntityTypes: [String]
    public let allowedEntityTypesRawValue: Int
    public let supportedEventAvailabilities: [String]
    public let supportedEventAvailabilitiesRawValue: Int
    public let isDefault: Bool
}

public struct LocationDTO: Codable, Equatable {
    public let title: String?
    public let latitude: Double?
    public let longitude: Double?
    public let radiusMeters: Double?
}

public struct AlarmDTO: Codable, Equatable {
    public let type: String
    public let typeRawValue: Int
    public let relativeOffsetSeconds: Double?
    public let absoluteDate: String?
    public let proximity: String?
    public let proximityRawValue: Int?
    public let structuredLocation: LocationDTO?
    public let emailAddress: String?
    public let soundName: String?
}

public struct RecurrenceDayDTO: Codable, Equatable {
    public let dayOfWeek: String
    public let dayOfWeekRawValue: Int
    public let weekNumber: Int
}

public struct RecurrenceDTO: Codable, Equatable {
    public let frequency: String
    public let frequencyRawValue: Int
    public let interval: Int
    public let firstDayOfWeek: Int
    public let daysOfTheWeek: [RecurrenceDayDTO]
    public let daysOfTheMonth: [Int]
    public let daysOfTheYear: [Int]
    public let weeksOfTheYear: [Int]
    public let monthsOfTheYear: [Int]
    public let setPositions: [Int]
    public let endDate: String?
    public let occurrenceCount: Int?
}

public struct ParticipantDTO: Codable, Equatable {
    public let id: String?
    public let url: String?
    public let name: String?
    public let status: String
    public let statusRawValue: Int
    public let role: String
    public let roleRawValue: Int
    public let type: String
    public let typeRawValue: Int
    public let currentUser: Bool
}

public struct CalendarEventDTO: Codable, Equatable {
    public let id: String?
    public let externalID: String?
    public let title: String
    public let calendar: CalendarDTO?
    public let start: String?
    public let end: String?
    public let durationSeconds: Int?
    public let allDay: Bool
    public let timeZone: String?
    public let notes: String?
    public let url: String?
    public let location: String?
    public let structuredLocation: LocationDTO?
    public let availability: String
    public let availabilityRawValue: Int
    public let status: String
    public let statusRawValue: Int
    public let organizer: ParticipantDTO?
    public let attendees: [ParticipantDTO]
    public let alarms: [AlarmDTO]
    public let recurrenceRules: [RecurrenceDTO]
    public let isDetached: Bool
    public let occurrenceDate: String?
    public let creationDate: String?
    public let lastModifiedDate: String?
    public let birthdayContactIdentifier: String?
    public let mutable: Bool
}

public struct ReminderListDTO: Codable, Equatable {
    public let id: String?
    public let title: String
    public let type: String
    public let typeRawValue: Int
    public let sourceID: String?
    public let sourceTitle: String?
    public let sourceType: String?
    public let sourceTypeRawValue: Int?
    public let sourceIsDelegate: Bool?
    public let color: String?
    public let allowsContentModifications: Bool
    public let immutable: Bool
    public let subscribed: Bool
    public let allowedEntityTypes: [String]
    public let allowedEntityTypesRawValue: Int
    public let isDefault: Bool
}

public struct ReminderDTO: Codable, Equatable {
    public let id: String?
    public let externalID: String?
    public let title: String
    public let list: ReminderListDTO?
    public let notes: String?
    public let url: String?
    public let priority: PriorityDTO
    public let startDate: String?
    public let startDateOnly: Bool
    public let dueDate: String?
    public let dueDateOnly: Bool
    public let timeZone: String?
    public let completed: Bool
    public let completionDate: String?
    public let alarms: [AlarmDTO]
    public let recurrenceRules: [RecurrenceDTO]
    public let creationDate: String?
    public let lastModifiedDate: String?
    public let mutable: Bool
}

public struct PriorityDTO: Codable, Equatable {
    public let name: String
    public let rawValue: Int
}

public struct CapabilityDTO: Codable, Equatable {
    public let domain: String
    public let feature: String
    public let read: Bool
    public let write: Bool
    public let framework: String
    public let status: String
    public let notes: String
}

public struct CapabilityDocumentDTO: Codable, Equatable {
    public let platform: String
    public let sdk: String
    public let architecture: String
    public let auditedAt: String
    public let frameworks: [String]
    public let capabilities: [CapabilityDTO]
}

public struct PermissionProbeDTO: Codable, Equatable {
    public let attempted: Bool
    public let succeeded: Bool
    public let timestamp: String?
    public let error: String?
}

public struct EntityStatusDTO: Codable, Equatable {
    public let authorization: String
    public let authorizationRawValue: Int
    public let readable: Bool
    public let writable: Bool
    public let readableReason: String?
    public let writableReason: String?
    public let writeProbe: PermissionProbeDTO?
}

public struct StatusDTO: Codable, Equatable {
    public let calendar: EntityStatusDTO
    public let reminders: EntityStatusDTO
}

public struct ConfigDTO: Codable, Equatable {
    public let defaultCalendar: String?
    public let defaultReminderList: String?
    public let lastCalendarWriteProbe: PermissionProbeDTO?
    public let lastReminderWriteProbe: PermissionProbeDTO?
}

public struct DoctorDTO: Codable, Equatable {
    public let macOSVersion: String
    public let macOSBuild: String
    public let sdkVersion: String
    public let binaryVersion: String
    public let architecture: String
    public let executablePath: String
    public let supportDirectory: String
    public let pathContainsExecutableDirectory: Bool
    public let configExists: Bool
    public let capabilityCacheExists: Bool
    public let calendar: EntityStatusDTO
    public let reminders: EntityStatusDTO
    public let defaultCalendar: CalendarDTO?
    public let defaultReminderList: ReminderListDTO?
}

public struct FreeSlotDTO: Codable, Equatable {
    public let start: String
    public let end: String
    public let durationSeconds: Int
}

public struct BatchOperationDTO: Codable, Equatable {
    public let index: Int
    public let ok: Bool
    public let result: JSONValue?
    public let error: CLIError?
}

public struct BatchDTO: Codable, Equatable {
    public let operations: [BatchOperationDTO]
    public let succeeded: Int
    public let failed: Int
}
