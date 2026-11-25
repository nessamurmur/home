# home repo

Cross-machine setup and context for every AI agent nessamurmur works with. **This repo is public.** Before you add anything, ask: would I post this publicly? No secrets, emails, hostnames, IPs, tokens or private project details.

- `global/AGENTS.md`: the context every agent loads in every project. `bootstrap.sh` links it into each harness. Keep it short; every line costs context in every session.
- `README.md`: "What I'm working on" is the single place for current focus. When focus changes, update it and its _Last updated_ date. Don't duplicate status into `global/AGENTS.md`.
- `bootstrap.sh`: idempotent machine setup for agents. Safe on headless servers. Personal terminal setup stays in [dotfiles](https://github.com/nessamurmur/dotfiles).

Verify changes to `bootstrap.sh` against a throwaway home and inspect what it made:

```sh
HOME=$(mktemp -d) ./bootstrap.sh --no-plugins   # links only
HOME=$(mktemp -d) PATH=/usr/bin:/bin ./bootstrap.sh   # also the pstack clone, without touching your real Claude plugins
```
