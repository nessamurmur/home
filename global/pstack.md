# Getting pstack

**Source of truth:** https://github.com/cursor/plugins/tree/main/pstack (MIT, by Lauren Tan).

**Local copy:** `bootstrap.sh` keeps a read-only copy at `~/.local/share/cursor-plugins/pstack`. Each skill is a plain-markdown file at `skills/<name>/SKILL.md`. If the copy is missing, any agent can make it:

```sh
git clone --depth 1 --filter=blob:none --sparse https://github.com/cursor/plugins ~/.local/share/cursor-plugins
git -C ~/.local/share/cursor-plugins sparse-checkout set pstack
```

## By harness

- **Claude Code** (`bootstrap.sh` does this):
  ```
  claude plugin marketplace add cursor/plugins
  claude plugin install pstack@cursor-plugins
  ```
  Commands are prefixed, e.g. `/pstack:poteto-mode`.
- **Cursor:** `/add-plugin pstack`.
- **Anything else** (Codex, OpenCode, Hermes, Devin, …): there's no official package. Work out how your harness can use skills from the local copy, then tell me what you did so it can be written down here. Community ports exist for some harnesses but aren't vetted. Name the one you'd use and ask before installing it.

## Entering poteto-mode

`poteto-mode` only starts when a person invokes it, so in a harness with slash commands I'll type it. If your harness can't run it as a command, read `skills/poteto-mode/SKILL.md` from the local copy and follow it. It lists the other skills it uses by relative path.
