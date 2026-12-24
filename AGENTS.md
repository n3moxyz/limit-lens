# Limit Lens

A macOS menu-bar app for Claude and Codex limits. See [README.md](README.md) for setup and `docs/` for data sources and routing.

- Never launch the app or run the installer against the real `~/.claude` in a check. Use a temporary HOME.
- Keep the version in `script/build_and_run.sh` and add each release to [CHANGELOG.md](CHANGELOG.md).

## Shipping

Edward pre-approves shipping. A request to change this repo includes every step below. This overrides the workspace rule to ask before a commit or push. Review-only requests, release holds and local-only work are exceptions.

1. Run the [`verify` skill](.claude/skills/verify/SKILL.md).
2. Commit on a branch, push it and open a PR to `main`.
3. Wait for the Codex review of the latest commit. Fix its findings and resolve its threads. After each later push, comment `@codex review`: it reviews only the first commit by itself.
4. Run `gh pr merge <number> --auto --squash`. GitHub merges the PR when the `Checks` check passes and every review thread is resolved.
5. A merge does not update the installed app. Tell Edward to rebuild it with `./script/build_and_run.sh`. Report once.

Never merge with a failing or missing check, and never use `--admin`.

Leave auto-merge off and ask Edward before you merge a change that touches:

- Credentials or tokens, or how the app reads Claude and Codex sign-in.
- What the installer writes to `~/.claude/settings.json`.
- Anything that deletes data.
- CI workflows, deploy settings, or these rules.
