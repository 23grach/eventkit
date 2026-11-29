# Eventkit

A Mac command-line tool that lets AI agents work with Apple Calendar and Reminders.

Agents like Codex can list, search, add, change, and delete your events and reminders through it. Every command can reply in JSON, so the agent always knows what happened. The repo also includes optional Codex skills that teach an agent how to use the commands safely.

## Features

- Read and change calendars, events, reminder lists, and reminders.
- Search by title, notes, dates, and other fields, and look for conflicts or free time.
- Preview a change before it happens, and change only the fields you name.
- JSON output that an agent can read and act on.
- Optional Codex skills that give the agent its rules.

## Install

```bash
git clone https://github.com/23grach/eventkit.git
cd eventkit
./scripts/install.sh
```

Make sure `~/.local/bin` is on your `PATH`, then run `apple --version`. To install the bundled Codex skills as well:

```bash
./scripts/install.sh --with-skills
```

## How to use

1. Run `apple setup` so the tool can use Calendar and Reminders.
2. List calendars or reminder lists, for example `apple calendar calendars --json`.
3. Add an item, for example `apple reminders add --title "Review profile" --due "tomorrow 10:00" --json`.

## How it works

The tool talks to the Calendar and Reminders data already on your Mac. The agent asks for one clear action, the tool does it and replies in JSON, and the agent takes the next step.

## Tech stack

- Swift — the language of the `apple` command.
- EventKit — Apple's public API for Calendar and Reminders.
- CoreLocation — used for location fields.
- Swift Package Manager — builds and installs the tool.

## Development

```bash
swift build
swift run apple-validation
```
