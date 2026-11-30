#!/usr/bin/env python3
"""credo-subagent-bg-guard.py - SubagentStop hook: no finish with own background work alive (#215).

A subagent may run background work (run_in_background Bash, Monitor, background Agent) to
work in parallel, but it must stop everything it started before it finishes. Background
work left running wakes the finished agent each time it ends, and every wake reaches the
main agent as another task-notification.

The hook reads the subagent's own transcript (agent_transcript_path from the hook input,
else <session transcript dir>/<session id>/subagents/agent-<agent_id>.jsonl) and collects:
  started  the task ids from tool results: Bash "backgroundTaskId" (run_in_background and
           commands moved to the background after their timeout), Monitor "taskId",
           Agent "agentId" with status "async_launched";
  ended    a <task-notification> for that id with status completed, failed, killed or
           stopped (the harness writes it into the subagent transcript), a TaskStop
           (task_id) or KillShell (shell_id) call for that id, or a non-persistent Monitor
           whose timeoutMs has passed.
Started and not ended = still alive.

Browser tabs (#221): Playwright MCP tabs the subagent opened and did not close (scan_tabs).
The shared browser lives in the main session, so a tab left open outlives the subagent and
holds RAM. Opened = browser_tabs new (also a failed page load, which leaves a chrome-error://
tab); closed = browser_tabs close, browser_close, or a later tab listing without it. A
navigate never counts as opening a tab (it may run in a tab of someone else). When unsure,
there is no block.

Then the finish is blocked once with a reason that lists them (id + short command, tabs by
short URL) and "stop / close these first, then finish". At most 2 blocks per
subagent (state file <config>/credo/subagent-bg/<session_id>/<agent_id>); the next stop is
let through with a line in <config>/credo/logs/subagent-bg-guard.log.

Fail open: a missing transcript, a parse error or any other problem lets the stop through
without output. Off with CREDO_SUBAGENT_BG_GUARD=0. Hooks start it through hooks/credo-py.sh.
"""
import datetime
import json
import os
import re
import sys

MAX_BLOCKS = 2
ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
SID_RE = re.compile(r"^[A-Za-z0-9._-]{1,128}$")
BLOCK_RE = re.compile(r"<task-notification>(.*?)</task-notification>", re.S)
TID_RE = re.compile(r"<task-id>([A-Za-z0-9_-]{1,64})</task-id>")
STATUS_RE = re.compile(r"<status>(completed|failed|killed|stopped)</status>")
END_STATUSES = ("completed", "failed", "killed", "stopped")
PW_TOOL_RE = re.compile(r"^mcp__[A-Za-z0-9_-]*playwright[A-Za-z0-9_-]*__(browser_[a-z_]+)$")
TAB_LINE_RE = re.compile(r"^- (\d+): (\(current\) )?\[.*\]\((\S+?)\)(?: \[[^\]]*\])?\s*$", re.M)
PAGE_URL_RE = re.compile(r"^- Page URL: (\S+)\s*$", re.M)
CHROME_ERROR = "chrome-error://chromewebdata/"


def config_dir():
    return os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")


def log(line):
    path = os.environ.get("CREDO_SUBAGENT_BG_GUARD_LOG") or os.path.join(
        config_dir(), "credo", "logs", "subagent-bg-guard.log")
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        stamp = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
        with open(path, "a", encoding="utf-8") as fh:
            fh.write("%s %s\n" % (stamp, line))
    except OSError:
        pass


def transcript_path(data, agent_id):
    path = data.get("agent_transcript_path")
    if isinstance(path, str) and path and os.path.isfile(path):
        return path
    main = data.get("transcript_path")
    if not isinstance(main, str) or not main.endswith(".jsonl"):
        return None
    path = os.path.join(main[:-len(".jsonl")], "subagents", "agent-%s.jsonl" % agent_id)
    return path if os.path.isfile(path) else None


def parse_ts(value):
    if not isinstance(value, str) or not value:
        return None
    try:
        return datetime.datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def short(text, limit=80):
    text = " ".join(str(text or "").split())
    return text if len(text) <= limit else text[:limit - 3] + "..."


def end_ids_in(text):
    ids = set()
    for block in BLOCK_RE.findall(text):
        tid = TID_RE.search(block)
        if tid and STATUS_RE.search(block):
            ids.add(tid.group(1))
    return ids


def scan(path, now):
    """Return {task_id: label} of background tasks started and not ended."""
    uses = {}
    started = {}
    ended = set()
    monitors = {}
    with open(path, encoding="utf-8", errors="replace") as fh:
        for raw in fh:
            raw = raw.strip()
            if not raw:
                continue
            try:
                entry = json.loads(raw)
            except ValueError:
                continue
            if not isinstance(entry, dict):
                continue
            if "<task-notification>" in raw:
                # decoded strings anywhere in the entry (message content, queued_command
                # attachments) carry the notification text
                ended |= end_ids_in(json.dumps(entry, ensure_ascii=False).replace("\\n", "\n"))
            message = entry.get("message")
            content = message.get("content") if isinstance(message, dict) else None
            if not isinstance(content, list):
                continue
            for item in content:
                if not isinstance(item, dict):
                    continue
                if item.get("type") == "tool_use":
                    name = item.get("name")
                    args = item.get("input") if isinstance(item.get("input"), dict) else {}
                    uses[item.get("id")] = (name, args)
                    if name in ("TaskStop", "KillShell"):
                        for key in ("task_id", "shell_id"):
                            if isinstance(args.get(key), str):
                                ended.add(args[key])
                elif item.get("type") == "tool_result":
                    use = uses.get(item.get("tool_use_id"))
                    result = entry.get("toolUseResult")
                    if not use or not isinstance(result, dict):
                        continue
                    name, args = use
                    tid, label = None, None
                    if name == "Bash" and result.get("backgroundTaskId"):
                        tid = result.get("backgroundTaskId")
                        label = "Bash: " + short(args.get("description") or args.get("command"))
                    elif name == "Monitor" and result.get("taskId"):
                        tid = result.get("taskId")
                        label = "Monitor: " + short(args.get("description") or args.get("command"))
                        if not result.get("persistent"):
                            start = parse_ts(entry.get("timestamp"))
                            timeout = result.get("timeoutMs")
                            if start is not None and isinstance(timeout, (int, float)):
                                monitors[tid] = start + timeout / 1000.0
                    elif name in ("Agent", "Task") and result.get("status") == "async_launched" \
                            and result.get("agentId"):
                        tid = result.get("agentId")
                        label = "Agent: " + short(args.get("description"))
                    if isinstance(tid, str) and ID_RE.match(tid):
                        started[tid] = label
    for tid, deadline in monitors.items():
        if deadline < now:
            ended.add(tid)
    return {tid: label for tid, label in started.items() if tid not in ended}


def result_text(item):
    content = item.get("content")
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(part.get("text", "") for part in content
                         if isinstance(part, dict) and isinstance(part.get("text"), str))
    return ""


def tab_snapshot(name, text):
    """Return (urls, current_url) of the last tab listing in a result, urls None when the
    result holds no listing. Listings: "### Open tabs" of any tool, "### Result" of
    browser_tabs and browser_close ("No open tabs." = empty)."""
    urls, current = None, None
    for section in ("\n" + text).split("\n### ")[1:]:
        head, _, body = section.partition("\n")
        head = head.strip()
        if head != "Open tabs" and not (head == "Result" and name in ("browser_tabs", "browser_close")):
            continue
        found = TAB_LINE_RE.findall(body)
        if found:
            urls = [url for _, _, url in found]
            current = next((url for _, mark, url in found if mark), None)
        elif head == "Result" and body.lstrip().startswith("No open tabs"):
            urls, current = [], None
    if current is None:
        page = PAGE_URL_RE.search(text)
        current = page.group(1) if page else None
    return urls, current


def short_url(url, limit=60):
    url = re.sub(r"^[a-z]+://", "", str(url or ""))
    return url if len(url) <= limit else url[:limit - 3] + "..."


def scan_tabs(path):
    """Return labels of Playwright MCP tabs the agent opened and did not close.

    Opened: a successful browser_tabs new, or a failed one whose page load failed (net::ERR_
    leaves a chrome-error:// tab). Closed: a successful browser_tabs close (one tab, the one
    the index or current tab names, else the newest own tab), browser_close (all), or a tab
    listing that no longer shows the tab (closed by someone else). A navigate only updates the
    URL of an own selected tab; it never counts as opening one (shared browser, unsure)."""
    own = []  # dicts {"url", "failed"}; identity matters
    cur = None  # own tab currently selected, else None
    last = None  # last tab listing (list of urls)
    uses = {}
    with open(path, encoding="utf-8", errors="replace") as fh:
        for raw in fh:
            if "browser_" not in raw and "tool_result" not in raw:
                continue
            try:
                entry = json.loads(raw)
            except ValueError:
                continue
            message = entry.get("message") if isinstance(entry, dict) else None
            content = message.get("content") if isinstance(message, dict) else None
            if not isinstance(content, list):
                continue
            for item in content:
                if not isinstance(item, dict):
                    continue
                if item.get("type") == "tool_use":
                    match = PW_TOOL_RE.match(str(item.get("name") or ""))
                    if match:
                        args = item.get("input") if isinstance(item.get("input"), dict) else {}
                        uses[item.get("id")] = (match.group(1), args)
                    continue
                if item.get("type") != "tool_result" or item.get("tool_use_id") not in uses:
                    continue
                name, args = uses[item.get("tool_use_id")]
                action = args.get("action") if name == "browser_tabs" else None
                text = result_text(item)
                if item.get("is_error"):
                    if "net::ERR_" in text and (action == "new" or name == "browser_navigate"):
                        if action == "new":
                            cur = {"url": CHROME_ERROR, "failed": args.get("url")}
                            own.append(cur)
                        elif cur is not None:
                            cur["url"] = CHROME_ERROR
                    continue
                urls, current = tab_snapshot(name, text)
                if name == "browser_close":
                    own, cur = [], None
                elif action == "new":
                    cur = {"url": current or args.get("url") or "about:blank", "failed": None}
                    own.append(cur)
                elif action == "close":
                    index = args.get("index")
                    if isinstance(index, int) and last is not None and 0 <= index < len(last):
                        gone = last[index]
                    else:
                        gone = cur["url"] if cur is not None else None
                    pick = cur if cur is not None and cur["url"] == gone else None
                    pick = pick or next((t for t in reversed(own) if t["url"] == gone), None)
                    pick = pick or cur or (own[-1] if own else None)
                    if pick is not None:
                        own = [t for t in own if t is not pick]
                    cur = None
                elif action == "select":
                    cur = None
                elif cur is not None and current and action != "list":
                    cur["url"], cur["failed"] = current, None
                if urls is not None:
                    counts = {}
                    for url in urls:
                        counts[url] = counts.get(url, 0) + 1
                    keep = []
                    for tab in ([cur] if cur in own else []) + [t for t in own if t is not cur]:
                        if counts.get(tab["url"], 0) > 0:
                            counts[tab["url"]] -= 1
                            keep.append(tab)
                    own = [t for t in own if any(t is k for k in keep)]
                    if cur is not None and not any(cur is t for t in own):
                        cur = None
                    if cur is None and current and action in ("select", "close"):
                        cur = next((t for t in reversed(own) if t["url"] == current), None)
                    last = urls
    labels = []
    for tab in own:
        if tab["failed"]:
            labels.append("chrome-error tab (failed load of %s)" % short_url(tab["failed"]))
        else:
            labels.append(short_url(tab["url"]))
    return labels


def main():
    if os.environ.get("CREDO_SUBAGENT_BG_GUARD", "1").lower() in ("0", "false", "no", "off"):
        return
    data = json.loads(sys.stdin.read() or "{}")
    if not isinstance(data, dict):
        return
    agent_id = data.get("agent_id")
    session_id = data.get("session_id")
    if not isinstance(agent_id, str) or not ID_RE.match(agent_id):
        return
    if not isinstance(session_id, str) or not SID_RE.match(session_id) or session_id in (".", ".."):
        return
    path = transcript_path(data, agent_id)
    if not path:
        return
    alive = scan(path, datetime.datetime.now().timestamp())
    try:
        tabs = scan_tabs(path)
    except Exception:  # the tab check fails open on its own, the task check still runs
        tabs = []
    if not alive and not tabs:
        return
    state_dir = os.path.join(config_dir(), "credo", "subagent-bg", session_id)
    state = os.path.join(state_dir, agent_id)
    count = 0
    try:
        with open(state, encoding="utf-8") as fh:
            count = int(fh.read().strip() or "0")
    except (OSError, ValueError):
        count = 0
    listing = "; ".join("%s (%s)" % (tid, label) for tid, label in sorted(alive.items()))
    tab_listing = "; ".join(tabs)
    if count >= MAX_BLOCKS:
        log("fail open: agent %s (session %s) finished after %d blocks with background "
            "tasks still running: %s; browser tabs still open: %s"
            % (agent_id, session_id, count, listing or "-", tab_listing or "-"))
        return
    os.makedirs(state_dir, exist_ok=True)
    with open(state, "w", encoding="utf-8") as fh:
        fh.write("%d\n" % (count + 1))
    parts = []
    if alive:
        parts.append("you still have background tasks you started running: %s. Stop these "
                     "first (TaskStop with the task id; kill a process you started yourself). "
                     "Never finish with own background work alive - every task that ends later "
                     "wakes you again and floods the main agent." % listing)
    if tabs:
        parts.append("browser tabs you opened are still open: %s. Close these tabs first "
                     "(browser_tabs list, then browser_tabs close with the index; browser_close "
                     "if you opened the browser) and stop your own server; stale tabs hold RAM "
                     "in the shared browser." % tab_listing)
    reason = ("credo: %s Only then finish with your report%s. (Check %d of %d; a task that "
              "already ended is fine to stop again, a tab someone else already closed is fine "
              "to skip.)" % (" ".join(parts), " and say that you closed the tabs" if tabs else "",
                             count + 1, MAX_BLOCKS))
    print(json.dumps({"decision": "block", "reason": reason}))


if __name__ == "__main__":
    try:
        main()
    except Exception:  # fail open on anything unexpected
        pass
    sys.exit(0)
