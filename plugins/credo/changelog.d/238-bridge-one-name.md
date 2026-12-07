---
bump: minor
---

### Added

- Remote bridge: one name per chat across the pc bridge and the always-on mailbox. Names
  are unique across both bridges (each side keeps the other's last known names while it is
  off). New tools `link_code` and `link`. The chat links its identity on one connector with
  its identity on the other by itself, with a one-time code (10 minutes) that only the
  bridge holding the name issues and checks; the issuing identity keeps its name, the other
  takes it over and releases its own. Renaming either renames both; only the last name of a
  chain counts. The pc owns the link table and sends it in every exchange; versions
  (counter plus time) decide renames made while the bridges were apart, a real tie goes to
  the mailbox, and the side that changed is told once on its next call
- The name is mandatory. A chat without a name gets only `rename` and `link`; every other
  tool answers `name_required` with the taken names, the chat's handle and the instruction
  to link first (rename as the fallback). The dot keeps working through its agent binding
  and never links
- Read receipts: a sender gets "msg <id> from <sent>, fetched <time>" when a chat fetches
  its item - another chat as a `receipt` item (also across the federation); a session
  silently (posts, automatic replies, acks and errors): stored on the pc, listed by the new
  `receipts` command and counted in `status`, and carried as a short block by the next real
  delivery into the session, so a receipt never costs a turn. Never stamped, never a wake,
  no message marker, no receipt for a receipt or a redelivery. `post` prints the message
  id
- `post` and `send_message` say when the target chat last polled (`target_note`)
- Fetch first: every tool result except `wait_replies` carries an `unread` block (count,
  senders, oldest time, no content; real messages only, acks and receipts only as a side
  note) with the instruction to call `wait_replies` without a
  filter first; linked chats also hear of what waits on the other connector. The MCP
  `initialize` answer now carries `instructions` with that rule
- Agents on the mailbox: `mailbox-setup` copies the pc's agent definitions (names, kinds,
  aliases, no secrets) into `bridge.env`, and the pc sends them on every sync; the
  mailbox keeps the last ones while the pc is off and binds the dot by the same rules as
  the pc. Stamping stays on the pc
- Mailbox first: posts and chat messages to a chat linked on both bridges go through the
  mailbox while the pc reaches it, else to the pc identity; the dot stays pc first. Tool
  descriptions and a `hint` field name which connector a chat should use

### Changed

- A rename to a name that a chat on the other bridge holds is refused (`name_taken`, with
  a `next_step` to link) instead of creating two chats with the same name; two chats that
  took one name while the bridges were apart keep it for the earlier one, the later one is
  told to rename
- Upgrade note: chats already carrying the same name on both bridges without a link keep
  it only on the pc side; the mailbox chat is told to rename or link
