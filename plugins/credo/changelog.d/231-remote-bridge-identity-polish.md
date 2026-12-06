---
bump: patch
---

### Fixed

- Remote bridge: from-names of remote conversations are no longer cut to 20 characters;
  they use the peer envelope's limit of 80 and read `<name> <kind> <4 hex>`, cutting only
  the name part, so two long names that differ only at the end stay apart
- `post` prints the real target (`queued for <canonical name>` for a reply or post to a
  chat), the agent's name only when the item really goes to the agent
- `post` no longer masks the peer names it knows (registered remote conversations and
  exposed sessions, with or without backticks) as secrets: it passes them to the redact
  filter as `--argjson known`, which keeps exactly those strings where they stand alone,
  also long names with a digit; nothing else is exempt and the mirror hook gets no
  exemption
- `rename` refuses credential-like display names (what the redact filter's token and
  credential rules would mask, access key ids, JWTs, key headers)

### Changed

- `send_message` accepts a Claude session by its own name (e.g. `acme-task`, also the full
  name without backticks, case-insensitive) as well as by full name or id, and so does
  `wait_replies`; one local session wins over LAN mirrors of the same name, otherwise an
  ambiguous name (or one that is also a remote peer's name) is refused with the matches
- `list_sessions` returns `bridge_version`, `tools` and `tools_hint`, so a chat can tell
  whether its tool list is current; docs explain refreshing the tools in ChatGPT after a
  credo update ("Refresh tools" / "Tools aktualisieren", then a new chat)
