---
bump: patch
---

### Changed

- `plugin.yaml` lists every credo command again (adds `session-move`, `self-restart`,
  `self-reload`, `self-compact`, `peer-lan`, `peer-remote`) and carries the current
  `disable` description
- `/credo:psalm`: the credo command table is complete (roles, sandbox-promote, explain,
  disable, enable, self-restart, self-reload, self-compact, peer-lan, peer-remote), the
  Hydra table lists `create` and `spawn`, and the GSD section points to `/gsd:setup` for
  first-time use
