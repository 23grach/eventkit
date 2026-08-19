# Calendar workflows

Use these workflows for mutations. The user request must authorize the intended write. Do not expand a read, update, completion-like request, or clear request into deletion.

## Read an event or schedule

1. Choose the narrowest bounded command: `today`, `tomorrow`, `upcoming`, `list`, `search`, or `get`.
2. Add `--calendar` when the user named a destination or when results from several calendars would be unclear.
3. Use `--timezone` when the user's intended day differs from the current timezone.
4. Return facts from JSON fields. Do not infer a missing alert, recurrence, or timezone field.

Use `get` only with a stable event ID or a unique external ID. A title is never a mutation target.

## Create a timed event

1. Resolve the requested calendar. If none was given, let the CLI use its configured resolution order, then verify the chosen `after.calendar`.
2. Require an explicit start time. Pass the requested IANA timezone with `--timezone` when known; do not rely on an ISO offset alone.
3. Use either `--end` or `--duration`, never both.
4. Add only requested content, location, recurrence, and alerts.
5. For a complex date, recurrence, or provider-dependent field, use an event-level `--dry-run` when a preview helps. Treat it as proposed syntax, not provider validation.
6. Perform the real add with `--json`.
7. Take the persisted ID from the real `after`, then run `apple calendar get ID --json`.
8. Verify title, calendar, absolute start/end, displayed wall time, timezone, Notes, URL, location, recurrence, and alarms against the request.
9. If the user requested no alert and the provider added one, clear alarms with the correct occurrence scope and fetch again.

Never reuse an ID from dry-run output.

## Create an all-day event

For a single day:

```text
apple calendar add --title TITLE --start YYYY-MM-DD --all-day [--calendar ID] --json
```

Do not pass an inferred end or arbitrary time.

For an explicit multi-day range, pass the user's date-only start and end with `--all-day`. Do not use `--duration`. After saving, fetch the persisted event and check `allDay`, `start`, and `end`. Version 1.0.0 dry-run can show noncanonical unsaved EventKit boundaries, so it is not acceptance evidence.

If persisted dates differ from the user's requested span, report the mismatch before attempting a corrective update.

## Update an event

1. Search within a useful range and calendar.
2. If more than one item matches, narrow the range or ask which item. Do not guess.
3. Capture the stable ID and run `get`.
4. Confirm the event is mutable and inspect its recurrence and occurrence date.
5. Build the smallest update. Preserve omitted fields and use native options.
6. For a recurring event, obtain or infer only an unambiguous requested scope and pass it explicitly.
7. Run the update, then `get` again and compare the requested fields.

Field removal requires the matching clear flag. Do not use an empty string as a substitute.

### Change location representation

Version 1.0.0 can retain both plain and structured locations. To switch forms:

1. `get` the event and record both forms.
2. Run an update with `--clear-location` and verify both are gone.
3. Run a second update with the requested plain location or coordinates.
4. Fetch again and verify one intended representation remains.

Do not combine clear-location with location or coordinate input in one command.

### Change alarms

- Replace the alarm set with one or more repeated `--alarm` options.
- Append with one or more repeated `--add-alarm` options.
- Remove every alarm with `--clear-alarms`.
- Use one mode per update.

Location-alarm input replaces the event's alarms in version 1.0.0. If preserving temporal alarms matters, fetch them first and re-add the requested set explicitly after the user has authorized the change.

An event created without an alert can inherit a default alert. For a non-recurring event or one explicitly targeted occurrence:

```text
apple calendar update EVENT_ID --clear-alarms --scope this --json
```

For a recurring event, resolve whether the change applies to this occurrence or this and future occurrences. There is no full-series scope.

### Change recurrence

`--repeat` replaces the existing rule. `--clear-recurrence` removes it. Read the existing recurrence first and pass an explicit Calendar scope for a recurring update.

Do not rely on `--repeat-first-day` in version 1.0.0. Do not claim that a date-only `--repeat-until` includes the whole date; verify provider output.

## Delete an event

1. Require an explicit delete request.
2. Find one event and fetch it by stable ID.
3. For a recurring event, determine `this` or `future`. Never call `future` the whole series.
4. Use an event-level dry-run when the target or scope needs a preview.
5. Delete with the explicit scope.
6. Verify separately. For a single occurrence, search the original calendar and time range; for a future scope, inspect the remaining series around the boundary.

A failing `get` with `event_not_found` is expected only when the whole resolved event should be gone. Detached occurrences and future-scope changes need range-based verification.

## Create, update, or delete a calendar container

1. List sources and calendars.
2. Use a source ID and exact stable calendar ID.
3. Check `allowsContentModifications`, `immutable`, `subscribed`, and source behavior.
4. Use the `container-*` command with `--entity events`.
5. Fetch the resulting calendar after add or update.

Deleting a calendar can remove all contained events and provider-side data. Perform it only after explicit user intent identifies the exact container. Use the stable ID, preview with `--dry-run`, and pass `--confirm-delete` only for the reviewed real deletion. Then list calendars to verify absence.

## Change the CLI default calendar

Change the CLI default only when the user asks for that configuration change.

1. Run `apple calendar calendars --json`.
2. Resolve one stable Calendar ID and require `allowsContentModifications: true`.
3. Run `apple config set default-calendar CALENDAR_ID --json`.
4. Run `apple config get --json` and verify the stored ID.

To clear it, use `apple config unset default-calendar --json` only when requested. `config --dry-run` is ignored and still writes configuration. This setting does not change the system Calendar default.

## Handle failure

1. Read the structured error.
2. Fix only a clear syntax or input error.
3. If permission or environment caused the failure, run `status`; add `doctor` only when more detail is needed.
4. If provider capability is unclear, inspect the capability matrix. Remember that `capabilities` rewrites its cache.
5. If a mutation may have succeeded, fetch current state before retrying.
6. Report provider, read-only, or unsupported limits. Do not switch interfaces or encode missing fields elsewhere.

## Batch safely

- Prefer separate commands for high-impact writes because batch is non-transactional.
- If a batch contains mutations, put `--dry-run` in every nested mutation that must remain a preview.
- Inspect every nested result and `result.failed`.
- Do not assume a successful batch process means every operation succeeded.
