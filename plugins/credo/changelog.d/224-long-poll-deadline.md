---
bump: patch
---

### Fixed

- Remote bridge: the slow-sender deadline (30 s for verified connections) ended only after
  the whole request was handled, so a `wait_replies` long poll longer than 30 s was cut
  off and the agent saw a network error. The deadline now ends once the request is fully
  received.
- Remote bridge: silently dropped connections (missing PROXY header, address caps, TLS
  failure, full pools) are logged, at most one line per reason a minute.
