---
bump: patch
---

### Fixed

- The worktree cleanup no longer removes a merged worktree while a process started elsewhere runs a script from
  it. An interpreter closes its script after reading it, so such a process was not seen; its command-line
  arguments now count as well. The check also runs again right before every removal, not only for worktrees
  with `.credo` changes.
