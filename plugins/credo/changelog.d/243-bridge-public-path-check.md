---
bump: patch
---

### Added

- Remote bridge `status` prints a `public path:` line: `ok` with the last public (Funnel)
  MCP request, or `WARNING` / `BROKEN` with the TLS handshakes from the internet that timed
  out after the ClientHello since the last one that worked, and a pointer to the MTU
  troubleshooting. Tailnet and loopback sources and idle connections without a ClientHello
  do not count. The daemon keeps this in `public-path.json` (0600, no addresses) and logs
  the first timeout once.
- `funnel-check` (also `status --probe`): connects to the bridge through its public Funnel
  address the way ChatGPT does (name resolved by a public resolver, config
  `probe_resolver`, default `1.1.1.1`), reports `ok` with timings or `TIMEOUT` with the
  measured `eth0` / `tailscale0` MTU and the likely cause. A tailnet-only answer (MagicDNS)
  gives no verdict instead of a false `ok`.
- `/credo:peer-remote` Troubleshooting: "-32603 / TLS handshake timeout over Funnel" (MTU
  blackhole on a direct UDP path) with three fixes.

### Fixed

- `post` with `--in-reply-to` a message that came through the mailbox now prints when that
  mailbox chat last polled, not the poll time of the pc's agent identity.
