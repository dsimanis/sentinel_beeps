#!/bin/bash
# Only exit code 2 blocks a tool call, so failing to read the input must also exit 2.

block() {
  echo "Blocked by the protect-entitlements hook: $1" >&2
  exit 2
}

input=$(cat)
path=$(/usr/bin/jq -r '.tool_input.file_path // empty' <<<"$input") || block "can't read the hook input."
command=$(/usr/bin/jq -r '.tool_input.command // empty' <<<"$input") || block "can't read the hook input."

reason="Resources/Entitlements.plist sets what the signed app is allowed to do. Don't try another way to change it. Show the user the change you want and let them make it. To read it, use the Read tool."

# The macOS file system usually ignores case.
shopt -s nocasematch

if [[ $path == */Resources/Entitlements.plist || $path -ef "${CLAUDE_PROJECT_DIR:-.}/Resources/Entitlements.plist" ]]; then
  block "$reason"
fi

if [[ $command == *Entitlements.plist* ]]; then
  block "$reason"
fi

exit 0
