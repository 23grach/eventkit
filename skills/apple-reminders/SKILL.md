---
name: apple-reminders
description: Read, create, update, move, complete, reopen, recur, or delete Apple Reminders and reminder lists on this Mac through the installed apple CLI. Use for Reminder searches, dates, priorities, Notes, URLs, alerts, locations, list management, access errors, and capability questions.
---

# Apple Reminders

Use the installed public-EventKit `apple` CLI for every Apple Reminders task on this Mac.

## Interface boundary

- Run `apple` from `PATH`; fall back to `~/.local/bin/apple` only when it is not on `PATH`.
- Prefer `--json` and act on structured fields and error codes.
- Never use Computer Use, Reminders.app, screenshots, GUI automation, AppleScript/JXA, browser automation, CalendarStore, private frameworks, or direct database access.
- Do not emulate unsupported fields in titles, Notes, URLs, or other native fields.
- If the task also changes Calendar events, load `$apple-calendar` and follow both skills.

The bundled reference was audited against `apple 1.0.0` and SDK 27.0. Do not check the version before every ordinary task. If runtime behavior conflicts with this skill, inspect `apple --version`, the live source, and support docs before changing syntax or retrying.

## Operating rules

For reads, call the narrowest read command directly. Do not run `status`, `doctor`, or `capabilities` as a routine preflight.

For an update, completion, reopening, or deletion:

1. Find the Reminder with a bounded or list-scoped read.
2. Resolve one stable Reminder ID. Never mutate by search text or title.
3. Fetch the full Reminder with `apple reminders get REMINDER_ID --json`.
4. Change only the requested fields. Preserve every omitted field.
5. Use an explicit `--clear-*` flag to remove a value.
6. Perform the mutation with `--json`.
7. Fetch again and verify the persisted state. For deletion, expect a separate `get` to return `reminder_not_found`.

For creation, use the requested list, dates, priority, Notes, URL, recurrence, and alerts. Fetch the real persisted ID returned after the save. A dry-run ID is not persisted and must never be reused.

Never mutate an ambiguous result. Exact list names are acceptable only when they resolve to one list; prefer stable IDs. If a write may have succeeded despite an error, fetch current state before any retry.

Completing a Reminder is not deletion. Use `complete` and `reopen` for completion state. Delete only when the user explicitly requests deletion; never treat “clear,” “finish,” “complete,” “archive,” or “hide” as delete.

Reminder-list deletion is high impact because it can remove the list and its contents. Preview the exact stable list ID and pass `--confirm-delete` only for the reviewed real deletion.

`--dry-run` is a real preview only on Reminder and list mutation commands that implement it. It does not protect `setup`, `config`, `capabilities`, or nested batch operations. Put `--dry-run` inside every mutating batch operation that must remain a preview. Batch execution is non-transactional and continues after a failed operation.

## Content and dates

- Keep the title short, clear, and action-oriented.
- Put useful context, requirements, links, and acceptance details in Notes only when the user supplied them or they follow reliably from the source material.
- Do not invent Notes. Leave them empty when there is no useful extra context.
- Use `--url` for a URL and `--notes` for Notes.
- Preserve date-only versus timed input. Never add a time when the user supplied only a date. When a timezone is known, pass its IANA ID with `--timezone`; version 1.0.0 does not reliably preserve timezone metadata from an ISO offset alone, so verify the persisted timed value and timezone.
- A recurring Reminder requires a due date. Do not silently clear recurrence to remove a due date, or invent a due date to add recurrence; resolve the conflict with the user.
- Priority names map to `none=0`, `high=1`, `medium=5`, and `low=9`.

## Alerts and locations

- `--alarm` replaces alarms; `--add-alarm` appends; `--clear-alarms` removes all alarms.
- A Reminder `--location` is a structured location alarm, not a plain text location field. Provider support varies.
- `--clear-location` removes location alarms while preserving temporal alarms.
- Use only one alarm mode per mutation. Do not combine `--add-alarm` with location input in version 1.0.0; split the changes and verify each one.
- Treat `--clear-location` and every location or coordinate input as mutually exclusive, even where CLI validation is incomplete.

## Conditional diagnostics

Use diagnostics only when access fails, provider support is unclear, the capability may be unsupported, or the user asks for diagnostics:

```bash
apple status --json
apple doctor --json
apple capabilities reminders --json
```

`capabilities` rewrites the local capability cache. `setup` requests access for both Calendar and Reminders and normally removes its uniquely named permission probes; forced termination or provider cleanup failure can leave one behind. Run it only when permission setup is needed.

## References

- Read [references/workflows.md](references/workflows.md) before any create, update, complete, reopen, delete, alert, recurrence, move, or list mutation.
- Read [references/cli-reference.md](references/cli-reference.md) for exact commands, flags, filters, input grammar, defaults, batch behavior, and version 1.0.0 quirks.
- Read [references/capabilities-and-errors.md](references/capabilities-and-errors.md) when a field may be unsupported or provider-dependent, or when a command fails.
