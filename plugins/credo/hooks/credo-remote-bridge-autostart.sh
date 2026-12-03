#!/usr/bin/env bash
#
# credo-remote-bridge-autostart.sh
#
# SessionStart hook: keep the remote agent bridge (scripts/credo-remote-bridge.py, item #224)
# running while it is switched on (/credo:peer-remote start writes the "enabled" marker in
# its state dir; stop removes it). Started DETACHED via the `ensure` subcommand, so this hook
# returns at once: ensure leaves a current/newer daemon alone and replaces an older one after
# a plugin update. The daemon gets its own transient systemd user service (else a double
# fork + setsid, scripts/credo_detach.py), the same pattern as the LAN relay.
#
# It also prints one context line per remote agent (name, kind, aliases, the post command).
# Off: no marker (the default until the owner starts the bridge) or CREDO_REMOTE_BRIDGE=0.
# Always exits 0.

case "${CREDO_REMOTE_BRIDGE:-}" in
  0|false|no|off) exit 0 ;;
esac

state="${CREDO_REMOTE_BRIDGE_DIR:-$HOME/.claude/credo/remote-bridge}"
[ -f "$state/enabled" ] || exit 0

script="${CLAUDE_PLUGIN_ROOT}/scripts/credo-remote-bridge.py"
[ -f "$script" ] || exit 0
# shellcheck source-path=SCRIPTDIR source=credo-python-lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/credo-python-lib.sh" 2>/dev/null || exit 0
credo_find_python || exit 0

if command -v setsid >/dev/null 2>&1; then
  setsid "$CREDO_PYTHON" "$script" ensure </dev/null >/dev/null 2>&1 &
else
  nohup "$CREDO_PYTHON" "$script" ensure </dev/null >/dev/null 2>&1 &
fi

# Context for the session (SessionStart stdout): who the remote agent is, its aliases and
# the exact command to message it, with this session's id filled in.
input="$(cat 2>/dev/null || true)"
sid="$(printf '%s' "$input" | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([A-Za-z0-9._-]*\)".*/\1/p' | head -n 1)"
"$CREDO_PYTHON" "$script" context ${sid:+--session "$sid"} 2>/dev/null
exit 0
