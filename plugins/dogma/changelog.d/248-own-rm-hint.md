---
bump: patch
---

### Changed

- When the delete setting (`§0lgy`) asks for or denies a plain `rm`, `unlink` or `rmdir`, the message
  names credo's cleanup helper (`credo-cleanup.py own-rm <literal path>`, with its resolved path) as
  the way to delete the session's own material that is surely no longer needed; without credo the
  message is unchanged. The helper itself stays no delete finding, also for targets in another
  repository and after a `cd` there (#248).
