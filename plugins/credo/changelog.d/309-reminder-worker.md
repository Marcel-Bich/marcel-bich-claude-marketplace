---
bump: patch
---

### Fixed

- The periodic reminder no longer stops for good after one failed tmux call. On a busy machine a call that
  failed or timed out was taken for a missing pane, and the session got no reminder until the next user turn or
  session start. The worker now tries again and stops only when the Claude process is gone or the pane check
  keeps failing for a minute.
- All tools that type into the session's own pane (reminder, self-reload, self-compact, self-restart) repeat a
  failed read-only tmux query up to two times before they give up.
- A reminder whose tmux call fails after the text was typed no longer stays in the input field without a message
  and is not sent a second time. The text is removed again when it is proven to be the reminder's own (a paste
  placeholder that may be the user's is never removed), or an ntfy says that it may still be there. The same
  holds when the worker is stopped meanwhile, for example after a plugin update.
- When the reminder's state file cannot be written (disk full, read-only), the reminder keeps its interval
  instead of being sent again every few seconds.
