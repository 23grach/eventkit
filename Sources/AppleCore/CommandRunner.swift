import Foundation
import CoreGraphics
import CoreLocation
@preconcurrency import EventKit

public final class CommandRunner {
    public let baseService: EventKitService
    public let config: ConfigStore

    public init(service: EventKitService? = nil, config: ConfigStore? = nil) throws {
        self.baseService = service ?? EventKitService()
        self.config = try config ?? ConfigStore()
    }

    public func execute(_ rawArguments: [String]) throws -> CommandResult {
        let args = try ParsedArguments(rawArguments)
        if args.has("version") || args.positionals.first == "--version" {
            return success(.object(["version": .string(AppleCLIInfo.version), "sdk": .string(AppleCLIInfo.sdkVersion)]), human: "apple \(AppleCLIInfo.version) (SDK \(AppleCLIInfo.sdkVersion))")
        }
        if args.has("help") || args.positionals.isEmpty {
            return success(.object(["help": .string(helpText(for: args.positionals))]), human: helpText(for: args.positionals))
        }

        switch args.positionals[0].lowercased() {
        case "setup": return try setup(args)
        case "status": return try status(args)
        case "doctor": return try doctor(args)
        case "capabilities": return try capabilities(args)
        case "config": return try configCommand(args)
        case "calendar": return try calendarCommand(args)
        case "reminders": return try remindersCommand(args)
        case "batch": return try batchCommand(args)
        default:
            throw CLIError(code: "unknown_command", message: "Unknown command '\(args.positionals[0])'. Use apple --help.")
        }
    }

    private func setup(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "timezone", "probe"])
        let service = try service(for: args)
        var requested: [String: JSONValue] = [:]
        var requestErrors: [String: JSONValue] = [:]

        for kind in [EntityKind.calendar, .reminders] {
            let current = service.authorizationStatus(for: kind)
            if current == .fullAccess { continue }
            do {
                requested[kind.rawValue] = .bool(try service.requestFullAccess(for: kind))
            } catch {
                let cli = mapEventKitError(error, fallbackCode: "permission_request_failed")
                requestErrors[kind.rawValue] = try JSONValue.from(cli)
            }
        }

        var calendarProbe: PermissionProbeDTO?
        var reminderProbe: PermissionProbeDTO?
        if service.authorizationStatus(for: .calendar) == .fullAccess {
            calendarProbe = service.writeProbe(for: .calendar)
            try config.setProbe(calendarProbe!, for: .calendar)
        }
        if service.authorizationStatus(for: .reminders) == .fullAccess {
            reminderProbe = service.writeProbe(for: .reminders)
            try config.setProbe(reminderProbe!, for: .reminders)
        }
        if config.value.defaultCalendar == nil,
           let calendar = service.defaultCalendar(for: .calendar),
           calendar.allowsContentModifications {
            try config.setDefaultCalendar(calendar.calendarIdentifier)
        }
        if config.value.defaultReminderList == nil,
           let list = service.defaultCalendar(for: .reminders),
           list.allowsContentModifications {
            try config.setDefaultReminderList(list.calendarIdentifier)
        }

        let calendarStatus = service.entityStatus(for: .calendar, probe: calendarProbe ?? config.value.lastCalendarWriteProbe)
        let reminderStatus = service.entityStatus(for: .reminders, probe: reminderProbe ?? config.value.lastReminderWriteProbe)
        var object: [String: JSONValue] = [
            "requested": .object(requested),
            "calendar": try JSONValue.from(calendarStatus),
            "reminders": try JSONValue.from(reminderStatus)
        ]
        if !requestErrors.isEmpty { object["requestErrors"] = .object(requestErrors) }
        let human = "Calendar: \(calendarStatus.authorization), read=\(calendarStatus.readable), write=\(calendarStatus.writable)\nReminders: \(reminderStatus.authorization), read=\(reminderStatus.readable), write=\(reminderStatus.writable)"
        return success(.object(object), human: human)
    }

    private func status(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "timezone"])
        let service = try service(for: args)
        let calendar = service.entityStatus(for: .calendar, probe: config.value.lastCalendarWriteProbe)
        let reminders = service.entityStatus(for: .reminders, probe: config.value.lastReminderWriteProbe)
        let value = StatusDTO(calendar: calendar, reminders: reminders)
        let human = "Calendar: \(calendar.authorization), read=\(calendar.readable), write=\(calendar.writable)\nReminders: \(reminders.authorization), read=\(reminders.readable), write=\(reminders.writable)"
        return success(try JSONValue.from(value), human: human)
    }

    private func doctor(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "timezone"])
        let service = try service(for: args)
        let calendarStatus = service.entityStatus(for: .calendar, probe: config.value.lastCalendarWriteProbe)
        let reminderStatus = service.entityStatus(for: .reminders, probe: config.value.lastReminderWriteProbe)
        let doctor = DoctorDTO(
            macOSVersion: processOutput("/usr/bin/sw_vers", arguments: ["-productVersion"]) ?? "unknown",
            macOSBuild: processOutput("/usr/bin/sw_vers", arguments: ["-buildVersion"]) ?? "unknown",
            sdkVersion: AppleCLIInfo.sdkVersion,
            binaryVersion: AppleCLIInfo.version,
            architecture: runtimeArchitecture(),
            executablePath: CommandLine.arguments.first ?? ApplePaths.executable.path,
            supportDirectory: ApplePaths.supportDirectory.path,
            pathContainsExecutableDirectory: pathContainsLocalBin(),
            configExists: FileManager.default.fileExists(atPath: ApplePaths.configFile.path),
            capabilityCacheExists: FileManager.default.fileExists(atPath: ApplePaths.capabilitiesFile.path),
            calendar: calendarStatus,
            reminders: reminderStatus,
            defaultCalendar: service.defaultCalendar(for: .calendar).map { service.calendarDTO($0, isDefault: true) },
            defaultReminderList: service.defaultCalendar(for: .reminders).map { service.reminderListDTO($0, isDefault: true) }
        )
        let human = "macOS \(doctor.macOSVersion) (\(doctor.macOSBuild)); SDK \(doctor.sdkVersion); binary \(doctor.binaryVersion)\nCalendar: \(calendarStatus.authorization), read=\(calendarStatus.readable), write=\(calendarStatus.writable)\nReminders: \(reminderStatus.authorization), read=\(reminderStatus.readable), write=\(reminderStatus.writable)"
        return success(try JSONValue.from(doctor), human: human)
    }

    private func capabilities(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help"])
        let domain = args.positionals.count > 1 ? args.positionals[1] : nil
        if let domain, !["calendar", "reminders"].contains(domain.lowercased()) {
            throw CLIError(code: "invalid_argument", message: "Capabilities domain must be calendar or reminders.")
        }
        let all = CapabilityCatalog.document()
        let document = CapabilityDocumentDTO(platform: all.platform, sdk: all.sdk, architecture: all.architecture,
                                             auditedAt: all.auditedAt, frameworks: all.frameworks,
                                             capabilities: CapabilityCatalog.entriesFor(domain: domain))
        try writeCapabilityCache(document)
        let human = document.capabilities.map { "\($0.domain).\($0.feature): read=\($0.read), write=\($0.write) [\($0.status)]" }.joined(separator: "\n")
        return success(try JSONValue.from(document), human: human)
    }

    private func configCommand(_ args: ParsedArguments) throws -> CommandResult {
        let subcommand = args.positionals.count > 1 ? args.positionals[1].lowercased() : "get"
        switch subcommand {
        case "get":
            try checkOptions(args, allowed: ["json", "help"])
            return success(try JSONValue.from(config.dto()), human: configHumanText())
        case "set":
            try checkOptions(args, allowed: ["json", "help"])
            let key = try args.requirePositional(2, description: "configuration key")
            let token = try args.requirePositional(3, description: "configuration value")
            let service = try service(for: args)
            switch key {
            case "default-calendar":
                let calendar = try service.resolveCalendar(token, for: .calendar)
                try config.setDefaultCalendar(calendar.calendarIdentifier)
                return success(try JSONValue.from(config.dto()), human: "Default calendar set to \(calendar.title) [\(calendar.calendarIdentifier)].")
            case "default-reminder-list":
                let list = try service.resolveCalendar(token, for: .reminders)
                try config.setDefaultReminderList(list.calendarIdentifier)
                return success(try JSONValue.from(config.dto()), human: "Default reminder list set to \(list.title) [\(list.calendarIdentifier)].")
            default:
                throw CLIError(code: "invalid_argument", message: "Unknown configuration key '\(key)'.")
            }
        case "unset":
            try checkOptions(args, allowed: ["json", "help"])
            let key = try args.requirePositional(2, description: "configuration key")
            switch key {
            case "default-calendar": try config.setDefaultCalendar(nil)
            case "default-reminder-list": try config.setDefaultReminderList(nil)
            default: throw CLIError(code: "invalid_argument", message: "Unknown configuration key '\(key)'.")
            }
            return success(try JSONValue.from(config.dto()), human: "Configuration updated.")
        default:
            throw CLIError(code: "unknown_command", message: "Unknown config command '\(subcommand)'. Use apple config get, set, or unset.")
        }
    }

    private func batchCommand(_ args: ParsedArguments) throws -> CommandResult {
        try checkOptions(args, allowed: ["json", "help", "input", "stdin"])
        let data: Data
        if args.has("stdin") {
            data = FileHandle.standardInput.readDataToEndOfFile()
        } else if let path = args.value("input") {
            do { data = try Data(contentsOf: URL(fileURLWithPath: path)) }
            catch { throw CLIError(code: "input_read_failed", message: "Could not read batch input '\(path)'.") }
        } else {
            throw CLIError(code: "missing_option", message: "Batch input requires --input <path> or --stdin.")
        }

        let raw = try JSONSerialization.jsonObject(with: data)
        let operationValues: [[String: Any]]
        if let array = raw as? [[String: Any]] {
            operationValues = array
        } else if let object = raw as? [String: Any], let array = object["operations"] as? [[String: Any]] {
            operationValues = array
        } else {
            throw CLIError(code: "invalid_batch", message: "Batch input must be an array or an object with an operations array.")
        }

        var results: [BatchOperationDTO] = []
        for (index, operation) in operationValues.enumerated() {
            guard let rawArgs = operation["args"] as? [String] else {
                let error = CLIError(code: "invalid_batch_operation", message: "Batch operation \(index) must contain an args array of strings.")
                results.append(BatchOperationDTO(index: index, ok: false, result: nil, error: error))
                continue
            }
            do {
                let result = try execute(rawArgs)
                results.append(BatchOperationDTO(index: index, ok: true, result: result.json, error: nil))
            } catch {
                let cli = error as? CLIError ?? CLIError(code: "operation_failed", message: error.localizedDescription)
                results.append(BatchOperationDTO(index: index, ok: false, result: nil, error: cli))
            }
        }
        let succeeded = results.filter(\.ok).count
        let batch = BatchDTO(operations: results, succeeded: succeeded, failed: results.count - succeeded)
        return success(try JSONValue.from(batch), human: "Batch complete: \(batch.succeeded) succeeded, \(batch.failed) failed.")
    }

    func service(for args: ParsedArguments) throws -> EventKitService {
        EventKitService(store: baseService.store, timeZone: try requestedTimeZone(args))
    }

    func requestedTimeZone(_ args: ParsedArguments) throws -> TimeZone {
        guard let value = args.value("timezone") else { return .current }
        guard let timeZone = TimeZone(identifier: value) else {
            throw CLIError(code: "invalid_timezone", message: "Unknown timezone '\(value)'.")
        }
        return timeZone
    }

    func dateParser(for args: ParsedArguments) throws -> DateParser {
        DateParser(timeZone: try requestedTimeZone(args))
    }

    func success(_ value: JSONValue, human: String) -> CommandResult {
        let object: JSONValue
        if case .object(let payload) = value {
            object = .object(["ok": .bool(true), "result": .object(payload)])
        } else {
            object = .object(["ok": .bool(true), "result": value])
        }
        return CommandResult(json: object, human: human)
    }

    func checkOptions(_ args: ParsedArguments, allowed: Set<String>) throws {
        let common: Set<String> = ["json", "dry-run", "help", "version", "timezone"]
        let known = common.union(allowed)
        let unknown = Set(args.options.keys).union(args.flags).subtracting(known)
        guard unknown.isEmpty else {
            throw CLIError(code: "invalid_option", message: "Unknown option(s): \(unknown.sorted().map { "--\($0)" }.joined(separator: ", ")).")
        }
    }

    private func writeCapabilityCache(_ document: CapabilityDocumentDTO) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try AppleFileSecurity.ensurePrivateDirectory(ApplePaths.supportDirectory)
            if try AppleFileSecurity.regularFileExists(ApplePaths.capabilitiesFile) {
                try AppleFileSecurity.protectFile(ApplePaths.capabilitiesFile)
            }
            try encoder.encode(document).write(to: ApplePaths.capabilitiesFile, options: .atomic)
            try AppleFileSecurity.protectFile(ApplePaths.capabilitiesFile)
        } catch {
            throw CLIError(code: "capabilities_write_failed", message: "Could not write capabilities at \(ApplePaths.capabilitiesFile.path).", details: ["reason": error.localizedDescription])
        }
    }

    private func configHumanText() -> String {
        "default-calendar=\(config.value.defaultCalendar ?? "<unset>")\ndefault-reminder-list=\(config.value.defaultReminderList ?? "<unset>")"
    }

    private func pathContainsLocalBin() -> Bool {
        let localBin = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path
        return (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").contains { String($0) == localBin }
    }

    private func processOutput(_ executable: String, arguments: [String]) -> String? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = Pipe()
        do { try process.run(); process.waitUntilExit() }
        catch { return nil }
        guard process.terminationStatus == 0 else { return nil }
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public func jsonData(_ value: JSONValue, pretty: Bool = true) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
    return try encoder.encode(value)
}

public func helpText(for positionals: [String]) -> String {
    let command = positionals.dropFirst().first
    switch positionals.first?.lowercased() {
    case "calendar" where command == "add":
        return "Examples:\n  apple calendar add --title \"Design review\" --start \"tomorrow 14:00\" --duration 60 --calendar Work\n  apple calendar add --title \"Vacation\" --start 2026-09-14 --end 2026-09-20 --all-day\n\nOptions: --title --calendar --start --end --duration --all-day --timezone --notes --url --location --latitude --longitude --availability --alarm --repeat --dry-run --json"
    case "reminders" where command == "add":
        return "Examples:\n  apple reminders add --title \"Review profile\" --list Work --due \"tomorrow 10:00\" --priority high\n  apple reminders add --title \"Weekly review\" --list Work --due \"next monday 10:00\" --repeat \"every monday\"\n\nOptions: --title --list --notes --url --priority --start --due --alarm --repeat --clear-* --dry-run --json"
    case "calendar":
        return "Examples:\n  apple calendar today --json\n  apple calendar list --from tomorrow --to \"tomorrow 18:00\"\n  apple calendar search \"design review\" --from today --to 2026-12-31\n  apple calendar free-slots --date tomorrow --duration 90 --working-hours 10:00-18:00\n\nCommands: calendars, calendar, sources, today, tomorrow, upcoming, list, get, search, add, update, delete, conflicts, free-slots"
    case "reminders":
        return "Examples:\n  apple reminders overdue --json\n  apple reminders add --title \"Review profile\" --list Work --due tomorrow\n  apple reminders complete <id>\n\nCommands: lists, list-info, all, today, overdue, upcoming, completed, incomplete, list, get, search, add, update, complete, reopen, delete"
    default:
        return "Examples:\n  apple status --json\n  apple calendar tomorrow --json\n  apple reminders overdue --json\n  apple calendar add --title \"Design review\" --start \"tomorrow 14:00\" --duration 60 --calendar Work\n  apple reminders add --title \"Review profile\" --list Work --due \"tomorrow 10:00\"\n\nCommands: setup, status, doctor, capabilities, config, calendar, reminders, batch, --version, --help\nMutations support --dry-run; reads support --json."
    }
}
