---
name: headless-orchestrator
description: >
  Multi-agent orchestration for headless Claude Code. Use this skill when a
  headless task is large enough to benefit from parallel execution — multiple
  independent workstreams, multi-module changes, or any plan where 3+ step
  groups touch disjoint file sets. This skill sits above the headless-planner
  (worker) skill: the orchestrator plans and partitions, workers execute. Also
  use when the user explicitly asks for multi-agent, parallel, or concurrent
  headless execution. Do NOT use for simple tasks that a single headless agent
  can handle sequentially — use headless-planner directly for those.
---

# Headless Orchestrator

A coordination layer for splitting headless work across multiple Claude Code
agents running in parallel. The orchestrator never writes application code
itself — it plans, partitions, delegates, monitors, and merges.

## Relationship to headless-planner

This is a two-skill system:

- **headless-orchestrator** (this skill) — plans the work, decides what can
  run in parallel, spawns worker agents, monitors results, runs final
  verification.
- **headless-planner** (worker skill) — each spawned agent receives this skill
  and uses it to execute its assigned steps with full plan-to-disk discipline.

The orchestrator must always pass the headless-planner SKILL.md to every
worker it spawns, so workers have their own planning and failure-handling
framework. Workers never know about the orchestrator — they just execute
their scoped assignment and exit.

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

Five phases. The orchestrator executes all five. Workers only see their
slice of Phase 3.

### Phase 1: Orient

Same as headless-planner Phase 1, but at a higher altitude:

1. **Read the prompt.** Identify the full scope of work.
2. **Check project conventions.** Read `CLAUDE.md`, detect tooling (test
   runners, linters, build systems). This information will be forwarded to
   every worker.
3. **Identify ambiguity.** Resolve and document — same rules as headless-planner.
4. **Preflight checks:**
   - Confirm `claude` CLI is available and on PATH.
   - Confirm write access to the working directory.
   - Detect available runtimes, test tools, linters.
   - Check for existing `.headless-orchestration.md` (prior/interrupted run).
   - Log environment: OS, shell, working directory, timestamp, `claude --version`.

### Phase 2: Plan and Partition

Two sub-steps:

#### 2a: Write the full plan

Write `.headless-orchestration.md` in the working directory root.

```markdown
# Headless Orchestration Plan

**Generated**: <ISO 8601 timestamp with timezone>
**Goal**: <one-line summary>
**Status**: PLANNING | SPAWNING | MONITORING | MERGING | COMPLETED | FAILED

## Environment
- **OS**: <detected>
- **Shell**: <detected>
- **Claude CLI**: <version>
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
- **Worker plan file**: .headless-plan-group-a.md

### Group B: <name>
- **Steps**: 3, 4
- **Owned files**: src/api/routes.ts, src/api/handlers/*
- **Depends on groups**: none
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

### Wave 3 (after all waves — orchestrator runs this directly)
- Final verification
```

### Phase 3: Spawn Workers

Update orchestration plan status to SPAWNING.

#### 3a: Build worker prompts

Each worker gets a self-contained prompt:

```
You are a headless Claude Code worker agent. Execute the steps assigned to
you using the headless-planner workflow below.

## Your assignment

**Group**: <group name>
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

**Critical**: Include the complete headless-planner SKILL.md inline. Workers
don't have access to skill files.

#### 3b: Spawn agents

```bash
claude -p "<worker prompt>" \
  --output-format text \
  --max-turns 50 \
  2>&1 | tee .headless-log-group-a.log &
```

Capture PIDs. All groups in a wave launch simultaneously. Wait for wave N
to finish before launching wave N+1.

#### 3c: Monitor

Check processes every 30 seconds. When a process exits, capture exit code
and read the worker's plan file. Do NOT interfere with running workers.

### Phase 4: Collect and Assess

After all workers in a wave exit:

1. Read every worker plan file for step statuses.
2. Read any error files.
3. Assess:
   - All COMPLETED → next wave or Phase 5.
   - Some FAILED → mark dependent downstream groups SKIPPED, continue
     with independent groups.
   - All FAILED → skip remaining waves, go to Phase 5 as FAILED.
4. Update orchestration plan with per-group results.

### Phase 5: Merge and Verify

#### 5a: Conflict check

Run `git diff --name-only` to verify no file was modified by more than one
worker. If conflict found: orchestrator bug, mark FAILED.

#### 5b: Final verification

Run the full project verification suite (tests, lint, types, build). Not
just individual workers' scoped tests — the whole thing.

#### 5c: Write summary

Append to orchestration plan: duration, worker count, waves, what
succeeded/failed, verification results, output artifacts with paths.

#### 5d: Final output

- All succeeded: `HEADLESS ORCHESTRATION COMPLETED` (exit 0)
- Any failed: `HEADLESS ORCHESTRATION FAILED` (exit 1)

## Resumption

If existing `.headless-orchestration.md` has status SPAWNING or MONITORING:

1. Identify completed, in-flight, and not-started groups.
2. COMPLETED groups → don't re-run.
3. EXECUTING groups → verify DONE steps' outputs exist on disk. Reset
   IN_PROGRESS to PENDING.
4. Not started → spawn normally.
5. Resume from appropriate wave.

If status is MERGING: re-run Phase 5.

## Failure Escalation

Write `.headless-orchestration-error.md` when: partitioning conflict, worker
crashed without producing a plan file, final verification fails, or
orchestrator encounters unexpected error.

## Timeouts

- **Per-worker**: 10 min no new log output → kill (SIGTERM, then SIGKILL
  after 10s), mark FAILED.
- **Overall**: 30 min wall-clock → kill all, mark FAILED.
- **Stuck detection**: 5 min no log modification → kill, mark FAILED.
- Task prompt can override these defaults.

## What the orchestrator must NOT do

1. Never write application code.
2. Never modify files owned by a running worker.
3. Never re-run a worker's failed step itself.
4. Never spawn more than 5 workers simultaneously.
5. Never prompt for human input.

## File layout after a run

```
project-root/
├── .headless-orchestration.md
├── .headless-orchestration-error.md    (if errors)
├── .headless-plan-group-a.md
├── .headless-plan-group-b.md
├── .headless-plan-group-b-error.md     (if errors)
├── .headless-log-group-a.log
├── .headless-log-group-b.log
└── ... (project files)
```

All `.headless-*` files should be in `.gitignore`.

## Rules (non-negotiable)

1. **Orchestrate, don't implement.** Zero application code.
2. **File ownership is sacred.** No file in two groups. Violations = FAILED.
3. **Workers are black boxes.** Don't interfere mid-flight.
4. **Waves are sequential, groups within a wave are parallel.**
5. **Pass the worker skill inline.** Workers get SKILL.md in their prompt.
6. **Verify after merge.** Full suite after all workers finish.
7. **No silent failures.** Every failure has an error file.
8. **Timeouts are enforced.** Stuck workers get killed.
9. **5 workers max per wave.**
10. **Idempotent on resume.** DONE verified, not re-run.
