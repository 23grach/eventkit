# Apple EventKit CLI

[Русская версия](README.ru.md)

`apple` is a macOS command-line tool for reading and changing Apple Calendar and Reminders through the public EventKit framework.

It is built for scripts, local automation, and Codex workflows. The repository also includes two Codex Skills that describe the CLI's commands, safe mutation rules, date handling, provider limits, and known version-specific behavior.

## What it can do

### Calendar

- list calendars and EventKit sources;
- read today, tomorrow, upcoming, and bounded date ranges;
- search events by title, notes, location, URL, calendar, or source;
- find conflicts and candidate free slots;
- create, update, move, and delete events;
- support timed and all-day events, durations, time zones, notes, URLs, locations, availability, alarms, and recurrence;
- create, update, and delete calendar containers when the provider allows it.

### Reminders

- list reminder lists and inspect list metadata;
- read all, today, overdue, upcoming, completed, incomplete, or list-scoped reminders;
- search reminder titles, notes, URLs, and list titles;
- create, update, move, complete, reopen, and delete reminders;
- support date-only and timed dates, notes, URLs, priorities, alarms, structured locations, and recurrence;
- create, update, and delete reminder-list containers when the provider allows it.

### Automation and agent support

- JSON-first output for scripts and agents;
- stable identifiers, bounded reads, explicit clear flags, and before/after mutation results;
- dry-run previews for supported event, reminder, and container mutations;
- ordered batch execution with per-operation results;
- conditional access, environment, and capability diagnostics;
- CLI-local defaults for a Calendar and a Reminders list.

## Requirements

- macOS 27 or newer;
- a Swift 6.4 toolchain for building from source;
- Calendar and/or Reminders access in macOS Privacy settings for the data you want to use.

The package uses Swift Package Manager and links only the public `EventKit`, `CoreLocation`, and Foundation frameworks. The current implementation is audited against `apple 1.0.0` and SDK 27.0.

## Install

Clone the repository and run the installer:

```bash
git clone https://github.com/23grach/apple-eventkit-cli.git
cd apple-eventkit-cli
./scripts/install.sh
```

The installer builds the Swift package, creates an ad-hoc-signed app under `~/Library/Application Support/AppleEventKitCLI/`, and installs the `apple` launcher at `~/.local/bin/apple`. Ensure `~/.local/bin` is on your `PATH`, then verify:

```bash
apple --version
```

To install the bundled Codex Skills as well, use the install script's optional Skills mode:

```bash
./scripts/install.sh --with-skills
```

This mode stops if either Skill already exists, so it cannot silently replace local changes. `--replace-skills` replaces only copies marked as managed by this project; unrecognized folders are preserved.

The Skills are also available in the repository at [skills/apple-calendar](skills/apple-calendar/) and [skills/apple-reminders](skills/apple-reminders/).

They are optional. The CLI works without them; they provide the operating instructions that let Codex use the CLI consistently and safely.

If you use a global `AGENTS.md`, this compact rule makes the routing explicit:

```md
# Apple Calendar & Reminders

For Calendar work, use `$apple-calendar`. For Reminders work, use `$apple-reminders`. If a task touches both, use both skills.
```

## Quick start

On the first run, request access only if macOS has not granted it yet:

```bash
apple setup --json
```

Read the current access state:

```bash
apple status --json
```

List calendars and reminder lists:

```bash
apple calendar calendars --json
apple reminders lists --json
```

Create a timed event and a reminder:

```bash
apple calendar add \
  --title "Design review" \
  --start "tomorrow 14:00" \
  --duration 60 \
  --json

apple reminders add \
  --title "Review profile" \
  --due "tomorrow 10:00" \
  --priority high \
  --json
```

Use date-only input for an all-day event. For a single day, omit `--end`:

```bash
apple calendar add \
  --title "Company holiday" \
  --start 2026-09-14 \
  --all-day \
  --json
```

Read or finish an item by its stable ID:

```bash
apple calendar get EVENT_ID --json
apple reminders get REMINDER_ID --json
apple reminders complete REMINDER_ID --json
```

Set CLI defaults with the positional configuration syntax used by version 1.0.0:

```bash
apple config set default-calendar CALENDAR_ID --json
apple config set default-reminder-list LIST_ID --json
apple config get --json
```

Use IDs from `calendar calendars --json` and `reminders lists --json`. Validate that the selected destination reports `allowsContentModifications: true` before using it for writes.

## JSON contract

Add `--json` to commands used by scripts or agents. A successful command writes a JSON object to stdout:

```json
{
  "ok": true,
  "result": {}
}
```

Failures are written to stderr, return exit status `1`, and use a stable error code:

```json
{
  "ok": false,
  "error": {
    "code": "event_not_found",
    "message": "..."
  }
}
```

Use the structured result and error code instead of parsing human-readable text.

## How the pieces fit

```text
your script or Codex
        │
        ▼
     apple CLI
        │ parses arguments, validates input, returns JSON
        ▼
    AppleCore
        │ EventKit access, date parsing, models, config, capabilities
        ▼
 public EventKit
        │
        ▼
 Calendar and Reminders accounts configured on macOS
```

The two Skills sit beside the executable:

```text
skills/apple-calendar/SKILL.md   → Calendar commands and workflows
skills/apple-reminders/SKILL.md  → Reminders commands and workflows
```

Skills are instruction packages for Codex, not runtime plugins. `apple` remains the only component that reads or changes Calendar and Reminders.

## Safety model

The CLI and Skills are designed for predictable local mutations:

1. Find the item in a bounded read.
2. Resolve a stable event or reminder ID. Ambiguous names are rejected.
3. Fetch the complete item before an update.
4. Change only fields supplied by the caller. Omitted fields stay unchanged.
5. Use explicit `--clear-*` flags when a value should be removed.
6. Fetch the persisted item after an update and verify the requested fields.

Deletion requires explicit user intent. Completing a Reminder is a state change, not deletion. Calendar recurrence updates and deletes require an explicit `--scope this` or `--scope future`.

Important operational details:

- dry-run IDs are proposals and must never be reused for a later mutation;
- `--dry-run` is not a universal guard: `setup`, `config`, `capabilities`, and the outer `batch` command still have side effects or execute nested operations;
- put `--dry-run` inside every mutating operation in a batch;
- batch execution is not transactional and continues after a failed operation;
- deleting a Calendar or Reminders container can remove its contents and provider-side data; the CLI requires an exact stable ID and `--confirm-delete` for the real deletion;
- if a write reports an error but may have succeeded, read the item before retrying.

The project never uses Calendar.app, Reminders.app, GUI automation, screenshots, AppleScript, JXA, browser automation, direct database access, private frameworks, or the deprecated CalendarStore API.

## Known limits

EventKit and the account provider remain the source of truth. Some public fields are read-only or provider-dependent:

- attendee and organizer metadata can be read but not safely changed;
- structured locations, availability, and geofence alarms may be rejected by a provider;
- procedure alarms are unsupported on macOS;
- Reminders tags, subtasks, sections, groups, Smart Lists, collaboration assignment, grocery metadata, flags, and attachments are not exposed through the public EventKit API used here;
- recurring Reminders require a due date;
- a Calendar event can receive a provider default alarm even when no alarm was requested, so a saved event must be fetched and checked;
- all-day EventKit end dates use an exclusive boundary, and unsaved dry-run values are not persisted truth;
- an ISO offset alone does not reliably preserve timezone metadata in version 1.0.0; pass an IANA `--timezone` and verify the saved item;
- multi-day free-slot results can be unreliable when an all-day event is present; inspect one-day results before relying on them;
- `setup` removes its uniquely named permission probes on success and ordinary errors, but a forced process termination or provider cleanup failure can leave one behind for manual removal;
- the built-in help is intentionally small and does not expose every implemented command. The bundled Skill references contain the audited command and option details.

If a capability is unsupported, the CLI reports it. It does not encode the missing feature in a title, Notes field, URL, or another unrelated field.

## Privacy

The CLI reads and changes the local EventKit store through Apple's public APIs. It does not require a project server and the repository contains no data-collection service. macOS may sync the items through iCloud or another account configured on the machine according to that account's settings.

`apple setup` can request Calendar and Reminders permissions and writes local configuration under `~/Library/Application Support/AppleEventKitCLI/`. The `capabilities` command writes its cache there as well. Review the command before granting access, and inspect `apple status --json` or `apple doctor --json` when diagnosing access problems.

## Development and validation

Build the package:

```bash
swift build
```

Run the deterministic validation executable:

```bash
swift run apple-validation
```

In an environment with the full XCTest framework, run the test suite:

```bash
CODEX_APPLE_USE_XCTEST=1 swift test
```

The validation executable checks date parsing, durations, priorities, URL validation, recurrence, alarm parsing, JSON/error encoding, configuration round trips, and capability metadata. EventKit integration tests require a macOS environment with the relevant permissions and configured data.

## License

MIT. See [LICENSE](LICENSE).

## Disclaimer

This is an unofficial community project. Apple, macOS, Calendar, and Reminders are trademarks of Apple Inc. This project is not affiliated with or endorsed by Apple Inc.

Codex and OpenAI are trademarks or product names of their respective owners. The included Skills are community instructions for Codex and are not affiliated with or endorsed by OpenAI.
