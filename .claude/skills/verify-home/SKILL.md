---
name: verify-home
description: Verify the home repo (bootstrap.sh and the agent-context docs) by running bootstrap.sh in throwaway homes and checking the docs' factual claims deterministically. Use after changing bootstrap.sh, README.md, AGENTS.md or anything in global/, or before saying a claim in those files is true.
---

# verify-home

This repo has two user surfaces: `bootstrap.sh`, which a person runs on a new machine, and the markdown that every agent loads (`global/AGENTS.md`, `global/pstack.md`, `README.md`, `AGENTS.md`). Verifying it means proving the **facts those files state**: that bootstrap links what the README says it links, that it keeps the pstack and giggle-stack copies `global/pstack.md` describes, that the clone commands in the docs match the ones `bootstrap.sh` runs, that it is safe to re-run, that the paths and links resolve, and that "What I'm working on" is current.

Every check here is **layer 1: deterministic**. A command settles each claim, with no model involved, and the same input always gives the same verdict. Claims that need judgment against outside evidence, such as "Hermes has no global instructions file", are **not checked yet**. A later layer (Jev through OpenRouter's Decisions API) is planned for those. Until then, report them as unverified. Never report them as passing.

## Launch

Nothing runs long-lived. `bootstrap.sh` is a short-lived script, so each check makes its own throwaway `HOME` with `mktemp -d`, runs bootstrap against it, and inspects what it made. Your real home, real `~/.claude` and real Claude plugins are never touched:

- `links` uses `--no-plugins`, so it makes only symlinks.
- `pstack` and `giggle` run through `isolated`: a throwaway `HOME`, `PATH=/usr/bin:/bin`, `LC_ALL=C`, and a git config file inside that HOME. That hides `claude` and the caller's URL rewrites.

Run from the repo root (any worktree works; links point at the checkout you run from):

```sh
.claude/skills/verify-home/verify.sh            # all: doctor, links, pstack, giggle, docs, order-env, comment-order, update-fail, commands
.claude/skills/verify-home/verify.sh links      # one feature (always runs doctor first)
```

`pstack`, `giggle`, `docs`, `order-env`, `comment-order` and `update-fail` need the network (GitHub clones, fetching each http link, and the pinned scanner).

## Doctor

```sh
.claude/skills/verify-home/verify.sh doctor
```

This is read-only. It prints the repo path, commit and uncommitted-path count, and the evidence dir. It checks that `bash git curl mktemp readlink` are on PATH, that `bootstrap.sh` is executable, and that `claude` is hidden under `PATH=/usr/bin:/bin`. If `claude` is visible there, `pstack` would also run `claude plugin` commands. They would run against the throwaway HOME, but say so in your report.

## Drive

Each feature in [`features/`](features/README.md) has the exact commands and the observable end state. `verify.sh <feature>` runs the whole recipe and prints one `PASS`, `FAIL` or `NOTE` line per claim.

## Evidence

- **Where it goes:** `$VERIFY_HOME_OUT`, defaulting to `~/.local/state/verify-home/<YYYYmmdd-HHMMSS>/`. Each run gets a fresh directory.
- **What's in it:**
  - `summary.txt`: every verdict line.
  - Each bootstrap transcript (`links-run1.txt`, `links-run2.txt`, `pstack-run1.txt`, `pstack-run2.txt`, `giggle-run1.txt`, `giggle-run2.txt`, `giggle-order.txt`, `comment-order.txt`).
  - One transcript per `order-env` cell (`order-env-home.txt`, `order-env-xdg.txt`, `order-env-git-config-global.txt`, `order-env-git-config-system.txt`, `order-env-git-config-count.txt`). When `fr_FR.UTF-8` is installed, `order-env-locale.txt` is there too.
  - `links-home-tree.txt`: every path bootstrap made, with symlink targets.
  - `update-fail-past-da81b6b.txt`, `update-fail-past-7e60d16.txt`, `update-fail-pstack.txt`, and `update-fail-giggle.txt`: a failed copy update, including the two commits that exited 0.
  - `pstack-skills.txt` and `docs-links.txt`: every link with its HTTP code.
  - `giggle-order-seed.txt`: the clone that creates giggle-stack before pstack.
  - `commands-7e60d16-parent.txt`: the clone commands from the parent of `7e60d16`, which the check catches.
  - `commands-cases.txt`: each synthetic doc the `commands` check compares, with its verdict and diff.
- **Exit code:** the number of FAIL lines, so `0` means every checked claim held.
- **Proof standard:**
  - Quote the `summary.txt` lines in your report, and name the evidence dir.
  - A PASS proves only the claim on that line.
  - For a change to `bootstrap.sh`, the first and second runs are both proof: the second run's all-`ok` output is the idempotency evidence.
  - Say which claims you did not check (see Gotchas in each feature).
- **When adding a check:** prove it can fail. Break a copy of the repo the way the claim would be false, and confirm the check reports FAIL. Every check here was proven that way when it was written.

## Cleanup

`verify.sh` deletes only the throwaway homes it made (a `trap` on `mktemp -d`), including the pstack clone inside them. The evidence dir is kept. Remove old evidence by hand when you no longer need it: `rm -rf ~/.local/state/verify-home/<run>`. Nothing is started that outlives the script, so there are no processes to kill.

## Helpers

- `verify.sh [doctor|links|pstack|giggle|docs|order-env|comment-order|update-fail|commands|all]`: the only helper. It's executable, and you run it from the repo root as shown above.
