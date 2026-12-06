---
bump: minor
---

### Added

- Remote bridge: optional always-on mailbox. `remote.bridge.role: pc|mailbox` (default
  `pc`, env `CREDO_REMOTE_BRIDGE_ROLE`); a bridge in role `mailbox` runs on an always-on
  device with its own Tailscale node, own Funnel 443 and own ChatGPT connector (OAuth,
  pairing, mTLS, identities, rename, chat to chat, `wait_replies`, wake channel through the
  GitHub REST API with a token file). It has no sessions, captures no replies and never
  stamps (`sign-setup` is refused there, a key file is ignored); messages for Claude
  sessions are queued (`queued: true`, `queue_max` 200, `queue_ttl_hours` 24, then an
  `error` item for the sender; `queue_full` beyond the cap)
- Federation between the two bridges: the pc bridge long-polls the mailbox's tailnet-only
  sync API (`POST /sync/v1/exchange` on `sync_port` 48621 behind `tailscale serve` 8443)
  with a shared 64-hex secret (0600 on both sides, constant-time compare, failed tries rate
  limited, optional `federation_peer_login` check), backoff while the mailbox is down; the
  mailbox never connects anywhere. Each side lists the other side's chats in
  `remote_peers` (`via`), chat-to-chat messages are relayed, queued session messages are
  delivered by the pc and their acks, answers and errors flow back (`via: pc`). Ids and
  sequence numbers keep every message at most once each way; 1 MiB and 100 items per call
- Messages that came through the mailbox say so in their header and never count as the
  owner's instruction; items sent to the mailbox are never stamped and stamp markers in
  them are defanged
- `mailbox-setup <folder> [--name]` prepares the deployment folder locally (compose with the
  official Tailscale sidecar in userspace mode and the hardened bridge container, serve
  config, env files, the shared secret, the credo scripts, a tailnet policy snippet) and
  prints the steps; `mailbox-link <url>` / `--off` switches the federation on the pc;
  `status` shows `role:` and `federation:`
- Federation batches are filled by bytes (1 MiB per call) and always carry at least one
  waiting item; a single oversized reply is cut and marked `cut`, so nothing blocks the
  queue. The mailbox keeps a random epoch id: after a fresh or broken mailbox state the pc
  resets its cursor and nothing queued is dropped; `mailbox-link` to another URL resets it
  too. Expired relays give their sender an `error` item; relay text is defanged on both
  sides. Federated chat names go into `known-names.json`, so automatic replies keep them
  readable
- The deployment template documents the LAN reach of Docker's bridge network as a residual
  risk and ships `docker-user-firewall.sh` (fixed subnet, DOCKER-USER and INPUT rules: no
  private ranges, no host, only outbound internet); both containers run read-only without
  capabilities; image pinning by digest and the policy deny tests are setup steps
- Wake channel hardening: `wake.json` repo and PR are validated, a group- or world-readable
  token file is warned about, the GitHub API override accepts https only (http only to this
  machine, for tests)
- In the mailbox container the bridge fetches its certificate and host name from the
  sidecar's LocalAPI socket (`ts_socket`), no Tailscale CLI needed
- Tests: `scripts/test-credo-remote-bridge-mailbox.sh` (two bridge instances on localhost)
