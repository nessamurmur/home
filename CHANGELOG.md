# Changelog

## December 2026

- `bootstrap.sh` sets a pre-push leak check. A push that contains a hit is refused. The setup steps are in `docs/pre-push-leak-check.md`.
- The hook directory forwards each repository's own hooks, including a Git LFS pre-push. The scan fails closed when the scanner errors, when a merge resolution adds a line, or when a new branch is already on another remote.
