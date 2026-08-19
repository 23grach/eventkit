# Security

Please do not publish personal Calendar or Reminders data in a GitHub issue,
pull request, discussion, or other public channel.

In particular, do not paste:

- Calendar or Reminders JSON output;
- calendar, list, event, or reminder identifiers;
- notes, locations, invitee data, or other event content;
- local configuration files or configuration values;
- `apple doctor` output or other diagnostics that may reveal local state.

When reporting a security issue, describe the impact and provide a minimal,
sanitized reproduction. Replace personal values with placeholders and check
that commands, logs, and attachments contain no private data.

Use GitHub private vulnerability reporting if it is enabled for this
repository. If it is not enabled, ask the maintainers for a private reporting
channel before sending details. Do not disclose the issue publicly while
waiting for a private channel.

This project is a local macOS CLI. It should use Apple's public EventKit API
through the documented command-line interface. Do not submit changes that use
private frameworks, GUI automation, AppleScript or JXA, direct Calendar or
Reminders database access, or other methods that bypass the system API.
