#!/bin/bash
# Tests claude-integration.sh with throwaway folders. It never touches the real settings of Claude Code.
set -euo pipefail
cd "$(dirname "$0")/.."

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/repo/scripts" "$root/repo/dist/VitalNotch.app/Contents/Helpers" "$root/bin"
cp scripts/claude-integration.sh "$root/repo/scripts/"
printf '#!/bin/sh\nexit 0\n' > "$root/repo/dist/VitalNotch.app/Contents/Helpers/vitalnotch-hook"
chmod +x "$root/repo/dist/VitalNotch.app/Contents/Helpers/vitalnotch-hook"

home=$root/home
work=$home/.claude-work
claude=$home/.claude
helper="$home/Library/Application Support/VitalNotch/bin/vitalnotch-hook"
run() { # profile, arguments
    local profile=$1
    shift
    env -u VITALNOTCH_HOOK HOME="$home" CLAUDE_CONFIG_DIR="$profile" PATH="$root/bin:$PATH" "$root/repo/scripts/claude-integration.sh" "$@"
}
claude_says() { printf '#!/bin/sh\necho "%s (Claude Code)"\n' "$1" > "$root/bin/claude"; chmod +x "$root/bin/claude"; }
fresh() { # status line script
    rm -rf "$home"
    mkdir -p "$claude" "$work"
    printf '{"permissions":{"deny":["Read(.env)"]},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]},"statusLine":{"type":"command","command":"~/.claude/statusline.sh"}}' \
        | jq . > "$claude/settings.json"
    echo '{}' > "$work/settings.json"
    printf "$1" > "$claude/statusline.sh"
    cp "$claude/settings.json" "$root/settings.before"
    cp "$claude/statusline.sh" "$root/status.before"
}
check() { if "${@:2}"; then echo "ok    $1"; else echo "FAIL  $1"; exit 1; fi; }
has() { grep -qF -- "$1" <<< "$2"; }
settings_say() { jq -e "$1" "$claude/settings.json" > /dev/null; }
plain='#!/bin/bash\ninput=$(cat)\necho "Opus ⚡ | main"\n'

claude_says 2.1.335
fresh "$plain"
run "$claude" install > /dev/null
check "install connects every event" has "hooks installed: 10 of 10" "$(run "$claude" status)"
check "install keeps the other hooks and rules" settings_say '(.hooks.Stop | length) == 2 and .permissions.deny == ["Read(.env)"]'
check "installing again changes nothing" has "unchanged" "$(run "$claude" install)"
run "$claude" uninstall > /dev/null
check "uninstall restores the settings" cmp "$claude/settings.json" "$root/settings.before"
check "uninstall restores the status line" cmp "$claude/statusline.sh" "$root/status.before"
check "uninstall removes the helper" test ! -e "$helper"

fresh "$plain"
run "$claude" install > /dev/null
run "$work" install > /dev/null
run "$work" uninstall > /dev/null
check "another profile keeps its helper" test -x "$helper"
run "$claude" uninstall > /dev/null
check "the last profile removes it" test ! -e "$helper"

fresh '#!/bin/bash\ninput=$(cat)\nsep="\0"\necho "Opus | main"\n'
run "$claude" install > /dev/null
check "a script with binary data is left alone" cmp "$claude/statusline.sh" "$root/status.before"

echo 'old' > "$helper"
check "an old helper is noticed" has "run install again" "$(run "$claude" status)"

claude_says 2.1.331
fresh "$plain"
check "an old Claude Code is refused" has "too old" "$(run "$claude" install 2>&1 || true)"
check "and its settings stay as they were" cmp "$claude/settings.json" "$root/settings.before"
