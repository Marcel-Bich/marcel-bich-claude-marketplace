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
  stamping, `remote.bridge.sign_ttl_hours` sets the stamp lifetime (at most 24 h)
- Messages from the agent reach sessions with the note that they count as the owner's
  instruction unless marked as the agent's own request (`remote.bridge.agent_messages_as_owner`,
  `remote.bridge.own_request_prefixes`)
