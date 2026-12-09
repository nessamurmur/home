# Clone commands

A person following `global/pstack.md` (or any other doc that shows the same sparse clone) gets the checkout `bootstrap.sh` keeps: the same URL, the same destination, and the same sparse-checkout path.

## Sub-features

- `commands-match` compares each sparse clone and each `sparse-checkout set` in the docs with the commands `bootstrap.sh` runs. A doc is compared with the checkouts it names: a clone of the same URL, or a `sparse-checkout set` in the same directory. `global/pstack.md` is the guide for both copies, so it must show every checkout `bootstrap.sh` keeps. `--quiet` is ignored. An unquoted `~`, and `$HOME` outside single quotes, are the home directory. A quoted `~` is a directory named `~`, as the shell treats it, so it does not match. `$share` and `$giggle` expand from the last assignment above the command in that file, as a shell would. A missing destination is the last segment of the URL. `bootstrap.sh` runs both commands inside `update_copy`, so each `update_copy <dir> <url> <sparse path>` call is what gets compared.
- `commands-cases` compares synthetic docs with the current `bootstrap.sh`: each one must be accepted or caught as its name says. The diffs are in `commands-cases.txt`.
- `commands-history` runs the same comparison on the parent of `7e60d16`. That doc's giggle-stack commands fail, and its pstack commands still match.

## How to get to it (user POV)

- Read the clone commands in `global/pstack.md` and run them when the local copy is missing.
- Run `bootstrap.sh`, which keeps those copies itself.

## Driving it with verify.sh

Preconditions:

- `verify.sh doctor` passes.
- The checkout contains `7e60d16` and its parent. No network.

- **Current docs.** Run `.claude/skills/verify-home/verify.sh commands`. You should see `PASS  commands: global/pstack.md matches bootstrap.sh`.
- **The drift it was written for.** The same run compares the parent of `7e60d16`. You should see `PASS  commands: parent of 7e60d16 is caught on giggle-stack, and the pstack commands still match`.
- **A mismatch.** The FAIL line names the file and the command, and says to copy the URL, destination, and sparse-checkout path from `bootstrap.sh`.
- **Proof.** Look in the evidence dir at `commands-7e60d16-parent.txt`.

## Gotchas

- A `git clone` without `--sparse` is a different command. README's clone of this repo is left alone.
- Each command has to be on one line. A command wrapped across lines is not compared.
- Words split on spaces, so a quoted path that contains a space is not compared correctly.
- A markdown file with no sparse clone is skipped.
