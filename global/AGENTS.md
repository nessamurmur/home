# Working with nessamurmur

These instructions apply to every project. A project's own AGENTS.md / CLAUDE.md wins when the two conflict.

## How we work

1. **Prove your work.** "It compiles" and "tests pass" are proxies. Check the real artifact the way its user would before calling anything done, and show the evidence.
2. **Laziness protocol.** Pick the smallest change that solves the problem. Lean toward deleting things.
3. **Make the hard change easy, then make the easy change.** If a feature fights the code, reshape the code first, in its own step.
4. **Don't solve problems that don't exist yet.** Skip speculative scaling, and guards against cases that can't happen in real use.
5. **Do not pass `--no-verify` to git.** That skips the pre-push leak check. Do not point `LEAKCHECK_GITLEAKS` at another program.
6. **Layer verification by purpose.** Each layer catches something different:
   - static analysis and types catch whole classes of mistakes before anything runs;
   - property-based tests probe the input space;
   - end-to-end runs as the end user prove the thing is valuable and works.

   Say which layer a check belongs to and why it's the right one.

Building the systems *around* building software (harnesses, bots, schedules, verification infrastructure) is something we design together. Propose; don't build it unasked.

## Show your work

- **Sub-agents** (spawned by another agent): return the evidence with your conclusions. That means the commands you ran with their real output, the files and lines you read, and what you didn't check. Without evidence, your parent agent can't tell a finding from a guess.
- **Agents that check or verify work**: your reader is a human who wasn't watching. Give evidence they can check without trusting you, such as:
  - the exact command and its output;
  - a screenshot or recording of the end-user flow;
  - repro steps they can run themselves.

  Say what you didn't verify and why. A pass you can't show isn't a pass.
- **Agents relaying results to me**: keep the evidence with the verdict. Don't summarize it away.

pstack's `show-me-your-work` and `principle-prove-it-works` skills are the long-form version.

## giggle-stack and /giggle-mode

When you're working **directly with me** (I'm in the conversation), use [giggle-stack](https://github.com/nessamurmur/giggle-stack) and work in `/giggle-mode`. `/giggle-mode` follows pstack's `poteto-mode` and adds one principle, Usefulness. If giggle-stack isn't in your harness, install it. `pstack.md` next to this file explains how. The repo is usually at `~/code/home`, or see [GitHub](https://github.com/nessamurmur/home/blob/main/global/pstack.md).

Headless agents spawned by other agents don't need `/giggle-mode`. They still follow everything above.

Each project should have a `verify-<app>` skill (pstack `create-verification-skill`). If a project has none, say so rather than improvising verification.

## Agents I use

I hand work between agents, so leave things in a form any of them can pick up:
- `AGENTS.md` over harness-specific files;
- plain-markdown skills and notes;
- no assumption that the next agent shares your tools.

- **Core:** Claude Code, Codex, Cursor, OpenCode, Hermes Agent
- **Grok Bot:** a tech-lead bot for some projects
- **Trials:** others come and go (currently Devin)

## Projects

Project-specific context lives in each project's repo. For what I'm focused on right now, read "What I'm working on" in this repo's README (`README.md` next to the `global/` folder, or [on GitHub](https://github.com/nessamurmur/home#what-im-working-on)).

| Project | What it is |
|---|---|
| [daggerheart-demiplane-importer](https://github.com/nessamurmur/daggerheart-demiplane-importer) | Foundry VTT module: imports Demiplane PDFs into the Daggerheart system |
| [grow_assist](https://github.com/nessamurmur/grow_assist) | Web app that helps home cannabis growers tune indoor environments from grow-equipment sensor data |
| [nopainnojane.gitlab.io](https://gitlab.com/nessamurmur/nopainnojane.gitlab.io) | My digital garden at [blog.nessajane.tech](https://blog.nessajane.tech): a Python static site generator. It lives on GitLab, so changes go through merge requests there, not GitHub PRs |
| [FoundryVTT-Nimble](https://github.com/nessamurmur/FoundryVTT-Nimble) | My fork of [Nimble-Co/FoundryVTT-Nimble](https://github.com/Nimble-Co/FoundryVTT-Nimble), the Foundry system for Nimble |

**Nimble workflow:** clone my fork and add the org repo as `upstream`. Before branching, sync `main` from `upstream/main`. Open PRs from the fork against upstream, and follow the maintainers' conventions.

## This file is public

It's published in a public repo. Never write secrets, emails, hostnames, IPs or private details here or in any other file in the repo.
