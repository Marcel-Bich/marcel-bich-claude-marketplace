---
bump: patch
---

### Fixed

- delete-guard no longer denies a recursive `chmod` or `chown` inside an ordinary project folder
  (`cd ~/projects/app/src && chmod -R u+w build`) because of the folder's own path. System trees, the home
  itself, dot folders and targets that come from a variable, `xargs` or `find` stay denied
