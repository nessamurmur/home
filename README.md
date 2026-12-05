# home

My cross-machine home base for AI coding agents: shared context, plugins and setup that every agent on every machine should have. I'm learning in the open, so it's public.

## What I'm working on

_Last updated: December 2026_

**This repo.** I'm working out how to give every agent I use the same context, principles and tools on every machine I use, without one giant prompt.

**[Daggerheart Demiplane Importer](https://github.com/nessamurmur/daggerheart-demiplane-importer).** A Foundry VTT module that imports Demiplane PDFs into the Daggerheart system. I'm getting the open PRs proven out and merged. Alongside that, I'm working with a tech-lead bot to set up an environment where agents can verify changes end to end.

**[Nimble](https://github.com/Nimble-Co/FoundryVTT-Nimble).** A tabletop RPG I'm invested in. I'm picking up about one ticket a week on its Foundry system, working hands-on with an agent.

**[Grow Assist](https://github.com/nessamurmur/grow_assist).** Reviving an early LangChain experiment as a production web app that helps home growers tune indoor grow environments from their sensor data. CSV upload is live; accessibility and contrast checks run in CI.

**[My digital garden](https://blog.nessajane.tech).** Where I share ideas and learn in the open. It also has a short-post feed, Asides, so I can post here instead of on social media. The source is on [GitLab](https://gitlab.com/nessamurmur/nopainnojane.gitlab.io), not GitHub, so changes there are merge requests.

**[giggle-stack](https://github.com/nessamurmur/giggle-stack).** My plugin of agent skills. It includes a skill for writing PR descriptions and one for recording narrated verification videos of a change.

**Next up:** making the click marks in giggle-stack's verification videos stay in sync every time.

**Learning:** how to let agents work more on their own while still proving their work, through verification skills, layered testing, and agents that show their evidence to the humans checking them.

The wider version is on my [/now page](https://blog.nessajane.tech/now/now/).

## Setup

```sh
git clone https://github.com/nessamurmur/home ~/code/home && ~/code/home/bootstrap.sh
```

- [`global/AGENTS.md`](global/AGENTS.md): how I work. Linked into Claude Code (`~/.claude/CLAUDE.md`), Codex (`~/.codex/AGENTS.md`) and OpenCode (`~/.config/opencode/AGENTS.md`). Hermes has no global instructions file, so it only sees project `AGENTS.md` files. Cursor keeps its user rules in its settings.
- [`global/pstack.md`](global/pstack.md): how any agent finds and installs [pstack](https://github.com/cursor/plugins/tree/main/pstack) and [giggle-stack](https://github.com/nessamurmur/giggle-stack).
- [`bootstrap.sh`](bootstrap.sh): links the context file, sets the global pre-push leak check, keeps local pstack and giggle-stack copies, and installs pstack for Claude Code. Safe to re-run. [`docs/pre-push-leak-check.md`](docs/pre-push-leak-check.md) is the setup guide.
- Machines I sit at also get my [dotfiles](https://github.com/nessamurmur/dotfiles).
