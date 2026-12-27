#!/usr/bin/env bash
# Tests for hooks/credo-efficiency.sh (#301): the efficiency guideline reaches main agents
# (SessionStart) and subagents (SubagentStart), on by default, switched off globally or per
# project, and the project value wins in both directions. Everything lives in a temp dir.
set -u
unset BASH_ENV ENV CREDO_SESSION_ID CREDO_DIR CREDO_PROFILE CREDO_TASK_BACKEND CREDO_SESSION_PROJECTS_DIR

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
HOOK="$PLUGIN/hooks/credo-efficiency.sh"
CFG="$HERE/credo-config.sh"
pass=0
fail=0
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
export CLAUDE_CONFIG_DIR="$TMP/cfg" CREDO_GLOBAL="$TMP/global/config" CREDO_PROJECT="$TMP/proj/.credo/config"
mkdir -p "$TMP/cfg" "$TMP/global" "$TMP/proj/.credo"
cd "$TMP/proj" || exit 1

check() { # name want got
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want $2, got $3)"; fi
}
raw() { # event extra-json
    jq -n --arg e "$1" --argjson x "$2" '{session_id: "s-1", hook_event_name: $e} + $x' | bash "$HOOK" 2>/dev/null
}
ctx() { raw "$1" "$2" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null; }
state() { # on|off as seen by a main agent and by a subagent
    local m s
    m="$(ctx SessionStart '{"source": "startup"}')"; s="$(ctx SubagentStart '{"agent_type": "general-purpose"}')"
    printf '%s/%s' "$([ -n "$m" ] && echo on || echo off)" "$([ -n "$s" ] && echo on || echo off)"
}
layers() { # global-value project-value ("" = the layer does not set the key)
    rm -f "$CREDO_GLOBAL" "$CREDO_PROJECT"
    [ -z "$1" ] || printf 'efficiency:\n  enabled: %s\n' "$1" > "$CREDO_GLOBAL"
    [ -z "$2" ] || printf 'efficiency:\n  enabled: %s\n' "$2" > "$CREDO_PROJECT"
}
has() { case "$3" in *"$2"*) check "$1" yes yes ;; *) check "$1" yes no ;; esac; }
file_has() { if grep -qF -- "$3" "$2"; then check "$1" yes yes; else check "$1" yes no; fi; }

# --- on by default, for every start and every kind of subagent ------------------------
layers "" ""
check "builtin default" "true" "$(CREDO_SKIP_ENSURE=1 "$CFG" get efficiency.enabled 2>/dev/null)"
check "default: main agent and subagent get it" "on/on" "$(state)"
for src in startup resume clear compact fork; do
    has "session start ($src)" "[credo-efficiency]" "$(ctx SessionStart "{\"source\": \"$src\"}")"
done
for t in general-purpose Explore Plan custom-agent; do
    has "subagent $t" "[credo-efficiency]" "$(ctx SubagentStart "{\"agent_type\": \"$t\"}")"
done
check "event name is echoed (main)" "SessionStart" "$(raw SessionStart '{}' | jq -r .hookSpecificOutput.hookEventName)"
check "event name is echoed (subagent)" "SubagentStart" "$(raw SubagentStart '{}' | jq -r .hookSpecificOutput.hookEventName)"
check "another event: no text" "" "$(raw PreToolUse '{}')"
check "gsd backend keeps it" "on/on" "$(CREDO_TASK_BACKEND=gsd state)"
check "broken stdin: silent" "" "$(printf 'no json' | bash "$HOOK" 2>&1)"
check "no config file is created by the hook" "no" "$([ -e "$CREDO_GLOBAL" ] && echo yes || echo no)"

# --- the switch: global, project, and the project wins in both directions --------------
layers false ""; check "global off" "off/off" "$(state)"
layers "" false; check "project off" "off/off" "$(state)"
layers false true; check "global off, project on" "on/on" "$(state)"
layers true false; check "global on, project off" "off/off" "$(state)"
for v in off no 0 False '"false"'; do layers "$v" ""; check "value $v switches it off" "off/off" "$(state)"; done
layers maybe ""; check "unknown value keeps the default" "on/on" "$(state)"
printf 'efficiency: [\n' > "$CREDO_GLOBAL"; check "unreadable config keeps the default" "on/on" "$(state)"
layers "" ""

# --- content: the eight points, the owner's correction, the mandatory steps ------------
T="$(ctx SessionStart '{}')"
for n in 1 2 3 4 5 6 7 8; do has "point $n" "
$n. " "$T"; done
has "smaller pieces are no optimisation" "Cutting a task into smaller pieces is no optimisation." "$T"
has "mandatory steps stay" "Tests, audits, verify and the done gate stay mandatory." "$T"
has "a bare passed is no evidence" 'a bare "passed" is no evidence' "$T"
has "delegation limit" "give the brief a limit for each expensive step" "$T"
check "short enough to arrive whole (< 2000 characters)" yes "$([ "${#T}" -lt 2000 ] && echo yes || echo "no: ${#T}")"

# --- wiring ---------------------------------------------------------------------------
for ev in SessionStart SubagentStart; do
    check "hooks.json registers it for $ev" 1 "$(jq --arg e "$ev" '[.hooks[$e][].hooks[] | select(.command | contains("credo-efficiency.sh"))] | length' "$PLUGIN/hooks/hooks.json")"
done
check "hook is executable" yes "$([ -x "$HOOK" ] && echo yes || echo no)"
file_has "setup asks per project" "$PLUGIN/commands/setup.md" "source efficiency.enabled"
file_has "setup-for-extern asks" "$PLUGIN/commands/setup-for-extern.md" "efficiency.enabled"
file_has "migrate command asks" "$PLUGIN/commands/migrate.md" "efficiency.enabled"
file_has "migrate skill asks" "$PLUGIN/skills/migrate/SKILL.md" "efficiency.enabled"
file_has "audit reuses recorded evidence" "$PLUGIN/skills/audit/SKILL.md" "**Existing evidence.**"
file_has "full suite once per tree" "$PLUGIN/skills/orchestration/SKILL.md" "A green full run counts for exactly the tree it ran on"

echo "test-credo-efficiency: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
