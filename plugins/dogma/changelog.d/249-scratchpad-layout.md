---
bump: patch
---

### Fixed

- The session-folder exemption for redirect truncations also knows the current Claude Code
  scratchpad layout `/tmp/claude-<uid>/s/<id>/scratchpad` (`<id>` = first 8 bytes of
  sha256 of the lowercased session id, big-endian, modulo 10^12, zero-padded to 12 digits, the
  same derivation as credo). Before, a `>` into the session's own scratchpad in that layout fell
  back to the delete setting (a false ask, a deny in an autonomous run). The older layout
  `/tmp/claude-<uid>/<project>/<session_id>/scratchpad` keeps working; another session's pad or a
  symlinked one still keeps the normal rules (#249).
