---
description: credo - Migrate an existing repo into the .credo/ structure
arguments: none
allowed-tools:
  - Read
  - Bash
  - Write
  - Edit
  - Skill
  - AskUserQuestion
  - Task
---

# Migrate a repo into `.credo/`

Bring an existing repo into the credo target form: scaffold `.credo/`, classify and place
its process artifacts, turn open work into credo items, self-audit, and (only with the
user) tidy the originals.

1. Load the skill `migrate` and follow it end to end. It defines the full procedure and the
   safety model; do not improvise around it.
2. This is a long, multi-phase, subagent-heavy operation. Delegate the work (inventory,
   classification, item cutting, and especially the self-audit) to subagents per the
   credo `orchestration` rules, and keep the `safety` skill in force throughout.
3. The whole procedure is copy-only and additive: originals are never touched until the
   final step. Step 8 (moving originals into `.deleted/`) is ALWAYS user-gated - never move
   or remove any original autonomously; confirm with the user first.
4. Once `.credo/` is scaffolded, record this directory as opted-in. Migrating is an explicit act
   of setting credo up here, so this FORCES the accepted state, overriding any earlier
   `/credo:disable` (declined) for this directory:
   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/credo-dir-decision.sh" set accepted
   ```
5. Once `.credo/` is scaffolded, offer to capture per-repo special rules (credo `rules`):
   ask whether this repo should carry any autonomy-widening grants (for example "restarting
   local services is always allowed") and, on a yes, write them verbatim into
   `.credo/RULES.md` via the `rules` skill.
6. In the same AskUserQuestion round as step 5, ask once
   "Release finished changes automatically?" (Yes writes `release.auto: true`, No writes the
   default `false` into the project `.credo/config`), as the skill describes. Skip it when the project config already
   sets `release.auto`; an autonomous migration never asks and keeps `false`.
   Ask there as well whether the agents should get the efficiency guideline in this project
   (`efficiency.enabled`, default on), with the text and the writing rules of `/credo:setup`
   Step 2f. Skip it when the project config already sets it; an autonomous migration never asks.
