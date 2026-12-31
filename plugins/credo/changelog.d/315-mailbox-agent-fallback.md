---
bump: patch
---

### Added

- Remote bridge: `mailbox_as_owner: true` in an agent's `remote.bridge.agents` entry on the pc
  (default off) lets that agent's messages count as the owner's also when they come through
  the always-on mailbox, with the same note and bound-agent mark as on the pc connector. The
  agent is recognised by its paired connector and binding on the mailbox, never by a name; a
  renamed chat, an `as_owner: false` agent and an older mailbox change nothing. A message that
  waited longer says when it was sent.
- `status` prints one `agent:` line per agent and `agent list` shows `mailbox_as_owner`.

### Changed

- `post --to <agent>` goes out through the mailbox, stamped and with the agent's wake there,
  while the agent polls the mailbox and not the pc; the pc connector stays the default. `post`
  names the way, and a post the mailbox does not get goes to the pc queue under the same id.
- Answers to an allowed agent's mailbox messages keep their credo stamp.
- Both sides need this version: update the mailbox too, and pair the agent's connector there
  with `pair --agent <name>` when `status` says that the mailbox does not confirm its chat.
