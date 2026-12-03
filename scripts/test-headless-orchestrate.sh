#!/usr/bin/env bash
# Runs headless-orchestrate.sh against a fake `claude` and checks the result.
# Scenario: wave 1 = A (ok), B (fails); wave 10 = C (depends on B, so skipped),
# D (ok). Wave 10 also catches the old "Wave 1 matches Wave 10" bug.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

cat >fake-claude <<'FAKE'
#!/usr/bin/env bash
prompt=$2
ok() { echo '{"type":"result","subtype":"success","result":"'"$1"'"}'; }
case "$prompt" in
  /headless-toolkit:headless-orchestrator*)
    cat >.headless-orchestration.md <<'PLAN'
**Status**: PLANNED

## Waves

### Wave 1 (parallel)
- Group A
- Group B

### Wave 10 (after Wave 1 completes)
- Group C (depends on A, B)
- Group D (depends on A)

## Verification Checklist
PLAN
    for g in a b c d; do echo "worker $g" >.headless-worker-prompt-group-$g.md; done
    echo verify >.headless-verification-prompt.md
    ok planned ;;
  "worker b") printf '**Status**: FAILED\n' >.headless-plan-group-b.md; ok "HEADLESS PLAN FAILED" ;;
  worker*)    g=${prompt#worker }; printf '**Status**: COMPLETED\n' >.headless-plan-group-$g.md; ok done ;;
  verify)     ok "HEADLESS ORCHESTRATION VERIFIED" ;;
esac
FAKE
chmod +x fake-claude

set +e
out=$(CLAUDE_BIN=./fake-claude bash "$here/headless-orchestrate.sh" "build it" 2>&1)
rc=$?
set -e
echo "$out"

fail() { echo "TEST FAILED: $1"; exit 1; }
[ "$rc" -eq 1 ]                                       || fail "exit code $rc, want 1"
echo "$out" | grep -q "DONE group A"                  || fail "A not done"
echo "$out" | grep -q "FAILED group B"                || fail "B not failed"
echo "$out" | grep -q "SKIPPED group C"               || fail "C not skipped"
echo "$out" | grep -q "DONE group D"                  || fail "D not done"
[ ! -f .headless-plan-group-c.md ]                    || fail "C ran"
echo "$out" | grep -q "HEADLESS ORCHESTRATION FAILED" || fail "no final FAILED line"
echo "TEST PASSED"
