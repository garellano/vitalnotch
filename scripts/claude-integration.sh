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
prompts='permission_prompt|elicitation_dialog|elicitation_url_dialog|elicitation_response|elicitation_complete'
# The first version that knows every event above. An older one warns about the settings each time it starts.
oldest=2.1.335

die() { echo "error: $*" >&2; exit 1; }
command -v jq >/dev/null || die "jq is required"
[ -f "$settings" ] || die "$settings not found"
jq -e 'type == "object"' "$settings" >/dev/null || die "$settings is not valid JSON"

without_hooks() {
    jq --arg hook "$hook" '
      def ours: .command == $hook;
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
    # -I leaves out files with binary data, which grep would replace with a message further down.
    if [ -f "$command" ] && grep -qxI 'input=$(cat)' "$command"; then echo "$command"; fi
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

check_version() {
    local version
    version=$(claude --version 2>/dev/null | grep -oE '^[0-9]+\.[0-9]+\.[0-9]+') || return 0
    [ "$(printf '%s\n' "$oldest" "$version" | sort -V | head -n 1)" = "$oldest" ] || die "Claude Code $version is too old, $oldest or later is needed"
}

# Every profile shares one helper, so it stays while another one uses it.
used_elsewhere() {
    local other
    for other in "$HOME"/.claude*/settings.json; do
        [ -f "$other" ] && ! [ "$other" -ef "$settings" ] && jq -e --arg hook "$hook" '[.hooks // {} | .. | .command? // empty] | index($hook)' "$other" >/dev/null 2>&1 && return 0
    done
    return 1
}

# Swaps the file in one step, so an interruption never leaves half of it. The copy keeps permissions
# and extended attributes, and a symlink keeps pointing to the same file.
replace() {
    local target=$1 new=$2 real backup
    if cmp -s "$target" "$new"; then echo "unchanged  $target"; return; fi
    backup="$target.vitalnotch-$(date +%Y%m%d-%H%M%S).bak"
    real=$(realpath "$target")
    cp -p "$target" "$backup"
    cp -p "$real" "$real.vitalnotch-new"
    cat "$new" > "$real.vitalnotch-new"
    mv -f "$real.vitalnotch-new" "$real"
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
    check_version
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
    if used_elsewhere; then echo "kept       $hook, another profile uses it"; else rm -f "$hook"; fi
    ;;
status)
    count=$(jq --arg hook "$hook" '[.hooks // {} | .[][] | .hooks[] | select(.command == $hook)] | length' "$settings")
    echo "hooks installed: $count of 10"
    if [ -n "$script" ] && grep -qF "$marker" "$script"; then echo "weekly usage: connected"; else echo "weekly usage: not connected"; fi
    if ! [ -x "$hook" ]; then echo "helper: missing"
    elif [ -f "$source_hook" ] && ! cmp -s "$source_hook" "$hook"; then echo "helper: not the one of this build, run install again"
    else echo "helper: $hook"; fi
    ;;
*) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
