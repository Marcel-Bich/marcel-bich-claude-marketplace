---
bump: patch
---

### Changed

- Remote bridge: a session's answer to a message the agent sent over the pc connector goes out
  through the always-on mailbox, stamped, with the id of the agent's message and with its wake
  there, while the agent polls the mailbox and not the pc. An answer that already waits on the
  pc moves when the agent turns to the mailbox. It is offered on one side only, also after a
  crash or a lost connection. Acks and answers to other chats never move. Both sides need this
  version; with an older mailbox the answer waits on the pc as before.
- The `unread` block of the agent on the pc connector counts what waits for it on the mailbox,
  also in the result of a `wait_replies` without a filter.

### Fixed

- `post` to an agent no longer says that a post goes to the pc connector when it may already be
  on the mailbox: it says that the bridge only repeats it there. The notice after the queue
  lifetime says the same, and it also comes after the mailbox was unlinked.
- A post the mailbox could not store (disk full) goes to the pc queue and is no longer readable
  on the mailbox as well.
- A retraction that meets a post on its way back to the pc queue retracts the pc copy.
