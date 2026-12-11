---
bump: minor
---

### Added

- `credo-cleanup.py own-rm` removes the session's own material outside the temp roots too, also in
  another repository than the session folder (#248). That covers a file the Write/Edit tool created
  (transcript-confirmed), a literal Bash write target, and a directory the Write tool created on the
  way when every inode in it is ledger-proven by dev+inode+birth. One unproven entry refuses the
  whole tree, and the delete re-checks every inode against the proven set. Never a repository or
  worktree root, anything inside `.git`, the working directory or its parents, a path of depth <= 3,
  a git-tracked file or a Windows-drive path outside the Windows temp dirs. The done-gate purge
  still only takes temp-root files.
- Agents of a session are kept apart (owner rule). The main agent removes its own material and that
  of its subagents, a subagent only entries with its own `agent_id`. The PreToolUse(Bash) hook
  writes a one-time ticket with Claude Code's `agent_id` for every `own-rm`, `purge` or `keep` call
  the command runs (literal helper path or `$CREDO_CLEANUP`, valid 10 seconds); without a ticket
  the caller is unknown and no ledger entry goes. The ledger guard covers the ticket dir.
- The ledger hook records every directory a Write creates on the way (`write-parent`, with the file
  it was created for) and literal Bash write targets outside the scanned roots (`root_kind:
  "target"`, real path, same checks as #212).
- Moves keep ownership. A literal `mv` or `git mv` of the session moves the ledger entries at once;
  any other same-file-system move is found by its identity (dev+inode+recorded birth) until the
  boyscout prunes the old path. A hard link is no move, a cross-file-system move is not own any
  more, and moving foreign material never makes it own.
- The ledger cleans itself. Removed entries are dropped by a rewrite under the ledger lock (no
  `removed` lines any more), and a rate-limited boyscout pass over a small batch of entries drops
  those whose path is gone or holds another inode for a day.

### Changed

- The safety skill states the agent rule for own material, only what is surely no longer needed
  and never another agent's. Python- or shell-created output outside the temp dirs is not provable
  and stays for the owner.
