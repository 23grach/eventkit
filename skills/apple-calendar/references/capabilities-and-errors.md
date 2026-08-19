# Calendar capabilities and errors

This matrix reflects public EventKit support in the installed SDK 27.0 CLI.

## Supported writes

- Event create, read, update, move, and delete.
- Calendar-container create, rename, recolor, and delete when its EventKit source permits it.
- Title, Notes, URL, plain location, structured location, coordinates.
- Start, end, duration, all-day state, timed state, and timezone.
- Availability values supported by the destination.
- Relative, absolute, sound, email, and location alarms where the provider permits them.
- Daily, weekly, monthly, and yearly recurrence with EventKit BYDAY, BYMONTHDAY, BYMONTH, BYWEEKNO, BYYEARDAY, and BYSETPOS details.
- One-occurrence and this-plus-future mutation scopes.

## Read-only data

- Event status.
- Organizer and attendees.
- Creation and last-modified dates.
- Birthday contact metadata.
- System default event calendar. The CLI can store its own default but cannot set the system default.

Do not try to write read-only data through another field.

## Unsupported data

- Attachments.
- Attendee or organizer mutation.
- Virtual-conference field CRUD.
- A true full-series recurrence scope distinct from this-plus-future.
- Private Calendar storage, CalendarStore, or GUI-only fields.

Report `unsupported_operation` or the public API boundary. Do not use another interface as a fallback.

## Provider-dependent behavior

EventKit exposes these operations, but the account or source can reject them:

- structured locations and geofence alarms;
- availability values;
- recurrence details;
- calendar creation or deletion;
- moving invited events;
- moves across sources;
- writes to subscribed, immutable, delegated, or read-only calendars.

Before a mutation, inspect `calendar.allowsContentModifications`. A successful dry-run does not prove provider acceptance and can still target a read-only destination because the real save is skipped.

## Access states

- Reads, updates, deletes, and verified writes require Calendar `fullAccess`.
- The CLI attempts to allow event creation with Calendar `writeOnly`, but its post-save refetch can fail. Do not promise a verified create without full access.
- Calendar and Reminders permissions are independent.

Use `apple status --json` only after a permission error, when access is unclear, or when requested. Use `apple doctor --json` for environment detail. `apple setup --json` requests access and writes short-lived, uniquely named probes; it is not a read-only diagnostic. Normal failures trigger best-effort cleanup, but forced termination or provider removal failure can leave a probe behind.

## Resolution errors

Container resolution accepts a stable calendar ID, then one unique title. Event resolution accepts a stable event ID, then one unique external ID.

Common resolution errors:

- `ambiguous_calendar`: more than one container matched; use a candidate ID.
- `calendar_not_found`: the Calendar ID or name did not resolve.
- `ambiguous_event`: an external ID matched more than one event.
- `event_not_found`: the event ID did not resolve.
- `calendar_required`: no explicit, CLI-default, or writable system destination was usable.

A stale CLI default fails resolution and does not fall back to the system default. Inspect `apple config get --json`, list calendars, then repair or unset the stale value. Set a default only to a calendar whose `allowsContentModifications` is true.

## Mutation and provider errors

Common structured codes include:

- `permission_denied`;
- `read_only_calendar`;
- `event_not_mutable`;
- `calendar_write_failed` or `calendar_delete_failed`;
- `invalid_date` or `invalid_duration`;
- `invalid_recurrence`;
- `invalid_location`;
- `stable_id_required` or `confirmation_required` for container deletion;
- `provider_limitation`;
- `unsupported_operation`;
- `invalid_option`, `missing_option`, or `missing_argument`.

Read the exact `code`, `message`, and `details`. Correct only an identified input error. If a save may have reached EventKit, fetch current state before retrying.

## Alarm and location distinctions

- Event `--clear-location` clears plain and structured event locations. It does not clear structured-location alarms.
- The CLI has no event-only clear-location-alarm flag. Removing a location alarm requires `--clear-alarms`, which removes all alarms, followed by explicit re-adding of alarms the user wants to keep.
- Replacing a plain event location with a structured one, or the reverse, may leave both forms unless the old form is cleared in a separate verified update.

## Version drift

The built-in human help is incomplete. When `apple --version` is no longer `1.0.0`, re-audit this reference against the matching release source before relying on this matrix:

```text
Sources/AppleCore/
```
