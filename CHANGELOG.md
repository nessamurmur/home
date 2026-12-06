# Changelog

## December 2026

- `bootstrap.sh` sets a pre-push leak check. A push that contains a hit is refused. The setup steps are in `docs/pre-push-leak-check.md`.
- The hook directory forwards each repository's own hooks, including a Git LFS pre-push, and the hook directory bootstrap replaced. A line added only in a merge resolution is part of the scan. The scan fails closed when the scanner exits non-zero with no report, and when a new branch is already on another remote.
- A push scan also reads commit messages, annotated tag messages, added path names, and strings inside binary files.
- `verify.sh commands` checks that a doc which shows the sparse clone uses the same URL, destination, and sparse-checkout path as `bootstrap.sh`. The error says to copy those three from `bootstrap.sh`.
