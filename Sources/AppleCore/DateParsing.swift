import Foundation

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
