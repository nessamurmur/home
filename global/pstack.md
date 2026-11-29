# Getting pstack and giggle-stack

## pstack

**Source of truth:** https://github.com/cursor/plugins/tree/main/pstack (MIT, by Lauren Tan).

**Local copy:** `bootstrap.sh` keeps a read-only copy at `~/.local/share/cursor-plugins/pstack`. Each skill is a plain-markdown file at `skills/<name>/SKILL.md`, including `skills/poteto-mode/SKILL.md`. If the copy is missing, any agent can make it:

```sh
git clone --depth 1 --filter=blob:none --sparse https://github.com/cursor/plugins ~/.local/share/cursor-plugins
git -C ~/.local/share/cursor-plugins sparse-checkout set pstack
```

### By harness

- **Claude Code** (`bootstrap.sh` does this):
  ```
  claude plugin marketplace add cursor/plugins
  claude plugin install pstack@cursor-plugins
  ```
  Commands are prefixed, e.g. `/pstack:poteto-mode`.
- **Cursor:** `/add-plugin pstack`.
- **Anything else** (Codex, OpenCode, Hermes, Devin, …): there's no official package. Work out how your harness can use skills from the local copy, then tell me what you did so it can be written down here. Community ports exist for some harnesses but aren't vetted. Name the one you'd use and ask before installing it.

## giggle-stack

**Source of truth:** https://github.com/nessamurmur/giggle-stack

Thin overlay on pstack. `/giggle-mode` follows pstack's `poteto-mode` and adds one principle, Usefulness. Official pstack and cursor-team-kit stay installed. The giggle-stack repo does not copy pstack's principles, playbooks, or other skills.

giggle-stack needs the official `pstack` plugin and `cursor-team-kit`. cursor-team-kit holds `/deslop`, which poteto-mode runs before a commit.

**Cursor.** Install both from the Cursor marketplace and leave them installed:

```text
/add-plugin pstack
/add-plugin cursor-team-kit
```

Import the giggle-stack repo as a Team Marketplace on Cursor Teams or Enterprise. `bootstrap.sh` can't do this step. The steps are in the [giggle-stack README](https://github.com/nessamurmur/giggle-stack#install).

**Local copy (any other harness).** `bootstrap.sh` keeps a read-only shallow sparse clone at `~/.local/share/cursor-plugins/giggle-stack`, inside the pstack copy. The skill is at `~/.local/share/cursor-plugins/giggle-stack/giggle-stack/skills/giggle-mode/SKILL.md`. It finds the `setup-pstack` skill in the pstack copy and reads `../poteto-mode/SKILL.md` from there. The giggle-stack repo ships no Claude Code plugin. If the copy is missing, any agent can make it.

The pstack copy must exist first. Its clone needs `~/.local/share/cursor-plugins` to be missing or empty, so making the giggle-stack copy first makes the pstack clone and `bootstrap.sh` fail.

1. If `~/.local/share/cursor-plugins/pstack` is missing, run the two commands in the pstack section above.
2. Make the giggle-stack copy:

```sh
git clone --depth 1 --filter=blob:none --sparse https://github.com/nessamurmur/giggle-stack ~/.local/share/cursor-plugins/giggle-stack
git -C ~/.local/share/cursor-plugins/giggle-stack sparse-checkout set giggle-stack
```

## Entering giggle-mode

In a harness with slash commands I'll type `/giggle-mode`. If your harness has no slash commands, read `giggle-stack/skills/giggle-mode/SKILL.md` from the local copy and follow it.
