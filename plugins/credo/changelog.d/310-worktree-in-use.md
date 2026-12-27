---
bump: patch
---

### Fixed

- The worktree cleanup no longer removes a merged worktree while a process started elsewhere runs a script from
  it. An interpreter closes its script after reading it, so such a process was not seen; its command-line
  arguments now count as well. The check also runs again right before every removal, not only for worktrees
  with `.credo` changes.
- That check fails safe. When it fails or takes longer than 30 seconds, the worktree is kept and reported; file
  names that are not valid UTF-8 no longer matter. It never accesses paths on network, FUSE or autofs mounts,
  except a mount that holds the checkout or a worktree, so an unrelated offline network drive cannot block it.
- A worktree that turns out to be in use right before its removal is reported as `kept ... (ask owner)`, no
  longer as `failed`.
