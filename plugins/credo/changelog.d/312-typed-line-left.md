---
bump: patch
---

### Fixed

- A line that credo types into the session's own pane (`/compact ...`, `/reload-plugins`, `.`, a voice command)
  no longer stays in the input field when Claude Code draws it late on a busy machine. The check before Enter
  now waits up to 10 seconds while the field is empty or shows only the beginning of the line. Before, it looked
  once, gave up and left the line there, and that blocked the reminder and every later self-compact of the
  session. Text typed into an Ask box by the owner-type connector is checked the same way.
- If such a line has to stay all the same (also after a stop or a tmux call that timed out), credo remembers
  it, and the next self-compact, self-reload, self-restart, voice call or reminder of the session removes it.
  Only a field that holds exactly that line is cleared; with other text next to it nothing is touched.
