---
bump: patch
---

### Changed

- Remote bridge: a successful MCP `initialize` now answers with an `Mcp-Session-Id` header
  (random, 128 bit, kept in memory only); requests with an unknown or missing id are still
  served, so existing connectors keep working. Every MCP request writes one audit line with a
  short hash of the presented session id, the `clientInfo` name/version and protocol version
  on `initialize`, the sorted keys of `params._meta` plus an 8-hex hash per value on tool calls,
  and the names (never the values) of `x-openai*`/`openai*` request headers. No message
  bodies, arguments or raw `_meta` values are logged. This measures how a remote client such
  as ChatGPT separates its chats, as groundwork for a per-chat identity
