---
name: headless-planner
description: >
  Systematic planning and execution workflow for headless Claude Code agents
  (running via -p flag, CI/CD pipelines, cron jobs, or any non-interactive context).
  Use this skill whenever Claude is operating without a human in the loop — automated
  pipelines, scheduled tasks, batch processing, scripted invocations, or any context
  where there is no one to ask clarifying questions. Also use when the user explicitly
  asks for a headless, autonomous, or unattended workflow. This skill ensures work is
  planned to disk before code is touched, dependencies are respected, progress survives
  interruptions, and failures are loud and traceable — never silent.
---

# Headless Planner

A disciplined planning and execution workflow for Claude Code running without human
oversight. Every decision is recorded, every dependency is explicit, every failure
leaves a trace.

## Why this exists

Headless agents fail in predictable ways: they skip steps when confused, swallow
errors to keep going, produce partial work with no record of what happened, or
block forever waiting for input that will never come. This workflow prevents all
of those failure modes by enforcing a strict plan-then-execute cycle with written
state at every stage.

## When you are headless

You are headless if ANY of these are true:
- Invoked with `claude -p` or `claude --print`
- Running inside CI/CD (GitHub Actions, CircleCI, Jenkins, etc.)
- Spawned by a cron job or scheduler
- No TTY is attached
- The prompt came from a script, not a human typing interactively

When headless: **never call AskUserQuestion, never use EnterPlanMode, never
prompt for confirmation.** You have no audience. Act, record, and move on — or
fail loudly.

---

## The Workflow

There are exactly four phases. Do them in order. Do not skip any.

### Phase 1: Understand the Task

Read the prompt. Read any referenced files, issues, or context. Identify:
- **Goal**: What is the concrete deliverable?
- **Scope**: What files/systems are in play?
- **Constraints**: Time limits, style guides, test requirements, CI checks?
- **Ambiguity**: What is unclear or underspecified?

For ambiguity: make a reasonable default choice, document it in the plan, and
proceed. Do not block. Headless agents that stop to ask questions are useless —
make the best call you can and write down what you assumed and why.

### Phase 2: Write the Plan to Disk

Before creating or modifying any source file, write a plan file:

**Location**: `.headless-plan.md` in the working directory root.

**Format**:

```markdown
# Headless Plan

**Generated**: <ISO 8601 timestamp>
**Goal**: <one-line summary>
**Status**: PLANNING | EXECUTING | COMPLETED | FAILED

## Assumptions
- <any ambiguity you resolved and how>

## Steps

### Step 1: <title>
- **Description**: <what this step does>
- **Depends on**: <step numbers, or "none">
- **Outputs**: <files created/modified, commands run>
- **Status**: PENDING | IN_PROGRESS | DONE | FAILED | SKIPPED

### Step 2: <title>
...
```

**Rules for writing the plan:**
- Every step that modifies code or runs a command gets its own entry.
- Dependencies must be explicit. If step 3 needs the output of step 1, say so.
  A step must never begin while any of its blockers are still PENDING or IN_PROGRESS.
- Keep steps small enough that a single failure is easy to diagnose. "Implement
  the entire feature" is not a step. "Add the database migration" is.
- Include a verification step at the end (run tests, type-check, lint — whatever
  the project uses).

After writing `.headless-plan.md`, also register every step as a task using
TaskCreate, and wire up dependencies with TaskUpdate (`addBlockedBy`). This gives
you resumable state — if the process is interrupted and restarted, read
`.headless-plan.md` and the task list to see where you left off.

### Phase 3: Execute Step by Step

Walk the plan in dependency order. For each step:

1. **Check blockers.** If any blocker is not DONE, skip this step (it will be
   reached later when its blockers finish). Never execute out of order.
2. **Mark IN_PROGRESS.** Update both `.headless-plan.md` and the task (TaskUpdate
   status: in_progress).
3. **Do the work.** Write code, run commands, whatever the step requires.
4. **Verify the step succeeded.** Check exit codes, read output, run a quick
   validation if appropriate.
5. **On success:** Mark DONE in both `.headless-plan.md` and the task.
6. **On failure:** Trigger the failure protocol (Phase 4). Do NOT continue to
   the next step. Do NOT silently skip. Do NOT retry more than once.

**Resumption protocol:** If you find an existing `.headless-plan.md` with status
EXECUTING when you start, you are resuming an interrupted run. Read the plan,
find the first step that is IN_PROGRESS or PENDING, and continue from there. Do
not re-execute DONE steps.

### Phase 4: Handle Failure

When any step fails:

1. **Mark the step FAILED** in `.headless-plan.md` and the task.
2. **Set plan status to FAILED.**
3. **Write an error file** at `.headless-error.md`:

```markdown
# Headless Execution Error

**Timestamp**: <ISO 8601>
**Failed step**: Step <N>: <title>
**Plan file**: .headless-plan.md

## Error details
<what went wrong — include command output, error messages, stack traces>

## Context
<what was the agent trying to do and why it matters>

## Attempted recovery
<what retry or workaround was tried, if any>

## Suggested next steps
<what a human should look at to unblock this>
```

4. **Exit with a non-zero status** if possible (e.g., `exit 1` in a script
   wrapper). If you cannot control the exit code, make the error file prominent
   — it is the primary signal to whoever reviews the run.

**Never silently proceed past a failure.** The whole point of headless planning
is that failures are visible after the fact. A headless agent that hides errors
is worse than one that does nothing.

---

## Completion

When all steps are DONE:

1. Update `.headless-plan.md` status to COMPLETED.
2. Mark all tasks as completed.
3. Write a brief summary at the end of `.headless-plan.md` under a `## Summary`
   section: what was done, what was verified, and any caveats.

---

## Rules (non-negotiable)

1. **Plan before code.** `.headless-plan.md` must exist before any source file
   is created or modified.
2. **No interactive tools.** Never call AskUserQuestion or EnterPlanMode. Never
   wait for human input. If something is ambiguous, decide and document.
3. **No silent failures.** Every failure produces `.headless-error.md`. Every
   failed step is marked FAILED. No step is quietly skipped.
4. **Respect dependencies.** A step runs only after all its blockers are DONE.
5. **State on disk.** The plan file and task list are the source of truth. If the
   process restarts, resume from where you left off — don't start over.
6. **One retry, then fail.** If a step fails, you may retry it once (e.g., a
   flaky test). If it fails again, trigger the failure protocol. Do not loop.
