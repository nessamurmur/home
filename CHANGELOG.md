# Changelog

## December 2026

- A `pr-lint` workflow checks each pull request's description, branch name, commit messages and size, and the commit ids quoted in docs. `AGENTS.md` lists the rules.
- `bootstrap.sh` stops when an existing pstack or giggle-stack copy cannot be updated.
- `bootstrap.sh` sets a pre-push leak check. A push that contains a hit is refused. The setup steps are in `docs/pre-push-leak-check.md`.
- The hook directory forwards each repository's own hooks, including a Git LFS pre-push, and the hook directory bootstrap replaced. A line added only in a merge resolution is part of the scan. The scan fails closed when the scanner exits non-zero with no report, and when a new branch is already on another remote.
- A push scan also reads commit messages, annotated tag messages, added path names, and strings inside binary files.
- `leakcheck/scan.sh` passes the commit list as an array. A `shellcheck disable` in that file fails the fixture check. The error says to pass the words as an array.
- CI runs `leakcheck/test-fixtures.sh` on every push and pull request.
- The leak check blocks a private checkout path and an internal ledger reference in this repository's added doc lines and commit messages. Other repositories and code files skip both rules. The hit names the fix: use `~/code/home`, or remove the ledger reference.
- `verify.sh commands` checks that a doc which shows the sparse clone uses the same URL, destination, and sparse-checkout path as `bootstrap.sh`. The error says to copy those three from `bootstrap.sh`.
- GitHub Actions `run` scripts take event values from `env`. `leakcheck/check-actions.sh` rejects a GitHub expression inside `run`.
- The leak check recognizes this repository by a root commit instead of by its path, so a push from a separate clone or through a symlink is held to those two rules, and a repository nested inside the checkout is not. An added doc file whose name is not ASCII is read under its own name. If the checkout's history cannot be read, every push runs those two rules and the hook says so.
- The pre-push hook no longer stops a branch push on the bash 3.2 that macOS ships with `tag_args[@]: unbound variable`.
