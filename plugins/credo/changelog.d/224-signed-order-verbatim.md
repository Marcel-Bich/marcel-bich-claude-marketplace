---
bump: patch
---

### Fixed

- Remote bridge `post`: a signed `credo-order v1` block (payload plus SSH signature) now
  reaches the agent byte for byte; before, the secret masking replaced the order id and
  parts of the signature with `***`, so the agent could not verify it. The block's free
  text is still checked, and a signed order holding secret-like text is refused instead of
  being altered.
