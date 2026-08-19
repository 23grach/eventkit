---
name: apple-calendar
description: Read, create, update, move, recur, or delete Apple Calendar events and calendars on this Mac through the installed apple CLI. Use for Calendar schedules, searches, conflicts, free slots, alerts, sources, containers, access errors, and capability questions.
---

# Apple Calendar

Use the installed public-EventKit `apple` CLI for every Apple Calendar task on this Mac.

## Interface boundary

- Run `apple` from `PATH`; fall back to `~/.local/bin/apple` only when it is not on `PATH`.
- Prefer `--json` and act on structured fields and error codes.
- Never use Computer Use, Calendar.app, screenshots, GUI automation, AppleScript/JXA, browser automation, CalendarStore, private frameworks, or direct database access.
- Do not emulate unsupported Calendar fields in titles, Notes, or other fields.
- If the task also changes Reminders, load `$apple-reminders` and follow both skills.

The bundled reference was audited against `apple 1.0.0` and SDK 27.0. Do not check the version before every ordinary task. If runtime behavior conflicts with this skill, inspect `apple --version`, the live source, and support docs before changing syntax or retrying.

## Operating rules

For reads, call the narrowest read command directly. Do not run `status`, `doctor`, or `capabilities` as a routine preflight.

For an event update:

1. Find the event in a bounded range.
2. Resolve one stable event ID. Never mutate by search text or title.
3. Fetch the full event with `apple calendar get EVENT_ID --json`.
4. Change only the fields the user requested. Preserve every omitted field.
5. Use an explicit `--clear-*` flag to remove a value.
6. Run the update with `--json`.
7. Fetch the persisted event again and verify the requested fields.

For creation, require an explicit `--start`, use the requested destination and timezone, then fetch the real persisted ID returned after the save. A dry-run ID is not persisted and must never be reused.

For deletion, require explicit deletion intent and a stable ID. Fetch the target first, use the required recurrence scope, delete it, then perform a separate read or bounded search to verify the intended occurrence or container is gone. The CLI does not verify deletion itself. Calendar-container deletion is high impact: preview the exact stable ID and pass `--confirm-delete` only for the reviewed real deletion.

Never mutate an ambiguous result. Exact names are acceptable only when they resolve to one container; prefer stable IDs. If a write may have succeeded despite an error, fetch current state before any retry.

Use native fields such as `--url`, `--notes`, `--location`, `--alarm`, and `--repeat`. Treat `--clear-location` and every location or coordinate input as mutually exclusive, even where CLI validation is incomplete.

`--dry-run` is a real preview only on event and container mutation commands that implement it. It does not protect `setup`, `config`, `capabilities`, or nested batch operations. Put `--dry-run` inside every mutating batch operation that must remain a preview. Batch execution is non-transactional and continues after a failed operation.

## Dates, alerts, and recurrence

- Preserve the user's time, duration or end, timezone, calendar, metadata, and alert intent for timed events. Never add a time that the user did not provide. When a timezone is known, pass its IANA ID with `--timezone`; version 1.0.0 does not reliably preserve timezone metadata from an ISO offset alone, so verify persisted wall time, instant, and timezone.
- For a single-day all-day event, pass a date-only `--start` and `--all-day`; do not infer or pass `--end`.
- Pass a date-only `--end` only when the user explicitly requests a multi-day range. Do not use `--duration` for all-day events. Fetch the persisted event and verify `allDay`, `start`, and `end`; unsaved all-day dry-run values are not persisted truth in version 1.0.0.
- If no alert was requested, fetch the saved event and inspect `alarms`. Remove an unwanted default alert with `--clear-alarms`, then fetch again. For a recurring event, resolve the intended occurrence scope before clearing alerts.
- `--alarm` replaces alarms; `--add-alarm` appends; `--clear-alarms` removes them.
- Always pass `--scope this` or `--scope future` when updating or deleting a recurring event. `future` means this occurrence and future occurrences. There is no full-series scope; never describe `future` as one.

## Conditional diagnostics

Use diagnostics only when access fails, provider support is unclear, the capability may be unsupported, or the user asks for diagnostics:

```bash
apple status --json
apple doctor --json
apple capabilities calendar --json
```

`capabilities` rewrites the local capability cache. `setup` requests access for both Calendar and Reminders and normally removes its uniquely named permission probes; forced termination or provider cleanup failure can leave one behind. Run it only when permission setup is needed.

## References

- Read [references/workflows.md](references/workflows.md) before any create, update, delete, alert, recurrence, or container mutation.
- Read [references/cli-reference.md](references/cli-reference.md) for exact commands, flags, input grammar, defaults, batch behavior, and version 1.0.0 quirks.
- Read [references/capabilities-and-errors.md](references/capabilities-and-errors.md) when a field may be read-only, unsupported, provider-dependent, or when a command fails.
