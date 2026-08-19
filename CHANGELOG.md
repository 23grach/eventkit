# Changelog

## 1.0.0 - 2026-08-19

- Initial public release of the `apple` CLI for Calendar and Reminders.
- Added the `apple-calendar` and `apple-reminders` Codex Skills.
- Added JSON output, safe mutation workflows, diagnostics, recurrence, alarms, batch operations, and provider-aware errors.
- Added source installation, private local state permissions, and best-effort cleanup for uniquely named permission probes.
- Added identity-safe transactional install and uninstall protection for existing apps, launchers, and Skills.
- Required stable IDs and explicit confirmation for Calendar and Reminder-list deletion.
- Corrected day boundaries for timezone-aware `today`, `tomorrow`, and `upcoming` reads.
