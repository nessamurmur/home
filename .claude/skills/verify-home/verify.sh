#!/usr/bin/env bash
# Layer-1 (deterministic) fact checks for the home repo. Usage: verify.sh [doctor|links|pstack|docs|all]
# Evidence goes to $VERIFY_HOME_OUT, default ~/.local/state/verify-home/<timestamp>. Exit code = number of FAILs.
set -uo pipefail

repo="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)"
out="${VERIFY_HOME_OUT:-${XDG_STATE_HOME:-$HOME/.local/state}/verify-home/$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$out"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT # cleanup: only the throwaway homes this run made; $out survives
fails=0

pass() { echo "PASS  $*" | tee -a "$out/summary.txt"; }
fail() { echo "FAIL  $*" | tee -a "$out/summary.txt"; fails=$((fails + 1)); }
note() { echo "NOTE  $*" | tee -a "$out/summary.txt"; }

# bootstrap writes core.hooksPath with git config --global. Point that write at
# the throwaway home so an inherited XDG git config is left alone.
invoke_bootstrap() {
  local home=$1
  shift
  HOME="$home" GIT_CONFIG_GLOBAL="$home/.gitconfig" XDG_CONFIG_HOME="$home/xdg" "$repo/bootstrap.sh" "$@"
}

doctor() {
  echo "== doctor" | tee -a "$out/summary.txt"
  note "repo $repo @ $(git -C "$repo" rev-parse --short HEAD) ($(git -C "$repo" status --porcelain | wc -l) uncommitted paths)"
  note "evidence $out"
  for t in bash git curl mktemp readlink; do
    command -v "$t" >/dev/null && pass "doctor: $t on PATH" || fail "doctor: $t missing"
  done
  [[ -x "$repo/bootstrap.sh" ]] && pass "doctor: bootstrap.sh executable" || fail "doctor: bootstrap.sh not executable"
  local empty_home="$scratch/home-doctor"
  mkdir -p "$empty_home"
  if HOME="$empty_home" "$repo/leakcheck/doctor.sh" >"$out/doctor-hooks.txt" 2>&1; then
    pass "doctor: leak check doctor is clean in an empty home"
  else
    fail "doctor: leak check doctor failed in an empty home"
  fi
  if PATH=/usr/bin:/bin command -v claude >/dev/null; then
    note "doctor: claude is on /usr/bin:/bin, so 'pstack' would also run 'claude plugin' commands (in the throwaway HOME)"
  else
    pass "doctor: claude hidden under PATH=/usr/bin:/bin"
  fi
}

# Claim (README, bootstrap.sh): links global/AGENTS.md into Claude Code, Codex and OpenCode;
# backs up an existing file; safe to re-run.
links() {
  echo "== links" | tee -a "$out/summary.txt"
  local h="$scratch/home-links" src="$repo/global/AGENTS.md" t
  local outside="$scratch/outside-xdg"
  mkdir -p "$h/.codex" "$outside/git"
  echo "pre-existing user file" >"$h/.codex/AGENTS.md"
  printf '[core]\n\thooksPath = /sentinel/hooks\n' >"$outside/git/config"
  cp "$outside/git/config" "$outside/git/config.before"
  # The inherited XDG config is the caller's. invoke_bootstrap must not write it.
  XDG_CONFIG_HOME="$outside" invoke_bootstrap "$h" --no-plugins >"$out/links-run1.txt" 2>&1 \
    && pass "links: first run exit 0" || fail "links: first run exit $? (see links-run1.txt)"
  if cmp -s "$outside/git/config.before" "$outside/git/config"; then
    pass "links: caller git config unchanged"
  else
    fail "links: caller git config changed"
  fi
  for t in .claude/CLAUDE.md .codex/AGENTS.md .config/opencode/AGENTS.md; do
    [[ "$(readlink "$h/$t")" == "$src" ]] && pass "links: ~/$t -> global/AGENTS.md" \
      || fail "links: ~/$t is '$(readlink "$h/$t")', want $src"
  done
  local bak=("$h"/.codex/AGENTS.md.bak.*)
  [[ -f "${bak[0]}" ]] && grep -q "pre-existing user file" "${bak[0]}" \
    && pass "links: existing ~/.codex/AGENTS.md backed up with its content" || fail "links: no backup of existing file"
  invoke_bootstrap "$h" --no-plugins >"$out/links-run2.txt" 2>&1 \
    && pass "links: second run exit 0" || fail "links: second run exit $?"
  if grep -qv '^ok ' "$out/links-run2.txt"; then fail "links: second run changed something (see links-run2.txt)"
  else pass "links: second run printed only 'ok' lines (idempotent)"; fi
  local hp
  hp=$(git config --file "$h/.gitconfig" --get core.hooksPath || true)
  [[ "$hp" == "$repo/leakcheck/hooks" ]] && pass "links: core.hooksPath is leakcheck/hooks" \
    || fail "links: core.hooksPath is '$hp'"
  [[ -x "$repo/leakcheck/hooks/pre-push" ]] && pass "links: pre-push hook is executable" \
    || fail "links: pre-push hook is not executable"
  (cd "$h" && find . -mindepth 1 -printf '%p %l\n' | sort) >"$out/links-home-tree.txt"
}

# Claim (README, global/pstack.md): bootstrap keeps a sparse read-only pstack copy at
# ~/.local/share/cursor-plugins/pstack with skills at skills/<name>/SKILL.md; re-runs update it.
pstack() {
  echo "== pstack (network: clones github.com/cursor/plugins)" | tee -a "$out/summary.txt"
  local h="$scratch/home-pstack" share
  share="$h/.local/share/cursor-plugins"
  PATH=/usr/bin:/bin invoke_bootstrap "$h" >"$out/pstack-run1.txt" 2>&1 \
    && pass "pstack: first run exit 0" || fail "pstack: first run exit $? (see pstack-run1.txt)"
  grep -q "^cloned  $share" "$out/pstack-run1.txt" && pass "pstack: reported clone" || fail "pstack: no 'cloned' line"
  [[ "$(git -C "$share" sparse-checkout list 2>/dev/null)" == "pstack" ]] \
    && pass "pstack: sparse checkout is exactly 'pstack'" || fail "pstack: sparse checkout is not 'pstack'"
  local n
  n=$(find "$share/pstack/skills" -mindepth 2 -maxdepth 2 -name SKILL.md 2>/dev/null | wc -l)
  ((n > 0)) && pass "pstack: $n skills at pstack/skills/<name>/SKILL.md" || fail "pstack: no skills/<name>/SKILL.md found"
  [[ -f "$share/pstack/skills/poteto-mode/SKILL.md" ]] && pass "pstack: poteto-mode skill present" \
    || fail "pstack: skills/poteto-mode/SKILL.md missing (global/pstack.md points there)"
  ls "$share/pstack/skills" >"$out/pstack-skills.txt" 2>&1
  PATH=/usr/bin:/bin invoke_bootstrap "$h" >"$out/pstack-run2.txt" 2>&1 \
    && pass "pstack: second run exit 0" || fail "pstack: second run exit $?"
  grep -q "^updated $share" "$out/pstack-run2.txt" && pass "pstack: second run updated in place" \
    || fail "pstack: second run did not report 'updated'"
  [[ -x "$h/.local/share/leakcheck/gitleaks" ]] && pass "pstack: pinned scanner installed" \
    || fail "pstack: pinned scanner missing"
  [[ "$("$h/.local/share/leakcheck/gitleaks" version 2>/dev/null || true)" == "8.30.1" ]] \
    && pass "pstack: scanner version is 8.30.1" || fail "pstack: scanner version is not 8.30.1"
  grep -q "^ok      gitleaks" "$out/pstack-run2.txt" && pass "pstack: second run left the scanner in place" \
    || fail "pstack: second run did not report 'ok      gitleaks'"
}

# Claims in the docs themselves: every markdown link resolves, and "What I'm working on" is current.
docs() {
  echo "== docs (network: fetches every http link)" | tee -a "$out/summary.txt"
  local f link target code
  for f in README.md AGENTS.md global/*.md; do
    grep -oE '\]\([^)]+\)' "$repo/$f" | sed -E 's/^\]\(|\)$//g' | while read -r link; do
      if [[ "$link" =~ ^https?:// ]]; then
        code=$(curl -sSL -o /dev/null -w '%{http_code}' --max-time 20 "$link" 2>/dev/null)
        echo "$f $link $code" >>"$out/docs-links.txt"
        [[ "$code" =~ ^[23] ]] && pass "docs: $f -> $link ($code)" || fail "docs: $f -> $link ($code)"
      else
        target="${link%%#*}"
        echo "$f $link local" >>"$out/docs-links.txt"
        [[ -e "$repo/$(dirname "$f")/$target" ]] && pass "docs: $f -> $target exists" || fail "docs: $f -> $target missing"
      fi
    done
  done
  # fails inside the pipe-subshell don't reach $fails; recount from the summary at the end.
  local stamp then now age
  stamp=$(grep -oE '_Last updated: [A-Za-z]+ [0-9]{4}_' "$repo/README.md" | sed -E 's/_Last updated: |_//g')
  if [[ -z "$stamp" ]]; then fail "docs: README has no '_Last updated: <Month> <YYYY>_' line"; return; fi
  then=$(date -d "1 $stamp" +%Y%m 2>/dev/null) || { fail "docs: can't parse Last updated '$stamp'"; return; }
  now=$(date +%Y%m)
  age=$(( (10#${now:0:4} * 12 + 10#${now:4:2}) - (10#${then:0:4} * 12 + 10#${then:4:2}) ))
  if ((age < 0)); then fail "docs: Last updated '$stamp' is in the future"
  elif ((age > 3)); then fail "docs: Last updated '$stamp' is $age months old (limit 3)"
  else pass "docs: Last updated '$stamp' is $age months old"; fi
}

case "${1:-all}" in
  doctor) doctor ;;
  links) doctor; links ;;
  pstack) doctor; pstack ;;
  docs) doctor; docs ;;
  all) doctor; links; pstack; docs ;;
  *) echo "usage: $0 [doctor|links|pstack|docs|all]" >&2; exit 2 ;;
esac

fails=$(grep -c '^FAIL' "$out/summary.txt")
echo "== $fails FAIL(s). Evidence: $out" | tee -a "$out/summary.txt"
exit "$fails"
