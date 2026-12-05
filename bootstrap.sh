#!/usr/bin/env bash
# Idempotent agent setup. Run from the checkout you intend to keep (not a temporary worktree):
# the links point back into it.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
plugins=1
[[ "${1-}" == "--no-plugins" ]] && plugins=0

link() { # link <source in repo> <target>
  local src="$repo/$1" dst="$2"
  mkdir -p "$(dirname "$dst")"
  if [[ -L "$dst" && "$(readlink "$dst")" == "$src" ]]; then
    echo "ok      $dst"; return
  fi
  if [[ -e "$dst" || -L "$dst" ]]; then
    mv "$dst" "$dst.bak.$(date +%s)"; echo "backup  $dst"
  fi
  ln -s "$src" "$dst"; echo "linked  $dst -> $src"
}

link global/AGENTS.md "$HOME/.claude/CLAUDE.md"
link global/AGENTS.md "$HOME/.codex/AGENTS.md"
link global/AGENTS.md "$HOME/.config/opencode/AGENTS.md"
# Hermes has no global instructions file (SOUL.md is persona only); it reads project AGENTS.md.

hook_dir="$repo/leakcheck/hooks"
current=$(git config --global --get core.hooksPath || true)
if [[ "$current" == "$hook_dir" ]]; then
  echo "ok      core.hooksPath"
else
  if [[ -n "$current" ]]; then
    mkdir -p "$HOME/.config/leakcheck"
    printf '%s\n' "$current" >"$HOME/.config/leakcheck/hooksPath.bak"
    echo "backup  core.hooksPath"
  fi
  git config --global core.hooksPath "$hook_dir"
  echo "set     core.hooksPath"
fi

if (( plugins )); then
  "$repo/leakcheck/install-gitleaks.sh"
  # Shared read-only pstack copy that any harness can read skills from (see global/pstack.md).
  share="$HOME/.local/share/cursor-plugins"
  if [[ -d "$share/.git" ]]; then
    git -C "$share" pull --quiet --ff-only && echo "updated $share"
  else
    git clone --quiet --depth 1 --filter=blob:none --sparse https://github.com/cursor/plugins "$share"
    git -C "$share" sparse-checkout set pstack
    echo "cloned  $share"
  fi
  giggle="$share/giggle-stack"
  if [[ -d "$giggle/.git" ]]; then
    git -C "$giggle" pull --quiet --ff-only && echo "updated $giggle"
  else
    git clone --quiet --depth 1 --filter=blob:none --sparse https://github.com/nessamurmur/giggle-stack "$giggle"
    git -C "$giggle" sparse-checkout set giggle-stack
    echo "cloned  $giggle"
  fi
fi

"$repo/leakcheck/doctor.sh" || true

if (( plugins )) && command -v claude >/dev/null; then
  claude plugin marketplace list 2>/dev/null | grep -q cursor-plugins \
    || claude plugin marketplace add cursor/plugins
  claude plugin list 2>/dev/null | grep -q 'pstack@cursor-plugins' \
    || claude plugin install pstack@cursor-plugins
fi
