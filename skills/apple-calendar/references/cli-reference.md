# Apple Calendar CLI reference

This reference covers the installed `apple 1.0.0` binary built against macOS SDK 27.0. The implementation uses public EventKit APIs.

## Executable and output

Use `apple` from `PATH`, with `~/.local/bin/apple` as the fallback.

- Add `--json` for stable output.
- Success is written to stdout as `{ "ok": true, "result": ... }`.
- Failure is written to stderr, exits with status 1, and uses `{ "ok": false, "error": { "code", "message", "details" } }`.
- Event, calendar-container, reminder, and reminder-list mutations implement `--dry-run` and return `before`, `after`, `action`, and `dryRun`.
- A dry-run event can already contain generated-looking IDs. Those IDs are not persisted.
- `--dry-run` is not a universal global guard. `setup`, `config`, `capabilities`, and `batch` ignore it even though the parser accepts it.
- Options accept `--name value` or `--name=value`. Repeated options are retained where supported. A standalone `--` ends option parsing.

The built-in help omits commands and flags. Use this reference and the repository source when exact behavior matters:

```text
Sources/AppleCore/
```

## Diagnostics and configuration

| Purpose | Command | Effect |
| --- | --- | --- |
| Current access | `apple status --json` | Reports Calendar and Reminders authorization and stored write probes. |
| Detailed environment | `apple doctor --json` | Reports versions, paths, access, system defaults, and cache state. |
| Request access | `apple setup --json` | Requests access, creates short-lived probes with best-effort cleanup, stores probe results, and may set writable CLI defaults when none exist. |
| Calendar capability matrix | `apple capabilities calendar --json` | Returns capabilities and rewrites `capabilities.json`. |
| CLI defaults | `apple config get --json` | Reads the CLI-specific defaults. |
| Set default Calendar | `apple config set default-calendar CALENDAR_ID` | Stores a resolved Calendar ID. |
| Clear default Calendar | `apple config unset default-calendar` | Clears only the CLI default. |

The older forms `config set --calendar` and `config unset --calendar` are invalid in version 1.0.0. CLI defaults do not change the system Calendar default.

Destination resolution for event creation is:

1. explicit `--calendar`;
2. CLI `default-calendar`;
3. writable system EventKit default;
4. `calendar_required` error.

## Calendar and source reads

| Command | Inputs | Result |
| --- | --- | --- |
| `apple calendar calendars --json` | none | All event calendars and their stable IDs, source, color, mutability, subscription state, and supported availability. |
| `apple calendar calendar ID_OR_NAME --json` | exact ID or one unique name | One calendar. |
| `apple calendar sources --json` | none | EventKit sources, IDs, types, delegate state, and container counts. |

Names resolve by exact stable ID first, then a unique exact name, then a unique case- and diacritic-insensitive name. Ambiguous names return candidate IDs. Use IDs for mutations and repeatable work.

## Event reads

| Command | Supported options | Behavior |
| --- | --- | --- |
| `apple calendar today` | `--calendar`, `--include-all-day`, `--exclude-all-day`, `--limit`, `--json` | Current calendar day. |
| `apple calendar tomorrow` | same as `today` | Next calendar day. |
| `apple calendar upcoming` | read options plus `--days N` | From now through N days; default 7; N must be positive. |
| `apple calendar list` | read options plus `--from`, `--to` | Defaults to today. With only `--from`, uses seven days. Date-only `--to` includes that day. |
| `apple calendar get EVENT_ID` | `--json` | One event by stable ID or unique external ID. |
| `apple calendar search QUERY` | `--calendar`, `--from`, `--to`, all-day filters, `--limit`, `--json` | Searches title, Notes, plain location, URL, calendar title, and source title. |

Search defaults to about one year before now through two years after now. It rejects a range longer than four years. Search does not inspect attendees, organizer, or structured-location title.

`--exclude-all-day` removes all-day events. `--include-all-day` does not change the default, which already includes them. Using both flags is invalid. A negative `--limit` is invalid.

## Scheduling helpers

### Conflicts

```text
apple calendar conflicts --start DATE (--end DATE | --duration DURATION) [--calendar ID] [all-day filters] [--limit N] --json
```

The interval must end after it starts. Do not pass both `--end` and `--duration`; version 1.0.0 silently favors `--end` for this command.

### Free slots

```text
apple calendar free-slots (--date DATE | --from DATE --to DATE) --duration DURATION [--working-hours HH:MM-HH:MM] [--calendar ID] --json
```

Working hours default to `09:00-17:00`. Events marked `free` do not block slots. When `--date` is present, version 1.0.0 ignores `--from` and `--to`; use one range mode only.

Multi-day free-slot results are unreliable when any all-day event is present in version 1.0.0: the helper can apply that all-day event to every day in the queried range. Prefer one-day `--date` queries and inspect that day's events before treating a slot as free.

## Event creation

```text
apple calendar add --title TITLE --start DATE (--end DATE | --duration DURATION) [EVENT_OPTIONS] --json
```

Always supply `--start`. A dry-run can appear successful without start/end, but a real EventKit save cannot create a valid event without dates. `--end` and `--duration` are mutually exclusive.

Event options:

- destination and dates: `--calendar`, `--start`, `--end`, `--duration`, `--all-day`, `--timed`, `--timezone`;
- content: `--title`, `--notes`, `--notes-stdin`, `--url`;
- place: `--location`, `--latitude`, `--longitude`;
- status-like data: `--availability`;
- alerts: repeatable `--alarm`, repeatable `--add-alarm`, `--alarm-sound`, `--alarm-email`, and location-alarm options;
- recurrence: `--repeat` and the detail flags listed below;
- control: `--dry-run`, `--json`.

`--notes-stdin` reads all stdin and takes precedence over `--notes`. On update, do not combine either Notes input with `--clear-notes`.

Availability accepts `busy`, `free`, `tentative`, or `unavailable` when the destination supports it. A read value of `notSupported` cannot be written.

Plain `--location` sets the plain location. Coordinates require both `--latitude` and `--longitude` and create a structured location. A provider can reject structured locations.

## Event update

```text
apple calendar update EVENT_ID [EVENT_OPTIONS] [--scope this|future] [CLEAR_OPTION] --json
```

Update fetches the event, captures `before`, changes supplied fields, saves, refetches, and returns persisted `after`. Omitted fields stay unchanged.

Clear options are:

- `--clear-notes`;
- `--clear-url`;
- `--clear-location`;
- `--clear-alarms`;
- `--clear-recurrence`.

Do not combine a clear option with replacement input for the same field. The CLI does not reject every conflicting location form. Replacing plain location with structured location, or the reverse, requires two verified updates: clear the old location representation, then set the new one.

For a recurring event, always pass an explicit scope:

- `this` or `this-event`: this occurrence;
- `future` or `future-events`: this occurrence and future occurrences.

The CLI defaults to `this` when scope is omitted, but the skill must not rely on that default for recurring changes.

## Event deletion

```text
apple calendar delete EVENT_ID --scope this|future [--dry-run] --json
```

The command returns `before` and `after: null`; it does not perform a post-delete read. Verify the intended occurrence separately. Stable event IDs can behave differently across detached or future occurrences, so use a bounded range and occurrence date when needed.

## Calendar-container mutation

These implemented commands are missing from `apple calendar --help`:

```text
apple calendar container-add --title TITLE --source SOURCE_ID [--entity events|reminders] [--color RRGGBB] [--dry-run] --json
apple calendar container-update CALENDAR_ID [--entity events|reminders] [--title TITLE] [--color RRGGBB] [--dry-run] --json
apple calendar container-delete CALENDAR_ID [--entity events|reminders] [--dry-run] [--confirm-delete] --json
```

Aliases are `calendar-add`, `calendar-update`, and `calendar-delete`. `--entity events` is the default. Source and provider rules decide whether a container can be created, changed, or removed. Real container deletion requires the exact stable ID and `--confirm-delete`; names are rejected. Use explicit user intent and verify separately.

Use `$apple-reminders` for reminder-list work even though the implementation exposes list-container mutation under `apple calendar` with `--entity reminders`.

## Date, time, and duration grammar

Accepted date input:

- ISO 8601 with an offset, with optional fractional seconds;
- `YYYY-MM-DD`;
- `YYYY-MM-DD HH:mm[:ss]`;
- `YYYY-MM-DDTHH:mm[:ss]`;
- `now`;
- `today`, `tomorrow`, or `yesterday`, with optional time;
- `next monday` through `next sunday`, with optional time; English short weekday names work.

`--timezone` accepts an IANA timezone such as `Europe/Moscow`. Pass it whenever the user's timezone is known. An ISO offset alone does not reliably preserve event timezone metadata in version 1.0.0. Fetch the persisted event and compare its absolute instant, wall time, and timezone. Around daylight-saving boundaries, prefer explicit ISO values plus `--timezone` because some day helpers also have timezone gaps.

A bare duration is minutes. Unit forms accept `s`, `m`, `h`, and `d`, including compound values such as `1h30m`. Duration must be positive.

### Timed events

- Preserve the exact requested time and timezone.
- `--all-day` and `--timed` are mutually exclusive.
- A timed update with date-only start is invalid unless the update explicitly converts the event to all-day.
- Changing start without end or duration preserves the prior duration.

### All-day events

- Use date-only values and explicit `--all-day`.
- For one day, pass only `--start`; never invent `--end`.
- For an explicit multi-day range, pass the user's date-only `--start` and `--end`.
- Do not use duration for all-day work. EventKit normalization of unsaved all-day values in version 1.0.0 makes dry-run `end` and `durationSeconds` unreliable as persisted proof.
- After the real save, fetch the event and verify the displayed span from `allDay`, `start`, and `end`. If it differs, report it before any corrective mutation.

## Alerts

Accepted triggers:

- relative offsets such as `-15m`, `+1h`, `2d`, with units `s`, `m`, `h`, `d`;
- `absolute:DATE`;
- any accepted date string, treated as an absolute trigger.

Modes:

- `--alarm VALUE` replaces the current alarm set;
- `--add-alarm VALUE` appends;
- `--clear-alarms` removes all alarms.

Use only one alarm mode in one mutation. If `--alarm` and `--add-alarm` are mixed, version 1.0.0 combines their new values and replaces the existing set.

Never pass a bare `--alarm` flag without a value. On update, version 1.0.0 can interpret it as replacement with an empty alarm array.

Location alarms use `--alarm-location`, `--alarm-latitude`, `--alarm-longitude`, `--alarm-radius`, and `--alarm-proximity enter|leave|none`. Location alarm input replaces the event's alarm set in version 1.0.0. Sound and email metadata apply to every new alarm in that command. Provider support varies.

An event created without `--alarm` can still inherit a provider or calendar default alert. Dry-run cannot prove the persisted alarm set. Always fetch the saved event. When no alert was requested and an unwanted alert appears, clear it with the correct occurrence scope and verify again.

## Recurrence

`--repeat` replaces the current recurrence rule. `--clear-recurrence` removes it. Detail flags without `--repeat` are invalid.

Accepted recurrence strings include:

- `daily`, `weekly`, `monthly`, `yearly`;
- `every N days|weeks|months|years`;
- `every weekday` or `every weekdays`;
- `every monday` and other weekdays;
- ordinal weekdays such as `first monday` or `last friday`.

The raw strings `weekdays` and `repeat weekdays` fail in version 1.0.0 because they omit `every`.

Detail flags:

- `--repeat-frequency daily|weekly|monthly|yearly`;
- `--repeat-interval N`;
- `--repeat-days mon,tue,...`;
- `--repeat-days-of-month` with nonzero values from -31 through 31;
- `--repeat-months` with values 1 through 12;
- `--repeat-weeks` with nonzero values from -53 through 53;
- `--repeat-days-of-year` with nonzero values from -366 through 366;
- `--repeat-set-positions` with nonzero values from -366 through 366;
- `--repeat-until DATE`;
- `--repeat-count N`.

`--repeat-until` and `--repeat-count` are mutually exclusive. A date-only repeat-until is serialized at the start of that date in the chosen timezone; do not describe it as including the whole day without persisted verification. `--repeat-first-day` is accepted and validated in version 1.0.0 but is not applied when the EventKit rule is built; do not rely on it.

## Batch

Batch accepts either a JSON array of operation objects or `{ "operations": [...] }`. Each operation contains an `args` string array using normal CLI arguments without the executable name.

```text
apple batch --input PATH --json
apple batch --stdin --json
```

- Operations run in order.
- A failure is recorded and later operations continue.
- Inspect `result.failed` and every operation result; the batch process can exit successfully while nested operations failed.
- Put `--dry-run` inside every mutating operation. `apple batch --dry-run` does not propagate it.
- Do not combine `batch --stdin` with a nested `--notes-stdin`; batch consumes stdin before nested operations run. Use `--input` and `--notes`, or avoid that combination.
- A later operation cannot interpolate an ID returned by an earlier operation. Split dependent work, capture the real persisted ID, then run the next command.
