# Changelog

All notable changes are documented here. Versions follow Semantic Versioning.

## [Unreleased]

- ai-duel, ai-review: the last three paths that still passed a prompt as one argv string no longer fail on a prompt over 128 KiB. The ai-duel grok neutral judge reads it with `--prompt-file` over the CLI, and over the API the request body is built from the prompt file by `jq -Rs` and sent with `curl --data-binary @file` (kept as `judge-grok.payload.json`). The ai-duel agy neutral judge and ai-review's agy reviewer take the same fallback the ai-duel panel already used: agy's text mode accepts the prompt only through `-p`, so a prompt over 100000 bytes is written to its `.prompt` file and agy is told to read that file in full. `tests/argv-limit.zsh` now also covers grok (CLI and API) and agy as neutral judges, as panel contestants and as the ai-review `-q agy` reviewer.
- ai-duel, ai-review: claude and codex now get every prompt on stdin from a `<call>.prompt` file in the run directory (`claude -p` with no prompt argument, `codex exec … -`), never as an argument. Linux caps a single argv string at 128 KiB, so a long prompt failed with "Argument list too long" before the CLI started; a 133 KB ai-duel Round 3 judge prompt never reached codex. macOS has no such cap. xreview already used stdin for both. New regression test `tests/argv-limit.zsh` (run by `tests/smoke.zsh`).
- ai-review: the per-lens tally reads the checker tables with perl (cell clean-up, and 成立 / 誇大 / 不成立 turned into the English result words) and leaves only the counting to awk; on macOS the awk version did not count a `誇大` row as overstated.
- xreview: two `start` calls in the same second could share one session directory where the `mkdir` command is not exclusive (uutils coreutils on Ubuntu); the session directory is now claimed with zsh's built-in `zf_mkdir`.
- ai-review: `-q codex` runs quick mode with codex as the single reviewer.
- ai-review: token accounting — every call records the CLI-reported usage in `usage.tsv`, and each run prints the totals.
- ai-review: quick mode now fails loudly when the reviewer returns no verdict line, as full-mode lenses already did.
- ai-duel: contestants and judges are told not to start other review workflows or model CLIs; codex stderr is kept per call.
- ai-duel: judges also see both Round 1 answers and tag each claim's origin; only claims both sides made before seeing each other count as ✅ independent consensus, and claims one side adopted in Round 2 are listed separately (🔁) as a single source.
- ai-review: checkers tag each finding with its lens, and full runs end with a per-lens upheld / overstated / rejected tally counted by the script (`lens-tally.md`, `lens-tally.tsv`).
- xreview: the review loop asks the plan file to keep evidence apart from inference, to list what the reviewer cannot see, and pushbacks to quote evidence.
- xreview: `--reviewer agy[:MODEL]` adds the Antigravity CLI (Gemini models, default `gemini-4-neon-high`, `XREVIEW_AGY_MODEL`) as a reviewer engine. It reviews read-only in one resumed conversation; Claude models behind agy are refused.
- ai-review: `-q agy` runs quick mode with agy as the single reviewer (`AI_REVIEW_AGY_MODEL`); its usage is recorded in `usage.tsv`. The full run still uses claude and codex only.
- Panel mode, opt-in in all three tools with the same roster syntax (`ENGINE[:MODEL]`, 2–4 of claude / codex / grok / agy, each once; a missing CLI stops the run before any call). The default two-family runs are unchanged.
- ai-duel: `--models LIST` (`AI_DUEL_MODELS`) — every contestant answers cold, critiques all the other answers (anonymised, shuffled) and judges blind under random labels X/Y/Z/W; ✅ independent consensus needs ≥2 sides in Round 1. Failed contestants are named and dropped while two remain. `-q grok` / `-q agy` for quick follow-ups.
- ai-duel: in a panel, grok gets 30 tool turns (`AI_DUEL_GROK_MAX_TURNS`) and a grok judge runs with read-only file tools and no shell. With a shell, real panel runs lost the grok verdict three times: "max turns reached" at the earlier cap of 8, a run that ended after its opening line, and the wall-clock cap hitting mid-verdict.
- ai-review: `--models LIST` (`AI_REVIEW_MODELS`) — lenses round-robin over the roster, one checker per engine (`verify-a` … `verify-d`) in the tally, the first engine edits. New `run_grok` with usage accounting.
- xreview: `start --reviewers LIST` (`XREVIEW_REVIEWERS`) — one thread per reviewer, later rounds carry the other reviewers' findings anonymised, and the session is PASS only when every reviewer passed the same round (no majority, no override, no way to drop a reviewer). `round --retry` re-sends the current round to failed reviewers only. The panel marker lists every reviewer and thread joined by `+`. grok is found in `~/.grok/bin` when not on PATH.
- ai-duel: the agy neutral judge defaults to `gemini-4-neon-high` (the old default model name no longer exists), is pinned to agy's Default permission mode, and is skipped with a warning when `AI_DUEL_AGY_MODEL` names a Claude model.

## [1.0.0] - 2026-08-27

- Initial public package with `xreview`, `ai-duel`, and `ai-review`.
- Claude Code plugin and marketplace manifests, Agent Skills, and optional Stop hook.
- Snapshot-bound PASS markers, explicit session selection, deterministic smoke tests, and macOS/Linux CI.
- Non-destructive installer preflight with backed-up replacement.
