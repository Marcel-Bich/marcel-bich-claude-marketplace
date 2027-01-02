---
bump: patch
---

### Fixed

- The periodic self-check no longer opens an empty browser window. It looks for stale tabs
  only when the browser was used, and the browser hook denies `browser_tabs` list, close and
  select while the session has no open browser
