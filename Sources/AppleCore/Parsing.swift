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
