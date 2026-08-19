# Contributing

Contributions are welcome. Keep changes focused, document user-visible
behavior, and preserve the CLI's JSON output and safety rules.

## Requirements

- macOS 27 or later
- Swift 6.4
- Swift Package Manager

The project uses Apple's public EventKit and Core Location APIs. Do not add
private API usage, GUI automation, AppleScript or JXA, direct Calendar or
Reminders database access, CalendarStore access, or browser automation.

## Before opening a pull request

Build the package and run the deterministic validation executable:

```bash
swift build
swift run apple-validation
```

If you have a full XCTest environment, you can also run the unit suite:

```bash
CODEX_APPLE_USE_XCTEST=1 swift test
```

Keep EventKit write tests opt-in. The integration probe requires explicit
permission and the `CODEX_APPLE_RUN_E2E=1` environment variable; do not make
it part of the default validation path or run it against personal data.

Explain the change, the commands you ran, and any platform or provider
limitation in the pull request. Do not include personal Calendar or Reminders
JSON, identifiers, notes, locations, invitee data, configuration, or
diagnostic output.
