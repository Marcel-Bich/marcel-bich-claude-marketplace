---
bump: patch
---

### Fixed

- Remote bridge `wake setup` and the wake comment now use the GitHub REST API through
  `gh api` only, so older `gh` releases (without `repo view --json visibility`,
  `repo create --add-readme` or newer `pr` flags) can create and reuse the private
  wake repo and its draft PR.
