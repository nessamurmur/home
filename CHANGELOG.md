# Changelog

## December 2026

- `bootstrap.sh` stops when an existing pstack or giggle-stack copy cannot be updated.
- `bootstrap.sh` sets a pre-push leak check. A push that contains a hit is refused. The setup steps are in `docs/pre-push-leak-check.md`.
- The hook directory forwards each repository's own hooks, including a Git LFS pre-push, and the hook directory bootstrap replaced. A line added only in a merge resolution is part of the scan. The scan fails closed when the scanner exits non-zero with no report, and when a new branch is already on another remote.
- A push scan also reads commit messages, annotated tag messages, added path names, and strings inside binary files.
- GitHub Actions `run` scripts take event values from `env`. `leakcheck/check-actions.sh` rejects a GitHub expression inside `run`.
