#!/usr/bin/env zsh
# ai-duel --roundtable: rounds, convergence, the moderator's control file, pause/resume,
# the size guard and parallel speaking, all with the fake engine in
# tests/fixtures/roundtable (linked as claude, codex, grok and agy). No model is called.
#
# Run on its own or from tests/smoke.zsh: zsh tests/roundtable.zsh
set -euo pipefail
setopt NO_BG_NICE
zmodload zsh/datetime

ROOT="${0:A:h:h}"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/cross-model-review-rt.XXXXXX")"
fail() { print -u2 "FAIL: $*"; exit 1; }
pass() { print "ok: $*"; }
print "scratch: $SCRATCH"

# Only the fakes answer to the model CLI names: PATH directories holding a real one are
# replaced by symlink copies of their other entries, and HOME is a scratch directory.
SAFE_PATH=""; k=0
for d in ${(s.:.)PATH}; do
  if [[ -x "$d/claude" || -x "$d/codex" || -x "$d/grok" || -x "$d/agy" ]]; then
    (( ++k )); clean="$SCRATCH/pathdir-$k"; mkdir -p "$clean"
    for f in "$d"/*(N); do
      [[ "${f:t}" == (claude|codex|grok|agy) || -e "$clean/${f:t}" ]] || ln -s "$f" "$clean/${f:t}"
    done
    d="$clean"
  fi
  SAFE_PATH+="${SAFE_PATH:+:}$d"
done
BIN="$SCRATCH/bin"; mkdir -p "$BIN" "$SCRATCH/home"
for e in claude codex grok agy; do ln -s "$ROOT/tests/fixtures/roundtable/engine" "$BIN/$e"; done

# rt <case> <ai-duel --roundtable args…>: run in $SCRATCH/<case> (created), output to
# $SCRATCH/<case>.out. Extra settings come from RTENV.
RTENV=()
rt() {
  local c="$1"; shift; mkdir -p "$SCRATCH/$c"
  (cd "$SCRATCH/$c" && env -u AI_DUEL_NEUTRAL -u AI_DUEL_MODELS -u AI_DUEL_CONTEXT_FILE \
     -u AI_DUEL_RT_ROUNDS -u AI_DUEL_RT_WAIT -u AI_DUEL_RT_MAX_BYTES -u XDG_CACHE_HOME \
     HOME="$SCRATCH/home" PATH="$BIN:$SAFE_PATH" AI_DUEL_VAULT="$SCRATCH/no-vault" \
     FAKE_RT_LOG="$SCRATCH/$c.log" "${RTENV[@]}" "$ROOT/bin/ai-duel" --roundtable "$@") >> "$SCRATCH/$c.out" 2>&1
}
run_dir() {  # run_dir <case>: wait up to 10 s for the run directory's state.json
  local i r
  for i in {1..100}; do
    r=("$SCRATCH/$1"/.ai-duel/*/state.json(N))
    (( ${#r} )) && { print -r -- "${r[1]:h}"; return 0; }
    sleep 0.1
  done
  fail "$1: no state.json appeared: $(cat "$SCRATCH/$1.out" 2> /dev/null)"
}
st() {  # st <run dir> <key>: one value of state.json (lists joined with commas)
  python3 -I -c 'import json, sys
v = json.load(open(sys.argv[1] + "/state.json", encoding="utf-8")).get(sys.argv[2])
print(",".join(v) if isinstance(v, list) else ("" if v is None else str(v).lower() if isinstance(v, bool) else v))' "$1" "$2"
}
wait_state() {  # wait_state <run dir> <status> <round> [seconds]
  local i n=$(( ${4:-20} * 10 ))
  for (( i = 0; i < n; i++ )); do
    [[ "$(st "$1" status)" == "$2" && "$(st "$1" round)" == "$3" ]] && return 0
    sleep 0.1
  done
  fail "state did not become $2 at round $3 (now: $(st "$1" status) round $(st "$1" round), reason $(st "$1" reason)) in $1"
}
ctl() {  # ctl <run dir> <json>: write control.json the safe way (temp file, then rename)
  print -r -- "$2" > "$1/control.json.tmp"; mv "$1/control.json.tmp" "$1/control.json"
}
names_absent() {  # names_absent <file…>: no engine name in any of them
  local f
  for f in "$@"; do
    grep -qiwE 'claude|codex|grok|gemini|antigravity|agy' "$f" && fail "engine name leaked into ${f:t}: $(grep -iwE 'claude|codex|grok|gemini|antigravity|agy' "$f" | head -3)"
  done
  return 0
}
reg() {  # reg <registry dir> <run dir> <key>: one value of the run's registry entry
  python3 -I -c 'import json, os, sys
v = json.load(open(os.path.join(sys.argv[1], os.path.basename(sys.argv[2]) + ".json"), encoding="utf-8")).get(sys.argv[3])
print("" if v is None else v)' "$1" "$2" "$3"
}
REG="$SCRATCH/home/.cache/ai-duel/roundtable"
label_of() {  # label_of <run dir> <engine>
  sed -n "s/^label\.\(.*\)=$2\$/\1/p" "$1/_roundtable.conf"
}

# ── Rejections, before any model is called ────────────────────────────
mkdir -p "$SCRATCH/reject"
rt reject "q" && fail "--roundtable without --models accepted"
grep -q 'needs --models' "$SCRATCH/reject.out" || fail "missing --models: wrong message: $(cat "$SCRATCH/reject.out")"
rt reject --models codex "q" && fail "one-engine roundtable accepted"
grep -q 'at least two engines' "$SCRATCH/reject.out" || fail "one engine: wrong message"
rt reject --models claude,codex --say hi "q" && fail "--say without --resume accepted"
rt reject --models claude,codex --rounds 1 "q" && fail "--rounds 1 accepted"
rt reject --bogus "q" && fail "unknown roundtable option accepted"
[[ ! -e "$SCRATCH/reject/.ai-duel" ]] || [[ -z "$(ls "$SCRATCH/reject/.ai-duel")" ]] || fail "a rejected roundtable created a run directory"
pass "roundtable option validation"

# ── Convergence, stable labels, no names in any prompt ────────────────
RTENV=(FAKE_RT_CONVERGE_AT=3)
rt conv --models claude,codex,grok --no-pause "Should the migration take a lock?" || fail "converging run failed: $(cat "$SCRATCH/conv.out")"
D="$(run_dir conv)"
[[ "$(st "$D" status)" == converged && "$(st "$D" round)" == 3 && "$(st "$D" outcome)" == converged ]] \
  || fail "converging run: state $(st "$D" status) round $(st "$D" round)"
[[ ! -e "$D/claude-4.md" ]] || fail "a round ran after every participant converged"
for e in claude codex grok; do
  L="$(label_of "$D" "$e")"; [[ -n "$L" ]] || fail "no label for $e"
  grep -q "=${(C)e}" "$D/_mapping.txt" || fail "_mapping.txt does not list $e"
  for k in 2 3; do grep -q "You are $L\." "$D/$e-$k.prompt" || fail "$e is not $L in round $k"; done
done
python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1] + "/state.json", encoding="utf-8"))
assert sorted(d["labels"]) == sorted(["甲", "乙", "丙"]), d["labels"]
for l in d["labels"]:
    assert d["statuses"][l] == {"2": "OPEN: lock scope, retry policy", "3": "CONVERGED"}, d["statuses"]
assert d["transcript_bytes"] > 0 and d["final"].endswith("/final.md") and d["control"].endswith("/control.json")' "$D" \
  || fail "state.json content"
names_absent "$D"/*-[1-3].prompt "$D/transcript.md"
grep -q '^# Round 3$' "$D/transcript.md" && grep -q '^## 甲$' "$D/transcript.md" || fail "transcript.md layout"
grep -q '# Judge C: ' "$D/final.md" && grep -q 'adopted later' "$D/judge-claude.prompt" || fail "no blind verdict after convergence"
grep -qE '^X=[A-Za-z]+, Y=[A-Za-z]+, Z=[A-Za-z]+$' "$D/_judge-mapping.txt" || fail "judge mapping"
pass "roundtable converges, labels stay put across rounds, no engine name reaches a prompt"

# ── The registry: one entry per run under ~/.cache/ai-duel/roundtable ──
[[ -f "$REG/${D:t}.json" ]] || fail "registry: no entry for ${D:t} in $REG"
[[ "$(reg "$REG" "$D" run_dir)" == "$D" && "$(reg "$REG" "$D" status)" == converged \
   && "$(reg "$REG" "$D" round)" == 3 && "$(reg "$REG" "$D" max_rounds)" == 4 \
   && "$(reg "$REG" "$D" question_head)" == "Should the migration take a lock?" \
   && "$(reg "$REG" "$D" cwd)" == "$SCRATCH/conv" ]] || fail "registry entry content: $(cat "$REG/${D:t}.json")"
[[ "$(reg "$REG" "$D" started)" == "$(st "$D" started)" && -n "$(reg "$REG" "$D" updated)" ]] || fail "registry: started/updated"
[[ -z "$(print -r -- "$REG"/.entry.*(N))" ]] || fail "registry: temp files left behind"
LONGQ="Lock or not: ${(l:120::x:)${:-}} end of the question"
RTENV=(XDG_CACHE_HOME="$SCRATCH/xdg")
rt regx --models claude,codex --rounds 2 --no-pause --no-judge "$LONGQ" || fail "XDG_CACHE_HOME run failed"
D="$(run_dir regx)"
q="$(reg "$SCRATCH/xdg/ai-duel/roundtable" "$D" question_head)"
[[ "$q" == "${LONGQ[1,80]}…" ]] || fail "registry: XDG_CACHE_HOME not used, or the question head is not cut at 80 characters: $q"
[[ ! -e "$REG/${D:t}.json" ]] || fail "registry: written under ~/.cache although XDG_CACHE_HOME was set"
RTENV=(XDG_CACHE_HOME="relative/cache")
rt regrel --models claude,codex --rounds 2 --no-pause --no-judge "q relative" || fail "relative XDG_CACHE_HOME run failed"
D="$(run_dir regrel)"
[[ -f "$REG/${D:t}.json" && ! -e "$SCRATCH/regrel/relative" ]] || fail "registry: a relative XDG_CACHE_HOME was not ignored"
print -r -- "not a directory" > "$SCRATCH/xdg-file"
RTENV=(XDG_CACHE_HOME="$SCRATCH/xdg-file")
rt regbad --models claude,codex --rounds 2 --no-pause --no-judge "q unwritable" || fail "an unwritable registry stopped the run: $(tail -3 "$SCRATCH/regbad.out")"
D="$(run_dir regbad)"
[[ "$(st "$D" status)" == done ]] && grep -q 'registry not updated' "$SCRATCH/regbad.out" || fail "unwritable registry: no warning, or the run did not finish"
RTENV=()
pass "every run registers itself (XDG_CACHE_HOME honoured, relative ignored, question cut at 80, unwritable registry only warns)"

# ── Round cap ──────────────────────────────────────────────────────────
RTENV=()
rt cap --models claude,agy --rounds 3 --no-pause --no-judge "Should the migration take a lock?" || fail "capped run failed: $(cat "$SCRATCH/cap.out")"
D="$(run_dir cap)"
[[ "$(st "$D" status)" == done && "$(st "$D" round)" == 3 && "$(st "$D" outcome)" == max_rounds ]] || fail "cap: state $(st "$D" status)"
[[ -e "$D/agy-3.md" && ! -e "$D/agy-4.md" && ! -e "$D/judge-agy.md" ]] || fail "cap: wrong rounds or a verdict despite --no-judge"
names_absent "$D"/*-[1-3].prompt "$D/transcript.md"
grep -q 'No blind verdict' "$D/final.md" || fail "cap: final.md does not say the verdict was skipped"
pass "roundtable stops at the round cap"

# ── All participants of a round speak at once ──────────────────────────
RTENV=(FAKE_RT_SLEEP=2)
t0=$EPOCHREALTIME
rt par --models claude,codex,grok --rounds 2 --no-pause --no-judge "Should the migration take a lock?" || fail "parallel run failed"
el=$(( EPOCHREALTIME - t0 ))
python3 -I -c 'import sys, collections
r = collections.defaultdict(list)
for line in open(sys.argv[1]):
    f = dict(x.split("=") for x in line.split()[1:])
    r[f["round"]].append((float(f["start"]), float(f["end"])))
for k, v in r.items():
    assert len(v) == 3, (k, v)
    span = max(e for s, e in v) - min(s for s, e in v)
    assert span < 4.0, "round %s took %.1f s for three 2-s calls" % (k, span)' "$SCRATCH/par.log" || fail "a round did not run its calls in parallel"
(( el < 9 )) || fail "two rounds of three 2-s calls took ${el}s (serial would be 12 s)"
pass "a round's calls overlap (two rounds of three 2-s calls in $(printf %.1f $el) s)"

# ── Moderator: continue, a bad file, a .tmp file, say, stop ────────────
RTENV=()
rt mod --models claude,codex,grok --rounds 4 --wait 60 "Should the migration take a lock?" &
P=$!
D="$(run_dir mod)"
wait_state "$D" waiting 1
[[ "$(st "$D" reason)" == round ]] || fail "waiting reason is not round"
rt mod --resume "$D" && fail "--resume of a live run accepted"
grep -q 'still running' "$SCRATCH/mod.out" || fail "live resume: wrong message"
print -r -- '{"action":' > "$D/control.json.tmp"; sleep 1.2
[[ -e "$D/control.json.tmp" && "$(st "$D" status)" == waiting ]] || fail "control.json.tmp was read"
mv "$D/control.json.tmp" "$SCRATCH/half.json"
ctl "$D" '{"action":"dance"}'; sleep 2.5
[[ -e "$D/control-1-bad.json" && "$(st "$D" status)" == waiting ]] || fail "a bad control.json was not set aside"
ctl "$D" '{"action":"continue"}'
wait_state "$D" waiting 2
[[ -e "$D/control-1.json" && ! -e "$D/control.json" ]] || fail "control.json was not consumed as control-1.json"
ctl "$D" '{"action":"say","text":"Focus on retry backoff only. MODTOKEN1"}'
wait_state "$D" waiting 3
for e in claude codex grok; do
  grep -q MODTOKEN1 "$D/$e-3.prompt" || fail "the moderator's message is not in $e's round-3 prompt"
  grep -q MODTOKEN1 "$D/$e-2.prompt" && fail "the moderator's message reached round 2"
done
grep -A3 '^# 主持人 (after round 2)$' "$D/transcript.md" | grep -q MODTOKEN1 || fail "transcript.md lacks the 主持人 block"
ctl "$D" '{"action":"stop","judge":false}'
wait $P || fail "stopped run exited non-zero: $(tail -5 "$SCRATCH/mod.out")"
[[ "$(st "$D" status)" == stopped && "$(st "$D" round)" == 3 && ! -e "$D/judge-claude.md" ]] || fail "stop: state $(st "$D" status), or a verdict ran"
[[ -e "$D/control-2.json" && -e "$D/control-3.json" ]] || fail "stop: control files not kept per round"
pass "moderator control file: continue, say, stop; bad and .tmp files ignored; live resume refused"

# ── A control.json written while a round runs ──────────────────────────
# With pauses on: taken at the boundary at once, no waiting.
RTENV=(FAKE_RT_SLEEP=2)
t0=$EPOCHREALTIME
rt mid --models claude,codex --rounds 2 --wait 60 "Should the migration take a lock?" &
P=$!
D="$(run_dir mid)"
wait_state "$D" running 1
ctl "$D" '{"action":"say","text":"MIDTOKEN while round 1 runs"}'
wait $P || fail "mid-round say run failed: $(tail -5 "$SCRATCH/mid.out")"
el=$(( EPOCHREALTIME - t0 ))
(( el < 20 )) || fail "a control.json written mid-round still left the run waiting (${el}s)"
grep -q MIDTOKEN "$D/claude-2.prompt" && grep -q MIDTOKEN "$D/codex-2.prompt" || fail "mid-round say missing from round 2"
[[ "$(st "$D" status)" == done ]] || fail "mid-round say run: state $(st "$D" status)"
# With --no-pause: a say and then a stop, each written during a round.
RTENV=(FAKE_RT_SLEEP=1)
rt nop --models claude,codex --rounds 4 --no-pause --no-judge "Should the migration take a lock?" &
P=$!
D="$(run_dir nop)"
wait_state "$D" running 1
ctl "$D" '{"action":"say","text":"NOPTOKEN"}'
wait_state "$D" running 2
ctl "$D" '{"action":"stop"}'
wait $P || fail "--no-pause run with a stop failed"
grep -q NOPTOKEN "$D/claude-2.prompt" || fail "--no-pause: mid-round say missing from round 2"
[[ "$(st "$D" status)" == stopped && "$(st "$D" round)" == 2 && ! -e "$D/claude-3.md" ]] || fail "--no-pause: stop not honoured at the next boundary"
pass "a control.json written mid-round is taken at the next boundary, paused or not"

# ── Timeout → paused → --resume ────────────────────────────────────────
RTENV=()
rt tmo --models claude,codex --rounds 3 --wait 2 "Should the migration take a lock?" || fail "timed-out run did not exit cleanly"
D="$(run_dir tmo)"
[[ "$(st "$D" status)" == paused && "$(st "$D" reason)" == round && "$(st "$D" round)" == 1 ]] || fail "timeout: state $(st "$D" status)"
grep -q -- "--resume $D" "$SCRATCH/tmo.out" || fail "timeout: no resume hint"
rt tmo --resume "$D" --say "RESUMETOKEN" --no-pause || fail "resume failed: $(tail -5 "$SCRATCH/tmo.out")"
grep -q RESUMETOKEN "$D/claude-2.prompt" || fail "resume --say did not reach round 2"
[[ "$(st "$D" status)" == done && "$(st "$D" round)" == 3 ]] || fail "resumed run: state $(st "$D" status) round $(st "$D" round)"
grep -q 'Judge B' "$D/final.md" || fail "resumed run: no verdict"
rt tmo --resume "$D" && fail "--resume of a finished run accepted"
grep -q 'already ended' "$SCRATCH/tmo.out" || fail "finished resume: wrong message"
# A control.json written while nobody was listening is the move a plain --resume makes.
rt tmo2 --models claude,codex --wait 1 "Should the migration take a lock?" || fail "second timed-out run failed"
D="$(run_dir tmo2)"
[[ "$(reg "$REG" "$D" status)" == paused ]] || fail "registry: a paused run is not listed as paused"
ctl "$D" '{"action":"stop","judge":false}'
rt tmo2 --resume "$D" || fail "resume with a waiting control.json failed"
[[ "$(st "$D" status)" == stopped && "$(st "$D" round)" == 1 && -e "$D/control-1.json" ]] || fail "resume did not take the waiting control.json"
[[ "$(reg "$REG" "$D" status)" == stopped && "$(reg "$REG" "$D" run_dir)" == "$D" ]] || fail "registry: a resumed run did not update its entry ($(reg "$REG" "$D" status))"
pass "timeout pauses cleanly; --resume goes on with --say, or with the control.json left behind"

# ── Size guard ─────────────────────────────────────────────────────────
RTENV=(AI_DUEL_RT_MAX_BYTES=2500)
rt size --models claude,codex --rounds 3 --no-pause --wait 60 "Should the migration take a lock?" &
P=$!
D="$(run_dir size)"
wait_state "$D" waiting 1
[[ "$(st "$D" reason)" == size && "$(st "$D" next_prompt_bytes)" -gt 2500 ]] || fail "size: not waiting for the size reason"
[[ ! -e "$D/claude-2.prompt" ]] || fail "size: round 2 was sent over the cap"
ctl "$D" '{"action":"continue"}'
wait_state "$D" waiting 2
[[ -e "$D/claude-2.md" && "$(st "$D" reason)" == size ]] || fail "size: continue did not send round 2, or round 3 was not held"
ctl "$D" '{"action":"stop","judge":false}'
wait $P || fail "size run failed"
[[ "$(st "$D" status)" == stopped && ! -e "$D/claude-3.prompt" ]] || fail "size: stop at the size pause"
grep -q 'over the 2500-byte cap' "$SCRATCH/size.out" || fail "size: no warning printed"
# Paused at the size guard, then resumed: resuming is the go-ahead, no second size stop.
rt size2 --models claude,codex --rounds 2 --wait 1 "Should the migration take a lock?" || fail "size pause did not exit cleanly"
D="$(run_dir size2)"
[[ "$(st "$D" status)" == paused && "$(st "$D" reason)" == round ]] || fail "size2: first pause"
rt size2 --resume "$D" || fail "size2: first resume failed"
[[ "$(st "$D" status)" == paused && "$(st "$D" reason)" == size ]] || fail "size2: not paused at the size guard ($(st "$D" status) $(st "$D" reason))"
rt size2 --resume "$D" --no-judge || fail "size2: resume at the size guard failed"
[[ "$(st "$D" status)" == done && -e "$D/claude-2.md" ]] || fail "size2: resume did not send the big round"
pass "size guard holds a round over the cap until the moderator says go"

# ── A participant that fails leaves the table ──────────────────────────
RTENV=(FAKE_RT_FAIL=grok)
rt drop --models claude,codex,grok --rounds 3 --no-pause --no-judge "Should the migration take a lock?" || fail "run with a failing participant failed: $(cat "$SCRATCH/drop.out")"
D="$(run_dir drop)"
L="$(label_of "$D" grok)"
[[ "$(st "$D" dropped)" == "$L" && "$(st "$D" status)" == done && ! -e "$D/grok-3.prompt" ]] || fail "drop: state $(st "$D" dropped)"
grep -q "$L gave no usable reply in round 2 and has left the table" "$D/transcript.md" || fail "drop: transcript does not say who left"
pass "a failing participant leaves the table and the rest go on"

print "PASS: roundtable tests"
