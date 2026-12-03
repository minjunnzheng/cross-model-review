# Changelog

All notable changes are documented here. Versions follow Semantic Versioning.

## [Unreleased]

- ai-review: `-q codex` runs quick mode with codex as the single reviewer.
- ai-review: token accounting — every call records the CLI-reported usage in `usage.tsv`, and each run prints the totals.
- ai-review: quick mode now fails loudly when the reviewer returns no verdict line, as full-mode lenses already did.
- ai-duel: contestants and judges are told not to start other review workflows or model CLIs; codex stderr is kept per call.
- ai-duel: judges also see both Round 1 answers and tag each claim's origin; only claims both sides made before seeing each other count as ✅ independent consensus, and claims one side adopted in Round 2 are listed separately (🔁) as a single source.
- ai-review: checkers tag each finding with its lens, and full runs end with a per-lens upheld / overstated / rejected tally counted by the script (`lens-tally.md`, `lens-tally.tsv`).
- xreview: the review loop asks the plan file to keep evidence apart from inference, to list what the reviewer cannot see, and pushbacks to quote evidence.
- xreview: `--reviewer agy[:MODEL]` adds the Antigravity CLI (Gemini models, default `gemini-4-neon-high`, `XREVIEW_AGY_MODEL`) as a reviewer engine. It reviews read-only in one resumed conversation; Claude models behind agy are refused.
- ai-review: `-q agy` runs quick mode with agy as the single reviewer (`AI_REVIEW_AGY_MODEL`); its usage is recorded in `usage.tsv`. The full run still uses claude and codex only.
- ai-duel: the agy neutral judge defaults to `gemini-4-neon-high` (the old default model name no longer exists), is pinned to agy's Default permission mode, and is skipped with a warning when `AI_DUEL_AGY_MODEL` names a Claude model.

## [1.0.0] - 2026-08-27

- Initial public package with `xreview`, `ai-duel`, and `ai-review`.
- Claude Code plugin and marketplace manifests, Agent Skills, and optional Stop hook.
- Snapshot-bound PASS markers, explicit session selection, deterministic smoke tests, and macOS/Linux CI.
- Non-destructive installer preflight with backed-up replacement.
