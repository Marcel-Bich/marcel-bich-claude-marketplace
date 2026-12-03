---
bump: minor
---

### Added

- Remote bridge owner delegation: `credo-remote-bridge.py sign-setup` creates an Ed25519 stamp
  key and prints only the public key, fingerprint, allowed_signers line and a one-time paste
  text for the agent chat; from then on every message queued for the agent is a signed
  `credo-order v1` block (`kind: order` in the owner's name, `kind: agent-request` for a
  session's own request marked with `[own request`), signed after masking
- `sign-rotate` replaces the stamp key, `revoke` deletes it, `remote.bridge.sign: off` stops
  stamping, `remote.bridge.sign_ttl_hours` sets the stamp lifetime (default 2 h, at most 24 h)
- Messages from the agent reach sessions with the note that they count as the owner's
  instruction unless marked as the agent's own request (`remote.bridge.agent_messages_as_owner`,
  `remote.bridge.own_request_prefixes`)
- Stamp hardening: only a text that is exactly one signed block passes unstamped (a text that
  merely contains one is stamped as a whole), SSH signature marker lines in an order body are
  defanged, answers to an agent message are stamped `kind: result` with `in-reply-to`, an item
  fetched again through an older `cursor` carries `redelivered: true`, own-request prefixes
  ignore zero-width characters, `sign-rotate` never leaves a mismatched key pair, and the paste
  text plus the docs spell out the agent-side verify rules; the SessionStart bridge line says
  whether posts are stamped automatically or the agent may refuse them until `sign-setup`
