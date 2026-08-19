# Reminders capabilities and errors

This matrix reflects public EventKit support in the installed SDK 27.0 CLI.

## Supported writes

- Reminder create, read, update, move, complete, reopen, and delete.
- Reminder-list create, rename, recolor, and delete when its EventKit source permits it.
- Title, Notes, URL, and priority.
- Date-only or timed start and due components.
- Completion state and completion date.
- Relative, absolute, sound, email, and location alarms where the provider permits them.
- Daily, weekly, monthly, and yearly recurrence with EventKit BYDAY, BYMONTHDAY, BYMONTH, BYWEEKNO, BYYEARDAY, and BYSETPOS details.

## Read-only data

- Creation and last-modified dates.
- System default reminder list. The CLI can store its own default but cannot set the system default.

Do not try to write read-only data through another field.

## Unsupported data

Public EventKit does not expose these newer Reminders concepts:

- tags;
- subtasks or parent-child hierarchy;
- sections;
- list groups or folders;
- Smart Lists;
- shared-list assignment or participants;
- grocery categorization;
- flagged state;
- attachments;
- templates.

The macOS Reminders AppSchema describes app-defined intents. It is not a direct data-store API. Report `unsupported_operation`; do not use GUI automation, App Intents, another field, or a private store as a fallback.

## Provider-dependent behavior

EventKit exposes location alarms and recurrence, but an account can reject them. List creation, deletion, or moves can also fail because a source is read-only, immutable, subscribed, delegated, or unavailable.

Before a mutation, inspect `list.allowsContentModifications`. A successful dry-run does not prove provider acceptance and can still target a read-only destination because the real save is skipped.

## Access states

- Reminders reads and writes require `fullAccess`.
- Calendar and Reminders permissions are independent.

Use `apple status --json` only after a permission error, when access is unclear, or when requested. Use `apple doctor --json` for environment detail. `apple setup --json` requests access and writes short-lived, uniquely named probes; it is not a read-only diagnostic. Normal failures trigger best-effort cleanup, but forced termination or provider removal failure can leave a probe behind.

## Resolution errors

List resolution accepts a stable list ID, then one unique title. Reminder resolution accepts a stable `calendarItemIdentifier`, then one unique external ID.

Common resolution errors:

- `ambiguous_calendar`: more than one list matched; use a candidate ID.
- `reminder_list_not_found`: the list ID or name did not resolve.
- `ambiguous_reminder`: an external ID matched more than one Reminder.
- `reminder_not_found`: the Reminder ID did not resolve.
- `reminder_list_required`: no explicit, CLI-default, or writable system destination was usable.

A stale CLI default fails resolution and does not fall back to the system default. Inspect `apple config get --json`, list Reminder lists, then repair or unset the stale value. Set a default only to a list whose `allowsContentModifications` is true.

## Mutation and provider errors

Common structured codes include:

- `permission_denied`;
- `read_only_list`;
- `reminder_write_failed` or `reminder_delete_failed`;
- `invalid_date`;
- `invalid_priority`;
- `invalid_recurrence`;
- `invalid_location`;
- `stable_id_required` or `confirmation_required` for Reminder-list deletion;
- `provider_limitation`;
- `unsupported_operation`;
- `invalid_option`, `missing_option`, or `missing_argument`.

Read the exact `code`, `message`, and `details`. Correct only an identified input error. If a save may have reached EventKit, fetch current state before retrying.

## Version drift

The built-in human help is incomplete. When `apple --version` is no longer `1.0.0`, re-audit this reference against the matching release source before relying on this matrix:

```text
Sources/AppleCore/
```
