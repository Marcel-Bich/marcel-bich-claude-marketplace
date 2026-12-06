---
bump: patch
---

### Added

- Remote bridge: `post --to <chat>` on the pc reaches a chat that exists only on the linked
  always-on mailbox (by handle, canonical name or display name). The post is masked as
  usual, waits in the pc bridge's federation queue (same `queue_max` and `queue_ttl_hours`
  as the mailbox queue), crosses on the next sync and lands only in that chat's
  `wait_replies`, never stamped and with stamp marker lines defanged. `post` says honestly
  whether it was delivered, queued on the pc (mailbox unreachable or bridge not running)
  or refused; a name both sides carry is refused as ambiguous
- The mailbox reports item ids it could not apply (`dropped` in the sync answer); the pc
  holds session posts back from a mailbox that does not report them (older credo)

### Fixed

- `post --in-reply-to` a message that came through the mailbox names that mailbox chat as
  the target instead of the agent, and accepts `--to <that chat>`
