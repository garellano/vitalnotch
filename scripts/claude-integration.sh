#!/bin/bash
# Connects Claude Code to VitalNotch, or disconnects it.
#
#   scripts/claude-integration.sh preview     show what would change, change nothing
#   scripts/claude-integration.sh install     back up, then add the hooks and the status line tap
#   scripts/claude-integration.sh uninstall   remove exactly what install added
#   scripts/claude-integration.sh status
#
# It only appends its own entries. Existing hooks and the output of the status line stay the same.
set -euo pipefail

config=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
settings=$config/settings.json
support="$HOME/Library/Application Support/VitalNotch"
hook=${VITALNOTCH_HOOK:-$support/bin/vitalnotch-hook}
source_hook=$(cd "$(dirname "$0")/.." && pwd)/dist/VitalNotch.app/Contents/Helpers/vitalnotch-hook
marker="# vitalnotch: share the weekly limit with the notch"

events='["UserPromptSubmit","PreToolUse","PostToolBatch","PermissionRequest","PermissionDenied","Stop","StopFailure","Interrupt","SessionEnd"]'
prompts='permission_prompt|elicitation_dialog|elicitation_url_dialog'

die() { echo "error: $*" >&2; exit 1; }
command -v jq >/dev/null || die "jq is required"
[ -f "$settings" ] || die "$settings not found"
jq -e 'type == "object"' "$settings" >/dev/null || die "$settings is not valid JSON"

without_hooks() {
    jq '
      def ours: (.command // "") | endswith("/vitalnotch-hook");
      if .hooks then
        .hooks |= (with_entries(.value |= (map(.hooks |= map(select(ours | not))) | map(select(.hooks | length > 0))))
                   | with_entries(select(.value | length > 0)))
        | if .hooks == {} then del(.hooks) else . end
      else . end' "$settings"
}

with_hooks() {
    without_hooks | jq --arg hook "$hook" --argjson events "$events" --arg prompts "$prompts" '
      def entry($name): {type: "command", command: $hook, args: [$name]} +
        # Only a permission request waits, for an answer from the notch. The terminal asks at the
        # same time and the first answer wins. Without the app the helper ends at once.
        (if $name == "PermissionRequest" then {timeout: 3600} else {async: true, timeout: 5} end);
      reduce $events[] as $e (.; .hooks[$e] += [{hooks: [entry($e)]}])
      | .hooks.Notification += [{matcher: $prompts, hooks: [entry("Notification")]}]'
}

# The script behind the status line, when it is a plain script file that we can extend.
status_script() {
    local command
    command=$(jq -r '.statusLine.command // ""' "$settings")
    command=${command/#\~/$HOME}
    if [ -f "$command" ] && grep -qx 'input=$(cat)' "$command"; then echo "$command"; fi
}

with_tap() {
    grep -vF "$marker" "$1" | awk -v hook="$hook" -v marker="$marker" '
        { print }
        $0 == "input=$(cat)" && !done {
            printf "[ -x \"%s\" ] && printf \"%%s\" \"$input\" | \"%s\" StatusLine >/dev/null 2>&1 & %s\n", hook, hook, marker
            done = 1
        }'
}
without_tap() { grep -vF "$marker" "$1"; }

# Writes through the existing file, so permissions, extended attributes and symlinks survive.
replace() {
    local target=$1 new=$2
    if cmp -s "$target" "$new"; then echo "unchanged  $target"; return; fi
    local backup="$target.vitalnotch-$(date +%Y%m%d-%H%M%S).bak"
    cp -p "$target" "$backup"
    cat "$new" > "$target"
    echo "updated    $target"
    echo "backup     $backup"
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
script=$(status_script)

case "${1:-}" in
preview | install)
    with_hooks > "$work/settings.json"
    jq -e . "$work/settings.json" >/dev/null || die "refusing to write invalid JSON"
    if [ -n "$script" ]; then
        with_tap "$script" > "$work/status.sh"
        bash -n "$work/status.sh" || die "refusing to write a broken status line"
    else
        echo "note: no status line script starting with 'input=\$(cat)' found, so weekly usage stays unknown"
    fi
    if [ "$1" = preview ]; then
        diff -u "$settings" "$work/settings.json" || true
        [ -z "$script" ] || diff -u "$script" "$work/status.sh" || true
        exit 0
    fi
    [ -f "$source_hook" ] || die "run scripts/build-app.sh first"
    mkdir -p "$(dirname "$hook")"
    cp "$source_hook" "$hook.new" && mv -f "$hook.new" "$hook"
    replace "$settings" "$work/settings.json"
    [ -z "$script" ] || replace "$script" "$work/status.sh"
    ;;
uninstall)
    without_hooks > "$work/settings.json"
    replace "$settings" "$work/settings.json"
    if [ -n "$script" ]; then
        without_tap "$script" > "$work/status.sh"
        replace "$script" "$work/status.sh"
    fi
    rm -f "$hook"
    ;;
status)
    count=$(jq '[.hooks // {} | .[][] | .hooks[] | select((.command // "") | endswith("/vitalnotch-hook"))] | length' "$settings")
    echo "hooks installed: $count of 10"
    if [ -n "$script" ] && grep -qF "$marker" "$script"; then echo "weekly usage: connected"; else echo "weekly usage: not connected"; fi
    if [ -x "$hook" ]; then echo "helper: $hook"; else echo "helper: missing"; fi
    ;;
*) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
