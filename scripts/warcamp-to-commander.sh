#!/usr/bin/env bash
# warcamp-to-commander.sh FILE — PreToolUse hook of a soldier's C13 thread. FILE holds the commander's id.
# It allows a message to the commander; silence leaves every other call to dontAsk, which refuses it.
c="$(cat -- "${1:-}" 2>/dev/null)"
[ -n "$c" ] || exit 0
jq -e --arg c "$c" '.tool_name == "mcp__t3-code__j5_send_message" and .tool_input.to == $c' >/dev/null 2>&1 || exit 0
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow"}}\n'
