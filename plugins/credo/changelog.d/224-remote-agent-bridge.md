---
bump: minor
---

### Added

- Remote agent bridge (`/credo:peer-remote`, `scripts/credo-remote-bridge.py`): an MCP
  server with three tools (list_sessions, send_message, wait_replies) that lets a cloud
  agent such as a ChatGPT agent talk to the local Claude Code sessions as a normal credo
  peer. OAuth 2.1 (DCR, PKCE S256, rotating refresh tokens, hashed token store), pairing
  only in an owner-opened window with a one-time code and lockout, mTLS against OpenAI's
  connector CA behind Tailscale Funnel in raw TCP mode, rate limits, audit log, ntfy
  alerts, `revoke`, `import-state`, autostart on session start, optional idle switch-off
  and an optional private GitHub wake channel. Replies are captured by the Stop hook and
  masked. `/credo:setup` offers it as an optional step; config under `remote.bridge.*`.

- Remote agents get a name, kind and aliases (`remote.bridge.agents`, global config):
  sessions address the agent by any of them, case-insensitively and with a trailing
  "peer"; a SessionStart line tells each session how to message it
  (`credo-remote-bridge.py post --to <alias>`), `agent resolve` checks an alias.
- Bridge replies carry their own message_id, a kind (ack, result, error, question,
  progress, message) and in_reply_to; an automatic ack confirms each delivery,
  wait_replies can wait for the answers to one message, the wake signal fires only after
  the reply is stored and not for ack or progress, and tool errors carry a code
  (session_unknown, session_offline, invalid_argument, message_rejected, internal_error).

### Security

- Remote bridge hardening: PROXY protocol v2 from Funnel for per-address rate limits and
  connection caps, separate pools and budget for verified OpenAI connections, absolute
  request deadlines, one approval and at most 3 registrations per pairing window, pairing
  codes masked in replies, exact ChatGPT callback URIs, per-client reply isolation,
  resource-bound tokens, locked token store, verified kill switch.
- Remote bridge re-audit: bounded handshake stage that drops the oldest handshake when
  full (a flood cannot hold the agent's connection), per-address caps before TLS, pairing
  codes masked in any spelling, wrong pairing codes counted per client, clients bound to
  one agent, allowlist kept for ended sessions, configuration from the global layer only.
