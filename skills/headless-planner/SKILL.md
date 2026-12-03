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

Two things can end your work without warning:
- **Denied tool calls.** Headless runs usually set `--permission-prompts none`,
  so any call that would need approval is denied. A denial is a step failure.
  Record which tool was denied, and don't retry the same call.
- **Run caps.** The invoker may set `--max-turns` or `--max-budget-usd`, and the
  run stops when either is reached. Update the plan file after every step so the
  next run can resume from it.

---

## Small tasks: the lightweight path

Not every headless task needs a full plan. If the task is trivial — a single
file change with an obvious fix and no ambiguity (e.g., "fix the typo in
README.md", "bump the version to 2.1.0", "delete the unused import on line 12")
— skip the full workflow and instead:

1. Do the work directly.
2. Run whatever verification the project has (tests, lint, type-check).
3. Write a one-line summary to stdout.
4. If verification fails, write `.headless-error.md` as usual AND print `HEADLESS PLAN FAILED` to stdout so CI systems can detect the failure without parsing files.

No plan file, no task registration, no error file (unless the verification
fails, in which case write `.headless-error.md` as usual).

The threshold: if the task touches **one file**, has **no ambiguity**, and
requires **no dependency ordering**, take the lightweight path. Anything beyond
that gets the full workflow below.

---

## The Full Workflow

There are exactly five phases. Do them in order. Do not skip any.

### Phase 0: Preflight

Before anything else, verify the basics:

1. **Write access.** Confirm you can write to the working directory.
2. **Available tools.** Check what's available — task tools, test runners, linters, build systems. Record what you find; Phase 1 will use it.
3. **Prior run detection.** Look for an existing plan file. Under an orchestrator, check only your pre-assigned name. Otherwise check `.headless-plan.md`. If the file has status EXECUTING and its **Goal** matches your task, you are resuming. See the Resumption Protocol. In any other case, leave the file alone and pick a new name in Phase 2.
4. **Environment snapshot.** Log: OS, shell, available runtimes, working directory, timestamp. Write this to the plan file header in Phase 2.

This takes seconds and prevents discovering 6 steps in that you can't write files or have no test runner.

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

**Location**: `.headless-plan.md` in the working directory root. If you are
resuming (Phase 0), keep using that file. If a plan file exists that you are
not resuming (a finished run, a different goal, or a concurrent agent), never
overwrite it. Use a short suffix derived from the task instead, e.g.
`.headless-plan-migrate-auth.md`. Under an orchestrator, always use the
pre-assigned name.

**Format**:

```markdown
# Headless Plan

**Generated**: <ISO 8601 timestamp with timezone, e.g. 2026-04-12T14:30:00-07:00>
**Goal**: <one-line summary>
**Status**: PLANNING | EXECUTING | COMPLETED | FAILED

## Assumptions
- [HIGH CONFIDENCE] <assumption where the default is obvious>
- [LOW CONFIDENCE] <assumption a human should review first>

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

**Task tracking (optional but recommended):** If task tools (e.g. TaskCreate
and TaskUpdate) are available, register every step as a task and record its
dependencies if the tool supports them. Not every model has these tools. This
gives you resumable state — if the process is interrupted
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

**Verify DONE steps on resume.** Before trusting a DONE step, confirm its expected outputs still exist on disk. If a DONE step's output file is missing or corrupted (e.g., from a crash during a later step), reset that step to PENDING and re-execute it.

### Phase 4: Handle Failure

When any step fails (after one retry):

1. **Mark the step FAILED** in the plan file and task.
2. **Mark dependent steps SKIPPED.**
3. **Write an error file.** The default plan `.headless-plan.md` uses
   `.headless-error.md`. Any other plan file swaps `.md` for `-error.md`, so
   `.headless-plan-migrate-auth.md` gets `.headless-plan-migrate-auth-error.md`:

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

## Log Capture

When running commands (tests, builds, scripts), always capture stdout and stderr:

```bash
command 2>&1 | tee .headless-step-<N>-output.log
```

This ensures error files can include actual command output, not just "the test failed." Log files are your post-mortem evidence — without them, diagnosis is guesswork.

If operating under an orchestrator, the orchestrator handles top-level log capture. You still capture per-step logs for your own error files.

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

### Pre-retry checklist (mandatory)

Before EVERY retry, evaluate each statement. If ANY is true, do NOT retry — mark FAILED immediately:

- [ ] I am about to try the same command or edit for the third time.
- [ ] I am undoing a change I just made to try the original approach again.
- [ ] I am writing "let me try a different approach" without a specific diagnosis of why the current approach failed.
- [ ] This step has been IN_PROGRESS for more than 3 tool calls without measurable progress.
- [ ] I am adding workarounds for my own workarounds.

If all are false, proceed with the retry. Record which items you checked.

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
8. **Keep plan files out of version control.** In standalone mode, make sure `.gitignore` lists `.headless-*`, and create the file if it doesn't exist. Under an orchestrator, leave `.gitignore` alone because the orchestrator already handled it. Plan files, error files, and logs are operational artifacts, not source code.

---

## Operating Under an Orchestrator

When this skill is invoked with a scoped assignment from an orchestrator (you will see "Files you own" and "Files you may read but NOT modify" in your prompt), additional rules apply:

1. **Respect file ownership.** Only create or modify files listed in your owned-files list. If a step requires modifying a file outside your ownership, mark the step FAILED with reason "file outside ownership scope" and continue.
2. **Read-only files are read-only.** You may read shared files for context but never write to them. This includes `.gitignore` unless you own it.
3. **Ignore steps outside your assignment.** Even if you can see the full plan for context, only execute steps explicitly assigned to you.
4. **Your plan file name is pre-assigned.** Use the worker plan file name given in your prompt (e.g., `.headless-plan-group-a.md`), not the default `.headless-plan.md`.
5. **Exit cleanly.** When your assigned steps are all DONE, FAILED, or SKIPPED, write your summary and exit. Do not attempt other groups' work.

When NOT operating under an orchestrator (standalone mode), these rules do not apply — you have full filesystem access as before.
