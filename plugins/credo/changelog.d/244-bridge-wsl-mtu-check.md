---
bump: patch
---

### Added

- Remote bridge `start` and `status` check the MTU of the default-route interface (from
  `/proc/net/route`, else `eth0`) against `tailscale0`. When it has no room for the
  tailscale MTU plus 80 bytes of WireGuard/UDP overhead, they print one `mtu: WARNING`
  line and the fix lines. Under WSL2 (kernel release contains "microsoft") the fix is
  `sudo ip link set dev <if> mtu 1500` now and a `[boot]` `command="ip link set dev <if>
  mtu 1500"` line in `/etc/wsl.conf` for good (a sed for a plain single `[boot]` section,
  a new section appended when there is none, the resulting line when an existing
  `command=` must be extended inside its quotes, a manual-edit hint for other spellings),
  with the notes that 1500 assumes the Windows adapter allows it (`Get-NetIPInterface`)
  and that the line can be removed again if a VPN breaks. A wsl.conf counts as fixed only
  when its `[boot]` section already sets at least the needed MTU. Other hosts get a
  generic hint. The check only warns, it never runs sudo or edits a system file. Unknown
  MTUs give no line, and the mailbox role skips the check. `funnel-check` prints the same
  fix lines after its MTU hint and measures the default-route interface instead of a fixed
  `eth0`.
- `/credo:peer-remote` (start, setup, Troubleshooting) and the `wsl-env` skill describe the
  WSL2 MTU pitfall and its fix.
