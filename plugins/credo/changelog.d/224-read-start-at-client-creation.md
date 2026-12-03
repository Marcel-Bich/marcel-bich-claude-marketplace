---
bump: patch
---

### Fixed

- Remote bridge: a client's read position now starts at the client's creation
  (registration or `import-state`), not at its first `wait_replies` call, so a message
  queued between pairing/import and the agent's first call is no longer lost.
