# Context links

A person runs `bootstrap.sh` on a machine, and afterwards Claude Code, Codex and OpenCode all load `global/AGENTS.md` as their global instructions. Any file already in one of those places is backed up, not lost, and running bootstrap again changes nothing.

## Sub-features

- `links-claude` makes `~/.claude/CLAUDE.md` a symlink to `global/AGENTS.md`.
- `links-codex` makes `~/.codex/AGENTS.md` a symlink to `global/AGENTS.md`.
- `links-opencode` makes `~/.config/opencode/AGENTS.md` a symlink to `global/AGENTS.md`.
- `links-backup` moves an existing file to `<name>.bak.<epoch>`, keeping its content.
- `links-idempotent` makes a second run print only `ok` lines.
- `links-hooks` sets `core.hooksPath` to `<repo>/leakcheck/hooks`, and the `pre-push` file there is executable.
- `links-git-config` leaves an inherited XDG git config untouched. Bootstrap's global write goes to the throwaway `GIT_CONFIG_GLOBAL`.

## How to get to it (user POV)

- `./bootstrap.sh --no-plugins`, for links only.
- `./bootstrap.sh`, which makes the same links and then the plugin steps (see [pstack](./pstack.md) and [giggle-stack](./giggle.md)).

## Driving it with verify.sh

Preconditions:

- `verify.sh doctor` passes.

- **First run.** Run `.claude/skills/verify-home/verify.sh links`. It makes a throwaway HOME, puts a user file at `~/.codex/AGENTS.md`, and runs `bootstrap.sh --no-plugins` with `GIT_CONFIG_GLOBAL` and `XDG_CONFIG_HOME` inside that HOME. An XDG git config that existed before the run is unchanged. You should see `PASS  links: first run exit 0` and `PASS  links: caller git config unchanged`.
- **Links.** For each of the three targets, `readlink` equals `<repo>/global/AGENTS.md`. You should see three `PASS  links: ~/<target> -> global/AGENTS.md` lines.
- **Backup.** `~/.codex/AGENTS.md.bak.*` exists and still contains the user file's text. You should see `PASS  links: existing ~/.codex/AGENTS.md backed up with its content`.
- **Re-run.** It runs bootstrap again in the same HOME. Every output line starts with `ok`. You should see `PASS  links: second run printed only 'ok' lines (idempotent)`.
- **Hook path.** `core.hooksPath` in the throwaway gitconfig is `<repo>/leakcheck/hooks`, and `leakcheck/hooks/pre-push` is executable. You should see `PASS  links: core.hooksPath is leakcheck/hooks` and `PASS  links: pre-push hook is executable`.
- **Proof.** Look in the evidence dir: `links-run1.txt`, `links-run2.txt`, and `links-home-tree.txt` (every path made, with symlink targets).

## Gotchas

- Links point at the checkout bootstrap ran from. A run from a worktree links to the worktree, which is fine for a throwaway HOME, but a real machine should run bootstrap from its long-lived clone. The script's header comment says so, and this map doesn't check it.
- **Unchecked:**
  - "Hermes has no global instructions file" and "Cursor keeps its user rules in its settings" are claims about outside tools. They need the planned evidence-judging layer.
  - That each harness actually *loads* the linked file isn't checked either. That would mean driving each harness.
