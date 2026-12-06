# home verification map

This directory is the maintained source for verifying the facts the home repo states about itself. Read this index first, then use the matching feature file as the recipe.

## Baseline preconditions

- Run from the root of a checkout of this repo.
- `verify.sh doctor` passes.
- `links` and `commands` need nothing else. `pstack`, `giggle`, `docs`, `order-env`, `comment-order` and `update-fail` need the network.
- Never point a check at your real `HOME`. `verify.sh` always makes a throwaway one.

## Driving conventions

- Run every recipe through `.claude/skills/verify-home/verify.sh <feature>`. Doctor runs first automatically.
- Treat every command as literal.
- Every check is deterministic: a command settles it, not a judgment. A claim that needs judgment goes in the feature's `Gotchas` as unchecked.

## Proof and skip reporting

- Quote the `summary.txt` lines for the feature and name the evidence dir.
- For bootstrap, both transcripts are proof: the first run shows what was made, and the second run shows it was idempotent.
- Report network failures as a failed check with the HTTP code. Never report them as a pass.
- List every claim in the feature's Gotchas that you did not check.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the claim a user relies on. It then uses exactly four H2 sections: `Sub-features`, `How to get to it (user POV)`, `Driving it with verify.sh`, and `Gotchas`.

## Features

- [Context links](./links.md): bootstrap links `global/AGENTS.md` into each harness, backs up what was there, and is safe to re-run.
- [pstack local copy](./pstack.md): bootstrap keeps a sparse, updatable pstack clone where `global/pstack.md` says it is.
- [giggle-stack local copy](./giggle.md): bootstrap keeps a sparse giggle-stack clone inside that checkout, and only after the pstack copy exists.
- [Doc facts](./docs.md): every markdown link in the docs resolves, and "What I'm working on" is current.
- [Failed copy update](./update-fail.md): bootstrap exits non-zero when an existing pstack or giggle-stack copy cannot be updated. The scripts at `da81b6b` and `7e60d16` exit 0 in that case.
- [Clone commands](./commands.md): a doc that shows the sparse clone uses the same URL, destination, and sparse-checkout path as `bootstrap.sh`.
