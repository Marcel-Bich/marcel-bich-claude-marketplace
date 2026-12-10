---
bump: patch
---

### Fixed

- `credo-cleanup.py own-rm` recognises the current Claude Code scratchpad layout
  `/tmp/claude-<uid>/s/<id>/scratchpad`, where `<id>` is a 12-digit hash of the session id
  (first 8 bytes of sha256 of the lowercased id, modulo 10^12), next to the older
  `/tmp/claude-<uid>/<project>/<session id>/scratchpad`. Before, the new scratchpad was not seen
  as a session root, so files and dirs a subagent made there through a script, `mkdir` or a
  redirect were refused as "not in its ledger", and a recorded file rewritten with a new inode as
  "replaced since it was recorded". Inside the session TMPDIR and scratchpad no ledger entry is
  needed; the tree checks (born after the root, no older modification time, no symlink on the
  way, denylist, 2-minute idle time) stay, and the root itself is never removed. Outside those
  roots the ledger rule is unchanged.
- Every own-rm, purge and sweep tree check now also refuses a tree with an entry owned by
  another user (POSIX).
- The self-restart scratchpad snapshot uses the current scratchpad layout when it exists.
