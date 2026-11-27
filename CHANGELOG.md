# Changelog

All notable changes are documented here. Versions follow Semantic Versioning.

## [Unreleased]

- ai-review: `-q codex` runs quick mode with codex as the single reviewer.
- ai-review: token accounting — every call records the CLI-reported usage in `usage.tsv`, and each run prints the totals.
- ai-review: quick mode now fails loudly when the reviewer returns no verdict line, as full-mode lenses already did.
- ai-duel: contestants and judges are told not to start other review workflows or model CLIs; codex stderr is kept per call.

## [1.0.0] - 2026-08-27

- Initial public package with `xreview`, `ai-duel`, and `ai-review`.
- Claude Code plugin and marketplace manifests, Agent Skills, and optional Stop hook.
- Snapshot-bound PASS markers, explicit session selection, deterministic smoke tests, and macOS/Linux CI.
- Non-destructive installer preflight with backed-up replacement.
