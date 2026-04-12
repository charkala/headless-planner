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

## Small tasks: the lightweight path

Not every headless task needs a full plan. If the task is trivial — a single
file change with an obvious fix and no ambiguity (e.g., "fix the typo in
README.md", "bump the version to 2.1.0", "delete the unused import on line 12")
— skip the full workflow and instead:

1. Do the work directly.
2. Run whatever verification the project has (tests, lint, type-check).
3. Write a one-line summary to stdout.

No plan file, no task registration, no error file (unless the verification
fails, in which case write `.headless-error.md` as usual).

The threshold: if the task touches **one file**, has **no ambiguity**, and
requires **no dependency ordering**, take the lightweight path. Anything beyond
that gets the full workflow below.

---

## The Full Workflow

There are exactly four phases. Do them in order. Do not skip any.

### Phase 1: Orient

Before planning, understand the environment you are working in.

1. **Read the prompt.** Identify the concrete deliverable, the files/systems in
   scope, and any constraints (test requirements, style guides, CI checks).
2. **Check for project conventions.** Look for `CLAUDE.md`, `.claude/settings.json`,
   or similar project-level instructions. If they exist, read them — they take
   precedence over this skill's defaults. Also detect what test runner, linter,
   and build tools the project uses (look at `package.json`, `pyproject.toml`,
   `Makefile`, etc.) so your verification step uses the right commands.
3. **Identify ambiguity.** What is unclear or underspecified? Make a reasonable
   default choice for each ambiguity, and record it in the plan. Do not block —
   headless agents that stop to ask questions are useless. Make the best call you
   can and write down what you assumed and why.

### Phase 2: Write the Plan to Disk

Before creating or modifying any source file, write a plan file.

**Location**: `.headless-plan.md` in the working directory root. If this file
already exists (from a prior run or a concurrent agent), append a short suffix
derived from the task — e.g., `.headless-plan-migrate-auth.md`. This prevents
collisions when multiple headless agents operate in the same directory.

**Format**:

```markdown
# Headless Plan

**Generated**: <ISO 8601 timestamp with timezone, e.g. 2026-04-12T14:30:00-07:00>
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
```

**Step statuses explained:**
- **PENDING** — not yet started
- **IN_PROGRESS** — currently executing
- **DONE** — completed successfully
- **FAILED** — attempted and failed (see `.headless-error.md`)
- **SKIPPED** — not attempted because a blocker FAILED (cascading skip)

**Rules for writing the plan:**
- Every step that modifies code or runs a command gets its own entry.
- Dependencies must be explicit. If step 3 needs the output of step 1, say so.
  A step must never begin while any of its blockers are still PENDING or IN_PROGRESS.
- Keep steps small enough that a single failure is easy to diagnose. "Implement
  the entire feature" is not a step. "Add the database migration" is.
- Right-size the plan to the task. A one-function bug fix needs 2-4 steps (fix,
  test, verify), not 15. A multi-file feature might need 8-12. If you have more
  than 15 steps, you are probably slicing too thin — consolidate related work.
- Include a verification step at the end (run tests, type-check, lint — whatever
  the project uses, as discovered in Phase 1).

**Task tracking (optional but recommended):** If TaskCreate and TaskUpdate are
available, register every step as a task and wire up dependencies with
`addBlockedBy`. This gives you resumable state — if the process is interrupted
and restarted, the task list shows exactly where you left off. If these tools
are not available, the plan file alone is sufficient. Do not fail or complain
about missing task tools — just use the plan file.

### Phase 3: Execute Step by Step

Update plan status to EXECUTING, then walk the plan in dependency order.

For each step:

1. **Check blockers.** All blockers must be DONE. If any blocker is FAILED,
   mark this step SKIPPED (it cannot succeed without its dependency) and move
   on. If any blocker is still PENDING or IN_PROGRESS, come back to this step
   later.
2. **Mark IN_PROGRESS.** Update the plan file (and task, if available).
3. **Do the work.** Write code, run commands, whatever the step requires.
4. **Verify the step succeeded.** Check exit codes, read output, run a quick
   validation if appropriate.
5. **On success:** Mark DONE in the plan file (and task).
6. **On failure:** You may retry once (e.g., a flaky network call or test). If
   it fails again, trigger the failure protocol (Phase 4). Mark the step FAILED,
   then **continue to the next step** — but only steps whose blockers are all
   DONE. Steps that depend on the failed step get marked SKIPPED.

The key insight: a failure in one step does not halt the entire plan. It halts
the *dependency chain* rooted at that step. Independent branches of work
continue. This maximizes useful output even in partial-failure scenarios — a
headless agent that completes 7 of 10 independent steps is far more valuable
than one that stops at step 3.

**Resumption protocol:** If you find an existing plan file with status
EXECUTING when you start, you are resuming an interrupted run. Read the plan,
find steps that are IN_PROGRESS (mark them PENDING — they didn't finish) or
PENDING, and continue from there. Do not re-execute DONE steps.

### Phase 4: Handle Failure

When any step fails (after one retry):

1. **Mark the step FAILED** in the plan file and task.
2. **Mark dependent steps SKIPPED.**
3. **Write an error file.** Use the same base name as the plan file but with
   `-error` suffix (e.g., `.headless-error.md` or
   `.headless-plan-migrate-auth-error.md`):

```markdown
# Headless Execution Error

**Timestamp**: <ISO 8601 with timezone>
**Failed step**: Step <N>: <title>
**Plan file**: <plan filename>

## Error details
<what went wrong — include command output, error messages, stack traces>

## Context
<what was the agent trying to do and why it matters>

## Attempted recovery
<what retry or workaround was tried, if any>

## Suggested next steps
<what a human should look at to unblock this>
```

4. **Continue executing non-dependent steps.** Only after all executable steps
   are done (or skipped), set the overall plan status to FAILED.
5. **Signal failure in output.** Your final text output must start with
   `HEADLESS PLAN FAILED` so CI systems and wrapper scripts can detect it
   without parsing markdown. Include the error file path.

**Never silently proceed past a failure.** The whole point of headless planning
is that failures are visible after the fact. A headless agent that hides errors
is worse than one that does nothing.

---

## Completion

When all steps are DONE (none FAILED or SKIPPED):

1. Update plan status to COMPLETED.
2. Mark all tasks as completed (if task tools are available).
3. Write a brief `## Summary` section at the end of the plan file: what was
   done, what was verified, and any caveats.

When some steps FAILED or were SKIPPED but others succeeded:

1. Set plan status to FAILED (partial success is still a failure for CI purposes).
2. The summary should list what succeeded and what did not.
3. The error file(s) cover the details.

---

## Breaking the Death Loop

The death loop is the #1 failure mode for headless agents: try something, it
fails, try a slight variation, that fails, try another, burn through context
and tokens, produce garbage or give up. This section exists to prevent it.

### The retry discipline

When a step fails, you get **one retry** — but only if you follow this protocol:

1. **Diagnose first.** Before retrying, read the error output carefully. Write
   a one-sentence diagnosis in the plan file under the step: what specifically
   went wrong and why. "It failed" is not a diagnosis. "The migration failed
   because column `user_id` already exists from a prior partial run" is.

2. **Change your approach.** The retry must differ from the first attempt in a
   way that addresses the diagnosis. If you cannot articulate what you are
   doing differently, do not retry — you will get the same result. Mark FAILED
   immediately.

3. **Record the diff.** In the plan file, note what you changed between attempt
   1 and attempt 2 under the step. This creates a trail that makes post-mortems
   possible.

If the retry also fails: **stop.** Mark FAILED. Write the error file. Move on
to independent steps. Do not attempt a third try, do not try a "completely
different approach," do not start debugging in a loop. Two attempts is the
hard ceiling.

### Why two attempts, not more

Headless agents that retry more than twice almost never succeed — they just
burn tokens producing increasingly confused variations of the same broken
approach. The value of a headless agent is predictable, bounded execution. If
something needs creative debugging, that is a human's job. The agent's job is
to do the easy 90% reliably and hand off the hard 10% with a clear error
report.

### Signals you are in a death loop (stop immediately)

- You are about to try the same command or edit for the third time
- You are undoing a change you just made to try the original approach again
- You are writing "let me try a different approach" without a specific diagnosis
  of why the current approach failed
- The step has been IN_PROGRESS for more than 3 tool calls without progress
- You are adding workarounds for your own workarounds

If any of these are true: mark the step FAILED, write the error file with
everything you know, and move on.

---

## Rules (non-negotiable)

1. **Plan before code.** The plan file must exist before any source file is
   created or modified.
2. **No interactive tools.** Never call AskUserQuestion or EnterPlanMode. Never
   wait for human input. If something is ambiguous, decide and document.
3. **No silent failures.** Every failure produces an error file. Every failed
   step is marked FAILED. Dependent steps are marked SKIPPED. Nothing is
   quietly ignored.
4. **Respect dependencies.** A step runs only after all its blockers are DONE.
   A step with a FAILED blocker is SKIPPED, not attempted.
5. **State on disk.** The plan file is the source of truth. Task tools are a
   bonus for resumability. If the process restarts, resume from where you left
   off — don't start over.
6. **Diagnose before retry.** Never retry a failed step without a written
   diagnosis and a changed approach. Two attempts max, then FAILED. No loops.
7. **Maximize useful output.** A partial result with clear records of what
   failed is better than no result at all. Execute every independent step you
   can.
