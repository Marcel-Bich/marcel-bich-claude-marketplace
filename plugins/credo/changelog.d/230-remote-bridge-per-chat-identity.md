---
bump: minor
---

### Added

- Remote bridge: every remote conversation (ChatGPT chat, work chat, agent) is its own
  identity (OAuth client plus the hashed `openai/session` conversation id), with its own
  name, reply queue and read position; registry `identities.json` (0600, capped)
- New MCP tool `rename(name)` sets a conversation's display name (like `/rename`); a
  configured agent name or alias binds the conversation to that agent (posts, stamps,
  wake), a later rename from another conversation moves the binding (audited)
- `list_sessions` returns `you` and `remote_peers`; `send_message` accepts a remote peer
  (name, display name or handle) so chats can message each other (`from_peer`, never
  stamped)
- The dot-shaped conversation is bound to the configured dot agent automatically when no
  conversation holds it (audit `identity_auto_bound`); normal and work chats never are
- `post --to` also accepts one remote conversation (canonical name, display name or
  handle); the item goes only to that conversation
- `remote_peers` lists every registered remote conversation (newest first, `last_active`);
  `post --to` reaches any of them
- Config `remote.bridge.sign_chats` (false)

### Changed

- Remote peers are named in credo's peer scheme, e.g. `` `ChatGPT`--`chat`--`Research`+91bc ``;
  messages into Claude sessions name that sender in their first line and use the short
  from-name `<name> <kind>`; an un-renamed chat is never labelled with the configured agent
  name
- Replies, acks and agent posts reach only the conversation they belong to; the wake
  channel fires only for the agent-bound conversation; replies to plain chats are
  unstamped by default
