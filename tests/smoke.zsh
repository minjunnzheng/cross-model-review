#!/usr/bin/env zsh
set -euo pipefail
setopt NO_BG_NICE

ROOT="${0:A:h:h}"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/cross-model-review-tests.XXXXXX")"
FAKEBIN="$ROOT/tests/fixtures"

fail() { print -u2 "FAIL: $*"; exit 1; }
pass() { print "ok: $*"; }
assert_file() { [[ -f "$1" ]] || fail "missing file: $1"; }
assert_dir() { [[ -d "$1" ]] || fail "missing directory: $1"; }
assert_contains() { grep -q -- "$2" "$1" || fail "$1 does not contain: $2"; }
expect_fail() {
  if "$@"; then
    fail "command unexpectedly succeeded: $*"
  fi
}

print "scratch: $SCRATCH"

# Static structure and syntax.
# One file per zsh -n: given several, it checks the first and takes the rest as arguments.
for f in "$ROOT"/bin/xreview "$ROOT"/bin/ai-duel "$ROOT"/bin/ai-review "$ROOT/install.sh" "$ROOT"/tests/*.zsh \
         "$ROOT"/tests/fixtures/roundtable/engine; do
  zsh -n "$f" || fail "zsh syntax error in ${f#$ROOT/}"
done
python3 -c 'import ast, pathlib, sys; ast.parse(pathlib.Path(sys.argv[1]).read_text())' "$ROOT/hooks/xreview-guard.py"
for json in "$ROOT/.claude-plugin/plugin.json" "$ROOT/.claude-plugin/marketplace.json" "$ROOT/hooks/hooks.json"; do
  python3 -m json.tool "$json" > /dev/null
done
python3 - "$ROOT" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
plugin = json.loads((root / ".claude-plugin/plugin.json").read_text())
market = json.loads((root / ".claude-plugin/marketplace.json").read_text())
assert plugin["version"] == market["plugins"][0]["version"]
assert plugin["name"] == market["plugins"][0]["name"]
PY
pass "syntax, JSON, and manifest agreement"

# CLI help: complete (the sed line range in usage() is easy to knock off by one) and
# consistent — every tool answers -h/--help without touching a model CLI.
HELP="$("$ROOT/bin/xreview" 2>&1 || true)"
print -r -- "$HELP" | head -1 | grep -q 'xreview — cross-model review loop' || fail "xreview usage lost its first line"
print -r -- "$HELP" | grep -q 'XREVIEW_ALLOW_SELF' || fail "xreview usage truncates the env-var list"
"$ROOT/bin/ai-duel" -h > /dev/null 2>&1 || fail "ai-duel -h does not exit 0"
"$ROOT/bin/ai-duel" --help > /dev/null 2>&1 || fail "ai-duel --help does not exit 0"
"$ROOT/bin/ai-review" -h > /dev/null 2>&1 || fail "ai-review -h does not exit 0"
"$ROOT/bin/ai-review" --help > /dev/null 2>&1 || fail "ai-review --help does not exit 0"
pass "usage output is complete and -h/--help works everywhere"

# Installer: clean install, identical reinstall, all-destination preflight, and backed-up replace.
TEST_HOME="$SCRATCH/home"
mkdir -p "$TEST_HOME"
HOME="$TEST_HOME" PATH="$TEST_HOME/bin:$PATH" "$ROOT/install.sh" --hooks > "$SCRATCH/install-clean.out"
assert_file "$TEST_HOME/bin/xreview"
assert_file "$TEST_HOME/.claude/hooks/xreview-guard.py"
assert_dir "$TEST_HOME/.codex/skills/xreview"
HOME="$TEST_HOME" PATH="$TEST_HOME/bin:$PATH" "$ROOT/install.sh" --hooks > "$SCRATCH/install-identical.out"
assert_contains "$SCRATCH/install-identical.out" "unchanged"
print -r -- '# local conflicting edit' >> "$TEST_HOME/bin/xreview"
mv "$TEST_HOME/.agents/skills/ai-duel" "$SCRATCH/held-ai-duel"
cp "$TEST_HOME/bin/xreview" "$SCRATCH/conflicting-xreview"
expect_fail env HOME="$TEST_HOME" PATH="$TEST_HOME/bin:$PATH" "$ROOT/install.sh" --hooks
[[ ! -e "$TEST_HOME/.agents/skills/ai-duel" ]] || fail "installer made a partial change before conflict exit"
cmp -s "$TEST_HOME/bin/xreview" "$SCRATCH/conflicting-xreview" || fail "conflict changed without --replace"
HOME="$TEST_HOME" PATH="$TEST_HOME/bin:$PATH" "$ROOT/install.sh" --hooks --replace > "$SCRATCH/install-replace.out"
cmp -s "$TEST_HOME/bin/xreview" "$ROOT/bin/xreview" || fail "--replace did not install exact CLI"
assert_dir "$TEST_HOME/.agents/skills/ai-duel"
assert_contains "$SCRATCH/install-replace.out" "backup root"
pass "non-destructive installer"

run_start() {
  local project="$1" mode="$2" label="$3"
  shift 3
  (
    cd "$project"
    env PATH="$FAKEBIN:$PATH" XREVIEW_AUTHOR=codex XREVIEW_REVIEWER=claude \
      FAKE_REVIEW_MODE="$mode" "$@" "$ROOT/bin/xreview" start --label "$label" PLAN.md
  )
}

only_session() {
  local project="$1" dirs
  dirs=("$project"/.xreview/*(/N))
  (( ${#dirs} == 1 )) || fail "expected one session under $project, got ${#dirs}"
  print -r -- "${dirs[1]}"
}

# PASS is bound to the exact reviewed snapshot, including no-final-newline inputs.
PASS_PROJECT="$SCRATCH/pass"
mkdir -p "$PASS_PROJECT"
print -n -- 'review me without a final newline' > "$PASS_PROJECT/PLAN.md"
run_start "$PASS_PROJECT" pass pass > "$SCRATCH/pass.out" 2> "$SCRATCH/pass.err"
PASS_SESSION="$(only_session "$PASS_PROJECT")"
expect_fail "$ROOT/bin/xreview" stamp
"$ROOT/bin/xreview" stamp --session "$PASS_SESSION"
"$ROOT/bin/xreview" check "$PASS_PROJECT/PLAN.md"
pass "snapshot-bound PASS stamps and immediately checks"

# A second review/stamp includes the earlier marker in the new reviewed snapshot.
(
  cd "$PASS_PROJECT"
  env PATH="$FAKEBIN:$PATH" XREVIEW_AUTHOR=codex XREVIEW_REVIEWER=claude \
    FAKE_REVIEW_MODE=pass "$ROOT/bin/xreview" start --label second PLAN.md > /dev/null 2> /dev/null
)
PASS_SESSIONS=("$PASS_PROJECT"/.xreview/*(/N))
(( ${#PASS_SESSIONS} == 2 )) || fail "second review did not create a distinct run"
SECOND_SESSION="${PASS_SESSIONS[-1]}"
"$ROOT/bin/xreview" stamp --session "$SECOND_SESSION"
"$ROOT/bin/xreview" check "$PASS_PROJECT/PLAN.md"
VALID_PASS="$SCRATCH/valid-pass.md"
cp "$PASS_PROJECT/PLAN.md" "$VALID_PASS"
pass "second stamp remains valid"

# Editing either before or after the final marker invalidates PASS, and check says why.
perl -0pi -e 's/review me/changed/' "$PASS_PROJECT/PLAN.md"
expect_fail "$ROOT/bin/xreview" check "$PASS_PROJECT/PLAN.md"
"$ROOT/bin/xreview" check "$PASS_PROJECT/PLAN.md" 2> "$SCRATCH/check-stale.err" || true
assert_contains "$SCRATCH/check-stale.err" "sha256 mismatch"
print -r -- 'content after marker' >> "$PASS_PROJECT/PLAN.md"
expect_fail "$ROOT/bin/xreview" check "$PASS_PROJECT/PLAN.md"
"$ROOT/bin/xreview" check "$PASS_PROJECT/PLAN.md" 2> "$SCRATCH/check-nomark.err" || true
assert_contains "$SCRATCH/check-nomark.err" "no XREVIEW-PASS or XREVIEW-SKIP marker"
pass "stale PASS is rejected with a diagnostic"

# A PASS verdict cannot stamp bytes changed after the reviewed snapshot.
DRIFT_PROJECT="$SCRATCH/drift"
mkdir -p "$DRIFT_PROJECT"
print -r -- 'reviewed bytes' > "$DRIFT_PROJECT/PLAN.md"
run_start "$DRIFT_PROJECT" pass drift > /dev/null 2> /dev/null
DRIFT_SESSION="$(only_session "$DRIFT_PROJECT")"
print -r -- 'changed after review' >> "$DRIFT_PROJECT/PLAN.md"
expect_fail "$ROOT/bin/xreview" stamp --session "$DRIFT_SESSION"
pass "stamp rejects post-review changes"

# Body decoys do not override the exact final sentinel.
CHANGES_PROJECT="$SCRATCH/changes"
mkdir -p "$CHANGES_PROJECT"
print -r -- 'needs review' > "$CHANGES_PROJECT/PLAN.md"
run_start "$CHANGES_PROJECT" changes changes > /dev/null 2> /dev/null
CHANGES_SESSION="$(only_session "$CHANGES_PROJECT")"
[[ "$(grep '^verdict=' "$CHANGES_SESSION/meta")" == 'verdict=CHANGES' ]] || fail "decoy PASS was accepted"
expect_fail "$ROOT/bin/xreview" stamp --session "$CHANGES_SESSION"
pass "strict verdict parsing"

# --reviewer flag: picks and pins the engine without XREVIEW_REVIEWER, and rejects
# names outside the engine registry before any session state is created.
FLAG_PROJECT="$SCRATCH/flag"
mkdir -p "$FLAG_PROJECT"
print -r -- 'flag plan' > "$FLAG_PROJECT/PLAN.md"
(
  cd "$FLAG_PROJECT"
  env PATH="$FAKEBIN:$PATH" XREVIEW_AUTHOR=codex FAKE_REVIEW_MODE=pass \
    "$ROOT/bin/xreview" start --label flag --reviewer claude:spec-model PLAN.md > /dev/null 2> /dev/null
)
FLAG_SESSION="$(only_session "$FLAG_PROJECT")"
grep -qx 'reviewer=claude' "$FLAG_SESSION/meta" || fail "--reviewer did not pin the engine into the session"
grep -qx 'model=spec-model' "$FLAG_SESSION/meta" || fail "--reviewer ENGINE:MODEL did not pin the model"
expect_fail env PATH="$FAKEBIN:$PATH" XREVIEW_AUTHOR=codex \
  "$ROOT/bin/xreview" start --reviewer gemini "$FLAG_PROJECT/PLAN.md" 2> /dev/null
pass "--reviewer flag selects and validates the engine"

# Missing sentinel and non-zero reviewer exit are hard failures with diagnostics.
for mode in no-verdict fail; do
  project="$SCRATCH/backend-$mode"
  mkdir -p "$project"
  print -r -- 'backend failure fixture' > "$project/PLAN.md"
  if run_start "$project" "$mode" "$mode" > "$project/out" 2> "$project/err"; then
    fail "$mode reviewer fixture unexpectedly succeeded"
  fi
  assert_contains "$project/err" "last 20 lines"
  session="$(only_session "$project")"
  [[ "$(grep '^state=' "$session/meta")" == 'state=failed' ]] || fail "$mode run not marked failed"
  [[ ! -e "$project/.xreview/current" ]] || fail "failed run installed a shared current pointer"
done
pass "backend failures are diagnostic and non-zero"

# Two same-label starts in one cwd create separate runs; explicit sessions never cross.
CONCURRENT="$SCRATCH/concurrent"
mkdir -p "$CONCURRENT"
print -r -- 'plan A' > "$CONCURRENT/PLAN.md"
(
  cd "$CONCURRENT"
  env PATH="$FAKEBIN:$PATH" XREVIEW_AUTHOR=codex XREVIEW_REVIEWER=claude \
    FAKE_REVIEW_MODE=pass FAKE_REVIEW_DELAY=0.2 "$ROOT/bin/xreview" start --label same PLAN.md > "$SCRATCH/a.out" 2> "$SCRATCH/a.err"
) &
pid_a=$!
(
  cd "$CONCURRENT"
  env PATH="$FAKEBIN:$PATH" XREVIEW_AUTHOR=codex XREVIEW_REVIEWER=claude \
    FAKE_REVIEW_MODE=pass FAKE_REVIEW_DELAY=0.2 "$ROOT/bin/xreview" start --label same PLAN.md > "$SCRATCH/b.out" 2> "$SCRATCH/b.err"
) &
pid_b=$!
wait "$pid_a"
wait "$pid_b"
CONCURRENT_SESSIONS=("$CONCURRENT"/.xreview/*(/N))
(( ${#CONCURRENT_SESSIONS} == 2 )) || fail "concurrent runs collided"
for session in "${CONCURRENT_SESSIONS[@]}"; do
  XREVIEW_SESSION="$session" "$ROOT/bin/xreview" status > /dev/null
done
[[ ! -e "$CONCURRENT/.xreview/current" ]] || fail "shared current pointer still exists"
pass "atomic run creation and explicit-session isolation"

# SKIP is a final-line human exemption, not a digest-bearing PASS.
SKIP_FILE="$SCRATCH/SKIP-PLAN.md"
print -r -- 'not reviewed' > "$SKIP_FILE"
print -r -- 'XREVIEW-SKIP user explicitly exempted this file' >> "$SKIP_FILE"
"$ROOT/bin/xreview" check "$SKIP_FILE"
print -r -- 'later content' >> "$SKIP_FILE"
expect_fail "$ROOT/bin/xreview" check "$SKIP_FILE"
pass "explicit SKIP semantics"

# Stop hook: opt-in scope, valid/invalid markers, missing targets, and infrastructure fail-open.
HOOK_PROJECT="$SCRATCH/hook"
mkdir -p "$HOOK_PROJECT"
HOOK_PLAN="$HOOK_PROJECT/PLAN.md"
print -r -- 'hook plan' > "$HOOK_PLAN"
TRANSCRIPT="$HOOK_PROJECT/transcript.jsonl"
print -r -- "{\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"$HOOK_PLAN\"}}]}}" > "$TRANSCRIPT"
hook_input() {
  print -r -- "{\"cwd\":\"$HOOK_PROJECT\",\"transcript_path\":\"$TRANSCRIPT\"}" \
    | python3 "$ROOT/hooks/xreview-guard.py"
}
[[ -z "$(hook_input)" ]] || fail "hook blocked without opt-in guard"
touch "$HOOK_PROJECT/.xreview-guard"
HOOK_OUT="$(hook_input)"
[[ "$HOOK_OUT" == *'"decision": "block"'* ]] || fail "hook did not block unmarked plan"
print -r -- 'XREVIEW-SKIP explicit fixture exemption' >> "$HOOK_PLAN"
[[ -z "$(hook_input)" ]] || fail "hook rejected final-line SKIP"

cp "$VALID_PASS" "$HOOK_PLAN"
[[ -z "$(hook_input)" ]] || fail "hook rejected a hash-valid PASS"
perl -0pi -e 's/review me/hook changed/' "$HOOK_PLAN"
[[ "$(hook_input)" == *'"decision": "block"'* ]] || fail "hook accepted stale PASS"
UNREADABLE_PLAN="$HOOK_PROJECT/PLAN-unreadable.md"
print -r -- 'unreadable fixture' > "$UNREADABLE_PLAN"
chmod 000 "$UNREADABLE_PLAN"
print -r -- "{\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"$UNREADABLE_PLAN\"}}]}}" > "$TRANSCRIPT"
[[ "$(hook_input)" == *'"decision": "block"'* ]] || fail "hook failed open for a matched unreadable target"
MISSING_PLAN="$HOOK_PROJECT/PLAN-missing.md"
print -r -- "{\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"$MISSING_PLAN\"}}]}}" > "$TRANSCRIPT"
[[ "$(hook_input)" == *'"decision": "block"'* ]] || fail "hook failed open for a matched missing target"
[[ -z "$(print -r -- 'not-json' | python3 "$ROOT/hooks/xreview-guard.py")" ]] || fail "malformed hook input did not fail open"
pass "Stop hook marker and failure semantics"

# ai-review quick mode: -q picks the engine, and every call leaves a usage.tsv row
# with the token counts the CLI reported (codex's cached tokens split out of input).
AR_DIR="$SCRATCH/ai-review"
mkdir -p "$AR_DIR"
print -r -- 'A short draft with one claim.' > "$AR_DIR/draft.md"
ar_run() { (cd "$AR_DIR" && env PATH="$FAKEBIN/ai-review-codex:$FAKEBIN:$PATH" AI_REVIEW_VAULT="$AR_DIR/no-vault" "$ROOT/bin/ai-review" "$@") }
ar_last() { print -r -- "$(ls -td "$AR_DIR"/.ai-review/*/ | head -1)" }
ar_run -q draft.md > "$SCRATCH/ar-claude.out" 2>&1 || fail "ai-review -q (claude) failed: $(cat "$SCRATCH/ar-claude.out")"
assert_contains "$(ar_last)usage.tsv" $'^review\tclaude\t11\t22\t33\t44\t4\t'
assert_contains "$(ar_last)final.md" 'VERDICT: PASS'
assert_contains "$SCRATCH/ar-claude.out" 'output 44 (reasoning 4)'
ar_run -q codex draft.md > "$SCRATCH/ar-codex.out" 2>&1 || fail "ai-review -q codex failed: $(cat "$SCRATCH/ar-codex.out")"
assert_contains "$(ar_last)usage.tsv" $'^review\tcodex\t40\t0\t60\t7\t3\t'
assert_contains "$(ar_last)final.md" 'VERDICT: MINOR REVISION'
FAKE_REVIEW_MODE=fail expect_fail ar_run -q draft.md > "$SCRATCH/ar-fail.out" 2>&1
assert_contains "$(ar_last)usage.tsv" $'^review\tclaude\t?\t'
assert_contains "$SCRATCH/ar-fail.out" 'without a usage report'
FAKE_CODEX_MODE=429 expect_fail ar_run -q codex draft.md > "$SCRATCH/ar-429.out" 2>&1
assert_contains "$SCRATCH/ar-429.out" 'codex: \[review\] exceeded retry limit, last status: 429'
pass "ai-review quick engine choice and token accounting"

# ai-review full mode: the checkers' tables are counted per lens by the script.
# Checker A (claude) marks logic upheld, **fact** rejected, [style] 誇大 (overstated)
# and reader with an unknown word; checker B (codex) marks logic overstated, fact rejected.
FAKE_REVIEW_MODE=ai-review-full ar_run draft.md > "$SCRATCH/ar-full.out" 2>&1 || fail "ai-review full run failed: $(cat "$SCRATCH/ar-full.out")"
assert_contains "$(ar_last)lens-tally.tsv" $'^A\tlogic\t1\t0\t0\t0$'
assert_contains "$(ar_last)lens-tally.tsv" $'^A\tfact\t0\t0\t1\t0$'
assert_contains "$(ar_last)lens-tally.tsv" $'^A\tstyle\t0\t1\t0\t0$'
assert_contains "$(ar_last)lens-tally.tsv" $'^A\treader\t0\t0\t0\t1$'
assert_contains "$(ar_last)lens-tally.tsv" $'^B\tlogic\t0\t1\t0\t0$'
assert_contains "$(ar_last)lens-tally.tsv" $'^B\tfact\t0\t0\t1\t0$'
assert_contains "$SCRATCH/ar-full.out" '^| logic | 1 / 0 / 0 | 0 / 1 / 0 |$'
assert_contains "$SCRATCH/ar-full.out" '^| reader | 0 / 0 / 0 (+1 unread) | — |$'
assert_contains "$(ar_last)usage.tsv" $'^final\tclaude\t'
pass "ai-review full mode per-lens calibration tally"

# agy engine (Antigravity CLI): the reply is .response, the thread is .conversation_id,
# the prompt travels as the argument of -p, a Claude model behind agy is refused, and a
# headless tool denial or an agy error is a failed round with the reason shown.
AGY_PROJECT="$SCRATCH/agy"
mkdir -p "$AGY_PROJECT"
print -r -- 'agy plan' > "$AGY_PROJECT/PLAN.md"
agy_start() {  # agy_start <FAKE_AGY_MODE> <label> [extra xreview start args…]
  local mode="$1" label="$2"; shift 2
  (cd "$AGY_PROJECT" && env PATH="$FAKEBIN:$PATH" XREVIEW_AUTHOR=claude FAKE_AGY_MODE="$mode" \
    "$ROOT/bin/xreview" start --label "$label" --reviewer agy "$@" PLAN.md)
}
agy_start pass ok > "$SCRATCH/agy.out" 2> "$SCRATCH/agy.err" || fail "xreview --reviewer agy failed: $(cat "$SCRATCH/agy.err")"
AGY_SESSION="$(only_session "$AGY_PROJECT")"
grep -qx 'reviewer=agy' "$AGY_SESSION/meta" || fail "agy engine not pinned into the session"
grep -qx 'thread=fake-agy-thread' "$AGY_SESSION/meta" || fail "agy conversation id not captured as the thread"
grep -qx 'model=gemini-4-neon-high' "$AGY_SESSION/meta" || fail "agy default model not recorded"
grep -qx 'verdict=PASS' "$AGY_SESSION/meta" || fail "agy verdict not parsed"
assert_contains "$SCRATCH/agy.err" 'tokens in=70 cached=30 out=9'
(cd "$AGY_PROJECT" && env PATH="$FAKEBIN:$PATH" XREVIEW_AUTHOR=claude FAKE_AGY_MODE=pass \
  "$ROOT/bin/xreview" round --session "$AGY_SESSION" "argued back" > /dev/null 2> "$SCRATCH/agy-r2.err") \
  || fail "xreview round on an agy session failed: $(cat "$SCRATCH/agy-r2.err")"
grep -qx 'rounds=2' "$AGY_SESSION/meta" || fail "agy round 2 not recorded"
expect_fail agy_start pass claude-model -m claude-opus-5-5-high 2> "$SCRATCH/agy-claude.err"
assert_contains "$SCRATCH/agy-claude.err" 'agy reviews as the Gemini family'
expect_fail agy_start denied denied > /dev/null 2> "$SCRATCH/agy-denied.err"
assert_contains "$SCRATCH/agy-denied.err" 'Could not parse reviewer output'
assert_contains "$AGY_PROJECT"/.xreview/*-denied/meta 'state=failed'
expect_fail agy_start error error > /dev/null 2> "$SCRATCH/agy-error.err"
assert_contains "$SCRATCH/agy-error.err" 'fake agy failure: quota exhausted'
# A prompt too large for one argv string is handed over as a file path instead.
python3 -c 'import sys; sys.stdout.write("big plan line\n" * 9000)' > "$AGY_PROJECT/BIG.md"
(cd "$AGY_PROJECT" && env PATH="$FAKEBIN:$PATH" XREVIEW_AUTHOR=claude FAKE_AGY_MODE=pass \
  "$ROOT/bin/xreview" start --label big --reviewer agy BIG.md > /dev/null 2> "$SCRATCH/agy-big.err") \
  || fail "xreview --reviewer agy failed on a large plan: $(cat "$SCRATCH/agy-big.err")"
pass "agy reviewer engine"

# ai-review -q agy: same quick path, usage row taken from agy's own usage record.
ar_run -q agy draft.md > "$SCRATCH/ar-agy.out" 2>&1 || fail "ai-review -q agy failed: $(cat "$SCRATCH/ar-agy.out")"
assert_contains "$(ar_last)usage.tsv" $'^review\tagy\t70\t0\t30\t9\t5\t'
assert_contains "$(ar_last)final.md" 'VERDICT: PASS'
FAKE_AGY_MODE=denied expect_fail ar_run -q agy draft.md > "$SCRATCH/ar-agy-denied.out" 2>&1
assert_contains "$SCRATCH/ar-agy-denied.out" 'agy: \[review\] tool call auto-denied in headless mode: command'
FAKE_AGY_MODE=error expect_fail ar_run -q agy draft.md > "$SCRATCH/ar-agy-error.out" 2>&1
assert_contains "$SCRATCH/ar-agy-error.out" 'agy: \[review\] fake agy failure: quota exhausted'
pass "ai-review quick mode with agy"

# ── Panel mode ───────────────────────────────────────────────────────
# Every panel test runs with a PATH whose only model CLIs are the fakes it names: a
# directory that holds a real claude/codex/grok/agy is replaced by a scratch copy of its
# other entries (symlinks), and HOME points into the scratch area so the ~/.grok/bin and
# ~/.local/bin fallbacks cannot find a real CLI either.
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
PANEL_HOME="$SCRATCH/panel-home"
mkdir -p "$PANEL_HOME"
mkbin() {   # mkbin <name> <fixture…> → a directory holding just those fakes
  local dir="$SCRATCH/bin-$1" f; shift
  mkdir -p "$dir"
  for f in "$@"; do ln -sf "$FAKEBIN/$f" "$dir/${f:t}"; done
  print -r -- "$dir"
}
BIN_ALL="$(mkbin all claude ai-review-codex/codex grok agy)"
BIN_NOGROK="$(mkbin nogrok claude ai-review-codex/codex agy)"
penv() { local bin="$1"; shift; env HOME="$PANEL_HOME" PATH="$bin:$SAFE_PATH" "$@" }

# ai-duel default (no --models): still exactly Claude against Codex, X/Y.
DUEL_DIR="$SCRATCH/duel"
mkdir -p "$DUEL_DIR/vault"
duel_run() { (cd "$DUEL_DIR" && penv "$BIN_ALL" AI_DUEL_VAULT="$DUEL_DIR/vault" "$ROOT/bin/ai-duel" "$@") }
duel_last() { print -r -- "$(ls -td "$DUEL_DIR"/.ai-duel/*/ | head -1)" }
duel_run "Is the plan sound?" > "$SCRATCH/duel-default.out" 2>&1 || fail "default ai-duel failed: $(cat "$SCRATCH/duel-default.out")"
D="$(duel_last)"
for f in claude-1.md codex-1.md claude-2.md codex-2.md judge-claude.md judge-codex.md final.md; do assert_file "$D$f"; done
[[ ! -e "${D}grok-1.md" ]] || fail "default ai-duel called grok"
grep -qE '^X=(Claude|Codex), Y=(Claude|Codex)$' "${D}_mapping.txt" || fail "default ai-duel mapping is not X/Y"
pass "ai-duel default duel unchanged"

# ai-duel panel: three contestants, three labels, roster in final.md and the notes.
duel_run --models claude,codex,grok "Is the plan sound?" > "$SCRATCH/duel-panel.out" 2>&1 \
  || fail "ai-duel panel failed: $(cat "$SCRATCH/duel-panel.out")"
D="$(duel_last)"
for e in claude codex grok; do
  for f in "$e-1.md" "$e-2.md" "judge-$e.md"; do assert_file "$D$f"; done
done
grep -qE '^X=[A-Za-z]+, Y=[A-Za-z]+, Z=[A-Za-z]+$' "${D}_mapping.txt" || fail "panel mapping does not have three labels"
for n in Claude Codex Grok; do assert_contains "${D}_mapping.txt" "=$n"; done
assert_contains "${D}final.md" 'Panel (--models): Claude (opus), Codex (its default model), Grok (its default model)'
assert_contains "${D}final.md" '# Judge C: '
assert_contains "${D}judge-grok.prompt" '3 \*\*anonymous\*\* final answers (X, Y, Z)'
assert_contains "${D}judge-grok.prompt" 'R1 independent'
assert_contains "${D}grok-2.prompt" '\[Answer 2\]'
# The grok fake says "The Grok answer is …": a panel scrubs that author clue.
grep -q 'Grok answer' "$D"_[XYZ].md && fail "panel did not scrub a Grok author clue"
grep -q 'models: \[claude, codex, grok\]' "$DUEL_DIR"/vault/ai-duel/*(om[1]) || fail "vault note does not list the panel roster"
pass "ai-duel three-engine panel"

# ai-duel panel survivor path: one contestant fails, the other two carry on.
(cd "$DUEL_DIR" && penv "$BIN_ALL" FAKE_GROK_MODE=fail AI_DUEL_VAULT="$DUEL_DIR/vault" \
  "$ROOT/bin/ai-duel" --models claude,codex,grok "Is the plan sound?") > "$SCRATCH/duel-surv.out" 2>&1 \
  || fail "ai-duel panel did not continue after one failure: $(cat "$SCRATCH/duel-surv.out")"
D="$(duel_last)"
assert_contains "$SCRATCH/duel-surv.out" 'Grok returned no usable Round 1 answer'
assert_contains "$SCRATCH/duel-surv.out" 'Continuing with the 2 that answered: Claude, Codex'
grep -qE '^X=[A-Za-z]+, Y=[A-Za-z]+$' "${D}_mapping.txt" || fail "survivor mapping should have two labels"
[[ ! -e "${D}grok-2.md" ]] || fail "a failed contestant was sent Round 2"
assert_contains "${D}final.md" 'Dropped after Round 1 (no usable answer): Grok'
pass "ai-duel panel continues with the survivors"

# ai-duel -q grok: a quick follow-up with an engine outside the default pair.
duel_run -q grok "and the lock?" > "$SCRATCH/duel-qgrok.out" 2>&1 || fail "ai-duel -q grok failed: $(cat "$SCRATCH/duel-qgrok.out")"
assert_contains "$(duel_last)answer.md" 'migration needs a lock'
(cd "$DUEL_DIR" && penv "$BIN_ALL" FAKE_GROK_MODE=fail "$ROOT/bin/ai-duel" -q grok "again?") > "$SCRATCH/duel-qgrok-fail.out" 2>&1 \
  && fail "ai-duel -q grok with a failing CLI exited 0"
assert_contains "$SCRATCH/duel-qgrok-fail.out" 'grok returned no usable answer'
pass "ai-duel quick follow-up with grok"

# ai-duel roster rejections, all before any run directory exists.
DUEL_RUNS=("$DUEL_DIR"/.ai-duel/*(/N)); before=${#DUEL_RUNS}
(cd "$DUEL_DIR" && penv "$BIN_ALL" "$ROOT/bin/ai-duel" --models claude,claude:opus "q") > "$SCRATCH/duel-dup.out" 2>&1 && fail "duplicate roster accepted"
assert_contains "$SCRATCH/duel-dup.out" 'names claude more than once'
(cd "$DUEL_DIR" && penv "$BIN_ALL" "$ROOT/bin/ai-duel" --models codex "q") > "$SCRATCH/duel-one.out" 2>&1 && fail "one-entry roster accepted"
assert_contains "$SCRATCH/duel-one.out" 'at least two engines'
(cd "$DUEL_DIR" && penv "$BIN_NOGROK" "$ROOT/bin/ai-duel" --models claude,grok "q") > "$SCRATCH/duel-miss.out" 2>&1 && fail "missing grok accepted"
assert_contains "$SCRATCH/duel-miss.out" 'Required CLI not found: grok'
(cd "$DUEL_DIR" && penv "$BIN_ALL" "$ROOT/bin/ai-duel" --models claude,agy:claude-opus-5 "q") > "$SCRATCH/duel-agyc.out" 2>&1 && fail "Claude behind agy accepted"
assert_contains "$SCRATCH/duel-agyc.out" 'agy takes part as the Gemini family'
DUEL_RUNS=("$DUEL_DIR"/.ai-duel/*(/N)); (( ${#DUEL_RUNS} == before )) || fail "a rejected roster created a run directory"
pass "ai-duel roster validation"

# ai-review panel: lenses round-robin, one checker per engine, three checker columns.
ar_panel() { (cd "$AR_DIR" && penv "$BIN_ALL" AI_REVIEW_VAULT="$AR_DIR/no-vault" "$ROOT/bin/ai-review" "$@") }
FAKE_REVIEW_MODE=ai-review-full ar_panel --models claude,codex,grok draft.md > "$SCRATCH/ar-panel.out" 2>&1 \
  || fail "ai-review panel failed: $(cat "$SCRATCH/ar-panel.out")"
R="$(ar_last)"
assert_contains "$SCRATCH/ar-panel.out" 'logic=claude, fact=codex, style=grok, reader=claude'
assert_contains "${R}usage.tsv" $'^critic-style\tgrok\t50\t5\t20\t8\t3\t'
for f in verify-a.md verify-b.md verify-c.md; do assert_file "$R$f"; done
assert_contains "${R}usage.tsv" $'^verify-c\tgrok\t'
assert_contains "${R}usage.tsv" $'^final\tclaude\t'
assert_contains "${R}lens-tally.tsv" $'^C\tstyle\t1\t0\t0\t0$'
assert_contains "${R}lens-tally.tsv" $'^C\tlogic\t0\t0\t1\t0$'
assert_contains "$SCRATCH/ar-panel.out" '^| lens | checker A | checker B | checker C |$'
assert_contains "$SCRATCH/ar-panel.out" '^| logic | 1 / 0 / 0 | 0 / 1 / 0 | 0 / 0 / 1 |$'
# The first engine edits; with grok first its prompt is on disk, so the N-checker rules can be read.
FAKE_REVIEW_MODE=ai-review-full ar_panel --models grok,claude draft.md > "$SCRATCH/ar-panel2.out" 2>&1 \
  || fail "ai-review grok-first panel failed: $(cat "$SCRATCH/ar-panel2.out")"
R="$(ar_last)"
assert_contains "$SCRATCH/ar-panel2.out" 'logic=grok, fact=claude, style=grok, reader=claude'
assert_contains "${R}usage.tsv" $'^final\tgrok\t'
assert_contains "${R}final.prompt" 'calibrations from 2 independent checkers'
assert_contains "${R}final.prompt" 'every checker with a usable calibration marked'
assert_contains "${R}final.prompt" '\[CHECKER B CALIBRATION (claude)\]'
(cd "$AR_DIR" && penv "$BIN_ALL" "$ROOT/bin/ai-review" --models codex,codex draft.md) > "$SCRATCH/ar-dup.out" 2>&1 && fail "ai-review duplicate roster accepted"
assert_contains "$SCRATCH/ar-dup.out" 'names codex more than once'
(cd "$AR_DIR" && penv "$BIN_NOGROK" "$ROOT/bin/ai-review" --models claude,grok draft.md) > "$SCRATCH/ar-miss.out" 2>&1 && fail "ai-review missing grok accepted"
assert_contains "$SCRATCH/ar-miss.out" 'Required CLI not found: grok'
(cd "$AR_DIR" && penv "$BIN_ALL" "$ROOT/bin/ai-review" -q --models claude,codex draft.md) > "$SCRATCH/ar-qm.out" 2>&1 && fail "ai-review -q --models accepted"
pass "ai-review three-engine panel"

# xreview panel: one CHANGES blocks the stamp, the next round goes to every reviewer,
# a failed reviewer is retried alone, and the unanimous PASS stamps a marker that
# check and the Stop hook accept.
XP="$SCRATCH/xpanel"
mkdir -p "$XP"
print -r -- 'panel plan' > "$XP/PLAN.md"
xp() { (cd "$XP" && penv "$BIN_ALL" XREVIEW_AUTHOR=codex FAKE_CALL_LOG="$XP/calls.log" "$@") }
xp FAKE_REVIEW_MODE=changes "$ROOT/bin/xreview" start --label panel --reviewers claude,grok,agy PLAN.md \
  > "$SCRATCH/xp-r1.out" 2> "$SCRATCH/xp-r1.err" || fail "panel start failed: $(cat "$SCRATCH/xp-r1.err")"
XS="$(only_session "$XP")"
grep -qx 'reviewers=claude,grok,agy' "$XS/meta" || fail "panel roster not pinned"
grep -qx 'verdict=CHANGES' "$XS/meta" || fail "one CHANGES did not make the session CHANGES"
for e in claude grok agy; do assert_file "$XS/$e/reply-r1.md"; done
grep -qx 'thread=fake-grok-thread' "$XS/grok/meta" || fail "grok thread not pinned"
assert_contains "$SCRATCH/xp-r1.err" 'A claude=CHANGES · B grok=PASS · C agy=PASS'
expect_fail "$ROOT/bin/xreview" stamp --session "$XS" 2> /dev/null
print -r -- 'panel plan, fixed' > "$XP/PLAN.md"
: > "$XP/calls.log"
xp FAKE_GROK_MODE=fail "$ROOT/bin/xreview" round --session "$XS" "fixed the claude finding" \
  > /dev/null 2> "$SCRATCH/xp-r2.err" && fail "a round with a failed reviewer exited 0"
[[ "$(sort "$XP/calls.log" | tr '\n' ' ')" == 'agy claude grok ' ]] || fail "round 2 did not go to every reviewer, PASSed ones included"
assert_contains "$XS/claude/prompt-r2.md" '\[Reviewer B\]'
assert_contains "$XS/claude/prompt-r2.md" '\[Reviewer C\]'
assert_contains "$XS/grok/prompt-r2.md" '\[Reviewer A\]'
grep -q 'Reviewer A' "$XS/claude/prompt-r2.md" && fail "a reviewer was shown its own reply"
assert_contains "$XS/grok/prompt-r2.md" 'Do not adopt a finding you have not verified'
grep -q '^VERDICT:' "$XS/grok/prompt-r2.md" && fail "other reviewers' verdict lines were passed on"
grep -qx 'state=partial' "$XS/meta" || fail "failed reviewer did not leave the round partial"
expect_fail "$ROOT/bin/xreview" stamp --session "$XS" 2> /dev/null
xp "$ROOT/bin/xreview" round --session "$XS" "next" > /dev/null 2> "$SCRATCH/xp-next.err" && fail "next round started over an incomplete one"
assert_contains "$SCRATCH/xp-next.err" 'round --session .* --retry'
"$ROOT/bin/xreview" status --session "$XS" > "$SCRATCH/xp-status.out"
assert_contains "$SCRATCH/xp-status.out" 'B grok / grok-4.7  thread=fake-grok-thread  round 2: FAILED'
: > "$XP/calls.log"
xp "$ROOT/bin/xreview" round --session "$XS" --retry > /dev/null 2> "$SCRATCH/xp-retry.err" \
  || fail "panel retry failed: $(cat "$SCRATCH/xp-retry.err")"
[[ "$(cat "$XP/calls.log")" == grok ]] || fail "--retry re-sent to reviewers that had answered"
grep -qx 'verdict=PASS' "$XS/meta" || fail "unanimous PASS not recorded"
xp "$ROOT/bin/xreview" round --session "$XS" --retry > /dev/null 2>&1 && fail "--retry with nothing to retry exited 0"
"$ROOT/bin/xreview" log --session "$XS" > "$SCRATCH/xp-log.out"
assert_contains "$SCRATCH/xp-log.out" 'round 2 · Reviewer B (grok) · PASS'
"$ROOT/bin/xreview" stamp --session "$XS" 2> /dev/null
tail -1 "$XP/PLAN.md" | grep -q 'XREVIEW-PASS reviewer=claude/opus+grok/grok-4.7+agy/gemini-4-neon-high .* rounds=2 thread=fake-claude-thread+fake-grok-thread+fake-agy-thread sha256=' \
  || fail "panel marker does not list every reviewer and thread: $(tail -1 "$XP/PLAN.md")"
"$ROOT/bin/xreview" check "$XP/PLAN.md" || fail "panel marker does not check"
cp "$XP/PLAN.md" "$HOOK_PLAN"
print -r -- "{\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"$HOOK_PLAN\"}}]}}" > "$TRANSCRIPT"
[[ -z "$(hook_input)" ]] || fail "Stop hook rejected a valid panel marker"
pass "xreview three-reviewer panel: unanimous gate, cross-findings, retry, stamp"

# A two-reviewer panel with codex, an author-family member, and the rejections.
XP2="$SCRATCH/xpanel2"
mkdir -p "$XP2"
print -r -- 'second panel plan' > "$XP2/PLAN.md"
(cd "$XP2" && penv "$BIN_ALL" XREVIEW_AUTHOR=claude FAKE_CODEX_REVIEW=pass "$ROOT/bin/xreview" start --label two \
  --reviewers codex:fake-codex-model,grok PLAN.md > /dev/null 2> "$SCRATCH/xp2.err") || fail "codex+grok panel failed: $(cat "$SCRATCH/xp2.err")"
XS2="$(only_session "$XP2")"
grep -qx 'model=fake-codex-model' "$XS2/codex/meta" || fail "ENGINE:MODEL not pinned for a panel reviewer"
grep -qx 'thread=fake-codex-thread' "$XS2/codex/meta" || fail "codex thread not pinned"
(cd "$XP2" && penv "$BIN_ALL" XREVIEW_AUTHOR=claude FAKE_CODEX_REVIEW=pass "$ROOT/bin/xreview" round --session "$XS2" "no change" > /dev/null 2>&1) \
  || fail "codex+grok panel round 2 failed"
grep -qx 'v-r2=PASS' "$XS2/codex/meta" || fail "codex resume verdict not recorded"
"$ROOT/bin/xreview" stamp --session "$XS2" 2> /dev/null
"$ROOT/bin/xreview" check "$XP2/PLAN.md" || fail "two-reviewer panel marker does not check"
xr_reject() {   # xr_reject <bin> <expected message> <xreview start args…>
  local bin="$1" msg="$2" out="$SCRATCH/xr-reject.err" n1 n2; shift 2
  local -a runs; runs=("$XP2"/.xreview/*(/N)); n1=${#runs}
  (cd "$XP2" && penv "$bin" XREVIEW_AUTHOR=codex "$ROOT/bin/xreview" start "$@" PLAN.md > /dev/null 2> "$out") \
    && fail "xreview start $* was accepted"
  assert_contains "$out" "$msg"
  runs=("$XP2"/.xreview/*(/N)); n2=${#runs}
  (( n1 == n2 )) || fail "a rejected panel created a session: $*"
}
xr_reject "$BIN_ALL" 'names grok more than once' --reviewers grok,claude,grok:grok-4.6
xr_reject "$BIN_ALL" 'cannot be one of the reviewers' --reviewers claude,codex
xr_reject "$BIN_NOGROK" 'Reviewer CLI not found: grok' --reviewers claude,grok
xr_reject "$BIN_ALL" 'is a Claude model' --reviewers claude,agy:claude-opus-5-5
xr_reject "$BIN_ALL" 'in a panel give each one as ENGINE:MODEL' --reviewers claude,grok -m some-model
xr_reject "$BIN_ALL" 'either --reviewer or --reviewers' --reviewer claude --reviewers claude,grok
xr_reject "$BIN_ALL" 'must be ENGINE\[:MODEL\]' --reviewers claude,gemini
pass "xreview panel roster validation"

# One entry is plain --reviewer: single-reviewer session layout and marker.
XP3="$SCRATCH/xpanel3"
mkdir -p "$XP3"
print -r -- 'single via panel flag' > "$XP3/PLAN.md"
(cd "$XP3" && penv "$BIN_ALL" XREVIEW_AUTHOR=codex FAKE_REVIEW_MODE=pass "$ROOT/bin/xreview" start --label one \
  --reviewers claude:spec-model PLAN.md > /dev/null 2>&1) || fail "--reviewers with one entry failed"
XS3="$(only_session "$XP3")"
grep -qx 'reviewer=claude' "$XS3/meta" || fail "one-entry --reviewers did not pin the engine"
grep -qx 'model=spec-model' "$XS3/meta" || fail "one-entry --reviewers did not pin the model"
grep -q '^reviewers=' "$XS3/meta" && fail "one-entry --reviewers made a panel session"
"$ROOT/bin/xreview" stamp --session "$XS3" 2> /dev/null
tail -1 "$XP3/PLAN.md" | grep -qE '^<!-- XREVIEW-PASS reviewer=claude/spec-model date=[0-9-]+ rounds=1 thread=fake-claude-thread sha256=[0-9a-f]{64} sep=0 -->$' \
  || fail "single-reviewer marker format changed: $(tail -1 "$XP3/PLAN.md")"
# XREVIEW_REVIEWERS forms a panel only when no reviewer flag is given.
(cd "$XP3" && penv "$BIN_ALL" XREVIEW_AUTHOR=codex XREVIEW_REVIEWERS=claude,grok FAKE_REVIEW_MODE=pass \
  "$ROOT/bin/xreview" start --label envpanel PLAN.md > /dev/null 2>&1) || fail "XREVIEW_REVIEWERS panel failed"
grep -qx 'reviewers=claude,grok' "$XP3"/.xreview/*-envpanel/meta || fail "XREVIEW_REVIEWERS did not form the panel"
(cd "$XP3" && penv "$BIN_ALL" XREVIEW_AUTHOR=codex XREVIEW_REVIEWERS=claude,grok FAKE_REVIEW_MODE=pass \
  "$ROOT/bin/xreview" start --label flagwins --reviewer claude PLAN.md > /dev/null 2>&1) || fail "--reviewer with XREVIEW_REVIEWERS set failed"
grep -q '^reviewers=' "$XP3"/.xreview/*-flagwins/meta && fail "--reviewer did not win over XREVIEW_REVIEWERS"
expect_fail "$ROOT/bin/xreview" round --session "$XS3" --retry 2> /dev/null
pass "xreview one-entry --reviewers and XREVIEW_REVIEWERS precedence"

# Prompts over the 128 KiB Linux cap on one argv string reach every claude and codex call
# on stdin. Kept in its own file so it can also run alone.
zsh "$ROOT/tests/argv-limit.zsh" > "$SCRATCH/argv-limit.out" 2>&1 \
  || fail "tests/argv-limit.zsh: $(tail -5 "$SCRATCH/argv-limit.out")"
pass "prompts over 128 KiB reach every model call outside argv (tests/argv-limit.zsh)"

# ai-duel --roundtable, with its own fake engine; also runs alone.
zsh "$ROOT/tests/roundtable.zsh" > "$SCRATCH/roundtable.out" 2>&1 \
  || fail "tests/roundtable.zsh: $(tail -5 "$SCRATCH/roundtable.out")"
pass "ai-duel --roundtable: rounds, moderator control file, pause/resume, size guard (tests/roundtable.zsh)"

print "PASS: all smoke tests"
