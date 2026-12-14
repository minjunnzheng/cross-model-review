## Flow

### 0. Decide the target and the cwd
- Plan file already exists -> use that file.
- Plan still only in the conversation -> write it out as an md file first (project directory or scratchpad), **then** submit it. The reviewer has to be able to re-read the file to see what you changed.
- **Keep one working directory throughout the review.** `.xreview/` is relative to cwd. Use the session scratchpad when project rules require temporary artifacts outside the repo, and reference project files by absolute path. If the project permits review artifacts inside its repo, exclude `.xreview/` in `.gitignore`.

### 0b. Shape the plan file: evidence apart from inference
A reviewer handed conclusions tends to adopt them, even when it could check the
facts itself; handed the facts, it reasons on its own. So the plan file keeps
the two apart:

- **Evidence** — what was actually observed, verbatim: command output, file
  excerpts with `path:line`, test results, quotes with their source. No
  interpretation in this section.
- **Inference** — the author's reasoning and the plan built on that evidence,
  each step pointing to the evidence item it rests on. Anything with no evidence
  item behind it is labelled as an assumption.
- **What the reviewer cannot see** — what the author holds that is not in the
  file: run logs, earlier conversation, conditions the user gave verbally,
  results from other sessions. One line each. When the reviewer needs one, it
  asks for that item by name, and the author pastes it into **Evidence**.

Telling the reviewer that part of the facts is on the author's side, and which
part, is what lets it ask for them instead of reasoning around the gap.

### 1. Open the review
```
xreview start --label <short-name> <plan file>
xreview start --label ui -i shot-desktop-1440.png -i shot-ipad-1024.png proposal.md
```

For a panel (only with a roster the user chose — see [reviewer selection](reviewers.md)):
```
xreview start --label <short-name> --reviewers codex,grok,agy <plan file>
```

The command prints an absolute session directory. Copy it and either add
`--session <that-directory>` to every later command or export
`XREVIEW_SESSION=<that-directory>`. Never guess a session through a shared
pointer; parallel reviews in one project are supported only because sessions
are explicit.
A review may take several minutes without producing a final reply. Silence alone does not mean that it failed.

- Follow the current execution tool's schema and the handle it actually returns. With `exec_command`, resume a running `session_id` using `write_stdin`. With `functions.exec`, use `functions.wait` only after it returns `Script running with cell ID ...`, passing that `cell_id`. These handles are not interchangeable.
- Keep individual waits within the tool's supported limits and short enough to provide the required progress updates. Continue polling the existing run; do not launch another reviewer merely because a call yielded.
- If execution state is unclear, run `xreview status --session <dir>`. `RUNNING` means the review is active; `INCOMPLETE` means the round was interrupted and its missing verdict is not a result; `done` means it completed. Report an actual failure or required user action instead of treating silence as a verdict.

**Always attach screenshots for anything visual.** The reviewer can read the source but cannot see the rendered result — with no image it is completely blind to "this block collapses into a heap on iPad". Take shots at desktop width and at the target device width, plus one for each key interaction state; `-i` can be repeated. **The filename is the caption**, so give it a meaningful name (`shot-ipad-1024.png`, `shot-field-form.png`), not `Screenshot 2026-07-30.png`. After fixing, attach the re-taken shots with `xreview round --session <dir> -i new-shot.png -` and it will check them.

### 2. Handle findings point by point (the author's iron rule)
Every finding has exactly two exits, **a third one is not allowed**:

- **Fix it** -> edit the plan file directly (use Edit, do not just promise it in your reply).
- **Push back** -> convince the reviewer with evidence: quote the command output, file excerpt or source (`path:line`) and add it to the plan's **Evidence** section. A pushback that only restates the conclusion ("this is correct", "already handled") is not a pushback.

Forbidden:
- Pretending a problem does not exist, glossing over it, or treating "later" as having handled it.
- Over-engineering the reviewer never asked for, just to get through faster.
- **Accepting the reviewer's factual claims without checking them.** It will cite the wrong line number and misremember key names. When it says "file X line N is Y", Read/Grep to check first; if it is wrong, push back with the actual content — that is your job, not insubordination.
- Appending a patch at the end of the file while leaving the contradictory old sentence above it (the reviewer will catch it and you waste a round).

### 2b. A bare PASS is not a review
- End every plan you submit with a fixed section, "Reviewer: answer point by point (do not reply with PASS alone)", that lists 5–8 concrete questions the reviewer must check independently (equivalence, initialisation order, omissions, whether the tests actually exercise the change...).
- If the reviewer replies only `VERDICT: PASS` without answering point by point, **do not stamp**. Send another round at once and ask, for each point: (a) the files and line numbers it actually inspected; (b) agree / disagree / agree with conditions; (c) the reason or a counterexample. Also name 3–5 checks it must redo independently instead of taking the plan's word for them.
- If it again returns only a verdict, ask once more and list the minimum checks by letter (A, B, C...).
- When the point-by-point answers include factual corrections, check them against the source first; if they hold, revise the plan, send one more round to confirm, and only then stamp.

### 3. Send the next round
Feed long replies from stdin with a heredoc:
```
xreview round --session <dir> - <<'EOF'
Point by point:
1. <item> -> fixed, see plan item N / file:line
2. <item> -> pushing back: <evidence, quoted, with path:line or command>, then the reasoning. If you still insist, say exactly what you are insisting on under <assumption>.
EOF
```
`xreview round` attaches the plan file's diff automatically, so you do not need to re-paste the full text.

In a panel, one reply answers every reviewer: go through each reviewer's findings, label them by reviewer (`A1`, `B2` …), and give each one its exit (fix or push back). When two reviewers contradict each other, say which side you take and why, with evidence; the next round shows each reviewer the others' findings. If the round reports a reviewer as failed, run `xreview round --session <dir> --retry` before anything else — it re-sends that round to the failed reviewers only.

### 4. Converge
Repeat steps 2–3 until the verdict is PASS.

**Handling a real deadlock**: the same dispute runs 3 rounds in a row with neither side giving ground and both sides giving concrete reasons -> stop, and hand the user one sentence for each side to decide on. **That is the only legitimate exit** — do not fake consensus to end it. In a panel this also holds for a single dissenting reviewer: it cannot be outvoted or removed, so a deadlock with one reviewer goes to the user the same way.

### 5. Stamp
```
xreview stamp --session <dir>
```
A panel stamps only when every reviewer passed the same round.
