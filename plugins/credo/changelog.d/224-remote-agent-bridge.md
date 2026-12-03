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

### Security

- Remote bridge hardening: PROXY protocol v2 from Funnel for per-address rate limits and
  connection caps, separate pools and budget for verified OpenAI connections, absolute
  request deadlines, one approval and at most 3 registrations per pairing window, pairing
  codes masked in replies, exact ChatGPT callback URIs, per-client reply isolation,
  resource-bound tokens, locked token store, verified kill switch.
