---
name: headless-orchestrator
description: >
  Multi-agent planning and partitioning for headless Claude Code. Use this skill
  when a headless task is large enough to benefit from parallel execution —
  multiple independent workstreams, multi-module changes, or any plan where 3+
  step groups touch disjoint file sets. This skill plans and partitions only: it
  writes a full orchestration plan, worker prompt files, and a verification
  prompt, then exits. An external orchestrator (script, CI pipeline, or another
  agent system) handles process spawning, monitoring, and result collection.
  Do NOT use for simple tasks that a single headless agent can handle
  sequentially — use headless-planner directly for those.
---

# Headless Orchestrator

A planning and partitioning layer for splitting headless work across multiple
Claude Code agents. The orchestrator never writes application code and never
spawns processes — it plans, partitions, writes prompt files, and exits. An
external orchestrator consumes those files to manage worker lifecycle.

## Relationship to headless-planner

This is a two-skill system:

- **headless-orchestrator** (this skill) — plans the work, decides what can
  run in parallel, writes self-contained prompt files for each worker and a
  verification prompt. Then it exits.
- **headless-planner** (worker skill) — each worker agent, spawned by the
  external orchestrator, receives this skill inlined in its prompt and uses
  it to execute its assigned steps with full plan-to-disk discipline.

The orchestrator writes the complete headless-planner SKILL.md into every
worker prompt file, so workers have their own planning and failure-handling
framework without needing filesystem access to skill files. Workers never
know about the orchestrator — they just execute their scoped assignment and
exit.

## When to orchestrate vs. single-agent

Use this skill only when ALL of these are true:

1. The plan has **3 or more independent step groups** (steps with no
   cross-group dependencies).
2. Each group touches a **disjoint set of files** — no two groups modify the
   same file.
3. The total work is substantial enough that parallelism saves meaningful
   time (rough threshold: the sequential plan would have 8+ steps).

If any condition is false, use headless-planner directly with a single agent.
Over-parallelizing simple work adds coordination overhead for no benefit.

## The Orchestration Workflow

Two phases. The planning agent executes both, writes output files, and exits.

### Phase 1: Orient

Same as headless-planner Phase 1, but at a higher altitude:

1. **Read the prompt.** Identify the full scope of work.
2. **Check project conventions.** Read `CLAUDE.md`, detect tooling (test
   runners, linters, build systems). This information will be included in
   every worker prompt.
3. **Identify ambiguity.** Resolve and document — same rules as headless-planner.
4. **Preflight checks:**
   - Confirm write access to the working directory.
   - Detect available runtimes, test tools, linters.
   - Check for existing `.headless-orchestration.md` (prior/interrupted run).
   - Log environment: OS, shell, working directory, timestamp.

### Phase 2: Plan and Partition

Two sub-steps:

#### 2a: Write the full plan

Write `.headless-orchestration.md` in the working directory root.

```markdown
# Headless Orchestration Plan

**Generated**: <ISO 8601 timestamp with timezone>
**Goal**: <one-line summary>
**Status**: PLANNING | PLANNED | FAILED

## Environment
- **OS**: <detected>
- **Shell**: <detected>
- **Test runner**: <detected or "none">
- **Linter**: <detected or "none">

## Assumptions
- [HIGH CONFIDENCE] <assumption where the default is obvious>
- [LOW CONFIDENCE] <assumption a human should review>

## Steps
<full numbered step list — same format as headless-planner>
```

#### 2b: Partition into agent groups

Analyze the step list for parallelism. Build a dependency graph and identify
connected components.

Add an `## Agent Groups` section:

```markdown
## Agent Groups

### Group A: <name>
- **Steps**: 1, 2, 5
- **Owned files**: src/auth/*, src/middleware/auth.ts
- **Depends on groups**: none
- **Worker prompt file**: .headless-worker-prompt-group-a.md
- **Worker plan file**: .headless-plan-group-a.md

### Group B: <name>
- **Steps**: 3, 4
- **Owned files**: src/api/routes.ts, src/api/handlers/*
- **Depends on groups**: none
- **Worker prompt file**: .headless-worker-prompt-group-b.md
- **Worker plan file**: .headless-plan-group-b.md
```

**Partitioning rules:**

1. **File ownership is exclusive.** Every source file appears in exactly one
   group's owned-files list. No exceptions.
2. **Shared read-only files are exempt.** List them in `## Shared Read-Only Files`.
3. **Groups should be roughly balanced.** Rebalance if lopsided.
4. **2-5 parallel groups is the sweet spot.** More than 6 — consolidate.
5. **Inter-group dependencies create waves.** Wave 1 = independent groups.
   Wave 2 = groups depending on Wave 1. And so on.

Add a wave plan:

```markdown
## Waves

### Wave 1 (parallel)
- Group A
- Group B

### Wave 2 (after Wave 1 completes)
- Group C (depends on A, B)
```

Add a verification checklist:

```markdown
## Verification Checklist
- [ ] Run full test suite: <detected test command>
- [ ] Run linter: <detected lint command>
- [ ] Run type checker: <detected type-check command>
- [ ] Run build: <detected build command>
- [ ] Confirm no file modified by more than one worker: git diff --name-only
```

## Output Contract

After planning and partitioning, the orchestrator writes these files and exits.
This is the interface between the CC planning agent and the external process
manager.

### 1. Orchestration plan: `.headless-orchestration.md`

The full plan with groups, waves, file ownership, shared read-only files, and
the verification checklist. Status is set to PLANNED when all output files are
written successfully.

### 2. Worker prompt files: `.headless-worker-prompt-group-<name>.md`

One file per group. Each contains a complete, self-contained prompt for a
worker CC agent. The external orchestrator runs each as:

```bash
claude -p "$(cat .headless-worker-prompt-group-a.md)"
```

Each worker prompt file contains:

```
You are a headless Claude Code worker agent. Execute the steps assigned to
you using the headless-planner workflow below.

## Your assignment

**Group**: <group name>
**Worker plan file**: <assigned plan file name, e.g. .headless-plan-group-a.md>
**Steps to execute**:
<only this group's steps, renumbered from 1>

**Files you own** (ONLY create/modify these):
<explicit list>

**Files you may read but NOT modify**:
<shared read-only list>

**Context** (full plan, for reference only — do NOT execute other steps):
<full step list>

## Project conventions
<CLAUDE.md contents, detected tooling>

## Headless Planner Workflow
<full contents of headless-planner SKILL.md>
```

**Critical**: Include the complete headless-planner SKILL.md content inline.
Workers don't have filesystem access to skill files.

### 3. Verification prompt: `.headless-verification-prompt.md`

A prompt for a final CC agent to run after all workers finish. Contains:

```
You are a headless Claude Code verification agent. All worker agents have
finished. Run the full project verification suite and report results.

## Verification steps
1. Check for file conflicts: verify no file was modified by more than one
   worker (run git diff --name-only and cross-reference with the ownership
   list below).
2. Run the full test suite: <detected test command>
3. Run the linter: <detected lint command>
4. Run the type checker: <detected type-check command>
5. Run the build: <detected build command>

## File ownership reference
<group-to-files mapping from the orchestration plan>

## Expected worker plan files
<list of .headless-plan-group-*.md files to check for COMPLETED/FAILED status>

## Reporting
- If all checks pass: print HEADLESS ORCHESTRATION VERIFIED
- If any check fails: write .headless-verification-error.md with details
  and print HEADLESS ORCHESTRATION FAILED
```

### 4. Final status

After writing all output files, update `.headless-orchestration.md` status
to PLANNED and print `HEADLESS ORCHESTRATION PLANNED` to stdout. The planning
agent's job is done.

## How the External Orchestrator Uses These Files

The expected workflow from the external orchestrator's perspective:

```
1. Spawn CC with orchestrator skill → writes plan + prompt files, then exits
2. Read .headless-orchestration.md, parse the Waves section
3. For each wave in order:
   a. Spawn worker CC agents in parallel: claude -p "$(cat .headless-worker-prompt-group-X.md)"
   b. Wait for all workers in the wave to exit
   c. Check exit codes and read worker plan files
   d. If any worker FAILED, skip downstream groups that depend on it
4. After all waves: spawn verification agent: claude -p "$(cat .headless-verification-prompt.md)"
5. Read final results from worker plan files and verification output
```

### Example: minimal orchestrator script

```bash
#!/usr/bin/env bash
set -euo pipefail

# Phase 1: Plan
claude -p "$TASK_PROMPT" --allowedTools "Read,Write,Glob,Grep,Bash,Edit" \
  2>&1 | tee .headless-log-planning.log
grep -q "PLANNED" .headless-orchestration.md || { echo "Planning failed"; exit 1; }

# Phase 2: Execute waves
max_wave=$(grep -oP 'Wave \K[0-9]+' .headless-orchestration.md | sort -n | tail -1)
overall_exit=0

for wave in $(seq 1 "$max_wave"); do
  pids=()
  groups=$(sed -n "/^### Wave $wave/,/^### Wave/p" .headless-orchestration.md \
    | grep -oP 'Group \K[A-Z]' || true)

  for group in $groups; do
    name=$(echo "$group" | tr '[:upper:]' '[:lower:]')
    prompt_file=".headless-worker-prompt-group-${name}.md"
    [ -f "$prompt_file" ] || continue
    claude -p "$(cat "$prompt_file")" 2>&1 | tee ".headless-log-group-${name}.log" &
    pids+=($!)
  done

  for pid in "${pids[@]}"; do
    wait "$pid" || overall_exit=1
  done
done

# Phase 3: Verify
claude -p "$(cat .headless-verification-prompt.md)" 2>&1 | tee .headless-log-verification.log
grep -q "VERIFIED" .headless-log-verification.log || overall_exit=1

exit $overall_exit
```

## Resumption

If an existing `.headless-orchestration.md` is found with status PLANNING:

1. The prior planning run was interrupted. Read the partial plan.
2. If steps and groups are already written, verify completeness and continue
   writing any missing worker prompt files.
3. If the plan is incomplete, restart planning from the beginning — partial
   plans are not trustworthy.

If status is PLANNED: planning already succeeded. The external orchestrator
should proceed to spawning workers. Do not re-plan.

If status is FAILED: a prior planning attempt failed. Read the error file,
re-evaluate, and attempt a fresh plan.

## Failure Escalation

Write `.headless-orchestration-error.md` when:

- Partitioning conflict (a file would need to be in two groups)
- Ambiguity too severe to resolve without human input
- Cannot detect any test/lint/build tooling and the task requires verification
- Any unexpected error during planning

Format:

```markdown
# Headless Orchestration Error

**Timestamp**: <ISO 8601 with timezone>
**Phase**: <Orient or Plan and Partition>
**Plan file**: .headless-orchestration.md

## Error details
<what went wrong>

## Context
<what the planning agent was trying to do>

## Suggested next steps
<what a human should look at>
```

Set orchestration plan status to FAILED. Print `HEADLESS ORCHESTRATION FAILED`
to stdout.

## What the orchestrator must NOT do

1. Never write application code — zero source file modifications.
2. Never spawn or manage processes — the external orchestrator does this.
3. Never execute worker steps — not even "just one quick fix."
4. Never monitor or wait for workers — write the plan and exit.
5. Never prompt for human input — decide and document.

## File layout after a run

```
project-root/
├── .headless-orchestration.md              # the plan (written by planning agent)
├── .headless-orchestration-error.md        # planning error (if planning failed)
├── .headless-worker-prompt-group-a.md      # worker A's complete prompt
├── .headless-worker-prompt-group-b.md      # worker B's complete prompt
├── .headless-worker-prompt-group-c.md      # worker C's complete prompt
├── .headless-verification-prompt.md        # verification agent's prompt
├── .headless-plan-group-a.md               # worker A's execution plan (written by worker A)
├── .headless-plan-group-b.md               # worker B's execution plan (written by worker B)
├── .headless-log-group-a.log               # worker A's log (written by external orchestrator)
├── .headless-log-group-b.log               # worker B's log (written by external orchestrator)
└── ... (project files)
```

All `.headless-*` files should be in `.gitignore`.

## Rules (non-negotiable)

1. **Plan and partition only.** Never execute application code, never spawn
   processes.
2. **File ownership is sacred.** No file in two groups. Violations = FAILED.
3. **Write complete worker prompts.** Each prompt file is fully self-contained.
   The external orchestrator just passes it to `claude -p`.
4. **Include the headless-planner SKILL.md in every worker prompt.** Workers
   have no filesystem access to skill files.
5. **Write the verification prompt.** Don't assume the external orchestrator
   knows what to verify.
6. **No interactive tools.** Never call AskUserQuestion or EnterPlanMode.
   Decide and document.
7. **Status ends at PLANNED.** The planning agent's job is done when prompt
   files are written.
8. **Keep plan files out of version control.** Ensure `.headless-*` is in
   `.gitignore`. Plan files, prompt files, error files, and logs are
   operational artifacts, not source code.
