#!/usr/bin/env bash
# Points this session's gh at the repo's Cue app (vocalvideo/cue README "The machine's programs").
# Commits and pushes stay the person's. A session cue started is left as it was started.
set -euo pipefail
input=$(cat)

# A session a person starts is told when the checkout's main is behind origin's, so it branches
# from origin/main (vocalvideo/cue#92). main is never moved: other sessions share the checkout.
if [ -z "${CUE_RUN:-}" ]; then
  case "$(jq -r '.source // empty' <<< "$input" 2> /dev/null)" in
    startup|clear|"")
      ( cd "${CLAUDE_PROJECT_DIR:-.}" && timeout 15 git fetch --quiet origin main 2> /dev/null \
        && behind=$(git rev-list --count refs/heads/main..refs/remotes/origin/main 2> /dev/null) && [ "$behind" != 0 ] \
        && echo "Local main is $behind commit$([ "$behind" = 1 ] || echo s) behind origin/main; branch from origin/main." ) || true ;;
  esac
fi
[ -n "${CLAUDE_ENV_FILE:-}" ] || exit 0
cue="$HOME/.local/bin/cue"
[ -x "$cue" ] || { echo "gh runs as you, not as this repo's app (cue isn't installed at ~/.local/bin/cue)."; exit 0; }
err=$(mktemp)
trap 'rm -f "$err"' EXIT
if exports=$("$cue" hand 2> "$err"); then echo "$exports" >> "$CLAUDE_ENV_FILE"
else echo "gh runs as you, not as this repo's app ($(tail -1 "$err" | sed -e 's/^cue: //' -e 's/\.$//'))."; fi
