# home repo

Cross-machine setup and context for every AI agent nessamurmur works with. **This repo is public.** Before you add anything, ask: would I post this publicly? No secrets, emails, hostnames, IPs, tokens or private project details.

- `global/AGENTS.md`: the context every agent loads in every project. `bootstrap.sh` links it into each harness. Keep it short; every line costs context in every session.
- `README.md`: "What I'm working on" is the single place for current focus. When focus changes, update it and its _Last updated_ date. Don't duplicate status into `global/AGENTS.md`.
- `bootstrap.sh`: idempotent machine setup for agents. Safe on headless servers. Personal terminal setup stays in [dotfiles](https://github.com/nessamurmur/dotfiles).
- Checkout path: `~/code/home` on most machines. When Orca orchestrates agents, the checkout is `~/orca/projects/home`. `bootstrap.sh` finds the repo from its own location, so it works from either path.

Verify changes with the `verify-home` skill at `.claude/skills/verify-home/` (plain markdown plus one script, so any agent can use it). It runs `bootstrap.sh` in throwaway homes and checks the docs' factual claims:

```sh
.claude/skills/verify-home/verify.sh   # exit code = number of failed claims; evidence in ~/.local/state/verify-home/
```
