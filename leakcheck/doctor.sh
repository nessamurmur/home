#!/usr/bin/env bash
# Warn when a repository sets core.hooksPath itself. Git runs that directory
# instead of the global leakcheck hooks, so the scan never starts.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
hooks="$(cd "$root/hooks" && pwd)"
fail=0

check_repo() {
  local repo=$1 local_path resolved
  [[ -e "$repo/.git" ]] || return 0
  if ! local_path=$(git -C "$repo" config --local --get core.hooksPath 2>/dev/null); then
    return 0
  fi
  resolved=$local_path
  if [[ -n "$resolved" && "$resolved" != /* ]]; then
    resolved="$repo/$resolved"
  fi
  if [[ -n "$resolved" && -d "$resolved" ]]; then
    resolved=$(cd "$resolved" && pwd)
  fi
  if [[ "$resolved" != "$hooks" ]]; then
    printf 'leak check: local hooks path hides the scan: %s\n' "$repo"
    fail=1
  fi
}

search_dir() {
  local dir=$1 gitdir repo
  [[ -d "$dir" ]] || return 0
  while IFS= read -r gitdir; do
    repo=$(dirname "$gitdir")
    check_repo "$repo"
  done < <(find "$dir" -name .git -prune -print)
}

if [[ $# -gt 0 ]]; then
  for dir in "$@"; do
    search_dir "$dir"
  done
else
  for dir in "$HOME/src" "$HOME/code" "$HOME/projects" "$HOME/work" "$HOME/dev"; do
    search_dir "$dir"
  done
fi

exit "$fail"
