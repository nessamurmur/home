# home repo

Cross-machine setup and context for every AI agent nessamurmur works with. **This repo is public.** Before you add anything, ask: would I post this publicly? No secrets, emails, hostnames, IPs, tokens or private project details.

- `global/AGENTS.md`: the context every agent loads in every project. `bootstrap.sh` links it into each harness. Keep it short; every line costs context in every session.
- `README.md`: "What I'm working on" is the single place for current focus. When focus changes, update it and its _Last updated_ date. Don't duplicate status into `global/AGENTS.md`.
- `bootstrap.sh`: idempotent machine setup for agents. Safe on headless servers. Personal terminal setup stays in [dotfiles](https://github.com/nessamurmur/dotfiles).

Verify changes with the `verify-home` skill at `.claude/skills/verify-home/` (plain markdown plus one script, so any agent can use it). It runs `bootstrap.sh` in throwaway homes and checks the docs' factual claims:

```sh
.claude/skills/verify-home/verify.sh   # exit code = number of failed claims; evidence in ~/.local/state/verify-home/
```

## Pre-push leak check

`bootstrap.sh` sets `core.hooksPath` to `leakcheck/hooks`. The `pre-push` hook scans the commits being pushed and exits 1 when it finds a hit, then runs the repository's own hook and the hook directory bootstrap replaced. A repository-local `core.hooksPath` hides the check. Do not pass `--no-verify` to git. Do not point `LEAKCHECK_GITLEAKS` at another program. The setup steps are in [`docs/pre-push-leak-check.md`](docs/pre-push-leak-check.md).

Added documentation lines go through `review_added_doc_lines` in `leakcheck/docstage.sh`. It reads `path:line:text` records on stdin, one per added line in a `*.md` file, a file under `docs/`, or a file named `AGENTS.md`. It blocks a private checkout path and an internal ledger reference. Exit 0 passes. Exit 1 blocks, and stdout lists `path:line:rule` for each hit. Commit messages are scanned for the same two rules.
