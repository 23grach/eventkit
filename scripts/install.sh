#!/bin/bash
set -euo pipefail

umask 077

if [[ -z "${HOME:-}" ]]; then
    printf '%s\n' 'HOME is not set.' >&2
    exit 1
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
RESOURCE_PLIST="$PROJECT_ROOT/Resources/Info.plist"
INSTALL_ROOT="$HOME/Library/Application Support/AppleEventKitCLI"
APP_PATH="$INSTALL_ROOT/AppleEventKitCLI.app"
LAUNCHER_DIR="$HOME/.local/bin"
LAUNCHER_PATH="$LAUNCHER_DIR/apple"
CODEX_ROOT="${CODEX_HOME:-$HOME/.codex}"
SKILLS_ROOT="$CODEX_ROOT/skills"
SKILLS_SOURCE="$PROJECT_ROOT/skills"

BUNDLE_ID='io.github.23grach.apple-eventkit-cli'
LAUNCHER_MARKER='# managed-by: io.github.23grach.apple-eventkit-cli'
SKILL_MARKER='.apple-eventkit-cli-skill'

INSTALL_SKILLS=0
REPLACE_SKILLS=0

usage() {
    cat <<'EOF'
Install Apple EventKit CLI.

Usage:
  ./scripts/install.sh [--with-skills | --replace-skills]
  ./scripts/install.sh --help

The script builds the Swift release product `apple`, creates an ad-hoc-signed
app under:
  ~/Library/Application Support/AppleEventKitCLI/AppleEventKitCLI.app

It also installs this launcher:
  ~/.local/bin/apple

Existing CLI configuration under AppleEventKitCLI is preserved.

Options:
  --with-skills     Install apple-calendar and apple-reminders. Stop if either
                    target already exists.
  --replace-skills  Install both Skills and replace only copies previously
                    managed by this project. Unrecognized folders are kept.
  --help            Show this help.

The installer does not request Calendar or Reminders access and does not run
the CLI. Run `apple setup --json` when you are ready to grant access.
EOF
}

die() {
    printf 'install.sh: %s\n' "$1" >&2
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
        --with-skills)
            INSTALL_SKILLS=1
            ;;
        --replace-skills)
            INSTALL_SKILLS=1
            REPLACE_SKILLS=1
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
[[ -x /usr/bin/sw_vers ]] || die 'sw_vers was not found.'
[[ -x /usr/bin/codesign ]] || die 'codesign was not found. Install Xcode or the Command Line Tools.'
command -v swift >/dev/null 2>&1 || die 'swift was not found. Install Xcode or the Command Line Tools.'
[[ -f "$RESOURCE_PLIST" ]] || die "missing $RESOURCE_PLIST"
[[ -f "$PROJECT_ROOT/Package.swift" ]] || die "Package.swift is missing from $PROJECT_ROOT"
[[ -d "$PROJECT_ROOT/Sources" ]] || die "Swift package sources are missing from $PROJECT_ROOT"

reject_symlink_chain "$INSTALL_ROOT"
reject_symlink_chain "$LAUNCHER_DIR"
if (( INSTALL_SKILLS == 1 )); then
    reject_symlink_chain "$SKILLS_ROOT"
fi

if exists "$APP_PATH" && ! is_managed_app "$APP_PATH"; then
    die "$APP_PATH exists but is not a managed $BUNDLE_ID app"
fi

if exists "$LAUNCHER_PATH" && ! is_managed_launcher "$LAUNCHER_PATH"; then
    die "$LAUNCHER_PATH exists but is not managed by this installer"
fi

if (( INSTALL_SKILLS == 1 )); then
    for skill_name in apple-calendar apple-reminders; do
        skill_source="$SKILLS_SOURCE/$skill_name"
        [[ -d "$skill_source" ]] || die "$skill_source is missing"
        is_managed_skill "$skill_source" "$skill_name" || die "$skill_source has no valid project marker"

        skill_target="$SKILLS_ROOT/$skill_name"
        if exists "$skill_target"; then
            (( REPLACE_SKILLS == 1 )) || die "$skill_target already exists; use --replace-skills only if it is a managed copy"
            is_managed_skill "$skill_target" "$skill_name" || die "$skill_target is not managed by this project and will not be replaced"
        fi
    done
fi

macos_version="$(/usr/bin/sw_vers -productVersion)"
macos_major="${macos_version%%.*}"
[[ "$macos_major" =~ ^[0-9]+$ ]] || die "could not parse macOS version '$macos_version'"
(( macos_major >= 27 )) || die "macOS 27 or newer is required (found $macos_version)"

/usr/bin/plutil -lint "$RESOURCE_PLIST" >/dev/null || die 'Resources/Info.plist is invalid.'
[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$RESOURCE_PLIST")" == "$BUNDLE_ID" ]] || die 'Resources/Info.plist has an unexpected bundle identifier.'

temp_dir=""
transaction_active=0
transaction_committed=0
old_app_saved=0
new_app_installed=0
old_launcher_saved=0
new_launcher_installed=0
old_calendar_skill_saved=0
new_calendar_skill_installed=0
old_reminders_skill_saved=0
new_reminders_skill_installed=0

cleanup() {
    local status=$?
    trap - EXIT INT TERM
    set +e

    if (( transaction_active == 1 && transaction_committed == 0 )); then
        if (( new_reminders_skill_installed == 1 )) && exists "$SKILLS_ROOT/apple-reminders"; then
            rm -rf -- "$SKILLS_ROOT/apple-reminders"
        fi
        if (( old_reminders_skill_saved == 1 )); then
            mv -- "$temp_dir/old-apple-reminders" "$SKILLS_ROOT/apple-reminders"
        fi
        if (( new_calendar_skill_installed == 1 )) && exists "$SKILLS_ROOT/apple-calendar"; then
            rm -rf -- "$SKILLS_ROOT/apple-calendar"
        fi
        if (( old_calendar_skill_saved == 1 )); then
            mv -- "$temp_dir/old-apple-calendar" "$SKILLS_ROOT/apple-calendar"
        fi
        if (( new_launcher_installed == 1 )) && exists "$LAUNCHER_PATH"; then
            rm -f -- "$LAUNCHER_PATH"
        fi
        if (( old_launcher_saved == 1 )); then
            mv -- "$temp_dir/old-apple-launcher" "$LAUNCHER_PATH"
        fi
        if (( new_app_installed == 1 )) && exists "$APP_PATH"; then
            rm -rf -- "$APP_PATH"
        fi
        if (( old_app_saved == 1 )); then
            mv -- "$temp_dir/old-AppleEventKitCLI.app" "$APP_PATH"
        fi
    fi

    if [[ -n "$temp_dir" && -d "$temp_dir" ]]; then
        rm -rf -- "$temp_dir"
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/apple-eventkit-cli.XXXXXX")"
staged_app="$temp_dir/AppleEventKitCLI.app"
staged_launcher="$temp_dir/apple"
staged_skills="$temp_dir/skills"

cat > "$staged_launcher" <<'EOF'
#!/bin/sh
# managed-by: io.github.23grach.apple-eventkit-cli
set -eu

app_path="${HOME:?}/Library/Application Support/AppleEventKitCLI/AppleEventKitCLI.app/Contents/MacOS/apple"
if [ ! -x "$app_path" ]; then
    printf '%s\n' "apple: installed app was not found at $app_path" >&2
    exit 1
fi
exec "$app_path" "$@"
EOF
chmod 755 "$staged_launcher"

if (( INSTALL_SKILLS == 1 )); then
    mkdir -p "$staged_skills"
    for skill_name in apple-calendar apple-reminders; do
        mkdir -p "$staged_skills/$skill_name"
        cp -R "$SKILLS_SOURCE/$skill_name/." "$staged_skills/$skill_name/"
    done
fi

printf '%s\n' 'Building release product apple…'
(
    cd "$PROJECT_ROOT"
    swift build -c release --product apple
)

built_binary="$PROJECT_ROOT/.build/release/apple"
[[ -x "$built_binary" ]] || die "Swift did not produce executable $built_binary"

mkdir -p "$staged_app/Contents/MacOS" "$staged_app/Contents/Resources"
cp "$RESOURCE_PLIST" "$staged_app/Contents/Info.plist"
cp "$built_binary" "$staged_app/Contents/MacOS/apple"
chmod 755 "$staged_app/Contents/MacOS/apple"

printf '%s\n' 'Applying ad-hoc code signature…'
/usr/bin/codesign --force --sign - --timestamp=none "$staged_app/Contents/MacOS/apple"
/usr/bin/codesign --force --sign - --timestamp=none "$staged_app"
/usr/bin/codesign --verify --deep --strict "$staged_app"
is_managed_app "$staged_app" || die 'staged app identity verification failed'

mkdir -p "$INSTALL_ROOT" "$LAUNCHER_DIR"
chmod 700 "$INSTALL_ROOT"
if (( INSTALL_SKILLS == 1 )); then
    mkdir -p "$SKILLS_ROOT"
fi

transaction_active=1

if exists "$APP_PATH"; then
    mv -- "$APP_PATH" "$temp_dir/old-AppleEventKitCLI.app"
    old_app_saved=1
fi
mv -- "$staged_app" "$APP_PATH"
new_app_installed=1

if exists "$LAUNCHER_PATH"; then
    mv -- "$LAUNCHER_PATH" "$temp_dir/old-apple-launcher"
    old_launcher_saved=1
fi
mv -- "$staged_launcher" "$LAUNCHER_PATH"
new_launcher_installed=1

if (( INSTALL_SKILLS == 1 )); then
    if exists "$SKILLS_ROOT/apple-calendar"; then
        mv -- "$SKILLS_ROOT/apple-calendar" "$temp_dir/old-apple-calendar"
        old_calendar_skill_saved=1
    fi
    mv -- "$staged_skills/apple-calendar" "$SKILLS_ROOT/apple-calendar"
    new_calendar_skill_installed=1

    if exists "$SKILLS_ROOT/apple-reminders"; then
        mv -- "$SKILLS_ROOT/apple-reminders" "$temp_dir/old-apple-reminders"
        old_reminders_skill_saved=1
    fi
    mv -- "$staged_skills/apple-reminders" "$SKILLS_ROOT/apple-reminders"
    new_reminders_skill_installed=1
fi

transaction_committed=1

printf '%s\n' 'Installed:'
printf '  app:      %s\n' "$APP_PATH"
printf '  launcher: %s\n' "$LAUNCHER_PATH"
if (( INSTALL_SKILLS == 1 )); then
    printf '  skills:   %s/{apple-calendar,apple-reminders}\n' "$SKILLS_ROOT"
else
    printf '%s\n' '  skills:   skipped (pass --with-skills to install them)'
fi
printf '%s\n' 'Configuration was preserved.'
