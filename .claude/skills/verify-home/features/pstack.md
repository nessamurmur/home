# pstack local copy

`bootstrap.sh` keeps a read-only pstack copy at `~/.local/share/cursor-plugins/pstack` that any harness can read skills from, as `global/pstack.md` describes. Re-running bootstrap updates it in place.

## Sub-features

- `pstack-clone` makes a sparse clone of `github.com/cursor/plugins` containing only `pstack`.
- `pstack-layout` puts skills at `pstack/skills/<name>/SKILL.md`, including `poteto-mode`, which `global/pstack.md` points to.
- `pstack-update` makes a second run fast-forward the existing clone instead of re-cloning.
- `pstack-scanner` installs pinned gitleaks 8.30.1 at `~/.local/share/leakcheck/gitleaks` on the full run, and the second run reports `ok      gitleaks`.

## How to get to it (user POV)

- `./bootstrap.sh` (without `--no-plugins`).
- By hand, using the two `git` commands in the pstack section of `global/pstack.md`.

## Driving it with verify.sh

Preconditions:

- `verify.sh doctor` passes, including `claude hidden under PATH=/usr/bin:/bin`.
- Network access to github.com.

- **First run.** Run `.claude/skills/verify-home/verify.sh pstack`. It runs bootstrap in a throwaway HOME with `PATH=/usr/bin:/bin`, `LC_ALL=C`, and a git config file inside that HOME. You should see `PASS  pstack: first run exit 0` and `PASS  pstack: reported clone`.
- **Sparse.** `git sparse-checkout list` in the clone prints exactly `pstack`. You should see `PASS  pstack: sparse checkout is exactly 'pstack'`.
- **Layout.** At least one `pstack/skills/<name>/SKILL.md` exists, and `skills/poteto-mode/SKILL.md` exists. You should see `PASS  pstack: <n> skills ...` and `PASS  pstack: poteto-mode skill present`.
- **Update.** It steps the clone back one commit, then runs bootstrap again in the same HOME. The output has `updated <share>`, and `HEAD` is the tip from before that step. You should see `PASS  pstack: second run exit 0` and `PASS  pstack: second run updated in place`.
- **Scanner.** The same full run installs gitleaks, `gitleaks version` prints `8.30.1`, and the second run prints `ok      gitleaks`. You should see `PASS  pstack: pinned scanner installed`, `PASS  pstack: scanner version is 8.30.1`, and `PASS  pstack: second run left the scanner in place`.
- **Proof.** Look in the evidence dir: `pstack-run1.txt`, `pstack-run2.txt`, and `pstack-skills.txt` (the skill list).

## Gotchas

- This tests upstream as it is today. A FAIL on layout can mean pstack changed upstream, not that this repo broke. Check `pstack-skills.txt` before editing anything.
- The `claude plugin marketplace add` / `install` branch of bootstrap is **unchecked**, because `PATH=/usr/bin:/bin` hides `claude` on purpose. Testing it would run `claude` against a throwaway HOME with no auth. That's a candidate for a future check.
- **Unchecked:** "MIT, by Lauren Tan", and the per-harness install instructions in `global/pstack.md`, are claims about outside facts.
