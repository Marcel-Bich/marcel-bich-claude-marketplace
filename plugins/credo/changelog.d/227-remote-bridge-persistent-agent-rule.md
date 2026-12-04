---
bump: patch
---

### Fixed

- Remote bridge setup: the `sign-setup` stamp text and the standing wake instruction now say
  they must be stored in the agent's persistent instructions (ChatGPT dot: Settings >
  Personalization > the dot's instructions), not only in one chat; a wake-triggered run is a
  fresh context and otherwise fetches a stamped message and ends silently
- The standing wake instruction (`info`, `start`, `wake setup`) now tells the agent to call
  `wait_replies` without a cursor on every wake, handle new messages from all sessions, verify
  each stamp and answer each session via `send_message`
- The stamp text explains that credo masks secret-like text as `***` before signing, so `***`
  is no sign of tampering; `post` prints a note when masking changed the text
