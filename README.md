# Claude Headless Toolkit

A skill pack for disciplined, autonomous Claude Code execution — plan, execute, orchestrate.

## Skills

### headless-planner

**Path**: `headless-planner/SKILL.md`

The worker skill. Gives a single headless Claude Code agent a disciplined
plan-then-execute workflow with written state at every stage. Use this for
any headless task — CI/CD pipelines, cron jobs, scripted invocations, or
anything running without a human in the loop.

**Use when**: A single agent can handle the work sequentially.

### headless-orchestrator

**Path**: `headless-orchestrator/SKILL.md`

The coordination layer. Splits large tasks across multiple parallel worker
agents, each running the headless-planner skill. The orchestrator plans,
partitions by file ownership, spawns workers in waves, monitors results,
and runs final verification.

**Use when**: The task has 3+ independent step groups touching disjoint
file sets, and the sequential plan would have 8+ steps.

## Architecture

```
┌─────────────────────────┐
│     Orchestrator        │
│  (plans & partitions)   │
└────┬───────┬───────┬────┘
     │       │       │
     ▼       ▼       ▼       Wave 1 (parallel)
┌────────┐┌────────┐┌────────┐
│Worker A││Worker B││Worker C│
│(planner││(planner││(planner│
│ skill) ││ skill) ││ skill) │
└────────┘└────────┘└────────┘
     │       │       │
     └───────┼───────┘
             ▼
     ┌───────────────┐
     │  Orchestrator  │      Merge & verify
     │  (final check) │
     └───────────────┘
```

The orchestrator never writes application code. Workers never know about the
orchestrator. Each worker gets the full headless-planner SKILL.md inlined in
its prompt, giving it complete plan-to-disk discipline independently.

## Installation

Install both skills:

```bash
claude skill install charkala/headless-planner --skill headless-planner
claude skill install charkala/headless-planner --skill headless-orchestrator
```

Or install just the worker skill for single-agent use:

```bash
claude skill install charkala/headless-planner --skill headless-planner
```

## Files generated

All generated files use the `.headless-*` prefix and belong in `.gitignore`.

| File | Purpose |
|------|---------|
| `.headless-plan.md` | Worker plan file — steps, statuses, assumptions |
| `.headless-plan-<name>.md` | Named worker plan (concurrent agents or orchestrator-assigned) |
| `.headless-error.md` | Error report — diagnosis, context, suggested next steps |
| `.headless-plan-<name>-error.md` | Named error file for a specific plan |
| `.headless-step-<N>-output.log` | Captured stdout/stderr from a single step's commands |
| `.headless-orchestration.md` | Orchestrator plan — groups, waves, overall status |
| `.headless-orchestration-error.md` | Orchestrator-level error report |
| `.headless-log-group-<name>.log` | Full output log for a worker agent |

## Design philosophy

- **Plan before code.** The plan file exists before any source file is created
  or modified. No exceptions.
- **Loud failures.** Every failure produces an error file, marks the step
  FAILED, and cascades SKIPPED to dependents. Nothing is silently ignored.
- **Bounded retries.** One retry per step, only with a written diagnosis and
  changed approach. Two attempts max. No death loops.
- **Partial results.** A failure in one step halts its dependency chain, not
  the whole plan. Independent work continues. Seven of ten steps done is
  better than zero.
- **Predictable, not clever.** Headless agents do the easy 90% reliably and
  hand off the hard 10% with a clear error report. No creative debugging
  loops, no unbounded exploration.

## License

MIT
