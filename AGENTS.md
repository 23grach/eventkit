# Eventkit

The `apple` command is a Swift package. `Sources/AppleCore` is the library. `Sources/apple` is the `apple` executable, and `Sources/AppleCoreValidation` is the `apple-validation` executable. `Tests/AppleCoreTests` is the XCTest suite, included only when `CODEX_APPLE_USE_XCTEST=1`. `scripts/` installs and uninstalls the tool. `skills/apple-calendar` and `skills/apple-reminders` are the Codex skills. `Resources/Info.plist` is the app bundle metadata. The repo root also holds the README, LICENSE, CHANGELOG, and CI.

## Done

- `swift build` builds the package. `swift run apple-validation` runs the validation executable. CI (`.github/workflows/ci.yml`) runs both on the `xcode-27` runner, which has Swift 6.4 and the macOS 27 SDK.
- The package requires Swift 6.4 and macOS 27 (`Package.swift`). `macos-latest` is still macOS 26 with Swift 6.3, so it cannot build this package.

## Rules

- No comments in code, workflows, or issue templates. Names and structure explain the code; reasons go in the commit message.
- Keep a source file to one responsibility and under 400 lines. Store access, DTO mapping, writes, and EventKit errors live in separate files, and argument, date, recurrence, and field parsing do too.
- Do not change command behavior, JSON fields, or error codes when moving code.

## Commits

- A commit title is a short imperative under 65 characters, with no conventional-commit prefix (`feat:`, `fix:`, etc.) and no trailing period.
- A blank line follows, then one or two plain sentences on what changed in the code.
- Commits are authored as `23grach <76664052+23grach@users.noreply.github.com>` only.
- Commits and pull requests carry no co-author trailers and no AI, Claude, or bot credits.
- Pull request titles and descriptions follow the same format.
