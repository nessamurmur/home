# Doc facts

An agent reading `README.md`, `AGENTS.md` or anything in `global/` can follow every link it is given, and "What I'm working on" reflects current focus, as `AGENTS.md` requires.

## Sub-features

- `docs-local-links` makes every relative markdown link resolve to a file, relative to the linking file.
- `docs-http-links` makes every http(s) markdown link return 2xx or 3xx after redirects.
- `docs-fresh` keeps README's `_Last updated: <Month> <YYYY>_` line between 0 and 3 months old.

## How to get to it (user POV)

- Read the docs on GitHub or in the checkout and follow a link.
- An agent loads `global/AGENTS.md` (through bootstrap's links) and follows its pointers.

## Driving it with verify.sh

Preconditions:

- `verify.sh doctor` passes.
- Network access.

- **Links.** Run `.claude/skills/verify-home/verify.sh docs`. Every `](...)` target in `README.md`, `AGENTS.md` and `global/*.md` is either `test -e`'d or fetched with `curl -sSL`. You should see one `PASS  docs: <file> -> <link> (...)` line per link.
- **Freshness.** It parses README's _Last updated_ line and compares it with today's month. You should see `PASS  docs: Last updated '<Month YYYY>' is <n> months old`.
- **Proof.** Look in the evidence dir at `docs-links.txt`, which has every link with its HTTP code or `local`.

## Gotchas

- `CLAUDE.md` is a symlink to `AGENTS.md`, so it isn't scanned twice.
- `global/AGENTS.md` links to `github.com/nessamurmur/home/blob/main/...`. That checks **published `main`**, not your branch, so a new file linked that way fails until it is merged.
- The 3-month freshness limit is a chosen policy, not something written in the docs. Change it in `verify.sh` if focus updates should be more or less frequent.
- **Unchecked:**
  - Backticked paths such as `` `~/.codex/AGENTS.md` `` or `` `skills/<name>/SKILL.md` ``. They are relative to different roots (home, the pstack copy), so a simple existence check would misfire.
  - Whether README's focus text is *true*. That needs judgment.
