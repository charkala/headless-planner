# Claude Headless Toolkit

Two Claude Code skills for runs nobody is watching: `claude -p` in CI, cron
jobs, scripts. The agent writes its plan to disk before touching code, retries
a failed step at most once, and leaves an error file when something breaks.

## Skills

### headless-planner

`skills/headless-planner/SKILL.md`

The worker. One headless agent plans the task into `.headless-plan.md`, runs
the steps in dependency order, and marks each one DONE, FAILED, or SKIPPED. A
failure stops only the steps that depend on it. If the run gets cut off, the
next run resumes from the plan file.

Use it when one agent can do the work sequentially.

### headless-orchestrator

`skills/headless-orchestrator/SKILL.md`

The planner for parallel work. It splits a big task into groups that own
separate files, orders them into waves, writes a self-contained prompt file
for each worker and a verification prompt, and exits. It never starts
processes. `scripts/headless-orchestrate.sh` runs the workers.

Use it when the task has 3+ independent step groups that touch separate files,
and the sequential plan would need 8+ steps.

## Architecture

```
  claude -p + headless-orchestrator
  writes plan, worker prompts, verification prompt, exits
                 │
                 ▼
  scripts/headless-orchestrate.sh  (plain bash, owns the processes)
                 │
     ┌───────────┼───────────┐        Wave 1, in parallel
     ▼           ▼           ▼
 ┌────────┐  ┌────────┐  ┌────────┐
 │Worker A│  │Worker B│  │Worker C│   each: claude -p + headless-planner
 └────────┘  └────────┘  └────────┘
     │           │           │
     └───────────┼───────────┘        later waves, then
                 ▼
     claude -p verification prompt    tests, lint, build, ownership check
```

Workers never know about the orchestrator. Each one gets its group's steps,
the list of files it owns, and the planner workflow inside its prompt.

## Installation

The repo is a plugin marketplace with one plugin, `headless-toolkit`, that
contains both skills.

Inside Claude Code:

```
/plugin install headless-toolkit --marketplace charkala/headless-planner
```

From a shell or CI:

```bash
claude plugin marketplace add charkala/headless-planner
claude plugin install headless-toolkit@headless-toolkit
```

For one session without installing anything, pass `--plugin-dir` with a
checkout of this repo.

Plugin skills are namespaced: `/headless-toolkit:headless-planner` and
`/headless-toolkit:headless-orchestrator`.

## Running

### One agent

```bash
claude -p "/headless-toolkit:headless-planner <task>" \
  --output-format json \
  --permission-prompts none \
  --max-budget-usd 10 \
  --allowedTools Read Write Edit Glob Grep Bash
```

Treat the run as failed if `claude` exits nonzero, the JSON `subtype` is not
`success`, or the plan file's Status is not COMPLETED.

Set a cap. The skill tells the agent to stop after two attempts at a step, but
that's only an instruction. `--max-budget-usd` and `--max-turns` actually stop
the run. `--permission-prompts none` denies anything that would wait for a
human.

### Parallel workers

```bash
MAX_BUDGET_USD=10 scripts/headless-orchestrate.sh "<task>"
```

The script runs the planning agent, then each wave in parallel, then the
verification agent. A group whose dependency failed is skipped, not run. It
exits 0 only if every worker plan ends COMPLETED and verification prints
`HEADLESS ORCHESTRATION VERIFIED`. It works with the bash 3.2 that ships on
macOS and doesn't need jq.

Test the script without calling Claude:

```bash
scripts/test-headless-orchestrate.sh
```

Inside a single interactive or SDK session you may not need any of this.
Claude Code's subagents with `isolation: worktree`, or a Workflow, can run
parallel workers natively. The script is for CI and cron, where plain files
on disk are the contract between steps.

## Files generated

All generated files start with `.headless-` and belong in `.gitignore`.

| File | Written by | Purpose |
|------|-----------|---------|
| `.headless-plan.md` | worker | Plan: steps, statuses, assumptions |
| `.headless-plan-<name>.md` | worker | Named plan (second agent in the same dir, or assigned by the orchestrator) |
| `.headless-error.md` | worker | Error report for `.headless-plan.md` |
| `.headless-plan-<name>-error.md` | worker | Error report for a named plan |
| `.headless-step-<N>-output.log` | worker | stdout/stderr of one step's commands |
| `.headless-orchestration.md` | orchestrator | Groups, file ownership, waves, verification checklist |
| `.headless-orchestration-error.md` | orchestrator | Planning failure report |
| `.headless-worker-prompt-group-<id>.md` | orchestrator | Self-contained prompt for one worker |
| `.headless-verification-prompt.md` | orchestrator | Prompt for the verification agent |
| `.headless-verification-error.md` | verification agent | What failed in final checks |
| `.headless-result-*.json` | script | JSON result of each `claude -p` run (planning, group, verification) |
| `.headless-log-*.log` | script | stderr of each `claude -p` run |

## Design rules

- **Plan before code.** The plan file exists before any source file changes.
- **Loud failures.** A failed step gets marked FAILED, writes an error file, and
  marks everything downstream SKIPPED.
- **Two attempts max.** The second attempt needs a written diagnosis and a
  different approach. Then the agent moves on.
- **Partial results count.** Independent steps keep running after a failure.
  Seven of ten steps done beats zero.
- **Hand off the hard part.** The agent does the predictable work and leaves a
  clear error report for a human instead of debugging in circles.

## License

MIT
