#!/usr/bin/env bash
# credo-efficiency.sh - credo plugin (SessionStart and SubagentStart hook)
#
# Purpose: the efficiency guideline (#301). Every main agent gets it at each session start
# (startup, resume, clear, compact, fork) and every subagent, Explore and Plan included, gets
# it with its brief, in every project, without a project rule. Like the model preset it does
# not depend on the credo decision or the task backend.
#
# Its own hook on purpose: the context of credo-session-start.sh is over the inline limit, so
# only its first ~2 KB stay visible. This text is short enough to arrive whole.
#
# Off switch: config key efficiency.enabled (default true), resolved like every key
# (project > profile > global > builtin). false, off, no or 0 -> no text for main agents and
# subagents. An unreadable config counts as the default (on).
#
# Failure-safe: ANY problem -> exit 0 with no output.

command -v jq >/dev/null 2>&1 || exit 0
INPUT=$(cat 2>/dev/null) || exit 0
event=$(printf '%s' "$INPUT" | jq -r '.hook_event_name // ""' 2>/dev/null) || exit 0
case "$event" in SessionStart|SubagentStart) ;; *) exit 0 ;; esac
session_id=$(printf '%s' "$INPUT" | jq -r '.session_id // ""' 2>/dev/null) || session_id=""

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)" || exit 0
# A fresh linked worktree has no .credo/config until its setup ran: read the switch from the
# main checkout then. Only the directory changes, so a session pin still wins.
top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
if [ -n "$top" ] && [ ! -e "$top/.credo/config" ]; then
    common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || common=""
    case "$common" in
        */.git) [ ! -f "${common%/.git}/.credo/config" ] || cd "${common%/.git}" 2>/dev/null || : ;;
    esac
fi
cfg_get() { CREDO_SKIP_ENSURE=1 CREDO_SESSION_ID="$session_id" "$HOOK_DIR/../scripts/credo-config.sh" get "$1" 2>/dev/null; }
# The short form "efficiency: false" has no enabled key: read the plain value then.
enabled="$(cfg_get efficiency.enabled)" || enabled="$(cfg_get efficiency)" || enabled=""
case "$(printf '%s' "$enabled" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')" in
    false|off|no|0) exit 0 ;;
esac

read -r -d '' TEXT <<'T'
[credo-efficiency] Efficiency guideline: finish the same task much faster by optimising the work, never by doing less of it.
1. Quality first: faster counts only with an equal or better result, shown by evidence. Tests, audits, verify and the done gate stay mandatory. Reuse never replaces a check you are told to do yourself (an auditor runs the relevant tests once).
2. Nothing twice: before a build, test, measurement or audit, look for a result for the same inputs (same git tree or content, command, parameters). Reuse it when command and output are on record, a bare "passed" is no evidence. A repeat needs a reason; repeat runs of an unchanged state only for tests with a random or timing part.
3. Redo only what the change really touches.
4. Smallest meaningful sample first, the full run once at the end. Read an expensive test or measuring program against the current code before starting it.
5. What counts is the total time from the change to the verified result. Cutting a task into smaller pieces is no optimisation.
6. Measure instead of guessing: note the run times of slow steps, name the biggest time sink with its cause and fix it (outside your task: report it).
7. Audits check existing expensive evidence by samples instead of producing everything again.
8. Keep improving without asking, within your task and the given approvals, as long as quality does not drop.
When you delegate, give the brief a limit for each expensive step (for example "full build at most once, at the end"). Project rules and the credo skills win over this guideline.
T

jq -n --arg ctx "$TEXT" --arg ev "$event" \
    '{hookSpecificOutput: {hookEventName: $ev, additionalContext: $ctx}, suppressOutput: true}' 2>/dev/null
exit 0
