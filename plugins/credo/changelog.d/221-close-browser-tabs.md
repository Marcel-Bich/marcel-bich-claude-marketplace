---
bump: patch
---

### Fixed

- Agents close the browser tabs they opened. The verify and orchestration skills and the
  subagent inject say that every agent closes each Playwright tab or context it opened
  (`browser_tabs` close, `browser_close` when it opened the browser), stops its own verify
  server and says so in its report
- The main agent closes stale tabs (`chrome-error://`, dead localhost ports, finished agents)
  after a browser-using subagent, in the periodic self-check reminder and before the
  end-of-run of an autonomous run

### Changed

- SubagentStop hook `credo-subagent-bg-guard.py` also lists Playwright MCP tabs the subagent
  opened (`browser_tabs` new, also a failed page load that leaves a `chrome-error://` tab) and
  did not close (`browser_tabs` close, `browser_close`, or a later tab listing without the tab)
  and refuses the finish; same two-block limit and fail-open rules, a plain navigate never
  counts as opening a tab
