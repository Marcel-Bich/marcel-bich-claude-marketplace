---
bump: patch
---

### Fixed

- Items blocked behind a parked item no longer wait forever. The unblock sweep moves a
  `3_blocked` item whose blocker chain (direct or transitive) reaches an item in
  `parked/hold` or `parked/future` into that parked subfolder, keeps `blocked_by` and
  `unblock_to`, marks it `parked_behind: [ids]` and adds a History line
- When the parked blocker leaves parked (to go, clarify, blocked, archived or done), each
  item parked behind it returns to `1_todo/3_blocked` with `blocked_by` kept and
  `parked_behind` removed, so it stays blocked until its blockers are done; then the normal
  auto-unblock applies
- A blocker in `parked/*` now counts as not heading toward done: the SessionStart nudge
  lists the items moved into parked and the ones still waiting there

### Changed

- `credo-item-move.sh` runs the unblock sweep after a move into `parked/*`, out of
  `parked/*` or into `3_blocked` too and prints its moves, so the dependents of a newly
  parked blocker follow it at once; every move out of `parked/*` drops `parked_behind`.
  A parked item without `parked_behind` (parked by the owner) is never moved automatically
