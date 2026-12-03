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
zsh -n "$ROOT"/bin/xreview "$ROOT"/bin/ai-duel "$ROOT"/bin/ai-review "$ROOT/install.sh"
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

print "PASS: all smoke tests"
