import Foundation
import AppleCore
import Darwin

@main
struct AppleMain {
    static func main() {
        _ = umask(0o077)
        let rawArguments = Array(CommandLine.arguments.dropFirst())
        let wantsJSON = rawArguments.contains("--json") || rawArguments.contains(where: { $0.hasPrefix("--json=") })
        do {
            let runner = try CommandRunner()
            let result = try runner.execute(rawArguments)
            if wantsJSON {
                try write(jsonData(result.json))
            } else {
                try write(Data(result.human.utf8))
                try write(Data("\n".utf8))
            }
        } catch {
            let cliError = error as? CLIError ?? CLIError(code: "operation_failed", message: error.localizedDescription)
            if wantsJSON {
                let value = JSONValue.object(["ok": .bool(false), "error": (try? JSONValue.from(cliError)) ?? .object(["code": .string(cliError.code), "message": .string(cliError.message)])])
                try? writeError(jsonData(value) + Data("\n".utf8))
            } else {
                try? writeError(Data("Error [\(cliError.code)]: \(cliError.message)\n".utf8))
            }
            exit(1)
        }
    }

    private static func write(_ data: Data) throws {
        FileHandle.standardOutput.write(data)
    }

    private static func writeError(_ data: Data) throws {
        FileHandle.standardError.write(data)
    }
}
