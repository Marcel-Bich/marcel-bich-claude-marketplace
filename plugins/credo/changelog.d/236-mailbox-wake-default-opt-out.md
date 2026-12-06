---
bump: patch
---

### Changed

- Remote bridge mailbox setup: the wake channel is a regular recommended step (opt-out)
  instead of a trailing optional note. `mailbox-setup` says it can be skipped and what is
  lost without it (the mailbox cannot wake the agent, e.g. the dot, while the pc is off);
  `/credo:peer-remote` offers it by default during the mailbox setup and skips it only
  when the user declines
