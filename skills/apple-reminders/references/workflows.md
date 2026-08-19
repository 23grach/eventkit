# Reminders workflows

Use these workflows for mutations. The user request must authorize the intended write. Do not expand a read, update, completion, reopening, or clear request into deletion.

## Read Reminders

1. Choose the narrowest command: `today`, `overdue`, `upcoming`, `completed`, `incomplete`, `list`, `search`, or `get`.
2. Add `--list` when the user named a list or when results from several lists would be unclear.
3. Use `--timezone` when the user's intended day differs from the current timezone.
4. Return facts from JSON fields. Do not infer a missing due date, alert, recurrence, priority, or timezone.

Version 1.0.0 uses `--from` and `--to` only for `completed`. For other reads, choose a command whose built-in predicate matches the question and filter structured results explicitly when needed.

## Create a Reminder

1. Write a short, action-oriented title.
2. Put supplied or reliably derived support detail in Notes. Leave Notes empty when no useful detail exists.
3. Resolve the requested list. If none was given, let the CLI use its configured resolution order, then verify the chosen `after.list`.
4. Preserve date-only or timed input. For timed input, pass the requested IANA timezone with `--timezone` when known; do not rely on an ISO offset alone. Do not invent a due date, time, priority, location, alert, or recurrence.
5. Use the native URL and Notes fields.
6. If recurrence is requested, require a due date.
7. For a complex recurrence or provider-dependent location alarm, use a Reminder-level `--dry-run` when a preview helps. Treat it as proposed syntax, not provider validation.
8. Perform the real add with `--json`.
9. Take the persisted ID from the real `after`, then run `apple reminders get ID --json`.
10. Verify title, list, Notes, URL, priority, start and due values, timed timezone, date-only flags, recurrence, and alarms.

Never reuse an ID from dry-run output.

## Update or move a Reminder

1. Search within the intended list or use another narrow read.
2. If more than one item matches, narrow the result or ask which item. Do not guess.
3. Capture the stable ID and run `get`.
4. Confirm `list.allowsContentModifications`.
5. Build the smallest update. Preserve omitted fields and use native options.
6. Run the update, then `get` again and compare the requested fields.

Field removal requires the matching clear flag. Do not use an empty string as a substitute.

When moving with `--list`, resolve a writable destination list by stable ID and verify the persisted `after.list.id`.

### Clear due date on a recurring Reminder

Recurrence requires a due date. If the user asks to clear due while recurrence exists, do not invent a new due date and do not silently clear recurrence. Explain the constraint and ask whether to keep recurrence or remove it.

### Change temporal alarms

- Replace the alarm set with one or more repeated `--alarm` options.
- Append with one or more repeated `--add-alarm` options.
- Remove every alarm with `--clear-alarms`.
- Use one mode per update.
- Never pass `--alarm` without a value.

Fetch and compare the full alarms array after the update.

### Change a location alarm

Reminder location is an alarm. To set or replace it:

1. Fetch existing temporal and location alarms.
2. Run one update with the location title and any coordinates, radius, and proximity.
3. Fetch again. Confirm temporal alarms remain and the intended location alarm replaced prior location alarms.

To remove location alarms, use `--clear-location`; temporal alarms should remain. Do not combine clear-location with location input.

Do not combine `--add-alarm` with location input in version 1.0.0. Split temporal and location changes into separate updates because the new temporal alarm can be dropped.

### Change recurrence

`--repeat` replaces the existing rule. `--clear-recurrence` removes it. Read the existing recurrence first.

Do not rely on `--repeat-first-day` in version 1.0.0. Do not claim that a date-only `--repeat-until` includes the whole date; verify provider output.

## Complete or reopen

1. Find one Reminder and fetch it by stable ID.
2. Use `apple reminders complete ID --json` or `apple reminders reopen ID --json`.
3. Fetch again.
4. For complete, verify `completed: true` and inspect `completionDate`.
5. For reopen, verify `completed: false` and the persisted completion state.

Do not delete the Reminder. Completion is a reversible state change.

## Delete a Reminder

1. Require an explicit delete request.
2. Find one Reminder and fetch it by stable ID.
3. Use Reminder-level dry-run if the target needs a preview.
4. Delete it.
5. Run `apple reminders get ID --json` and expect `reminder_not_found`.

If the delete returned an error after a possible save, fetch before retrying.

## Create, update, or delete a Reminder list

1. List EventKit sources and Reminder lists.
2. Use a source ID and exact stable list ID.
3. Check `allowsContentModifications`, `immutable`, `subscribed`, and source behavior.
4. Use `apple calendar container-*` with `--entity reminders`.
5. Fetch the resulting list after add or update.

Deleting a list can remove every contained Reminder and provider-side data. Perform it only after explicit user intent identifies the exact list. Use the stable ID, preview with `--dry-run`, and pass `--confirm-delete` only for the reviewed real deletion. Then list Reminder lists to verify absence.

## Change the CLI default Reminder list

Change the CLI default only when the user asks for that configuration change.

1. Run `apple reminders lists --json`.
2. Resolve one stable list ID and require `allowsContentModifications: true`.
3. Run `apple config set default-reminder-list LIST_ID --json`.
4. Run `apple config get --json` and verify the stored ID.

To clear it, use `apple config unset default-reminder-list --json` only when requested. `config --dry-run` is ignored and still writes configuration. This setting does not change the system Reminders default.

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
- Avoid nested `--notes-stdin` when the batch itself comes from stdin.
