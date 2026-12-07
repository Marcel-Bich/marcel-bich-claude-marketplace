---
bump: patch
---

### Added

- Remote bridge sent echo: whatever a session sends to a remote peer (a reply the Stop hook
  captures, or a successful `credo-remote-bridge.py post`) is shown in its terminal as a hook
  message with peer, kind, time and msg id plus the exact masked text, without line prefixes;
  long texts end with "(N more lines)"
