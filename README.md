# Cross-model Review Gates

Three skills and three CLIs for cases where an AI's self-review is not enough.
A different model family reviews the work, `xreview` binds PASS to the exact
reviewed snapshot, `ai-duel` compares two cold answers claim by claim, and
`ai-review` filters manuscript criticism through a rebuttal round.

The markers are tamper-evident audit records, not signatures. They detect stale
content and keep PASS distinct from an explicit human `XREVIEW-SKIP`, but a
writer with file access can still forge text and a digest. See
[SECURITY.md](SECURITY.md) for the boundary.

> **Name collision:** [24kchengYe/cross-model-review](https://github.com/24kchengYe/cross-model-review)
> is a separate OpenRouter-based project with the same repository name. This
> project keeps the identifier for compatibility and uses **Cross-model Review
> Gates** as its human-facing name. See the [tool landscape](docs/landscape.md).

Nothing here hard-codes a home directory. Paths resolve through `~/bin`
and the usual skill directories (`~/.claude/skills`, `~/.codex/skills`,
`~/.agents/skills`). Registering the optional Stop hook in Claude Code
`settings.json` is the one place that needs an absolute path — Claude
Code does not expand `~` there.

| Item | What it does | Needs |
|---|---|---|
| `xreview` | Cross-model review loop: hand a plan to a different model family, exchange rounds in one persistent reviewer thread, stamp the exact reviewed snapshot only on consensus | **Two model families**: the reviewer (`codex` by default; `claude` / `grok` / `agy` as alternatives) must differ from the author's. With only `claude` installed, a Claude Code session can review only via `XREVIEW_ALLOW_SELF=1` — which defeats the point |
| `ai-duel` | Same question to two models, both cold, one peer-critique round, then a double-blind claim-level verdict | `claude` + `codex` for the full duel; `-q claude` / `-q codex` / `-q grok` / `-q agy` quick follow-up needs only the named CLI; `--models` panel needs every CLI it names |
| `ai-review` | Anti-flattery manuscript review: author anonymised, 4 lenses in parallel, rebuttal round, revised draft | `claude` + `codex` for the full run; `-q` quick mode needs only the named CLI (`claude` by default, or `-q codex` / `-q agy`); `--models` panel needs every CLI it names |
| `hooks/xreview-guard.py` | Stop hook: refuses to let a Claude Code session finish while a plan file has no PASS marker. Inert until you drop a `.xreview-guard` file in a directory | Claude Code |

---

## Install

### Claude Code (plugin)

```
/plugin marketplace add minjunnzheng/cross-model-review
/plugin install cross-model-review@cross-model-review
```

The plugin puts `xreview`, `ai-duel` and `ai-review` on the Bash tool's
PATH for that session, and loads the three skills (namespaced as
`/cross-model-review:xreview` and so on). The Stop hook ships with the
plugin and stays inert until a directory contains `.xreview-guard`.

You still want the CLIs on your own PATH so Codex, Grok, and a plain
terminal can call them:

```bash
git clone https://github.com/minjunnzheng/cross-model-review.git
cd cross-model-review
./install.sh            # CLIs -> ~/bin, skills -> ~/.claude / ~/.codex / ~/.agents
# ./install.sh --hooks  # also install xreview-guard.py -> ~/.claude/hooks
```

### Codex / Grok / a terminal (no plugin)

```bash
git clone https://github.com/minjunnzheng/cross-model-review.git
cd cross-model-review
./install.sh
# ./install.sh --hooks  # also install xreview-guard.py -> ~/.claude/hooks
#                       # (only useful if you also run Claude Code; see the Stop hook section)
```

`~/bin` must be on PATH. Codex supports skills in `~/.agents/skills/`
and directory symlinks; this installer also retains `~/.codex/skills/`
for compatibility. Keep `SKILL.md` as a real file in the source folder
when sharing it through directory links. Grok and other Agent Skills
harnesses read `~/.agents/skills/`. Open a new session and confirm the
three skills appear in each harness you use.

The installer checks every destination before its first write. A differing
file or a skill directory with stale entries stops the whole install without
partial changes. `./install.sh --replace` explicitly moves conflicts into a
timestamped backup under `~/.local/state/cross-model-review/backups/` before
installing exact copies.

A skill-directory symlink resolving to the matching `skills/<name>` in this
checkout is already up to date and is preserved on reinstall. Links to other
locations still count as conflicts. Edit the source in this checkout when using
these links; keep the checkout at the same path.

---

## Try it without spending model quota

`tests/fixtures/` ships a fake `claude` CLI that answers instantly with a
canned verdict, controlled by `FAKE_REVIEW_MODE` (`pass` / `changes` /
`no-verdict` / `fail`). It exercises the whole xreview loop — session
directories, stamping, `check`, the Stop hook — with zero model calls:

```bash
cd "$(mktemp -d)" && echo demo plan > PLAN.md
env PATH="/path/to/cross-model-review/tests/fixtures:$PATH" \
  XREVIEW_AUTHOR=codex XREVIEW_REVIEWER=claude FAKE_REVIEW_MODE=pass \
  xreview start --label demo PLAN.md
```

`tests/smoke.zsh` runs the full deterministic suite the same way.

---

## Which tool

- **xreview** — iterate to consensus. Subject: a plan or script that will
  be implemented. Product: a snapshot-bound PASS marker. Default reviewer is
  Codex; the tool refuses to let the author's detected family review.
- **ai-duel** — one-shot. Both sides answer independently, peer-critique,
  then a blind verdict. Subject: an open question. Product: which option
  holds up. `-q claude` / `-q codex` asks a single model a quick follow-up,
  skipping the critique and verdict rounds.
- **ai-review** — anti-flattery review of writing meant for humans
  (multiple lenses + rebuttal round). Not a plan, not code. `-q` runs a
  single-reviewer quick pass.

A coding task where two models would edit the same file is none of these:
isolate them in two git worktrees instead.

---

## Panel mode: more than two models

Each tool can also run with a roster of 2–4 engines that you name for that run.
Nothing changes unless you pass one — the default is still two families, and
no engine joins because its CLI happens to be installed.

| Tool | Roster | What changes |
|---|---|---|
| `ai-duel` | `--models claude,codex,grok "question"` (`AI_DUEL_MODELS`) | every engine answers cold, then critiques all the others (anonymised, shuffled), then every contestant judges the final answers blind under random labels X/Y/Z/W; ✅ needs ≥2 sides in Round 1 |
| `ai-review` | `--models claude,codex,grok draft.md` (`AI_REVIEW_MODELS`) | the four lenses go round-robin over the roster (logic, fact, style, reader); one checker per engine (A–D); the first engine is the editor |
| `xreview` | `start --reviewers codex,grok,agy plan.md` (`XREVIEW_REVIEWERS`) | every reviewer keeps its own thread; later rounds carry the others' findings, anonymised; **stamp needs a PASS from every reviewer on the same round** |

Roster syntax is the same everywhere: comma-separated `ENGINE[:MODEL]`, engines
`claude`, `codex`, `grok`, `agy`, each at most once; the flag wins over the
environment variable, and `:MODEL` wins over the per-engine model variable. An
agy entry with a Claude model is refused (it would be a second Claude in
disguise). A named engine whose CLI is missing stops the run before any model is
called — the panel you asked for is never quietly shrunk. `grok` is also found
in `~/.grok/bin/grok`.

A contestant (ai-duel), lens or checker (ai-review) that returns nothing is
named on stderr and dropped while enough remain. An xreview reviewer that fails
leaves the round incomplete instead: `xreview round --session DIR --retry`
re-sends that round to the failed reviewers only, and the next round waits until
every reviewer has answered. A panel session cannot lose a reviewer — there is
no majority rule and no override. Its marker lists every reviewer and thread:

```
<!-- XREVIEW-PASS reviewer=codex/<model>+grok/grok-4.7+agy/gemini-4-neon-high date=… rounds=2 thread=<t1>+<t2>+<t3> sha256=… sep=0 -->
```

Cost grows with the roster — every engine is a full participant in every
round. The skills tell an agent to ask you for the roster each time a panel is
requested, offering only installed engines, and never to choose or reuse one
itself.

---

## Roundtable mode (ai-duel)

`ai-duel --roundtable --models claude,codex,grok "question"` turns the panel's one
critique round into a discussion you can sit in on. `--roundtable` must be the first
argument; the roster rules are the panel's (2–4 engines, named every time).

1. **Round 1**: every engine answers alone, all at once.
2. **Round 2, 3, …**: all engines speak **at the same time** (no speaking order),
   each reading the question plus the whole transcript so far. Speakers are
   labelled 甲/乙/丙/丁, assigned at random once per run and kept for every round
   (`_mapping.txt` holds the mapping; nothing a participant or a viewer reads
   names an engine). Each reply has four parts — whose points it takes up, **what
   it changed and which argument convinced it**, what is still open, its full
   updated answer — and ends with `STATUS: CONVERGED` or `STATUS: OPEN: <points>`.
   Naming the reason is required because a discussion pulls the sides together
   whether or not anyone is right; a change with no named argument is herding.
3. **End**: when every participant says CONVERGED in the same round, at the round
   cap, or when you stop it. Then the panel's blind claim-level verdict runs over
   the last answers, with the Round 1 answers beside them (on by default; see
   below). `final.md` carries the mapping, the final answers and the verdicts, so
   `ai-duel -c` can build on it.

A participant that returns nothing leaves the table (named on stderr and in the
transcript); the discussion goes on while two remain.

| Option | Env | Default | Meaning |
|---|---|---|---|
| `--rounds N` | `AI_DUEL_RT_ROUNDS` | 4 | most rounds, Round 1 included (≥ 2) |
| `--wait SEC` | `AI_DUEL_RT_WAIT` | 1800 | how long to wait for the moderator between rounds |
| `--no-pause` / `--pause` | | pause | `--no-pause` does not wait, but still takes a `control.json` that is there |
| `--no-judge` / `--judge` | | judge | skip / run the blind verdict at the end |
| | `AI_DUEL_RT_MAX_BYTES` | 400000 | a round whose largest prompt is bigger waits for a go-ahead, even with `--no-pause` |
| `--resume DIR` | | | go on with a paused run (with `--say "…"`, `--stop`, and the options above to change them) |

The verdict is on by default because agreement reached in a discussion is the
weakest kind: the verdict's origin column is what separates claims the sides made
independently in Round 1 (✅) from claims one side took over during the
discussion (🔁). Skip it only when you want the discussion itself.

**Cost**: every round resends the whole transcript to every participant, so the
prompt grows each round; the script prints the transcript size and the next
prompt size every round, and the size cap above stops a runaway.

### Your seat: `control.json`

Between rounds the script looks for `<run>/control.json` and, unless
`--no-pause`, waits for it. A file written while a round is still running is
taken at the next boundary without waiting. Write `control.json.tmp` and rename
it to `control.json` (a half-written file is read again a second later, then set
aside as `control-<round>-bad.json`); only that exact name is read.

```json
{"action": "continue"}
{"action": "say", "text": "Drop the cache question; focus on the lock scope."}
{"action": "stop"}
{"action": "stop", "judge": false}
```

`say` adds a **主持人** (moderator) message to the transcript after the current
round and goes on; every participant sees it in the next round and is told to
follow your directions about the discussion but to check your factual claims
like anyone else's. `stop` ends the discussion and runs the verdict unless
`"judge": false`. A file that has been read is renamed `control-<round>.json`
(then `-2`, `-3`, …), so it is never applied twice.

If nobody answers within `--wait`, the run exits 0 with state `paused`. Resume
it with `ai-duel --roundtable --resume <run dir> [--say "…" | --stop]`; a plain
`--resume` applies a `control.json` left in the run directory, or continues. A
run that died (state `running` / `waiting` / `judging` with a dead pid) resumes
the same way; a round that died midway re-asks only the participants that had
not answered.

### What a viewer reads

`transcript.md` — rewritten after every round and after every moderator message,
by rename (never half-written):

```
# Roundtable

Question:

<the question>

---

# Round 1

## 甲

<answer>

## 乙

<answer>

# 主持人 (after round 1)

<your message>

# Round 2
…
```

`state.json` — replaced by rename whenever anything changes:

| Field | Meaning |
|---|---|
| `status` | `running` (a round is out), `waiting` (for `control.json`), `paused` (wait ran out; process gone), `judging`, then one of `converged`, `stopped`, `done` (round cap reached), or `failed` (fewer than two left) |
| `reason` | for `waiting` / `paused`: `round` (between rounds) or `size` (the next prompt is over the cap) |
| `outcome` | `converged`, `max_rounds`, `stopped`, `failed`, or null while the discussion goes on |
| `round` | while `running`, the round in progress; otherwise the last finished round |
| `max_rounds`, `labels`, `active`, `dropped` | the cap; every label; labels still speaking; labels that left |
| `statuses` | `{"甲": {"2": "OPEN: lock scope", "3": "CONVERGED"}, …}` — each reply's STATUS line from round 2 on (`MISSING` if it had none, `DROPPED` if it failed) |
| `transcript`, `transcript_bytes` | absolute path of `transcript.md` and its size |
| `next_prompt_bytes`, `prompt_cap_bytes` | the largest prompt of the next round (once built) and the cap |
| `control` | absolute path where `control.json` is read |
| `pause`, `judge`, `pid` | the settings in force; the script's process id |
| `started`, `updated`, `wait_until` | ISO 8601 timestamps; `wait_until` is set only while `waiting` |
| `final` | path of `final.md` once the run has ended |

**Finding runs**: a viewer does not need to know where a run was started. Every
roundtable, new or resumed, registers itself in
`${XDG_CACHE_HOME:-~/.cache}/ai-duel/roundtable/<run id>.json` (a relative
`XDG_CACHE_HOME` is ignored) and replaces that entry by rename with every change of
`state.json`, so a list of runs needs one small read per run:

```json
{"version": 1, "id": "20261219-213000-4242-1234", "run_dir": "/abs/path/.ai-duel/20261219-213000-4242-1234",
 "cwd": "/abs/path", "question_head": "first 80 characters of the question…",
 "status": "waiting", "round": 2, "max_rounds": 4, "pid": 4242,
 "started": "2026-12-19T21:30:00+0800", "updated": "2026-12-19T21:41:12+0800"}
```

`status` and `round` mirror `state.json`; read `state.json` in `run_dir` for the rest.
The script never removes entries (a finished run stays listed with its last status;
filter on `status`), and an entry whose `run_dir` is gone is stale. A registry it
cannot write only prints a warning; the run goes on.

---

## Output language

The three tools answer in **English by default**. To switch, set
`AI_LANG` — or the per-tool override `AI_DUEL_LANG` / `AI_REVIEW_LANG` /
`XREVIEW_LANG`, which wins over it:

```bash
export AI_LANG=zh-TW      # Traditional Chinese
export AI_LANG=ja         # anything else: "Answer in ja."
```

This only controls what the **models** write. CLI help text and progress
lines are always English.

Verdict sentinels stay ASCII in every output language. `xreview` accepts a
verdict only when the final non-blank line is exactly `VERDICT: PASS` or
`VERDICT: CHANGES-REQUESTED`; translated or body-embedded lookalikes do not
control the gate.

---

## Optional project context

`ai-duel` and `ai-review` can be told where your project status lives, so
they check claims about your own work against something real instead of
guessing:

```bash
export AI_DUEL_CONTEXT_FILE="$HOME/notes/projects-index.md"
export AI_REVIEW_CONTEXT_FILE="$HOME/notes/projects-index.md"
```

Unset, or pointing at a file that does not exist, means nothing is
injected — no warning, no mention. That silence is deliberate (a missing
file must not break a run) but it cuts both ways: a typo in the path is
indistinguishable from not setting it, so check the value if a run seems
to ignore your project context.

Transcript filing is likewise optional: `AI_DUEL_VAULT` / `AI_REVIEW_VAULT`
(default `~/notes`). If the directory is absent nothing is written and
the run still succeeds, with the working files left in `.ai-duel/<timestamp>/`
or `.ai-review/<timestamp>/` under whatever directory you ran the command
in.

---

## Timeouts and wreckage

Every model call is capped on wall-clock time — `XREVIEW_TIMEOUT` (900s),
`AI_DUEL_TIMEOUT` (900s), `AI_REVIEW_TIMEOUT` (600s). A call that exceeds
its cap is killed and the run continues with whatever the other reviewers
returned, saying on stderr which ones were lost. This matters because a
CLI that is out of quota does not always fail fast: one observed run sat
on two hung calls for seven hours.

Every stage also checks that what came back is a **result** rather than
an error message. A CLI that is out of quota exits **successfully** and
writes its provider's error text into the output file, so "the file
exists and is non-empty" proves nothing at all. Without the check, that
error string flows onward as if it were a review finding, a calibration,
or a verdict.

So each stage has an acceptance test rather than an existence test:

| Stage | Counted only when |
|---|---|
| `ai-review` lens | the output carries the verdict line the charter demands |
| `ai-review` checker | it actually marks findings upheld / overstated / rejected |
| `ai-review` editor | the final report carries a verdict |
| `ai-duel` contestant | a real answer arrived from both sides (a duel needs two; a panel or roundtable continues while two remain) |
| `ai-duel` judge | at least two judges returned a verdict |
| `xreview` round | the reviewer exits successfully, returns a thread, and ends with an exact verdict sentinel (in a panel: each reviewer, separately; a failed one is retried with `--retry`) |

Whatever fails is named on stderr and the artifacts stay on disk. `xreview`
prints the last 20 lines of raw output and stderr, marks the run failed, and
returns non-zero; it never installs a failed run as an implicit current
session. Re-run the failed stage instead of repeating completed work.

---

## What these tools read, and where it goes

The three tools run model CLIs with **read access to your filesystem**, and
the models can use it. In a live test whose
question mentioned no file at all — it was an abstract design question —
the two contestants went and read the local `~/bin/xreview`, a global
Claude config, and a file under the user's notes directory, then quoted
all three with line numbers into the transcript.

That is usually what you want: it is why the reviewer can say "your line
71 already does this" instead of speculating. But be aware of the
consequence:

- Anything the models decide is relevant can end up in the transcript,
  including files you did not mention.
- With `AI_DUEL_NEUTRAL` set, that transcript is then sent to a
  **third-party provider** (xAI or Google) for the neutral verdict. This
  is the reason the neutral judge is opt-in rather than auto-detected.
- A panel (`--models`, `--reviewers`) sends the material to every provider
  in the roster, and later rounds pass each one's output to the others.

If you work with material that must not leave your machine, run these
tools from a directory that does not contain it, and leave
`AI_DUEL_NEUTRAL` unset.

---

## xreview reviewer engines

Default is Codex. The tool detects the author's family
(`$CODEX_SANDBOX` / `$CODEX_THREAD_ID` = codex, `$GROK_AGENT` = grok,
`$CLAUDECODE` = claude) and refuses to let that family review — otherwise
it is one brain marking its own homework. Identity unreadable (a plain
terminal) fails open. Force self-review with `XREVIEW_ALLOW_SELF=1`.

| Reviewer | How | When |
|---|---|---|
| Codex (default) | nothing to set | standing choice — strongest at code, config and plan mechanics |
| Claude | automatic when the author is Codex; or `--reviewer claude` | Codex is the author, or Codex is out of quota |
| Grok 4.6 | `--reviewer grok` | a second opinion after a Codex PASS you distrust; Codex is out of quota |
| Gemini via agy | `--reviewer agy` | a third family (the Antigravity CLI, Gemini models); never picked by default |

Pick the engine once, at `start`, as `--reviewer ENGINE[:MODEL]` —
`xreview start --reviewer grok:grok-4.6 plan.md` (`XREVIEW_REVIEWER`
works too; the flag wins). The engine and model are pinned into the
session, so `round` and `stamp` need nothing set. For several reviewers at
once, see [Panel mode](#panel-mode-more-than-two-models). Model precedence:
`-m MODEL`, then the `:MODEL` half of `--reviewer`, then
`XREVIEW_CODEX_MODEL` / `XREVIEW_CLAUDE_MODEL` / `XREVIEW_GROK_MODEL` /
`XREVIEW_AGY_MODEL`.

How a spec resolves:

| Spec | Engine | Reviewer model |
|---|---|---|
| *(nothing)* | codex (claude when the author is codex) | the engine's own default |
| `--reviewer codex` | codex | codex's own default (`~/.codex/config.toml`) |
| `--reviewer grok:grok-4.6` | grok | grok-4.6 |
| `--reviewer claude:opus` | claude | opus |
| `--reviewer agy` | agy | gemini-4-neon-high |
| `--reviewer agy:gemini-4-neon-xhigh` | agy | gemini-4-neon-xhigh |
| `--reviewer codex -m gpt-5.3-codex-spark` | codex | gpt-5.3-codex-spark (`-m` wins over `:MODEL`) |
| `--reviewers codex,grok:grok-4.6` | panel: codex and grok, both must PASS | codex's own default; grok-4.6 (`-m` is refused) |
| `--reviewers claude:opus` | claude (one entry = `--reviewer`) | opus |

The resolved engine and model are recorded in the session `meta` and in the
final `XREVIEW-PASS` marker (`reviewer=<engine>/<model>`), so a stamped plan
always says who reviewed it. There is no `reasoning`/`speed` half in the
spec on purpose: only the codex CLI exposes such knobs, and a knob that two
of the three engines silently ignore is worse than no knob.

`start` prints a unique run directory. Every later command requires that
directory through `--session` or `XREVIEW_SESSION`; there is no shared
`.xreview/current` pointer to race with another review:

```bash
xreview start --label auth plan.md
xreview round --session /absolute/path/to/.xreview/<run> -   # "-" reads your reply from stdin
xreview status --session /absolute/path/to/.xreview/<run>
xreview stamp --session /absolute/path/to/.xreview/<run>
```

`stamp` succeeds only when the target bytes still match the `snapshot-rN`
that produced PASS. The final marker stores that snapshot's SHA-256 digest;
`xreview check` and the Stop hook reject later edits. There is no force-PASS
option.

A round may run for several minutes without a final reply. Do
not abandon it and start a replacement session. `xreview status --session
<run-directory>` reports `RUNNING` / `INCOMPLETE` / `done`.

---

## The optional Stop hook

A hook does not take effect just because the file exists. The plugin
install registers it automatically. For a manual install, add it to
`~/.claude/settings.json`:

```json
{
  "hooks": {
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "/Users/you/.claude/hooks/xreview-guard.py",
            "timeout": 10
          }
        ]
      }
    ]
  }
}
```

`command` must be an absolute path — replace `/Users/you` with your real home
directory (Claude Code does not expand `~` here). If you already have a `hooks` block,
merge into it — do not replace it. If nothing happens after registering,
open `/hooks` once to reload the config, or restart the session.

The guard **only activates under a directory tree that contains a
`.xreview-guard` file** (opt-in), and it checks only files the session
actually touched: candidate targets are the Write/Edit calls recorded in the
session transcript, filtered by the globs below — it does not scan the
directory for unstamped plans. An empty file means the built-in globs
(`PLAN*.md`, `plan*.md`, `*_PLAN.md`, `*-plan.md`, plus a few
Traditional-Chinese filename patterns). To change the scope, put one
glob per line in it. A single line `off` disables the guard for that
directory; `export XREVIEW_GUARD=0` disables it globally.

A matched plan must end with a current, digest-valid `XREVIEW-PASS` marker or
an explicit final-line `XREVIEW-SKIP`. Missing, unreadable, unstamped, and stale
matched targets block. Malformed hook input or an internal hook exception
fails open so a broken integration cannot permanently trap a session.

Codex has no hook mechanism. The written skill is the whole gate there.

---

## The one thing you should change

The **mandatory checklist** inside the reviewer charter (search
`bin/xreview` for `[Mandatory checklist]`) currently ships a generic
version. That section is what points the reviewer at the failure modes
that actually recur in your work. Rewriting it for your own field is the
highest-leverage change you can make here.

After installing, the file to edit is **`~/bin/xreview`** — editing the
copy in this repo has no effect on the installed tool. A Claude Code
plugin install uses the copy inside the plugin cache; bump
`version` in `.claude-plugin/plugin.json` when you publish a rewrite, or
edit the cached copy knowing the next update will overwrite it.

The rest of the charter (no praise, no hunting for problems to look
useful, the BLOCKER threshold) is domain-independent; leave it alone.

---

## Principles

**A model checking its own work cannot see its own blind spots.**
xreview and ai-duel default to *different model families*. xreview detects
known harness environments and refuses detected self-review unless the user
explicitly overrides that guard.

**A prompt decides what the model wants to do; a hook decides what
actually happens.** The Stop hook is that idea. A rule in a skill file
is an intention; the gate lives in the harness.

---

## Known limits

- **Platform**: the `bin/` scripts are `#!/usr/bin/env zsh` and use
  zsh-only parameter expansion, so Linux needs zsh installed and native
  Windows cannot run them — on Windows, run the agent inside WSL and
  `apt install zsh`. They also need `perl` and `python3` on PATH (present
  by default on macOS and most Linux). The Python hook runs natively
  anywhere `env` can find a `python3`.
- **ai-duel's neutral third-party judge is off by default.** It is
  Claude against Codex unless you set `AI_DUEL_NEUTRAL` and have the
  corresponding CLI on PATH, or name a panel with `--models`. Auto-detection was deliberately removed:
  which provider receives the full text of your question should be a
  decision you made on purpose.
- **Quota**: a multi-round xreview is expensive. Reserve it for plans
  that will actually be implemented, not one-line changes.
- **Identity detection**: author-family detection comes from harness
  environment variables. A plain terminal cannot prove who authored the work
  and therefore fails open; set `XREVIEW_AUTHOR` and `XREVIEW_REVIEWER`
  deliberately there. `XREVIEW_AUTHOR` also corrects multiplexer environments
  that inherit the wrong harness variable.
- **Audit, not access control**: anyone who can edit the target can forge a
  marker and digest. Use repository permissions and review logs for adversarial
  protection.
- **Codex does not follow a file-level symlink of `SKILL.md`.** If a
  skill silently disappears from Codex, check that
  `~/.codex/skills/<name>/SKILL.md` is a real file (a directory symlink
  whose target contains a real `SKILL.md` is fine). `./install.sh`
  copies real files.

---

## License

MIT. See [LICENSE](LICENSE).

This independent project is not affiliated with or endorsed by Anthropic,
OpenAI, xAI, or the similarly named repositories in the
[landscape](docs/landscape.md).
