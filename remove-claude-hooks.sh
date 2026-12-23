#!/bin/zsh
# Takes NeoIsland's hooks out of Claude Code's settings and leaves everything else, including other hooks.
#   ./remove-claude-hooks.sh [settings file]
set -euo pipefail
settings="${1:-$HOME/.claude/settings.json}"
umask 077
new="$(mktemp "$settings.XXXXXX")"
trap 'rm -f "$new"' EXIT
jq --indent 2 '
    if .hooks then
        .hooks |= (map_values(map(.hooks |= map(select((.command // "") | contains("NeoIsland/claude-hook.sh") | not)) | select(.hooks != [])))
                   | with_entries(select(.value != [])))
        | if .hooks == {} then del(.hooks) else . end
    else . end' "$settings" > "$new"
cp -p "$settings" "$settings.before-removing-neoisland"
chmod "$(stat -f %Lp "$settings")" "$new"
mv "$new" "$settings"
echo "Removed. The previous version is in $settings.before-removing-neoisland"
