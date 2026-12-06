---
bump: patch
---

### Fixed

- Remote bridge: a session's automatic reply (Stop-hook capture) keeps registered peer
  names readable, like `post` already did: the canonical names of registered remote
  conversations, the full names of exposed sessions and the display names a conversation
  chose with `rename` (e.g. `acme-conversation-with-long-name-alpha1`). The bridge keeps
  them in a small `known-names.json` (0600) next to `identities.json`; the hook reads it
  with one jq call and falls back to the plain masking when it is missing or broken.
  Display names are exempt from the long-run rule only, so a name can never shield a
  secret from the other rules; real secrets next to the names are still masked
- A conversation bound to a configured agent shows the agent's configured kind (e.g. `dot`
  for kind `ChatGPT dot`) in `kind`, its canonical name and remote_peers, never the
  call-shape guess; `agent_kind` carries the configured kind text. The guess itself no
  longer calls a conversation with `sessionId` and `openai/organization` a work chat when
  its client presents as plain `openai-mcp` (only a Codex or unknown client is a work chat)
