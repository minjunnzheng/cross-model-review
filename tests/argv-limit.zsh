#!/usr/bin/env zsh
# Regression test: a prompt over 128 KiB must reach every model call.
#
# Linux caps a single argv string at 128 KiB (MAX_ARG_STRLEN), so a prompt passed to a
# CLI as one argument fails with "Argument list too long" (E2BIG) before the CLI starts;
# macOS has no per-argument cap, so this only shows up on Linux. A real 133 KB ai-duel
# Round 3 judge prompt never reached codex that way. Every claude/codex call path in
# ai-duel, ai-review and xreview is driven here with a prompt over 140000 bytes, and so are
# the grok and agy paths of ai-duel (neutral judge over the CLI and over the API, panel
# contestant) and of ai-review (-q agy). The fake CLIs log the byte count of the prompt
# where it really arrived (stdin= for claude/codex, file= for grok's --prompt-file, the file
# agy is told to read, and the curl request body) and the longest argument they were given
# (FAKE_STDIN_LOG), so no real model is called.
#
# On Linux a call that still passes the prompt as an argument dies in execve and the run
# fails. On macOS it would get through, so the test also requires every logged call to
# have read the prompt on stdin and to have no argument longer than a flag.
#
# Run on its own or from tests/smoke.zsh: zsh tests/argv-limit.zsh
set -euo pipefail
setopt NO_BG_NICE

ROOT="${0:A:h:h}"
FAKEBIN="$ROOT/tests/fixtures"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/cross-model-review-argv.XXXXXX")"
BIG=140000    # bytes; over the 131072-byte cap with room to spare
ARGMAX=4096   # no flag or path the scripts pass comes near this

fail() { print -u2 "FAIL: $*"; exit 1; }
pass() { print "ok: $*"; }
print "scratch: $SCRATCH"

# Only the fakes are reachable under the model CLI names: every PATH directory that holds a
# real claude/codex/grok/agy is replaced by a scratch copy of its other entries (symlinks),
# HOME is a scratch directory (so ~/.grok/bin and ~/.local/bin find nothing either), and
# the opt-in panel/neutral variables are cleared so no other engine runs unless a test
# sets one again after them.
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
BIN="$SCRATCH/bin"; BIN_GA="$SCRATCH/bin-ga"; BIN_API="$SCRATCH/bin-api"
mkdir -p "$BIN" "$BIN_GA" "$BIN_API" "$SCRATCH/home"
for b in "$BIN" "$BIN_GA" "$BIN_API"; do
  ln -s "$FAKEBIN/claude" "$b/claude"
  ln -s "$FAKEBIN/ai-review-codex/codex" "$b/codex"
done
ln -s "$FAKEBIN/grok" "$BIN_GA/grok"; ln -s "$FAKEBIN/agy" "$BIN_GA/agy"
ln -s "$FAKEBIN/argv-curl/curl" "$BIN_API/curl"
FBIN="$BIN"
fenv() {  # fenv <stdin log> <cmd…>   (FBIN picks the directory of fakes)
  local log="$1"; shift
  env -u AI_DUEL_NEUTRAL -u AI_DUEL_MODELS -u AI_REVIEW_MODELS -u XREVIEW_REVIEWERS \
      -u XREVIEW_REVIEWER -u AI_DUEL_CONTEXT_FILE -u AI_REVIEW_CONTEXT_FILE -u XAI_API_KEY \
      -u AI_DUEL_GROK_BIN -u AI_DUEL_AGY_BIN \
      HOME="$SCRATCH/home" PATH="$FBIN:$SAFE_PATH" FAKE_STDIN_LOG="$log" "$@"
}

# A body of BIG bytes of plain text (a big pasted log, say).
big_text() { local line='The loader reads the stale index before the cache is warm. '; local n=$(( BIG / ${#line} + 1 ))
             repeat $n print -r -- "$line" }

# check_log <log> <expected calls> <min stdin bytes> <label>: every call read at least
# <min> bytes on stdin and was given no argument longer than ARGMAX.
check_log() {
  local log="$1" want="$2" min="$3" label="$4" n line s a
  [[ -f "$log" ]] || fail "$label: no call reached a fake CLI"
  n=$(wc -l < "$log" | tr -d ' ')
  (( n == want )) || fail "$label: $n calls logged, expected $want: $(cat "$log")"
  while IFS= read -r line; do
    if [[ "$line" == *' stdin='* ]]; then s="${${line#* stdin=}%% *}"; else s="${${line#* file=}%% *}"; fi
    a="${line##*argmax=}"
    (( s >= min )) || fail "$label: a call read only $s bytes on stdin ($line)"
    (( a <= ARGMAX )) || fail "$label: a call got an argument of $a bytes, the prompt went through argv ($line)"
  done < "$log"
}

# ── ai-duel ───────────────────────────────────────────────────────────
# The question itself stays short (ai-duel takes it as its own argument); the big text
# comes in as the earlier conclusion that -c / -q prepend to every prompt.
duel_dir() {  # duel_dir <name> → a working directory whose last duel ended with a big final.md
  local d="$SCRATCH/duel-$1"
  mkdir -p "$d/.ai-duel/00000000-000000-seed"
  big_text > "$d/.ai-duel/00000000-000000-seed/final.md"
  print -r -- "$d"
}
DENV=()   # extra VAR=value settings for the next duel calls
duel() {  # duel <name> <ai-duel args…>
  local name="$1" d; shift; d="$(duel_dir "$name")"
  (cd "$d" && fenv "$SCRATCH/duel-$name.log" "${DENV[@]}" AI_DUEL_VAULT="$d/no-vault" "$ROOT/bin/ai-duel" "$@") \
    > "$SCRATCH/duel-$name.out" 2>&1 || fail "ai-duel $* failed: $(tail -20 "$SCRATCH/duel-$name.out")"
}
duel fixed -c "Is the plan sound?"
check_log "$SCRATCH/duel-fixed.log" 6 $BIG "ai-duel fixed duel"   # rounds 1-3, claude + codex
grep -q '^claude' "$SCRATCH/duel-fixed.log" && grep -q '^codex' "$SCRATCH/duel-fixed.log" \
  || fail "ai-duel fixed duel did not call both engines"
duel qclaude -q claude "and the lock?"
check_log "$SCRATCH/duel-qclaude.log" 1 $BIG "ai-duel -q claude"
duel qcodex -q codex "and the lock?"
check_log "$SCRATCH/duel-qcodex.log" 1 $BIG "ai-duel -q codex"
duel panel -c --models claude,codex "Is the plan sound?"
check_log "$SCRATCH/duel-panel.log" 6 $BIG "ai-duel --models claude,codex"
pass "ai-duel: a prompt over 128 KiB reaches claude and codex in every round"

# grok and agy: as neutral judges of the fixed duel (grok over its CLI), as panel
# contestants, and the grok judge over the xAI API (no grok CLI anywhere, a key set).
# A judge whose call fails does not fail a duel that keeps two judges, so the call count
# and the verdict files are what show a lost judge here.
judged() {  # judged <name> <engine…>: each neutral verdict is the fake's, not a failure note
  local d="$SCRATCH/duel-$1/.ai-duel" e f; shift
  for e in "$@"; do
    f=("$d"/2*/judge-$e.md(N))
    (( ${#f} == 1 )) && grep -q 'Fake\|answer\|verdict' "${f[1]}" && ! grep -q 'verdict failed' "${f[1]}" \
      || fail "ai-duel: the $e neutral judge returned no verdict: $(cat "${f[@]}" 2> /dev/null)"
  done
}
FBIN="$BIN_GA"; DENV=(AI_DUEL_NEUTRAL=grok,agy)
duel neutral -c "Is the plan sound?"
check_log "$SCRATCH/duel-neutral.log" 8 $BIG "ai-duel neutral grok (CLI) + agy judges"   # 6 + 2 judges
judged neutral grok agy
DENV=()
duel panelga -c --models grok,agy "Is the plan sound?"
check_log "$SCRATCH/duel-panelga.log" 6 $BIG "ai-duel --models grok,agy"   # 3 rounds × 2
FBIN="$BIN_API"; DENV=(AI_DUEL_NEUTRAL=grok XAI_API_KEY=fake-key)
duel api -c "Is the plan sound?"
check_log "$SCRATCH/duel-api.log" 7 $BIG "ai-duel neutral grok judge over the API"   # 6 + curl
grep -q '^curl' "$SCRATCH/duel-api.log" || fail "the grok API judge did not go through curl"
judged api grok
A=("$SCRATCH"/duel-api/.ai-duel/2*(/N))
cmp -s <(jq -j '.messages[0].content' "${A[1]}/judge-grok.payload.json") "${A[1]}/judge-grok.prompt" \
  || fail "the grok API request body does not carry the judge prompt unchanged"
FBIN="$BIN"; DENV=()
pass "ai-duel: a prompt over 128 KiB reaches grok (CLI and API) and agy as judges and contestants"

# ── ai-review ─────────────────────────────────────────────────────────
AR="$SCRATCH/ai-review"
mkdir -p "$AR"
big_text > "$AR/draft.md"
review() {  # review <name> <ai-review args…>
  local name="$1"; shift
  (cd "$AR" && fenv "$SCRATCH/ar-$name.log" AI_REVIEW_VAULT="$AR/no-vault" FAKE_REVIEW_MODE=ai-review-full \
     "$ROOT/bin/ai-review" "$@") > "$SCRATCH/ar-$name.out" 2>&1 \
    || fail "ai-review $* failed: $(tail -20 "$SCRATCH/ar-$name.out")"
}
review qclaude -q draft.md
check_log "$SCRATCH/ar-qclaude.log" 1 $BIG "ai-review -q"
review qcodex -q codex draft.md
check_log "$SCRATCH/ar-qcodex.log" 1 $BIG "ai-review -q codex"
review full draft.md
check_log "$SCRATCH/ar-full.log" 7 $BIG "ai-review full run"   # 4 lenses, 2 checkers, editor
review panel --models claude,codex draft.md
check_log "$SCRATCH/ar-panel.log" 7 $BIG "ai-review --models claude,codex"
FBIN="$BIN_GA"
review qagy -q agy draft.md
check_log "$SCRATCH/ar-qagy.log" 1 $BIG "ai-review -q agy"
FBIN="$BIN"
pass "ai-review: a prompt over 128 KiB reaches claude, codex and agy in every stage"

# ── xreview ───────────────────────────────────────────────────────────
# start (a new thread) and round (resume) for both reviewer engines. A later round points
# the reviewer at the file instead of sending a long diff, so the big text of the resume
# round is the author reply, read from stdin (`round … -`, the form meant for long text).
XR="$SCRATCH/xreview"
mkdir -p "$XR"
xr() {  # xr <name> <reviewer> <author> <xreview args…>
  local name="$1" rv="$2" au="$3"; shift 3
  (cd "$XR" && fenv "$SCRATCH/xr-$name.log" XREVIEW_AUTHOR="$au" FAKE_REVIEW_MODE=changes FAKE_CODEX_REVIEW=changes \
     "$ROOT/bin/xreview" "$@") > "$SCRATCH/xr-$name.out" 2>&1 \
    || fail "xreview $* failed: $(tail -20 "$SCRATCH/xr-$name.out")"
}
for rv au in claude codex codex claude; do
  big_text > "$XR/PLAN-$rv.md"
  xr "$rv-start" "$rv" "$au" start --label "big-$rv" --reviewer "$rv" "PLAN-$rv.md"
  check_log "$SCRATCH/xr-$rv-start.log" 1 $BIG "xreview start --reviewer $rv"
  S=("$XR"/.xreview/*-big-$rv(/N))
  (( ${#S} == 1 )) || fail "xreview --reviewer $rv: expected one session, found ${#S}"
  big_text > "$SCRATCH/reply-$rv.txt"
  xr "$rv-round" "$rv" "$au" round --session "${S[1]}" - < "$SCRATCH/reply-$rv.txt"
  check_log "$SCRATCH/xr-$rv-round.log" 1 $BIG "xreview round (resume) --reviewer $rv"
done
pass "xreview: a plan over 128 KiB reaches claude and codex on start and on resume"

print "PASS: argv-limit tests"
