# giggle-stack local copy

`bootstrap.sh` keeps a sparse giggle-stack clone at `~/.local/share/cursor-plugins/giggle-stack`, inside the pstack checkout, as `global/pstack.md` describes. The skill file is `giggle-stack/skills/giggle-mode/SKILL.md`. Re-running bootstrap updates the clone. The pstack checkout has to exist first. Creating the giggle-stack clone first makes the pstack clone fail.

## Sub-features

- `giggle-order-in-script` clones the pstack checkout before the giggle-stack clone.
- `giggle-clone` makes a sparse clone of `github.com/nessamurmur/giggle-stack` containing only `giggle-stack`.
- `giggle-layout` puts `giggle-stack/skills/giggle-mode/SKILL.md` in that clone, and leaves the pstack checkout in place.
- `giggle-update` makes a second run fast-forward the existing clone instead of re-cloning.
- `giggle-needs-pstack` shows that a giggle-stack clone created first makes `bootstrap.sh` fail, and leaves no pstack checkout.

## How to get to it (user POV)

- `./bootstrap.sh` (without `--no-plugins`), after the pstack copy can be created.
- By hand, using the two `git` commands in the giggle-stack section of `global/pstack.md`, and only after the pstack copy exists.

## Driving it with verify.sh

Preconditions:

- `verify.sh doctor` passes, including `claude hidden under PATH=/usr/bin:/bin`.
- Network access to github.com.

- **Script order.** Run `.claude/skills/verify-home/verify.sh giggle`. The first run's `cloned` lines must name the pstack checkout before the giggle-stack clone. You should see `PASS  giggle: bootstrap clones pstack before giggle-stack`.
- **First run.** It runs bootstrap in a throwaway HOME with `PATH=/usr/bin:/bin`, `LC_ALL=C`, and an empty git config. You should see `PASS  giggle: first run exit 0` and `PASS  giggle: reported clone`.
- **Sparse.** `git sparse-checkout list` in the giggle-stack clone prints exactly `giggle-stack`. You should see `PASS  giggle: sparse checkout is exactly 'giggle-stack'`.
- **Layout.** `giggle-stack/skills/giggle-mode/SKILL.md` exists, and the pstack checkout exists beside it. You should see `PASS  giggle: giggle-stack/skills/giggle-mode/SKILL.md present` and `PASS  giggle: pstack copy is present with the giggle-stack copy`.
- **Update.** It steps the giggle-stack clone back one commit, then runs bootstrap again. The output has `updated <giggle>`, and `HEAD` is the tip from before that step. You should see `PASS  giggle: second run exit 0` and `PASS  giggle: second run updated in place`.
- **Wrong order.** In a second throwaway HOME it clones giggle-stack into `~/.local/share/cursor-plugins/giggle-stack` before any pstack checkout, then runs bootstrap. That seed and that bootstrap use the throwaway HOME, `PATH=/usr/bin:/bin`, and `LC_ALL=C`, so the caller's gitconfig and locale are not used. Bootstrap exits non-zero because the directory already exists and is not empty, and `~/.local/share/cursor-plugins/.git` is absent. You should see `PASS  giggle: wrong order (giggle-stack before pstack) makes bootstrap fail` and `PASS  giggle: pstack copy stays absent when giggle-stack is created first`.
- **Caller environment.** Run `.claude/skills/verify-home/verify.sh order-env`. It runs `giggle` with a HOME whose gitconfig rewrites `https://github.com/` to `ssh://git@github.invalid/`, and again with that rewrite in `XDG_CONFIG_HOME`, `GIT_CONFIG_GLOBAL`, `GIT_CONFIG_SYSTEM`, and `GIT_CONFIG_COUNT`. You should see a `PASS  order-env:` line for each. When `fr_FR.UTF-8` is installed, it also runs with `LC_ALL=fr_FR.UTF-8` and checks that the wrong-order refusal is still the C-locale git message. When that locale is missing, you should see `NOTE  order-env: fr_FR.UTF-8 is not installed, so the locale half was not exercised` and no pass line for that half.
- **Comment.** Run `.claude/skills/verify-home/verify.sh comment-order`. It adds a comment that names the giggle-stack URL above the pstack clone and runs `giggle`. You should see `PASS  comment-order: a comment that names the giggle-stack URL still passes`.
- **Proof.** Look in the evidence dir: `giggle-run1.txt`, `giggle-run2.txt`, `giggle-order.txt`, and `giggle-order-seed.txt`.

## Gotchas

- This tests upstream giggle-stack as it is today. A FAIL on the skill path can mean that repo moved the file, not that this repo broke. Check `giggle-run1.txt` before editing anything.
- The `claude plugin marketplace add` / `install` branch of bootstrap is **unchecked**, because `PATH=/usr/bin:/bin` hides `claude` on purpose. Testing it would run `claude` against a throwaway HOME with no auth.
- **Unchecked:** the Cursor marketplace install lines and the Team Marketplace import in `global/pstack.md`. Those are claims about outside tools.
