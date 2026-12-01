#!/usr/bin/env bash
# Points this session's gh at the repo's Cue app (vocalvideo/cue README "The machine's programs").
# Commits and pushes stay the person's. A session cue started is left as it was started.
set -euo pipefail
cat > /dev/null
[ -n "${CLAUDE_ENV_FILE:-}" ] || exit 0
cue="$HOME/.local/bin/cue"
[ -x "$cue" ] || { echo "gh runs as you, not as this repo's app (cue isn't installed at ~/.local/bin/cue)."; exit 0; }
err=$(mktemp)
trap 'rm -f "$err"' EXIT
if exports=$("$cue" hand 2> "$err"); then echo "$exports" >> "$CLAUDE_ENV_FILE"
else echo "gh runs as you, not as this repo's app ($(tail -1 "$err" | sed -e 's/^cue: //' -e 's/\.$//'))."; fi
