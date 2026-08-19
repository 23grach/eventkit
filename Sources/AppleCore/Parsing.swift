import Foundation

public enum AppleCLIInfo {
    public static let version = "1.0.0"
    public static let sdkVersion = "27.0"
    public static let target = "arm64-apple-macosx27.0"
    public static let bundleIdentifier = "io.github.23grach.apple-eventkit-cli"
    public static let supportDirectoryName = "AppleEventKitCLI"
}

public enum ApplePaths {
    public static var supportDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent(AppleCLIInfo.supportDirectoryName, isDirectory: true)
    }

    public static var sourceDirectory: URL { supportDirectory.appendingPathComponent("Source", isDirectory: true) }
    public static var appBundle: URL { supportDirectory.appendingPathComponent("AppleEventKitCLI.app", isDirectory: true) }
    public static var executable: URL { appBundle.appendingPathComponent("Contents/MacOS/apple") }
    public static var configFile: URL { supportDirectory.appendingPathComponent("config.json") }
    public static var capabilitiesFile: URL { supportDirectory.appendingPathComponent("capabilities.json") }
    public static var agentsFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/AGENTS.md")
    }
}

public struct ParsedArguments {
    public var positionals: [String]
    public var options: [String: [String]]
    public var flags: Set<String>

    public init(_ raw: [String]) throws {
        var positionals: [String] = []
        var options: [String: [String]] = [:]
        var flags = Set<String>()
        var index = 0
        var positionalOnly = false

        while index < raw.count {
            let token = raw[index]
            if token == "--" {
                positionalOnly = true
                index += 1
                continue
            }
            if positionalOnly || !token.hasPrefix("--") {
                positionals.append(token)
                index += 1
                continue
            }

            let body = String(token.dropFirst(2))
            guard !body.isEmpty else {
                throw CLIError(code: "invalid_option", message: "Option name cannot be empty.")
            }

            if let equal = body.firstIndex(of: "=") {
                let key = String(body[..<equal])
                let value = String(body[body.index(after: equal)...])
                guard !key.isEmpty else {
                    throw CLIError(code: "invalid_option", message: "Option name cannot be empty.")
                }
                options[key, default: []].append(value)
                index += 1
                continue
            }

            if index + 1 < raw.count, !raw[index + 1].hasPrefix("--") {
                options[body, default: []].append(raw[index + 1])
                index += 2
            } else {
                flags.insert(body)
                index += 1
            }
        }

        self.positionals = positionals
        self.options = options
        self.flags = flags
    }

    public func has(_ name: String) -> Bool { flags.contains(name) || options[name] != nil }
    public func values(_ name: String) -> [String] { options[name] ?? [] }
    public func value(_ name: String) -> String? { options[name]?.last }

    public func requireValue(_ name: String) throws -> String {
        guard let value = value(name), !value.isEmpty else {
            throw CLIError(code: "missing_option", message: "Option --\(name) requires a value.")
        }
        return value
    }

    public func requirePositional(_ index: Int, description: String) throws -> String {
        guard positionals.indices.contains(index) else {
            throw CLIError(code: "missing_argument", message: "Missing \(description).")
        }
        return positionals[index]
    }

    public func int(_ name: String, default defaultValue: Int? = nil) throws -> Int? {
        guard let value = value(name) else { return defaultValue }
        guard let parsed = Int(value) else {
            throw CLIError(code: "invalid_number", message: "Option --\(name) must be an integer.", details: ["value": value])
        }
        return parsed
    }

    public func double(_ name: String, default defaultValue: Double? = nil) throws -> Double? {
        guard let value = value(name) else { return defaultValue }
        guard let parsed = Double(value) else {
            throw CLIError(code: "invalid_number", message: "Option --\(name) must be a number.", details: ["value": value])
        }
        return parsed
    }
}

public struct DateInput: Equatable {
    public let date: Date
    public let isDateOnly: Bool
    public let timeZone: TimeZone?
    public let components: DateComponents
    public let source: String
}

public struct DateParser {
    public let timeZone: TimeZone
    public let now: Date

    public init(timeZone: TimeZone = .current, now: Date = Date()) {
        self.timeZone = timeZone
        self.now = now
    }

    public func parse(_ raw: String) throws -> DateInput {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            throw CLIError(code: "invalid_date", message: "Date cannot be empty.")
        }

        let lower = value.lowercased()
        if lower == "now" {
            return DateInput(date: now, isDateOnly: false, timeZone: timeZone,
                             components: timeComponents(now, includeTime: true), source: value)
        }

        let words = lower.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        if let first = words.first, ["today", "tomorrow", "yesterday"].contains(first) {
            let offset = first == "tomorrow" ? 1 : (first == "yesterday" ? -1 : 0)
            let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
            if words.count == 1 {
                return dateOnlyInput(day, source: value)
            }
            guard words.count == 2, let result = clockInput(words[1], on: day, source: value) else {
                throw CLIError(code: "invalid_date", message: "Expected a time such as 10:00 after \(first).")
            }
            return result
        }

        if firstWordIsNextWeekday(words) {
            let weekday = weekdayNumber(words[1])!
            let currentWeekday = calendar.component(.weekday, from: now)
            var delta = weekday - currentWeekday
            if delta <= 0 { delta += 7 }
            let day = calendar.date(byAdding: .day, value: delta, to: calendar.startOfDay(for: now))!
            if words.count == 2 {
                return dateOnlyInput(day, source: value)
            }
            guard words.count == 3, let result = clockInput(words[2], on: day, source: value) else {
                throw CLIError(code: "invalid_date", message: "Expected a time such as 15:30 after next \(words[1]).")
            }
            return result
        }

        if let parsed = parseISO(value) { return parsed }
        if let parsed = parseLocalDateTime(value) { return parsed }
        if let parsed = parseLocalDate(value) { return parsed }

        throw CLIError(code: "invalid_date", message: "Could not parse date '\(raw)'. Use ISO 8601, YYYY-MM-DD, today, tomorrow, or next weekday.")
    }

    public func dateOnlyInput(_ date: Date, source: String) -> DateInput {
        let day = calendar.startOfDay(for: date)
        return DateInput(date: day, isDateOnly: true, timeZone: nil,
                         components: timeComponents(day, includeTime: false), source: source)
    }

    public func clockInput(_ raw: String, on day: Date, source: String) -> DateInput? {
        let parts = raw.split(separator: ":").map(String.init)
        guard parts.count == 2 || parts.count == 3,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        let second = parts.count == 3 ? Int(parts[2]) ?? -1 : 0
        guard (0...59).contains(second) else { return nil }
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        components.hour = hour
        components.minute = minute
        components.second = second
        components.timeZone = timeZone
        guard let date = calendar.date(from: components) else { return nil }
        return DateInput(date: date, isDateOnly: false, timeZone: timeZone, components: components, source: source)
    }

    public func parseISO(_ value: String) -> DateInput? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) {
            return DateInput(date: date, isDateOnly: false, timeZone: offsetTimeZone(value) ?? timeZone,
                             components: timeComponents(date, includeTime: true), source: value)
        }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: value) {
            return DateInput(date: date, isDateOnly: false, timeZone: offsetTimeZone(value) ?? timeZone,
                             components: timeComponents(date, includeTime: true), source: value)
        }
        return nil
    }

    public func parseLocalDateTime(_ value: String) -> DateInput? {
        let patterns = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm"]
        for pattern in patterns {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = calendar
            formatter.timeZone = timeZone
            formatter.dateFormat = pattern
            if let date = formatter.date(from: value) {
                return DateInput(date: date, isDateOnly: false, timeZone: timeZone,
                                 components: timeComponents(date, includeTime: true), source: value)
            }
        }
        return nil
    }

    public func parseLocalDate(_ value: String) -> DateInput? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: value) else { return nil }
        return dateOnlyInput(date, source: value)
    }

    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = timeZone
        result.locale = Locale(identifier: "en_US_POSIX")
        return result
    }

    private func timeComponents(_ date: Date, includeTime: Bool) -> DateComponents {
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        if includeTime {
            let time = calendar.dateComponents([.hour, .minute, .second], from: date)
            components.hour = time.hour
            components.minute = time.minute
            components.second = time.second
            components.timeZone = timeZone
        }
        return components
    }

    private func firstWordIsNextWeekday(_ words: [String]) -> Bool {
        words.count >= 2 && words[0] == "next" && weekdayNumber(words[1]) != nil
    }

    private func weekdayNumber(_ value: String) -> Int? {
        switch value.lowercased() {
        case "sun", "sunday": return 1
        case "mon", "monday": return 2
        case "tue", "tues", "tuesday": return 3
        case "wed", "wednesday": return 4
        case "thu", "thur", "thurs", "thursday": return 5
        case "fri", "friday": return 6
        case "sat", "saturday": return 7
        default: return nil
        }
    }

    private func offsetTimeZone(_ value: String) -> TimeZone? {
        guard value.count >= 6 else { return nil }
        let suffix = String(value.suffix(6))
        guard suffix.first == "+" || suffix.first == "-",
              suffix[suffix.index(suffix.startIndex, offsetBy: 3)] == ":",
              let hours = Int(suffix.dropFirst().prefix(2)),
              let minutes = Int(suffix.suffix(2)) else { return nil }
        let seconds = (hours * 60 + minutes) * 60 * (suffix.first == "-" ? -1 : 1)
        return TimeZone(secondsFromGMT: seconds)
    }
}

public func formatISO(_ date: Date, timeZone: TimeZone = .current) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXXXX"
    return formatter.string(from: date)
}

public func formatDateComponents(_ components: DateComponents?, defaultTimeZone: TimeZone = .current) -> (value: String?, dateOnly: Bool, timeZone: String?) {
    guard let components else { return (nil, false, nil) }
    guard let year = components.year, let month = components.month, let day = components.day else {
        return (nil, false, nil)
    }
    let dateOnly = components.hour == nil && components.minute == nil && components.second == nil
    var calendar = Calendar(identifier: .gregorian)
    let zone = components.timeZone ?? defaultTimeZone
    calendar.timeZone = zone
    var dateComponents = DateComponents()
    dateComponents.year = year
    dateComponents.month = month
    dateComponents.day = day
    if !dateOnly {
        dateComponents.hour = components.hour ?? 0
        dateComponents.minute = components.minute ?? 0
        dateComponents.second = components.second ?? 0
        dateComponents.timeZone = zone
    }
    guard let date = calendar.date(from: dateComponents) else { return (nil, dateOnly, nil) }
    return (dateOnly ? String(format: "%04d-%02d-%02d", year, month, day) : formatISO(date, timeZone: zone), dateOnly, dateOnly ? nil : zone.identifier)
}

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

public struct RecurrenceDayInput: Equatable {
    public let dayOfWeek: Int
    public let weekNumber: Int

    public init(dayOfWeek: Int, weekNumber: Int = 0) {
        self.dayOfWeek = dayOfWeek
        self.weekNumber = weekNumber
    }
}

public struct RecurrenceSpec: Equatable {
    public let frequency: String
    public let interval: Int
    public let firstDayOfWeek: Int
    public let daysOfTheWeek: [RecurrenceDayInput]
    public let daysOfTheMonth: [Int]
    public let daysOfTheYear: [Int]
    public let weeksOfTheYear: [Int]
    public let monthsOfTheYear: [Int]
    public let setPositions: [Int]
    public let endDate: DateInput?
    public let occurrenceCount: Int?
}

public func recurrenceWeekdayValue(_ value: String) -> Int? {
    switch value.lowercased() {
    case "sun", "sunday": return 1
    case "mon", "monday": return 2
    case "tue", "tues", "tuesday": return 3
    case "wed", "wednesday": return 4
    case "thu", "thur", "thurs", "thursday": return 5
    case "fri", "friday": return 6
    case "sat", "saturday": return 7
    default: return nil
    }
}

public func parseRecurrenceSpec(_ raw: String, options: ParsedArguments, dateParser: DateParser) throws -> RecurrenceSpec {
    let normalized = raw.lowercased().replacingOccurrences(of: ",", with: " ")
    let tokens = normalized.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    var frequency: String?
    var interval = 1
    var days: [RecurrenceDayInput] = []
    var ordinal: Int?
    let ordinalValues = ["first": 1, "second": 2, "third": 3, "fourth": 4, "last": -1]

    for token in tokens {
        if let value = ordinalValues[token] { ordinal = value }
        if let weekday = recurrenceWeekdayValue(token) {
            days.append(RecurrenceDayInput(dayOfWeek: weekday, weekNumber: ordinal ?? 0))
            ordinal = nil
        }
        switch token {
        case "daily", "day", "days": if frequency == nil { frequency = "daily" }
        case "weekly", "week", "weeks": if frequency == nil { frequency = "weekly" }
        case "monthly", "month", "months": if frequency == nil { frequency = "monthly" }
        case "yearly", "annual", "annually", "year", "years": if frequency == nil { frequency = "yearly" }
        default: break
        }
    }

    if let everyIndex = tokens.firstIndex(of: "every"), everyIndex + 1 < tokens.count {
        let next = tokens[everyIndex + 1]
        if let number = Int(next), number > 0, everyIndex + 2 < tokens.count {
            interval = number
            let unit = tokens[everyIndex + 2]
            if ["day", "days"].contains(unit) { frequency = "daily" }
            if ["week", "weeks"].contains(unit) { frequency = "weekly" }
            if ["month", "months"].contains(unit) { frequency = "monthly" }
            if ["year", "years"].contains(unit) { frequency = "yearly" }
        } else if ["weekday", "weekdays"].contains(next) {
            frequency = "weekly"
            days = [2, 3, 4, 5, 6].map { RecurrenceDayInput(dayOfWeek: $0) }
        } else if recurrenceWeekdayValue(next) != nil {
            frequency = "weekly"
        }
    }

    if let explicit = options.value("repeat-frequency") { frequency = explicit.lowercased() }
    if let explicit = try options.int("repeat-interval") { interval = explicit }
    if let rawDays = options.value("repeat-days") {
        days = try rawDays.split(separator: ",").map { value in
            guard let weekday = recurrenceWeekdayValue(String(value).trimmingCharacters(in: .whitespaces)) else {
                throw CLIError(code: "invalid_recurrence", message: "Invalid weekday '\(value)' in --repeat-days.")
            }
            return RecurrenceDayInput(dayOfWeek: weekday)
        }
        if frequency == nil { frequency = "weekly" }
    }

    guard let frequency else {
        throw CLIError(code: "invalid_recurrence", message: "Could not determine recurrence frequency from '\(raw)'. Use daily, weekly, monthly, yearly, or every N units.")
    }
    guard ["daily", "weekly", "monthly", "yearly"].contains(frequency), interval > 0 else {
        throw CLIError(code: "invalid_recurrence", message: "Recurrence frequency and interval are invalid.")
    }

    let daysOfMonth = try parseOptionalIntegerList(options.value("repeat-days-of-month"), name: "repeat-days-of-month", range: -31...31, excludingZero: true)
    let months = try parseOptionalIntegerList(options.value("repeat-months"), name: "repeat-months", range: 1...12, excludingZero: false)
    let weeks = try parseOptionalIntegerList(options.value("repeat-weeks"), name: "repeat-weeks", range: -53...53, excludingZero: true)
    let daysOfYear = try parseOptionalIntegerList(options.value("repeat-days-of-year"), name: "repeat-days-of-year", range: -366...366, excludingZero: true)
    let positions = try parseOptionalIntegerList(options.value("repeat-set-positions"), name: "repeat-set-positions", range: -366...366, excludingZero: true)
    let firstDay = try options.int("repeat-first-day") ?? 0
    guard firstDay == 0 || (1...7).contains(firstDay) else {
        throw CLIError(code: "invalid_recurrence", message: "--repeat-first-day must be 0 or an integer from 1 to 7.")
    }

    let endDate = try options.value("repeat-until").map { try dateParser.parse($0) }
    let count = try options.int("repeat-count")
    if let count, count <= 0 { throw CLIError(code: "invalid_recurrence", message: "--repeat-count must be positive.") }
    if endDate != nil && count != nil { throw CLIError(code: "invalid_recurrence", message: "Use either --repeat-until or --repeat-count, not both.") }

    return RecurrenceSpec(frequency: frequency, interval: interval, firstDayOfWeek: firstDay,
                          daysOfTheWeek: days, daysOfTheMonth: daysOfMonth,
                          daysOfTheYear: daysOfYear, weeksOfTheYear: weeks,
                          monthsOfTheYear: months, setPositions: positions,
                          endDate: endDate, occurrenceCount: count)
}

private func parseOptionalIntegerList(_ raw: String?, name: String, range: ClosedRange<Int>, excludingZero: Bool) throws -> [Int] {
    guard let raw else { return [] }
    let values = try parseIntegerList(raw, name: name)
    guard values.allSatisfy({ range.contains($0) && (!excludingZero || $0 != 0) }) else {
        throw CLIError(code: "invalid_recurrence", message: "Values in --\(name) are outside the supported range.")
    }
    return values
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

public func parseIntegerList(_ raw: String, name: String) throws -> [Int] {
    guard !raw.isEmpty else { return [] }
    let values = raw.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    guard values.count == raw.split(separator: ",").count else {
        throw CLIError(code: "invalid_recurrence", message: "Option --\(name) must be a comma-separated integer list.")
    }
    return values
}
