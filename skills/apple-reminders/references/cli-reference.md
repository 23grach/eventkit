# Apple Reminders CLI reference

This reference covers the installed `apple 1.0.0` binary built against macOS SDK 27.0. The implementation uses public EventKit APIs.

## Executable and output

Use `apple` from `PATH`, with `~/.local/bin/apple` as the fallback.

- Add `--json` for stable output.
- Success is written to stdout as `{ "ok": true, "result": ... }`.
- Failure is written to stderr, exits with status 1, and uses `{ "ok": false, "error": { "code", "message", "details" } }`.
- Reminder and reminder-list mutations implement `--dry-run` and return `before`, `after`, `action`, and `dryRun`.
- A dry-run Reminder can already contain generated-looking IDs. Those IDs are not persisted.
- `--dry-run` is not a universal global guard. `setup`, `config`, `capabilities`, and `batch` ignore it even though the parser accepts it.
- Options accept `--name value` or `--name=value`. Repeated options are retained where supported. A standalone `--` ends option parsing.

The built-in help is incomplete. `apple reminders add --help` advertises `--clear-*`, but clear flags are update-only. Use this reference and the repository source when exact behavior matters:

```text
Sources/AppleCore/
```

## Diagnostics and configuration

| Purpose | Command | Effect |
| --- | --- | --- |
| Current access | `apple status --json` | Reports Calendar and Reminders authorization and stored write probes. |
| Detailed environment | `apple doctor --json` | Reports versions, paths, access, system defaults, and cache state. |
| Request access | `apple setup --json` | Requests access, creates short-lived probes with best-effort cleanup, stores probe results, and may set writable CLI defaults when none exist. |
| Reminders capability matrix | `apple capabilities reminders --json` | Returns capabilities and rewrites `capabilities.json`. |
| CLI defaults | `apple config get --json` | Reads the CLI-specific defaults. |
| Set default list | `apple config set default-reminder-list LIST_ID` | Stores a resolved list ID. |
| Clear default list | `apple config unset default-reminder-list` | Clears only the CLI default. |

The older forms `config set --list` and `config unset --list` are invalid in version 1.0.0. CLI defaults do not change the system Reminders default.

Destination resolution for creation is:

1. explicit `--list`;
2. CLI `default-reminder-list`;
3. writable system EventKit default;
4. `reminder_list_required` error.

A stale CLI default fails instead of falling back. A configured read-only list can also make later writes fail. Validate defaults against `apple reminders lists --json` and require `allowsContentModifications: true`.

## List reads

| Command | Inputs | Result |
| --- | --- | --- |
| `apple reminders lists --json` | none | Lists, stable IDs, source, color, mutability, and default state. |
| `apple reminders list-info ID_OR_NAME --json` | exact ID or one unique name | One list and its metadata. |

Names resolve by exact stable ID first, then a unique exact name, then a unique case- and diacritic-insensitive name. Ambiguous names return candidate IDs. Use IDs for mutations and repeatable work.

## Reminder reads

| Command | Behavior |
| --- | --- |
| `apple reminders all` | All completed and incomplete Reminders, optionally scoped to a list. |
| `apple reminders today` | Incomplete Reminders due during the current calendar day. |
| `apple reminders overdue` | Incomplete Reminders due before now. |
| `apple reminders upcoming --days N` | Incomplete Reminders due from now through N fixed 24-hour periods; default 7. |
| `apple reminders completed` | Completed Reminders, with optional completion-date range. |
| `apple reminders incomplete` | All incomplete Reminders, including those without a due date. |
| `apple reminders list --list LIST_ID` | All Reminders in one required list. |
| `apple reminders get REMINDER_ID` | One Reminder by stable ID or unique external ID. |
| `apple reminders search QUERY` | Case-insensitive substring search in title, Notes, URL, and list title. |

General accepted read options are:

- `--timezone IANA_ID`;
- `--list ID_OR_NAME`;
- `--completed` or `--incomplete`;
- `--from DATE`, `--to DATE`;
- `--priority VALUE`;
- `--limit N`;
- `--json`.

`upcoming` also accepts `--days N`, which must be positive. A negative limit is invalid. `--completed` and `--incomplete` are mutually exclusive.

Version 1.0.0 accepts `--from` and `--to` on many reads but uses them only for `completed`, where they filter `completionDate`. A date-only completed `--to` includes that day. Do not rely on date ranges for `all`, `today`, `overdue`, `upcoming`, `incomplete`, `list`, or `search`.

Reminder lists sort by one primary key: due date when present, otherwise start date, otherwise creation date; title breaks ties.

## Reminder creation

```text
apple reminders add --title TITLE [--list LIST_ID] [REMINDER_OPTIONS] --json
```

`--title` must be nonempty. Due date is optional unless recurrence is requested.

Creation options:

- content: `--title`, `--notes`, `--notes-stdin`, `--url`;
- organization: `--list`, `--priority`;
- dates: `--start`, `--due`, `--timezone`;
- alerts: repeatable `--alarm`, repeatable `--add-alarm`, sound, email, and location options;
- recurrence: `--repeat` and the detail flags listed below;
- control: `--dry-run`, `--json`.

Clear flags are not supported on add despite the brief help text.

After a real save, use the persisted ID from `after` and fetch it with `get`. Never reuse a dry-run ID.

## Reminder update

```text
apple reminders update REMINDER_ID [REMINDER_OPTIONS] [CLEAR_OPTION] --json
```

Update fetches the Reminder, captures `before`, changes supplied fields, saves, refetches, and returns persisted `after`. `--list` moves it to another list. Omitted fields stay unchanged.

Clear options are:

- `--clear-start`;
- `--clear-due`;
- `--clear-url`;
- `--clear-notes`;
- `--clear-alarms`;
- `--clear-location`;
- `--clear-recurrence`.

Do not combine a clear option with replacement input for the same field. Treat clear-location and all location or coordinate input as mutually exclusive, even though version 1.0.0 does not reject every combination.

There is no clear-title or clear-priority option. Use `--priority none` to set native priority 0 when requested.

## Complete, reopen, and delete

```text
apple reminders complete REMINDER_ID [--dry-run] --json
apple reminders reopen REMINDER_ID [--dry-run] --json
apple reminders delete REMINDER_ID [--dry-run] --json
```

Complete and reopen change the completion state and preserve other fields. They are not deletion.

Delete returns `before` and `after: null`; it does not perform a post-delete read. Verify with `get` and expect `reminder_not_found` for the deleted stable ID.

Reminder commands do not accept Calendar recurrence scopes. There is no `--scope` on Reminder complete, reopen, update, or delete.

## Reminder-list mutation

The CLI exposes list-container mutation under the Calendar command, and these commands are missing from top-level help:

```text
apple calendar container-add --title TITLE --source SOURCE_ID --entity reminders [--color RRGGBB] [--dry-run] --json
apple calendar container-update LIST_ID --entity reminders [--title TITLE] [--color RRGGBB] [--dry-run] --json
apple calendar container-delete LIST_ID --entity reminders [--dry-run] [--confirm-delete] --json
```

Source and provider rules decide whether a list can be created, changed, or removed. Real list deletion requires the exact stable ID and `--confirm-delete`; names are rejected. Use explicit user intent and a separate post-delete list read.

## Notes and URL

- `--notes TEXT` writes native Notes.
- `--notes-stdin` reads all stdin and takes precedence over `--notes`.
- `--clear-notes` removes Notes on update.
- `--url URL` writes the native URL field.
- `--clear-url` removes it on update.

A URL needs a scheme. HTTP and HTTPS URLs also need a host. Whitespace is invalid.

Keep the title short and action-oriented. Put only supplied or reliably derived support detail in Notes. Do not invent context.

## Priority

Write mappings are:

| Name | Raw value |
| --- | ---: |
| `none` | 0 |
| `high` | 1 |
| `medium` or `med` | 5 |
| `low` | 9 |

Raw values 0 through 9 are accepted. Reads label 1 through 4 as high, 5 as medium, and 6 through 9 as low.

The version 1.0.0 read filter compares exact raw values. `--priority high` matches raw 1 only, and `--priority low` matches raw 9 only. Use the exact raw value when this distinction matters.

## Date and time grammar

Accepted input:

- ISO 8601 with an offset, with optional fractional seconds;
- `YYYY-MM-DD`;
- `YYYY-MM-DD HH:mm[:ss]`;
- `YYYY-MM-DDTHH:mm[:ss]`;
- `now`;
- `today`, `tomorrow`, or `yesterday`, with optional time;
- `next monday` through `next sunday`, with optional time; English short weekday names work.

`--timezone` accepts an IANA timezone such as `Europe/Moscow`. Pass it whenever the user's timezone is known. An ISO offset alone does not reliably preserve Reminder timezone components in version 1.0.0. Fetch the persisted Reminder and compare the timed value and timezone.

Date-only input removes hour, minute, second, and timezone components. JSON marks it with `startDateOnly: true` or `dueDateOnly: true`. Timed input retains a timezone. Never add a time to a date-only request.

EventKit can mirror a due date into start components. Verify the persisted `startDate`, `dueDate`, and their date-only flags instead of assuming only one component exists.

## Temporal alarms

Accepted triggers:

- relative offsets such as `-15m`, `+1h`, `2d`, with units `s`, `m`, `h`, `d`;
- `absolute:DATE`;
- any accepted date string, treated as an absolute trigger.

Modes:

- `--alarm VALUE` replaces the current alarm set;
- `--add-alarm VALUE` appends;
- `--clear-alarms` removes every alarm.

Use only one alarm mode in one mutation. If `--alarm` and `--add-alarm` are mixed, version 1.0.0 combines their new values and replaces the existing set.

Never pass a bare `--alarm` flag without a value. On update, version 1.0.0 can interpret it as replacement with an empty array. Sound and email options without an actual alarm input are ignored.

## Reminder locations

A Reminder location is a structured location alarm. It is not a plain text location field.

Preferred options are:

- `--location TITLE`;
- `--latitude`, `--longitude` together;
- `--radius` with a nonnegative value;
- `--proximity enter|leave|exit|none`.

Equivalent `--alarm-location`, `--alarm-latitude`, `--alarm-longitude`, `--alarm-radius`, and `--alarm-proximity` aliases exist. Coordinates must be valid and supplied as a pair. Providers can reject location alarms.

The default proximity is `enter`. The CLI builds a location alarm with a zero relative offset; treat the structured-location trigger as the meaningful part.

Semantics in version 1.0.0:

- location input preserves existing temporal alarms and replaces existing location alarms;
- `--clear-location` removes location alarms and preserves temporal alarms;
- `--alarm` with location input replaces all existing alarms with the newly supplied temporal and location alarms;
- `--add-alarm` combined with location input can drop the new temporal alarm.

Split temporal and location changes into separate verified updates. Do not combine clear-location with location input. Radius or proximity without location input is ignored.

## Recurrence

A recurring Reminder must have a due date. `--repeat` replaces the current recurrence rule; `--clear-recurrence` removes it. Detail flags without `--repeat` are invalid.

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

If the user asks to clear the due date of a recurring Reminder, do not silently clear recurrence. Explain that recurrence requires a due date and ask which field should remain.

## Unsupported option names

The CLI returns `unsupported_operation` for these public-EventKit gaps:

```text
--tag --add-tag --remove-tag --parent --children --section --attachment
--assignment --flagged --unflagged --grocery --smart-list --group
--list-group --template
```

Do not encode these concepts in title, Notes, URL, priority, or another native field.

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
