import Foundation

public func parseDurationSeconds(_ value: String) throws -> Int {
    let raw = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !raw.isEmpty else { throw CLIError(code: "invalid_duration", message: "Duration cannot be empty.") }
    if let minutes = Double(raw), minutes > 0 {
        return Int((minutes * 60).rounded())
    }

    var index = raw.startIndex
    var total = 0.0
    while index < raw.endIndex {
        let numberStart = index
        while index < raw.endIndex, raw[index].isNumber || raw[index] == "." { index = raw.index(after: index) }
        guard numberStart != index, let number = Double(raw[numberStart..<index]) else {
            throw CLIError(code: "invalid_duration", message: "Invalid duration '\(value)'.")
        }
        guard index < raw.endIndex else {
            throw CLIError(code: "invalid_duration", message: "Add a unit to duration components, such as 90m or 1h30m.")
        }
        let unit = raw[index]
        index = raw.index(after: index)
        switch unit {
        case "s": total += number
        case "m": total += number * 60
        case "h": total += number * 3600
        case "d": total += number * 86400
        default: throw CLIError(code: "invalid_duration", message: "Unsupported duration unit '\(unit)'.")
        }
    }
    guard total > 0, total.isFinite else {
        throw CLIError(code: "invalid_duration", message: "Duration must be positive.")
    }
    return Int(total.rounded())
}

public enum PriorityParser {
    public static func parse(_ value: String) throws -> PriorityDTO {
        switch value.lowercased() {
        case "none": return PriorityDTO(name: "none", rawValue: 0)
        case "low": return PriorityDTO(name: "low", rawValue: 9)
        case "medium", "med": return PriorityDTO(name: "medium", rawValue: 5)
        case "high": return PriorityDTO(name: "high", rawValue: 1)
        default:
            guard let raw = Int(value), (0...9).contains(raw) else {
                throw CLIError(code: "invalid_priority", message: "Priority must be none, low, medium, high, or an integer from 0 to 9.")
            }
            return fromRaw(raw)
        }
    }

    public static func fromRaw(_ raw: Int) -> PriorityDTO {
        switch raw {
        case 1...4: return PriorityDTO(name: "high", rawValue: raw)
        case 5: return PriorityDTO(name: "medium", rawValue: raw)
        case 6...9: return PriorityDTO(name: "low", rawValue: raw)
        default: return PriorityDTO(name: "none", rawValue: 0)
        }
    }
}

public func validatedURL(_ raw: String) throws -> URL {
    guard !raw.isEmpty, !raw.contains(where: { $0.isWhitespace || $0.isNewline }),
          let url = URL(string: raw), let scheme = url.scheme, !scheme.isEmpty else {
        throw CLIError(code: "invalid_url", message: "Invalid URL '\(raw)'.")
    }
    if ["http", "https"].contains(scheme.lowercased()), url.host == nil {
        throw CLIError(code: "invalid_url", message: "HTTP(S) URL must include a host.")
    }
    return url
}

public struct AlarmSpec: Equatable {
    public let relativeOffsetSeconds: Double?
    public let absoluteDate: DateInput?

    public init(relativeOffsetSeconds: Double? = nil, absoluteDate: DateInput? = nil) {
        self.relativeOffsetSeconds = relativeOffsetSeconds
        self.absoluteDate = absoluteDate
    }
}

public func parseAlarm(_ raw: String, dateParser: DateParser) throws -> AlarmSpec {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if value.hasPrefix("absolute:") {
        let date = try dateParser.parse(String(value.dropFirst("absolute:".count)))
        return AlarmSpec(absoluteDate: date)
    }

    var numberStart = value.startIndex
    var sign = 1.0
    if value.first == "-" {
        sign = -1
        numberStart = value.index(after: numberStart)
    } else if value.first == "+" {
        numberStart = value.index(after: numberStart)
    }
    let unitIndex = value.lastIndex(where: { $0 == "s" || $0 == "m" || $0 == "h" || $0 == "d" })
    if let unitIndex, unitIndex > numberStart,
       unitIndex == value.index(before: value.endIndex),
       let number = Double(value[numberStart..<unitIndex]) {
        let multiplier: Double
        switch value[unitIndex] {
        case "s": multiplier = 1
        case "m": multiplier = 60
        case "h": multiplier = 3600
        default: multiplier = 86400
        }
        return AlarmSpec(relativeOffsetSeconds: sign * number * multiplier)
    }

    return AlarmSpec(absoluteDate: try dateParser.parse(raw))
}

public func parseWorkingHours(_ raw: String) throws -> (Int, Int) {
    let parts = raw.split(separator: "-").map(String.init)
    guard parts.count == 2 else {
        throw CLIError(code: "invalid_working_hours", message: "Working hours must look like 10:00-18:00.")
    }
    func minutes(_ value: String) -> Int? {
        let pieces = value.split(separator: ":").map(String.init)
        guard pieces.count == 2, let hour = Int(pieces[0]), let minute = Int(pieces[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }
    guard let start = minutes(parts[0]), let end = minutes(parts[1]), end > start else {
        throw CLIError(code: "invalid_working_hours", message: "Working hours must contain a valid increasing time range.")
    }
    return (start, end)
}
