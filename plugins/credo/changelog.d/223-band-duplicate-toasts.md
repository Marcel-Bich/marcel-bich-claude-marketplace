---
bump: patch
---

### Fixed

- The credo band no longer shows the same toast several times. Every Bash call, every
  turn end and the 10 s timer start their own poll, and these overlap; each poll read
  the old value and wrote the new one in two steps, so several polls saw the same
  change and each toasted it ("cf 1→0 · go 3→4" twice, "autonomous run paused" three
  times). The band now swaps the value in one atomic step and toasts only the
  transition its own write made, and drops a poll answer older than one already
  applied, so a late stale answer no longer flips the counts back and toasts the move
  again. A genuinely new change with the same numbers still toasts
- The self-restart toast is shown again: its timeout was above the engine's 60 s
  limit, so the engine dropped it. It now stands for up to 60 s (the blinking band
  notice stays until the restart), and the key of the shown toast is kept in session
  state, so a plugin reload (self-reload after a push) does not repeat it

### Added

- Engine tests of the band's toasts (`hooks/band.test.tsx`, run by
  `scripts/test-credo-band-toasts.sh` through `claude plugin test`)
