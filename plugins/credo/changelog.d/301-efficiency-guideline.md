---
bump: minor
---

### Added

- Efficiency guideline: every main agent (at each session start, also after a compact) and every subagent gets
  a short text that tells it to finish the same task much faster with equal or better quality. Nothing is
  built, tested or audited twice without a reason, the full run comes once at the end, the biggest time sink is
  measured and fixed, and cutting a task into smaller pieces does not count as an optimisation. Tests, audits
  and the done gate stay mandatory.
- `efficiency.enabled` (default `true`) switches it off, for all projects or for one. The project value wins in
  both directions. `/credo:setup`, `/credo:setup-for-extern` and the migration ask once per project.

### Changed

- A green full test run counts for exactly the state it ran on and is not repeated for the merge, the release or
  the push. Audits accept recorded expensive evidence after a sample check, a re-audit checks the findings, the
  fix and what it touches, and briefs name a limit for expensive steps.
