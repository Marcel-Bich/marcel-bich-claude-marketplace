#!/bin/bash
# A host BASH_ENV can prepend PATH dirs in every non-interactive bash and shadow a fake (#294).
unset BASH_ENV ENV
# Tests for credo_pane_wake.py against a pane that draws typed text late and piece by piece
# (item 312), as Claude Code does on a busy machine.
#
# NOTHING real is ever typed into: the pane is a model inside the test process (field = what the
# session really holds, shown = what a capture sees), no tmux is started.
#
# It checks:
#   - a line that is drawn slowly is submitted once it stands there complete, without a false abort
#   - other text or a dialog stops the wait at once, Enter is never pressed then
#   - an abort while the line is still being drawn takes it back once it is there
#   - a line that stayed is noted and removed by the next writer, which then does its own work;
#     with other text next to it, in another session, or without a note nothing is touched
#
# Usage: bash test-credo-pane-wake.sh

set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PY="$(command -v python3)" || { echo "test-credo-pane-wake: SKIP (no python3)"; exit 0; }
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export CREDO_PANE_LOCK_DIR="$TMP/locks"

cat > "$TMP/model.py" <<'PYEOF'
import json, os, subprocess, sys, threading, time
sys.path.insert(0, sys.argv[1])
import credo_pane_wake as wk
guard = wk.guard
R = "─" * 60
LINE = "/compact Afterwards reload docs/handoff.md and continue from it."


def t(name, cond):
    print(("ok " if cond else "bad ") + name, flush=True)


class M:
    """The modelled pane. Typed text is in `field` at once but drawn over `slow` seconds."""
    def __init__(self, slow=0.0, field=""):
        self.slow, self.field, self.base, self.at = slow, field, field, 0.0
        self.submits, self.keys, self.dialog, self.on_type = [], [], False, None
        self.swallow = False

    def shown(self):
        part = 1.0 if not self.slow else min(1.0, (time.monotonic() - self.at) / self.slow)
        new = self.field[len(self.base):]
        # three steps, so that a capture sees nothing, then a beginning, then all of it
        return self.base + new[:int(len(new) * int(part * 3) / 3)]


def capture(pane, sock=None):
    if m.dialog:
        return "\n".join(["● Pick one?", "", "❯ 1. Alpha", "  2. Beta", "",
                          "Enter to select · Esc to cancel", ""])
    return "\n".join(["● Done.", "", R, "❯ " + m.shown(), R, "  ? for shortcuts", ""])


def send_keys(plan, keys, literal=False):
    if literal:
        m.base, m.at = m.field, time.monotonic()
        m.field += keys
        if m.on_type:
            m.on_type()
        return True
    m.keys.append(keys)
    if keys == "Enter" and not m.swallow:
        m.submits.append(m.field)
        m.field = m.base = ""
    return True


def send_key_list(plan, keys):
    n = list(keys).count("BSpace")
    m.keys += list(keys)
    if n:
        m.field = m.base = m.field[:-n]
    return True


guard.capture = capture
guard.pane_info = lambda pane, sock=None: {"pane": pane, "pid": 1, "in_mode": False, "dead": False}
wk.send_keys, wk.send_key_list = send_keys, send_key_list
TIM = {"poll": 0.05, "recheck": 0.05, "key_pause": 0.05, "confirm_wait": 1.0, "type_pause": 0.0,
       "settle_wait": 1.0, "lock_wait": 2.0, "blocked_notify": 0.0}
log = []
stopped = [False]


def pane(start="1", **tim):
    plan = {"pane": "%5", "socket": os.path.join(os.environ["CREDO_PANE_LOCK_DIR"], "sock"),
            "target_pid": 1, "target_start": start}
    return wk.Pane(plan, lambda *a: None, lambda: stopped[0], log.append, dict(TIM, **tim))


def run(p, text=LINE, wait=1.0):
    """One writer as the self-* workers do it: wait for the turn, type, Enter."""
    try:
        with wk.typing_turn(p, wait):
            return wk.type_and_enter(p, text)
    except wk.StepFailed as exc:
        return str(exc.args[0])
    except wk.Cancelled:
        return "cancelled"


NOTE = wk._lock_of(pane()).path + ".left"


def drop_note():
    if os.path.exists(NOTE):
        os.unlink(NOTE)


# drawn within the confirm wait: submitted exactly once, nothing left
m = M(slow=0.6)
t("slow pane: the line is submitted once it is complete", run(pane()) is True)
t("slow pane: exactly the typed line", m.submits == [LINE] and m.field == "")
t("slow pane: no note", not os.path.exists(NOTE))

# the user types into the field right after it: no Enter, nothing removed, no long wait
m = M()
m.on_type = lambda: setattr(m, "field", m.field + " and my words")
began = time.monotonic()
got = run(pane(confirm_wait=5.0, settle_wait=5.0))
t("foreign text: no Enter", got == "failed: typed text not confirmed" and not m.submits)
t("foreign text: nothing removed", m.field == LINE + " and my words" and "BSpace" not in m.keys)
t("foreign text: stops at once", time.monotonic() - began < 3.0)
m.on_type = None
# ... and the next writer leaves it alone as well
got = run(pane(), wait=0.3)
t("foreign text: the next writer types and removes nothing",
  got == "failed: not idle" and m.field == LINE + " and my words" and "BSpace" not in m.keys)
# the user goes on alone: an old note never removes anything and is dropped
json.dump({"text": LINE, "at": time.time() - 61, "target_pid": 1, "target_start": "1"},
          open(NOTE, "w"))
run(pane(), wait=0.2)
t("foreign text: the old note is dropped",
  not os.path.exists(NOTE) and m.field == LINE + " and my words")

# a dialog opens after the typing
drop_note()
m = M()
m.on_type = lambda: setattr(m, "dialog", True)
got = run(pane())
t("dialog after typing: no key at all", got == "failed: typed text not confirmed" and not m.keys)
m.dialog, m.on_type = False, None
t("dialog after typing: the next writer removes the line and submits its own",
  run(pane(), "/reload-plugins") is True and m.submits == ["/reload-plugins"] and m.field == "")

# aborted while it is still being drawn: taken back once it is there
drop_note()
m = M(slow=0.6)
m.on_type = lambda: stopped.__setitem__(0, True)
got = run(pane())
stopped[0] = False
t("cancelled while drawing: the line is taken back", got == "cancelled" and m.field == "")
t("cancelled while drawing: no Enter, no note", not m.submits and not os.path.exists(NOTE))

# drawn only after every wait is over: it stays, the next writer clears it and does its work
m = M(slow=6.0)
got = run(pane(confirm_wait=0.3, settle_wait=0.3))
t("very slow pane: no Enter, the line stays", got == "failed: typed text not confirmed"
  and not m.submits and m.field == LINE)
t("very slow pane: the line is noted", os.path.exists(NOTE))
m.slow = 0.0
t("left line: the next writer submits only its own text",
  run(pane()) is True and m.submits == [LINE] and m.field == "")
t("left line: the note is gone", not os.path.exists(NOTE))

# Enter without effect: noted as well
m = M()
m.swallow = True
t("Enter without effect: unconfirmed", run(pane(confirm_wait=0.3)) is False and m.field == LINE)
m.swallow = False
t("Enter without effect: the next writer clears the line",
  run(pane(), "/reload-skills") is True and m.submits == ["/reload-skills"])

# never touched: the same text without a note, and a note of another Claude process
drop_note()
m = M(field=LINE)
t("no note: the same line counts as user text",
  run(pane(), wait=0.2) == "failed: not idle" and m.field == LINE and not m.keys)
json.dump({"text": LINE, "at": time.time(), "target_pid": 1, "target_start": "0"}, open(NOTE, "w"))
t("note of another process: untouched, note dropped",
  run(pane(), wait=0.2) == "failed: not idle" and m.field == LINE and not m.keys
  and not os.path.exists(NOTE))
for bad in ("", "[]", '{"text": 1}'):
    open(NOTE, "w").write(bad)
    t("broken note %r: untouched, note dropped" % bad, run(pane(), wait=0.2) == "failed: not idle"
      and m.field == LINE and not m.keys and not os.path.exists(NOTE))

# --- the wait keeps looking for a left line, and a note never outlives its reason ---
def note(at=None):
    json.dump({"text": LINE, "at": time.time() if at is None else at, "target_pid": 1,
               "target_start": "1"}, open(NOTE, "w"))


def later(seconds, func):
    timer = threading.Timer(seconds, func)
    timer.start()
    return timer


def user_adds():
    m.field = m.base = LINE + " mine"


# a dialog hides the field when the writer starts: the line goes once the dialog is closed
drop_note()
m = M(field=LINE)
m.dialog = True
note()
timer = later(0.4, lambda: setattr(m, "dialog", False))
got = run(pane(), "/reload-plugins", wait=4.0)
timer.join()
t("left line behind a dialog: removed when the dialog closes",
  got is True and m.submits == ["/reload-plugins"])

# the line is not drawn yet when the next writer comes: nothing is typed on top of it
drop_note()
m = M(slow=1.2)
send_keys(None, LINE, literal=True)
note()
got = run(pane(confirm_wait=4.0), "/reload-plugins", wait=6.0)
t("left line still undrawn: the next writer waits for it, then removes it",
  got is True and m.submits == ["/reload-plugins"] and m.field == "")


# the tmux call that types times out although the text arrived
def timed_out():
    raise subprocess.TimeoutExpired("tmux", 10)


drop_note()
m = M()
m.on_type = timed_out
try:
    got = run(pane())
except subprocess.SubprocessError:
    got = "crashed"
t("tmux call timed out while typing: reported, the line is taken back",
  got == "failed: send-keys" and m.field == "" and not m.submits)


# stopped a second time while the line is being taken back: the note is there already
def stopped_again(*a, **k):
    raise wk.Cancelled()


drop_note()
m = M(slow=6.0)
real_take_back, wk.take_back = wk.take_back, stopped_again
got = run(pane(confirm_wait=0.2))
wk.take_back = real_take_back
t("stopped while taking back: the line is noted", got == "cancelled" and os.path.exists(NOTE))

# no key into a running voice call
drop_note()
m = M(field=LINE)
note()
real_call, guard.call_line = guard.call_line, lambda text: "call"
run(pane(), wait=0.2)
guard.call_line = real_call
t("voice call running: no key is sent", m.field == LINE and not m.keys)

# a noted line that is gone: the next own line that is submitted ends the note
drop_note()
m = M()
wk.note_left(pane(), LINE)
with wk._pane_locked(pane()):
    wk.type_and_enter(pane(), "/reload-plugins")
t("a submitted own line ends an older note", m.submits == ["/reload-plugins"]
  and not os.path.exists(NOTE))

# Enter took effect only after the confirm wait: the next writer is not held up
drop_note()
m = M()
m.swallow = True
run(pane(confirm_wait=0.3), "/reload-plugins")
m.swallow, m.field, m.base = False, "", ""
began = time.monotonic()
got = run(pane(), "/reload-skills", wait=5.0)
t("late Enter: the next writer is not held up", got is True and time.monotonic() - began < 2.0
  and not os.path.exists(NOTE))

# the line stood next to the user's words, he cleared the field: the next writer is not held up
drop_note()
m = M()
m.on_type = user_adds
run(pane())
m.on_type, m.field, m.base = None, "", ""
began = time.monotonic()
got = run(pane(), "/reload-skills", wait=5.0)
t("field cleared by the user: the next writer is not held up", got is True
  and time.monotonic() - began < 2.0)

# the user adds words while the line is looked at: nothing is removed
drop_note()
m = M(field=LINE)
note()
timer = later(0.2, user_adds)
run(pane(recheck=0.6), wait=0.2)
timer.join()
t("words added during the look: nothing removed", m.field == LINE + " mine"
  and "BSpace" not in m.keys)

# the user adds words right when a late line is complete: no Enter
drop_note()
m = M(slow=0.3)
m.on_type = lambda: later(0.5, user_adds)
got = run(pane(key_pause=0.25))
time.sleep(0.5)
t("words added to a late line: no Enter", got == "failed: typed text not confirmed"
  and not m.submits and m.field == LINE + " mine")
PYEOF

PASS=0; FAIL=0
"$PY" "$TMP/model.py" "$SCRIPT_DIR" > "$TMP/out" 2> "$TMP/err"; rc=$?
while read -r r name; do
    if [ "$r" = ok ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL $name"; fi
done < "$TMP/out"
if [ "$rc" -ne 0 ] || [ "$PASS" -eq 0 ]; then FAIL=$((FAIL + 1)); echo "FAIL model crashed (rc $rc)"; tail -5 "$TMP/err"; fi

echo "test-credo-pane-wake: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
