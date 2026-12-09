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

Added documentation lines go through `review_added_doc_lines` in `leakcheck/docstage.sh`. It reads `path:line:text` records on stdin, one per added line in a `*.md` file, a file under `docs/`, or a file named `AGENTS.md`, and one `commit:<sha>:text` record per paragraph of a commit message. It blocks a private checkout path and an internal ledger reference. Exit 0 passes. Exit 1 blocks, and stdout lists `path:line:rule` for each hit. The scan runs it only for a push from this repository, which it recognizes by a root commit of the checkout that holds `leakcheck/scan.sh`, so a separate clone counts and a repository nested inside the checkout does not. Bootstrap installs the hook for every repository, and another repository's code, docs and commit messages are not held to these two rules.

## Pull request check

The `pr-lint` workflow (`.github/workflows/pr-lint.yml`) runs on every pull request. The script and its settings are in `.github/pr-lint/`. It fails when:

- the description has no `Public-safety scan:` line and no `Blockers left:` line;
- the branch name is not `nes-<N>-<slug>`, `docs/<slug>` or `garden/<slug>`;
- the title, description or a commit message contains a ticket id, a decision id, an agent session or chat link, a machine path, or a name on the deny list in `config.json`. The branch name may carry the ticket key;
- the branch is behind the base branch.

It warns when the change has more than about 400 changed lines outside test paths. The `doc-shas` job fails when a `*.md` file quotes a commit id that is not on the base branch. Run the unit tests with `python3 -m unittest discover -s .github/pr-lint -p 'test_*.py'`.
