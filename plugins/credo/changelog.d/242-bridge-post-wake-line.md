---
bump: patch
---

### Changed

- Remote bridge `post` prints one honest wake line after "queued for": `wake: sent` (with
  the PR number) or `requested` only when the bridge recorded it, `skipped (<reason>)` (a
  wake already out, the chat waiting in wait_replies, not the agent chat), `failed`,
  `none` (no wake channel, or a progress update), `pending` (bridge not running, or the
  mailbox decides) or `unknown`. The bridge records the outcome per item in `wakes.json`;
  for a post to a mailbox chat the mailbox reports its outcome with the delivery (new
  exchange capability `wakes`). When a wake goes out, the last-polled line says "the wake
  signal prompts it to fetch this, no manual nudge needed" instead of "it reads this on
  its next wait_replies" (also when an unfetched wake is already out; a waiting chat
  "gets this directly"). Outcomes the mailbox decided name the mailbox in every line.
