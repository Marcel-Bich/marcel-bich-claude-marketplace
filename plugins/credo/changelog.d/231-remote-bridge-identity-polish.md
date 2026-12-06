---
bump: patch
---

### Fixed

- Remote bridge: from-names of remote conversations are no longer cut to 20 characters;
  they use the peer envelope's limit of 80 and read `<name> <kind> <4 hex>`, cutting only
  the name part, so two long names that differ only at the end stay apart
- `post` prints the real target (`queued for <canonical name>` for a reply or post to a
  chat), the agent's name only when the item really goes to the agent
- The secret filter no longer masks credo canonical peer names such as
  `ChatGPT--chat--acme-desk+3f2a` (with or without backticks); real tokens next to them
  are still masked

### Changed

- `send_message` accepts a Claude session by its own name (e.g. `acme-task`, also the full
  name without backticks, case-insensitive) as well as by full name or id; an ambiguous
  name is refused with the matching full names
- `list_sessions` returns `bridge_version`, `tools` and `tools_hint`, so a chat can tell
  whether its tool list is current; docs explain refreshing the tools in ChatGPT after a
  credo update ("Refresh tools" / "Tools aktualisieren", then a new chat)
