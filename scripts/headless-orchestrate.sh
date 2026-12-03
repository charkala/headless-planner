#!/usr/bin/env bash
# Runs a headless-orchestrator plan end to end:
#   1. planning agent writes .headless-orchestration.md + prompt files
#   2. workers run wave by wave, in parallel within a wave
#   3. verification agent checks the merged result
#
# Usage: headless-orchestrate.sh "<task description>"
# Env:   MAX_BUDGET_USD  per-agent spend cap (default 10)
#        ALLOWED_TOOLS   tools agents may use without a prompt
#                        (default "Read Write Edit Glob Grep Bash")
#        CLAUDE_BIN      claude executable (default "claude")
# Exit:  0 when every worker COMPLETED and verification passed, 1 otherwise.
# Works with the bash 3.2 that ships on macOS. Needs no jq.
set -uo pipefail

task=${1:?usage: headless-orchestrate.sh "<task description>"}
claude_bin=${CLAUDE_BIN:-claude}
plan=.headless-orchestration.md

run_agent() { # run_agent <prompt> <result json> <stderr log>
  "$claude_bin" -p "$1" \
    --output-format json \
    --permission-prompts none \
    --max-budget-usd "${MAX_BUDGET_USD:-10}" \
    --allowedTools ${ALLOWED_TOOLS:-Read Write Edit Glob Grep Bash} \
    >"$2" 2>"$3"
}

# A run succeeded if claude exited 0 and its JSON result says "success".
succeeded() { # succeeded <exit code> <result json>
  [ "$1" -eq 0 ] && grep -Eq '"subtype": ?"success"' "$2"
}

plan_status() { # plan_status <plan file>  -> PLANNED, COMPLETED, FAILED, ...
  sed -n 's/^\*\*Status\*\*: *\([A-Z_]*\).*/\1/p' "$1" 2>/dev/null | head -1
}

# --- 1. Plan -----------------------------------------------------------------
run_agent "/headless-toolkit:headless-orchestrator $task" \
  .headless-result-planning.json .headless-log-planning.log
rc=$?
if ! succeeded "$rc" .headless-result-planning.json || [ "$(plan_status "$plan")" != PLANNED ]; then
  echo "HEADLESS ORCHESTRATION FAILED: planning did not reach PLANNED (see $plan, .headless-orchestration-error.md)" >&2
  exit 1
fi

# Wave lines look like "- Group <id>" or "- Group <id> (depends on A, B)".
max_wave=$(awk '/^### Wave [0-9]+/ { if ($3 + 0 > m) m = $3 + 0 } END { print m + 0 }' "$plan")
wave_groups() { # wave_groups <n> -> one "<id> <dep> <dep>..." line per group
  awk -v w="$1" '
    /^## / && !/^## Waves/ { inw = 0 }
    /^### Wave /           { inw = ($3 == w) }
    inw && /^- Group /     {
      line = $0; deps = ""
      if (match(line, /\(depends on [^)]*\)/)) {
        deps = substr(line, RSTART + 12, RLENGTH - 13); gsub(/,/, " ", deps)
      }
      print $3, deps
    }' "$plan"
}

failed=" "   # space-separated ids of groups that failed or were skipped
overall=0

# --- 2. Workers, wave by wave ------------------------------------------------
for wave in $(seq 1 "$max_wave"); do
  pids=""; ids=""
  while read -r id deps; do
    [ -n "$id" ] || continue
    name=$(echo "$id" | tr '[:upper:]' '[:lower:]')
    for d in $deps; do
      case "$failed" in *" $d "*)
        echo "SKIPPED group $id: depends on failed group $d" >&2
        failed="$failed$id "; overall=1; continue 2 ;;
      esac
    done
    prompt=".headless-worker-prompt-group-$name.md"
    if [ ! -f "$prompt" ]; then
      echo "FAILED group $id: missing $prompt" >&2
      failed="$failed$id "; overall=1; continue
    fi
    run_agent "$(cat "$prompt")" ".headless-result-group-$name.json" ".headless-log-group-$name.log" &
    pids="$pids $!"; ids="$ids $id"   # $! is claude itself, not a pipe
  done <<EOF
$(wave_groups "$wave")
EOF

  set -- $ids
  for pid in $pids; do
    id=$1; shift
    name=$(echo "$id" | tr '[:upper:]' '[:lower:]')
    wait "$pid"; rc=$?
    # The worker's own plan file is the source of truth: partial success is FAILED.
    if succeeded "$rc" ".headless-result-group-$name.json" \
       && [ "$(plan_status ".headless-plan-group-$name.md")" = COMPLETED ]; then
      echo "DONE group $id"
    else
      echo "FAILED group $id (see .headless-plan-group-$name.md)" >&2
      failed="$failed$id "; overall=1
    fi
  done
done

# --- 3. Verify ---------------------------------------------------------------
run_agent "$(cat .headless-verification-prompt.md)" \
  .headless-result-verification.json .headless-log-verification.log
rc=$?
if ! succeeded "$rc" .headless-result-verification.json \
   || ! grep -q 'HEADLESS ORCHESTRATION VERIFIED' .headless-result-verification.json; then
  echo "FAILED verification (see .headless-verification-error.md)" >&2
  overall=1
fi

[ "$overall" -eq 0 ] && echo "HEADLESS ORCHESTRATION VERIFIED" || echo "HEADLESS ORCHESTRATION FAILED"
exit "$overall"
