---
bump: patch
---

### Fixed

- A veto never blocks: the verify, items and session-autonomous skills and the periodic
  reminder state that the agent builds its decision and goes on, a DoD line whose only open
  part is a possible veto counts as done (tick it, the code stays open in the footer), and a
  veto is never a reason for "waits on the owner", a GO stall or an idle heartbeat
- `credo-go-stall.sh` lists every unticked DoD line of a GO item whose open part only cites a
  veto (a V-code or open-veto wording) as `veto-only: tick it`, stalled or not
