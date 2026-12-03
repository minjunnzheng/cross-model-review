## Picking the reviewer

Default is Codex; the tool refuses to let the author's own family review (`✗ The author is claude, so claude cannot be the reviewer`), so you never need to work out who is running.

| Reviewer | How | When |
|---|---|---|
| Codex (default) | nothing to set | the standing choice — strongest at code, config and plan mechanics |
| Claude | automatic when the author is Codex; or `--reviewer claude` | Codex is the author, or Codex is out of quota |
| Grok 4.6 | `xreview start --reviewer grok …` | user asks for Grok; a second opinion after a Codex PASS you distrust; Codex is out of quota |
| Gemini via agy | `xreview start --reviewer agy …` | user asks for agy / Gemini; a third family when both Codex and Grok are unavailable or already used |

Pick the engine once, at `start`, as `--reviewer ENGINE[:MODEL]` — e.g. `--reviewer grok:grok-4.6`, `--reviewer claude:opus` (`XREVIEW_REVIEWER` works too; the flag wins). Engine and model are pinned into the session, so `round` and `stamp` need nothing set. Model precedence: `-m`, then `:MODEL`, then the per-engine `XREVIEW_*_MODEL` variables.

agy (the Antigravity CLI) reviews on a Gemini model, `gemini-4-neon-high` by default; `agy models` lists the others. It also serves Claude models, and the tool refuses those: a Claude model behind agy would be the author's family reviewing in disguise. The agy reviewer can read files but cannot run commands, so a finding that needs a command run is filed as "needs confirmation".
