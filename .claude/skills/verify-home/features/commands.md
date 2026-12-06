# Clone commands

A person following `global/pstack.md` (or any other doc that shows the same sparse clone) gets the checkout `bootstrap.sh` keeps: the same URL, the same destination, and the same sparse-checkout path.

## Sub-features

- `commands-match` compares each sparse clone and each `sparse-checkout set` in the docs with the commands `bootstrap.sh` runs. `--quiet` is ignored. `$HOME` is `~`. `$share` and `$giggle` expand from the assignments in that file. A missing destination is the last segment of the URL.
- `commands-history` runs the same comparison on the parent of `e9c492b`. That doc's giggle-stack commands fail, and its pstack commands still match.

## How to get to it (user POV)

- Read the clone commands in `global/pstack.md` and run them when the local copy is missing.
- Run `bootstrap.sh`, which keeps those copies itself.

## Driving it with verify.sh

Preconditions:

- `verify.sh doctor` passes.
- The checkout contains `e9c492b` and its parent. No network.

- **Current docs.** Run `.claude/skills/verify-home/verify.sh commands`. You should see `PASS  commands: global/pstack.md matches bootstrap.sh`.
- **The drift it was written for.** The same run compares the parent of `e9c492b`. You should see `PASS  commands: parent of e9c492b is caught on giggle-stack, and the pstack commands still match`.
- **A mismatch.** The FAIL line names the file and the command, and says to copy the URL, destination, and sparse-checkout path from `bootstrap.sh`.
- **Proof.** Look in the evidence dir at `commands-e9c492b-parent.txt`.

## Gotchas

- A `git clone` without `--sparse` is a different command. README's clone of this repo is left alone.
- Each command has to be on one line. A command wrapped across lines is not compared.
- A markdown file with no sparse clone is skipped.
