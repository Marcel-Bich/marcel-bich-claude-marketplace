---
bump: patch
---

### Fixed

- Remote bridge: `funnel-check` tests every public Funnel entry address of the bridge at the same time and prints
  one result per address. Before, it tested only the first one, so it said `ok` while another entry hung, or
  blamed the MTU of this machine. An entry that does not answer is asked again with a foreign server name. The
  check then says whether the Funnel entry on Tailscale's side hangs or the path to this machine loses packets
  (MTU). A working entry with a TLS handshake of more than 3 s is marked `SLOW`. It exits 1 as soon as one
  address is broken, and 2 (no verdict) when this machine has no route to any of them.
- The `public path` line of `status`, its log lines and its push name both possible causes and point to
  `funnel-check`.
- A bridge on a host without `bash` (the mailbox container) says once in its log that there is no push channel,
  instead of `ntfy failed` for every event.
