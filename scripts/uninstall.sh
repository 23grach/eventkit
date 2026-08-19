#!/bin/bash
set -euo pipefail

umask 077

if [[ -z "${HOME:-}" ]]; then
    printf '%s\n' 'HOME is not set.' >&2
    exit 1
fi

INSTALL_ROOT="$HOME/Library/Application Support/AppleEventKitCLI"
APP_PATH="$INSTALL_ROOT/AppleEventKitCLI.app"
LAUNCHER_DIR="$HOME/.local/bin"
LAUNCHER_PATH="$LAUNCHER_DIR/apple"
CODEX_ROOT="${CODEX_HOME:-$HOME/.codex}"
SKILLS_ROOT="$CODEX_ROOT/skills"

BUNDLE_ID='io.github.23grach.apple-eventkit-cli'
LAUNCHER_MARKER='# managed-by: io.github.23grach.apple-eventkit-cli'
SKILL_MARKER='.apple-eventkit-cli-skill'

PURGE=0
REMOVE_SKILLS=0

usage() {
    cat <<'EOF'
Uninstall Apple EventKit CLI.

Usage:
  ./scripts/uninstall.sh [--remove-skills] [--purge]
  ./scripts/uninstall.sh --help

Default behavior removes only the managed app and launcher. Configuration and
the capability cache remain under:
  ~/Library/Application Support/AppleEventKitCLI/

Options:
  --remove-skills  Remove only Skills carrying this project's exact marker.
  --purge          Also remove config.json and capabilities.json. This is the
                   only option that removes user configuration.
  --help           Show this help.
EOF
}

die() {
    printf 'uninstall.sh: %s\n' "$1" >&2
    exit 1
}

exists() {
    [[ -e "$1" || -L "$1" ]]
}

reject_symlink_chain() {
    local path="$1"
    while [[ "$path" != "/" && "$path" != "." ]]; do
        [[ ! -L "$path" ]] || die "refusing symlinked path component: $path"
        path="$(dirname -- "$path")"
    done
}

bundle_id_at() {
    /usr/bin/plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist" 2>/dev/null
}

is_managed_app() {
    local path="$1"
    [[ -d "$path" && ! -L "$path" && -f "$path/Contents/Info.plist" && ! -L "$path/Contents/Info.plist" ]] || return 1
    [[ "$(bundle_id_at "$path")" == "$BUNDLE_ID" ]]
}

is_managed_launcher() {
    local path="$1"
    [[ -f "$path" && ! -L "$path" ]] || return 1
    grep -Fqx "$LAUNCHER_MARKER" "$path"
}

is_managed_skill() {
    local path="$1"
    local name="$2"
    local marker="$path/$SKILL_MARKER"
    [[ -d "$path" && ! -L "$path" && -f "$marker" && ! -L "$marker" ]] || return 1
    grep -Fqx 'project=apple-eventkit-cli' "$marker" && grep -Fqx "skill=$name" "$marker"
}

for arg in "$@"; do
    case "$arg" in
        --remove-skills)
            REMOVE_SKILLS=1
            ;;
        --purge)
            PURGE=1
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            die "unknown option '$arg' (use --help)"
            ;;
    esac
done

[[ "$(uname -s)" == "Darwin" ]] || die 'macOS is required.'
reject_symlink_chain "$INSTALL_ROOT"
reject_symlink_chain "$LAUNCHER_DIR"
if (( REMOVE_SKILLS == 1 )); then
    reject_symlink_chain "$SKILLS_ROOT"
fi

if exists "$APP_PATH" && ! is_managed_app "$APP_PATH"; then
    die "$APP_PATH exists but is not a managed $BUNDLE_ID app"
fi
if exists "$LAUNCHER_PATH" && ! is_managed_launcher "$LAUNCHER_PATH"; then
    die "$LAUNCHER_PATH exists but is not managed by this project"
fi

if (( REMOVE_SKILLS == 1 )); then
    for skill_name in apple-calendar apple-reminders; do
        skill_target="$SKILLS_ROOT/$skill_name"
        if exists "$skill_target" && ! is_managed_skill "$skill_target" "$skill_name"; then
            die "$skill_target is not managed by this project and will not be removed"
        fi
    done
fi

if (( PURGE == 1 )); then
    for config_file in config.json capabilities.json; do
        config_path="$INSTALL_ROOT/$config_file"
        if exists "$config_path" && [[ ! -f "$config_path" || -L "$config_path" ]]; then
            die "$config_path is not a regular managed state file"
        fi
    done
fi

if exists "$APP_PATH"; then
    rm -rf -- "$APP_PATH"
    printf 'Removed %s\n' "$APP_PATH"
else
    printf 'App not present: %s\n' "$APP_PATH"
fi

if exists "$LAUNCHER_PATH"; then
    rm -f -- "$LAUNCHER_PATH"
    printf 'Removed %s\n' "$LAUNCHER_PATH"
else
    printf 'Launcher not present: %s\n' "$LAUNCHER_PATH"
fi

if (( REMOVE_SKILLS == 1 )); then
    for skill_name in apple-calendar apple-reminders; do
        skill_target="$SKILLS_ROOT/$skill_name"
        if exists "$skill_target"; then
            rm -rf -- "$skill_target"
            printf 'Removed %s\n' "$skill_target"
        else
            printf 'Skill not present: %s\n' "$skill_target"
        fi
    done
fi

if (( PURGE == 1 )); then
    for config_file in config.json capabilities.json; do
        config_path="$INSTALL_ROOT/$config_file"
        if exists "$config_path"; then
            rm -f -- "$config_path"
            printf 'Purged %s\n' "$config_path"
        else
            printf 'Config file not present: %s\n' "$config_path"
        fi
    done
else
    printf '%s\n' 'Configuration was preserved. Use --purge to remove it explicitly.'
fi

rmdir "$INSTALL_ROOT" 2>/dev/null || true
