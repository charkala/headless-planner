# headless-planner

A Claude Code skill that gives headless agents (running via `-p`, CI/CD, cron) a systematic planning workflow — no human in the loop required.

## What it does

- **Plans to disk** before touching any code (`.headless-plan.md`)
- **Manages dependencies** explicitly — nothing runs before its blockers finish
- **Tracks state** via task tools so interrupted runs can resume
- **Fails loudly** with `.headless-error.md` — never silently skips or proceeds past failure
- **Never blocks** on human input — resolves ambiguity by deciding and documenting assumptions

## Install

```bash
claude install-skill https://github.com/charkala/headless-planner
```

## Usage

The skill triggers automatically when Claude is running headlessly:

```bash
claude -p "refactor the auth module to use JWT" \
  --allowedTools "Edit,Write,Read,Bash,Glob,Grep,TaskCreate,TaskUpdate,TaskList,Skill"
```

After execution, check:
- `.headless-plan.md` — full plan with step statuses
- `.headless-error.md` — only exists if something failed

## License

MIT
