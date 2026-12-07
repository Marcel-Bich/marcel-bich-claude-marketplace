---
bump: patch
---

### Fixed

- The remote bridge lists the dot once when it is bound on both the pc bridge and the
  mailbox. The other bridge's row of the same agent joins the row here (`origin`,
  `fallback`, `bridges` such as "pc, mailbox fallback"), and the dot no longer sees itself
  on the other bridge
- The mailbox counts the pc as online for 45 s after its last sync (was 90 s), and its
  `list_sessions` shows `pc_last_seen` ("12 s ago") and `pc_last_seen_at`. While the pc is
  off, its sessions are shown as `status: pc offline` with `last_known_status`, not as a
  live busy or idle
- The mailbox reports its own `bridge_version` instead of "unknown". `mailbox-setup` writes
  the version next to the copied scripts (`credo/scripts/credo_version.py`), so a copy
  without the hidden `.claude-plugin` folder still reports the version
- Read receipts, the `receipts` command and the `post` notes show local time with the
  zone; machine fields stay UTC. `mailbox-setup` gives the mailbox container the pc's zone
  as a POSIX `TZ` string in `compose.yaml` (the image has no tzdata), so the mailbox shows
  the pc's local time too; apply it with `docker compose up -d`
- The `post` note now reads "the chat has not fetched messages yet"

### Changed

- The docs and the `mailbox-setup` steps say that updating the mailbox needs `docker
  compose restart bridge` after copying the new `credo/` folder (the scripts are a
  read-only mount, so `up -d --build` alone keeps the old code running), and that chats
  which must work always-on should have only the mailbox connector enabled, because the
  ChatGPT model does not see a failing pc connector
