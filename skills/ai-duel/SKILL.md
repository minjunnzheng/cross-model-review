---
name: ai-duel
description: "One-shot cross-model comparison: two cold answers (or a user-chosen panel of up to four models), peer critique, then a blind claim-level verdict. Use when the user explicitly requests a second model, second opinion or ai-duel, or when an unresolved major architecture or scientific-method decision warrants independent alternatives. Ordinary comparisons such as \"which approach is better\" and routine local design choices do not trigger a duel by themselves. Use xreview to revise an existing proposal to consensus; use direct sources for factual or literature lookup."
---

# ai-duel — one-shot cross-model verdict

**What comes out is "which answer holds up", not "a fixed answer".** If you need
to iterate toward consensus, use xreview. This tool is one-shot: three rounds and
it is over.

Tool: `ai-duel` (must be on PATH; see the package README). It handles every claude and
codex invocation — **do not assemble those commands yourself.**

## When to use this workflow

Use a duel when the user explicitly requests a second model or cross-model comparison, or when a major architecture or scientific-method decision remains unresolved and a poor choice would cause substantial downstream rework or invalidate results.

Answer ordinary comparisons, library choices and local implementation questions directly. Multiple defensible answers, uncertainty, or the phrase "which approach is better" alone do not justify launching multiple models. Use primary sources or a small local check when the question can be settled that way.

Use xreview when a concrete proposal needs revision to consensus, before an expensive computation, or before substantive AI-generated claims, citations or inferred data enter a trusted knowledge base. Operational records directly matched to tool output or authoritative files need source checks, not automatic cross-model review; preserve their sources and limits. Do not run a duel merely because xreview was used, and do not automatically add an xreview after a duel has resolved the same decision. New consequential implementation details may still need review under the user's or project's rules. A model verdict does not replace source verification.

## Usage

```
ai-duel "the full question"     # full three rounds: independent answers → critique → blind verdict
ai-duel -c "follow-up"          # carry the previous duel's conclusion in as background
ai-duel -q claude "follow-up"   # quick: ask one model, take its answer, skip critique and verdict
                                # (-q codex / -q grok / -q agy name another single model)
ai-duel --models claude,codex,grok "the full question"   # panel: see below
ai-duel --roundtable --models claude,codex,grok "the full question"   # roundtable: see below
ai-duel --roundtable --resume <run dir> [--say "…" | --stop]          # go on with a paused roundtable
```

**The question must carry its own context.** Both models start cold and cannot
see this conversation. Put the proposal text, the constraints and the criteria
into the question itself. Writing "the approach above" or "what we just
discussed" sends out a question with no subject, and what comes back is two
models each answering something they imagined.

## Why it is shaped this way (do not optimise these away)

1. **Both sides answer cold, and only then critique each other.** Letting either
   one see the other's answer first anchors it, and the second answer degrades
   into a commentary on the first. Independence is the only thing this tool sells.
2. **Round 3 is a double-blind claim-level verdict**, not "which do you prefer".
   Claims are compared one by one, without knowing who wrote which, so it cannot
   collapse into mutual flattery or into whoever wrote more confidently.
   The judges also see both Round 1 answers, and each claim is tagged with its
   origin: only claims both sides made in Round 1 count as ✅ independent
   consensus; a claim one side adopted after reading the other in Round 2 is
   listed under 🔁 as a single source, because an exchange pulls both sides
   toward each other.
3. **The third-party neutral judge is off by default.** Adding Grok or
   Antigravity requires setting `AI_DUEL_NEUTRAL=auto` (or `grok` / `agy` /
   `grok,agy`). It deliberately does not auto-enable on PATH detection: which
   provider receives the full text of the question has to be a decision the user
   stated out loud, not something that happens silently because a CLI happens to
   be installed. The agy judge runs on a Gemini model (`AI_DUEL_AGY_MODEL`,
   default `gemini-4-neon-high`); a Claude model there is refused, because it
   would be a contestant's family judging.

Output language follows `AI_LANG` (or `AI_DUEL_LANG`), English by default.

## Panel mode (more than two models, opt-in)

`--models ENGINE[:MODEL],ENGINE[:MODEL]…` (or `AI_DUEL_MODELS`; the flag wins)
runs the same three rounds with 2–4 contestants from `claude`, `codex`, `grok`
and `agy` (Gemini via Antigravity), each at most once. Every contestant answers
cold; each then reads all the other answers, anonymised and shuffled, and
revises; the final answers get random labels X/Y/Z/W and every contestant judges
blind. Only a claim at least two sides made in Round 1 counts as ✅ independent
consensus, with its count out of N. A contestant that returns nothing is named
and dropped, and the run continues while two remain. A missing CLI for a named
engine stops the run before any call. `:MODEL` overrides the per-engine
`AI_DUEL_*_MODEL` variable; a Claude model behind agy is refused.
`AI_DUEL_NEUTRAL` still adds a neutral judge, but only for an engine that is not
competing; a contestant judges as a contestant.

**Who picks the roster.** The two-model default never asks — run it as is.
When the user asks for several models, a panel, or "more than two models",
**first ask the user which engines (and, optionally, which models) to use for
this run** — with the harness's question or selection tool if it has one, in
plain text otherwise. Offer only engines whose CLI is installed (`command -v
claude codex grok agy`; grok may also be at `~/.grok/bin/grok`). **Do not pick
the roster yourself, and do not reuse a roster from an earlier run** — which
providers receive the question is the user's decision, every time. Then pass
the answer as `--models`.

Cost and wall time grow with the roster: every contestant makes three calls
(answer, critique, verdict), and each Round 2 and Round 3 prompt carries all the
other answers.

## Roundtable mode (opt-in)

`ai-duel --roundtable --models … "question"` (`--roundtable` first) replaces the
single critique round with a discussion: Round 1 cold as usual, then rounds in
which every participant speaks at once on the whole transcript, anonymised as
甲/乙/丙/丁. Each reply must name what it changed and which argument convinced it,
and ends with `STATUS: CONVERGED` or `STATUS: OPEN: …`. It stops when all converge,
at `--rounds N` (default 4), or when the user stops it; then the blind verdict
runs over the last answers against Round 1 (`--no-judge` skips it). The roster is
asked for exactly as for a panel.

The user holds the moderator's seat through `<run>/control.json`, which the
script reads between rounds and, unless `--no-pause`, waits for (`--wait SEC`,
default 1800). When the user asks you to pass something on, write it for them:
`{"action":"continue"}`, `{"action":"say","text":"…"}` or `{"action":"stop"}`,
written to `control.json.tmp` and renamed to `control.json`. **Write only what the
user said; do not add your own moderator messages or continue on your own** — the
seat is the user's. Run the command in the background and read `<run>/state.json`
(`status`, `round`, `statuses`) and `<run>/transcript.md` to report progress; the
script prints the run directory at the start. A run whose wait ran out is
`paused`; continue it with `--resume <run dir>` (add `--say` / `--stop` as the
user wants). If `state.json` shows `waiting` with reason `size`, the next round's
prompt is over `AI_DUEL_RT_MAX_BYTES`: tell the user the size and let them decide.
Formats are in the package README (Roundtable mode).

Cost grows with every round: each one resends the whole transcript to every
participant.

## Reporting back

One line per round, no full transcripts. Finish with the verdict, where the
sides genuinely disagreed, and which claims the verdict turned on. For a panel,
say which contestants took part and name any that dropped out. Working files
land in `.ai-duel/<timestamp>/` under the current directory; the script prints the
path, so point the user there if they want detail.

The verdict is not scripture. If you read it and think it is wrong, say so and
give your reason — do not accept it just because two models signed off on it.
