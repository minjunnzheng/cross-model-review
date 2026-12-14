## Other commands

| Command | Purpose |
|---|---|
| `xreview status --session <dir>` | round count / latest verdict / `state:` = is the round still running, dead, or finished; for a panel, each reviewer's model, thread and verdict for the current round |
| `xreview round --session <dir> --retry` | panel only: re-send the current round to the reviewers that gave no verdict, and to no one else |
| `xreview log --session <dir>` | print every round in full |
| `xreview check <file>` | hash-valid final-line XREVIEW-PASS or explicit final-line XREVIEW-SKIP -> exit 0 |
| `xreview start -` | read the material to review from stdin |

`xreview start --reviewers ENGINE[:MODEL],ENGINE[:MODEL]…` opens a reviewer panel (see [reviewer selection](reviewers.md)); `xreview log` then prints every reviewer's reply per round, with the author's replies.

Environment variables: `XREVIEW_REVIEWER` (`codex` | `claude` | `grok` | `agy`), `XREVIEW_REVIEWERS` (panel for `start`, same syntax as `--reviewers`; ignored when a reviewer flag is given), `XREVIEW_AUTHOR` (explicit author family when harness detection is missing or inherited through a multiplexer), `XREVIEW_CODEX_MODEL` / `XREVIEW_GROK_MODEL` (default `grok-4.7`) / `XREVIEW_CLAUDE_MODEL` / `XREVIEW_AGY_MODEL` (default `gemini-4-neon-high`) (reviewer model, per engine), `XREVIEW_SESSION`, `XREVIEW_TIMEOUT` (per-round timeout, default 900s), and `XREVIEW_ALLOW_SELF=1` (allow same-family review — last resort when only one model CLI is installed).
