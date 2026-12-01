#!/usr/bin/env bash
# Ends the run a session started from Cue's ▸ was recorded as (vocalvideo/cue README "The
# machine's programs"). Any other session has none, and /clear, which leaves the tab, records
# nothing.
[ -x "$HOME/.local/bin/cue" ] && exec "$HOME/.local/bin/cue" record end --hook
exit 0
