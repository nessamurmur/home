# Failed copy update

`bootstrap.sh` exits non-zero when an existing pstack or giggle-stack copy cannot be updated. A re-run must not report success and leave the copy stale.

## Sub-features

- `past-pstack` shows that `da81b6b` exits 0 when the pstack copy's remote is missing.
- `past-giggle` shows that `7e60d16` exits 0 when the pstack and giggle-stack remotes are missing.
- `pstack-pull-fails` makes the current script exit non-zero when the pstack remote is missing.
- `giggle-pull-fails` makes the current script exit non-zero when the pstack copy updates and the giggle-stack remote is missing.
- `fixture-git` builds those copies with the throwaway home's git config, so a caller config that signs commits or sets `core.hooksPath` does not fail the check.

## How to get to it (user POV)

- `./bootstrap.sh`, when `~/.local/share/cursor-plugins` or `~/.local/share/cursor-plugins/giggle-stack` is already a git checkout and `git pull --ff-only` cannot reach its remote.

## Driving it with verify.sh

Preconditions:

- `verify.sh doctor` passes.
- The clone contains `da81b6b` and `7e60d16`. A shallow clone without those commits fails the past half.
- Network access, for the pinned scanner install on the current-script half.

- **Past scripts.** Run `.claude/skills/verify-home/verify.sh update-fail`. It extracts each commit's `bootstrap.sh`, points an existing copy at a remote that is not a repository, and runs it in a throwaway HOME. You should see `PASS  update-fail: da81b6b exits 0 when the pstack copy cannot be updated` and `PASS  update-fail: 7e60d16 exits 0 when the pstack and giggle-stack copies cannot be updated`.
- **Current script.** The same run uses the checkout's `bootstrap.sh`. One home has a pstack copy with a missing remote. The next has a pstack copy that pulls from a local remote and a giggle-stack copy with a missing remote. You should see `PASS  update-fail: bootstrap exits non-zero when the pstack copy cannot be updated` and `PASS  update-fail: bootstrap exits non-zero when the giggle-stack copy cannot be updated`.
- **Caller git config.** Before either half, it builds a broken copy and a good copy while `GIT_CONFIG_GLOBAL` signs commits (`gpg.program` is `/bin/false`), points `core.hooksPath` at a missing directory, and sets `init.templateDir` to a missing directory. You should see `PASS  update-fail: fixture repos ignore the caller git config`.
- **Proof.** Look in the evidence dir at `update-fail-past-da81b6b.txt`, `update-fail-past-7e60d16.txt`, `update-fail-pstack.txt`, and `update-fail-giggle.txt`.

## Gotchas

- The past half passes when those commits still exit 0. That is the recorded bug. The current half is the regression check.
- A successful pull is `verify.sh pstack` and `verify.sh giggle`, not this feature.
- **Unchecked:** a pull that fails for a reason other than a missing remote, such as a diverged local commit.
