---
bump: patch
---

### Fixed

- Remote bridge: a session reply no longer gets lost when Claude Code starts the Stop hook
  before the final assistant entry is written to the transcript. The capture then saw only
  the previous answer before the bridge prompt and queued nothing, although the hook input
  already carried the reply in `last_assistant_message`. With a non-empty
  `last_assistant_message` the capture now only requires that the bridge prompt is the last
  prompt and started the turn (pending id and turn-start checks unchanged) and uses that text;
  without it the old rule (an assistant answer after the prompt) stays. Optional diagnostics:
  with `CREDO_REMOTE_BRIDGE_DEBUG=1` each Stop run appends one line (session id prefix, the
  captured id or the reason nothing was captured, never message text) to
  `capture-debug.log` in the bridge directory
