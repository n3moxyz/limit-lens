---
name: verify
description: Verify a Limit Lens change with the Swift build, the tests and the Claude statusline bridge run on fixture data. Use before you open or merge a PR, and when asked to verify, test or QA a change. It never launches the app and never reads your Claude or Codex accounts.
---

# Verify a Limit Lens change

## Run it

```bash
python3 .claude/skills/verify/verify.py
```

It takes under a minute with a built `.build/`. A first build can take several minutes on a busy
machine. If the run passes its 4 minute cap, run it again. Use `--only bridge` to run one group.

## What it checks

| Group    | What it checks                                                                      |
| -------- | ----------------------------------------------------------------------------------- |
| `build`  | `swift build` passes with no warnings in app sources                                |
| `tests`  | `script/test.sh` passes and runs at least one test                                  |
| `bridge` | The installer and bridge scripts in a temporary HOME, with good and bad input       |

`bridge` also fails when the installer script and `ClaudeLimitService.swift` hold different bridges.

Exit code 0 means no problems, 1 means problems, 2 means the check could not run.

## Then check the change itself

The script does not show the app.

1. List what changed: `git diff --name-only origin/main...HEAD`.
2. Add a test in `Tests/LimitLensTests/` for changed logic, then run the check again.
3. For a view change, ask Edward to look at it with `./script/build_and_run.sh --demo`.

Do not run `build_and_run.sh` yourself without his approval. It stops the running Limit Lens.
Demo mode can also replace the real app's scheduled notifications. The Settings window reads the
real accounts even in demo mode.

## Report

- The command, its exit code and the run time.
- Each problem, and whether `origin/main` has it too.
- What you could not check. Copy the "Not checked" list from `report.md`.

## Setup

Xcode or the Command Line Tools with Swift, Python 3 and `/usr/bin/ruby`. No key or account.

## Limits

- No view is rendered. The repository has no preview or snapshot test.
- Live provider readings are not checked. The parser tests cover saved reply shapes.
