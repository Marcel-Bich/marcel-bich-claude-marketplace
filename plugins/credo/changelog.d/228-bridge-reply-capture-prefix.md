---
bump: patch
---

### Fixed

- Remote bridge: session replies reach the remote agent again. Current Claude Code stores a
  delivered peer prompt in the transcript as a meta user entry (`isMeta: true`,
  `origin.kind: "peer"`, the envelope body in `origin.body`) whose content starts with the
  line "Another Claude session sent a message:" before the `<cross-session-message>`
  envelope, so the Stop hook never found the `[credo-bridge <id>]` marker and no reply was
  captured. The capture now treats such a peer entry as the prompt (other meta entries stay
  ignored, the turn-start check is unchanged), matches the id in `origin.body` first and
  falls back to the content, where exactly this optional preamble line is accepted; any other
  leading text still does not match. The mirror's owner-presence filter accepts the preamble
  line too
