import Foundation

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

public func parseIntegerList(_ raw: String, name: String) throws -> [Int] {
    guard !raw.isEmpty else { return [] }
    let values = raw.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    guard values.count == raw.split(separator: ",").count else {
        throw CLIError(code: "invalid_recurrence", message: "Option --\(name) must be a comma-separated integer list.")
    }
    return values
}
