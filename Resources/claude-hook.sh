#!/bin/sh
# NeoIsland's Claude Code hook. Claude Code runs it as:  claude-hook.sh <event name> <Claude Code's process id>
#
# It leaves one tiny file per conversation, such as "working 1234", for NeoIsland to read. That state, the
# process id and the random session and agent ids are all it ever stores. Hook input can contain prompts and
# code, so it is ignored where possible. Where a subagent may be involved, plutil picks out agent_id only.
#
# It prints nothing, because Claude Code can add a hook's output to the conversation.
exec >/dev/null 2>&1
umask 077

folder="$HOME/Library/Application Support/NeoIsland/Claude"
session=$CLAUDE_CODE_SESSION_ID
[ -d "$folder" ] || exit 0 # Turned off in NeoIsland, or NeoIsland was removed.
case $session in '' | *[!A-Za-z0-9-]*) exit 0 ;; esac
case $2 in '' | *[!0-9]*) exit 0 ;; esac

main="$folder/$session"
case $1 in
    UserPromptSubmit) state=working file=$main ;;
    Stop) state=finished file=$main ;;
    StopFailure) state=failed file=$main ;;
    Interrupt | SessionEnd) rm -f "$main" "$main".*; exit 0 ;;
    SubagentStart | PostToolBatch | ElicitationResult) state=working file= ;;
    PermissionRequest | PreToolUse | Elicitation) state=waiting file= ;;
    SubagentStop) state= file= ;;
    *) exit 0 ;;
esac

if [ -z "$file" ]; then
    agent=$(/usr/bin/plutil -extract agent_id raw -o - -) || agent=
    case $agent in
        *[!A-Za-z0-9_@-]*) exit 0 ;;
        '') file=$main ;;
        *) file=$main.$agent ;;
    esac
fi
if [ -z "$state" ]; then
    # Claude Code's own helpers send SubagentStop too, some without an id. They never had a file.
    [ "$file" = "$main" ] || rm -f "$file"
    exit 0
fi

# Write aside, then rename, so NeoIsland never reads half a file.
draft="$folder/.$$"
echo "$state $2" >"$draft" && mv -f "$draft" "$file"
exit 0
