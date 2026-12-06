---
bump: patch
---

### Fixed

- Remote bridge: session replies reach the remote agent again. Newer Claude Code stores a
  delivered peer prompt in the transcript with the line "Another Claude session sent a
  message:" before the `<cross-session-message>` envelope, so the Stop hook never found the
  `[credo-bridge <id>]` marker and no reply was captured. The capture and the mirror's
  owner-presence filter now accept exactly this optional preamble line; any other leading
  text still does not match
