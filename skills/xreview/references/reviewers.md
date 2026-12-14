## Picking the reviewer

Default is Codex; the tool refuses to let the author's own family review (`✗ The author is claude, so claude cannot be the reviewer`), so you never need to work out who is running.

| Reviewer | How | When |
|---|---|---|
| Codex (default) | nothing to set | the standing choice — strongest at code, config and plan mechanics |
| Claude | automatic when the author is Codex; or `--reviewer claude` | Codex is the author, or Codex is out of quota |
| Grok 4.6 | `xreview start --reviewer grok …` | user asks for Grok; a second opinion after a Codex PASS you distrust; Codex is out of quota |
| Gemini via agy | `xreview start --reviewer agy …` | user asks for agy / Gemini; a third family when both Codex and Grok are unavailable or already used |

Pick the engine once, at `start`, as `--reviewer ENGINE[:MODEL]` — e.g. `--reviewer grok:grok-4.6`, `--reviewer claude:opus` (`XREVIEW_REVIEWER` works too; the flag wins). Engine and model are pinned into the session, so `round` and `stamp` need nothing set. Model precedence: `-m`, then `:MODEL`, then the per-engine `XREVIEW_*_MODEL` variables.

## Reviewer panel (opt-in)

`xreview start --reviewers ENGINE[:MODEL],ENGINE[:MODEL]… plan.md` (or `XREVIEW_REVIEWERS`; either reviewer flag wins) opens one session reviewed by several families at once. Engines are `codex`, `claude`, `grok`, `agy`, each at most once; `:MODEL` overrides the per-engine `XREVIEW_*_MODEL` variable, and `-m` is refused for a panel. One entry is the same as `--reviewer`. Every engine must have its CLI installed and must not be the author's family; otherwise `start` stops before anything is sent.

**Who picks the panel.** The default single reviewer never asks. When the user asks for several reviewers, a panel, or "more than two models", **first ask the user which engines (and, optionally, which models) to use for this review** — with the harness's question or selection tool if it has one, in plain text otherwise. Offer only engines whose CLI is installed (`command -v codex claude grok agy`; grok may also be at `~/.grok/bin/grok`) and **leave out the author's own family**. **Do not pick the panel yourself, and do not reuse a panel from an earlier review.** Pass the answer as `--reviewers`.

How it runs:

- Round 1 goes to every reviewer in parallel, each in its own thread, without seeing the others.
- Every later round goes to every reviewer, including those that already said PASS: a PASS binds the exact snapshot, and the plan has changed since. Each reviewer also gets the other reviewers' previous replies as "Reviewer A/B/C" (verdict lines removed) and must verify each finding itself before agreeing or disagreeing.
- **Unanimous:** the session is PASS only when every reviewer said PASS in the same round. No majority rule, no override, no command that removes a reviewer.
- A reviewer whose CLI failed, timed out or ended without an exact verdict leaves the round incomplete. `xreview round --session <dir> --retry` re-sends that round to those reviewers only; the next round cannot start until every reviewer has answered.
- The marker lists every reviewer and thread: `reviewer=codex/<m>+grok/<m> … thread=<t1>+<t2>`.

Cost grows with the panel: each reviewer is a full review every round.

## agy

agy (the Antigravity CLI) reviews on a Gemini model, `gemini-4-neon-high` by default; `agy models` lists the others. It also serves Claude models, and the tool refuses those: a Claude model behind agy would be the author's family reviewing in disguise. The agy reviewer can read files but cannot run commands, so a finding that needs a command run is filed as "needs confirmation".
