---
bump: patch
---

### Fixed

- delete-guard no longer denies a plain recursive `chmod` or `chown` inside an ordinary project folder because of
  the folder's own path: `cd ~/projects/app && chmod -R u+w build`, `chmod -R u+w /srv/data/app/build`, also with
  `2>/dev/null` and inside `ssh box-1 '...'`. Only forms the guard fully understands pass; every other command keeps
  its previous result, for example one that names a system path, a dot folder or a declared mount anywhere, or takes
  its target from a glob, a variable, `xargs` or `find`
