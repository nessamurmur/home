#!/usr/bin/env bash
# Layer-1 (deterministic) fact checks for the home repo. Usage: verify.sh [doctor|links|pstack|giggle|docs|order-env|all]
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

# Git for a throwaway home. Skip the caller's config, URL rewrites, and locale.
isolated() { # isolated <home> <command...>
  local home="$1"
  shift
  HOME="$home" PATH=/usr/bin:/bin LC_ALL=C LANG=C \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1 \
    GIT_CONFIG_COUNT=0 XDG_CONFIG_HOME="$home/.config" \
    "$@"
}

doctor() {
  echo "== doctor" | tee -a "$out/summary.txt"
  note "repo $repo @ $(git -C "$repo" rev-parse --short HEAD) ($(git -C "$repo" status --porcelain | wc -l) uncommitted paths)"
  note "evidence $out"
  for t in bash git curl mktemp readlink; do
    command -v "$t" >/dev/null && pass "doctor: $t on PATH" || fail "doctor: $t missing"
  done
  [[ -x "$repo/bootstrap.sh" ]] && pass "doctor: bootstrap.sh executable" || fail "doctor: bootstrap.sh not executable"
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
  mkdir -p "$h/.codex" && echo "pre-existing user file" >"$h/.codex/AGENTS.md"
  HOME="$h" "$repo/bootstrap.sh" --no-plugins >"$out/links-run1.txt" 2>&1 \
    && pass "links: first run exit 0" || fail "links: first run exit $? (see links-run1.txt)"
  for t in .claude/CLAUDE.md .codex/AGENTS.md .config/opencode/AGENTS.md; do
    [[ "$(readlink "$h/$t")" == "$src" ]] && pass "links: ~/$t -> global/AGENTS.md" \
      || fail "links: ~/$t is '$(readlink "$h/$t")', want $src"
  done
  local bak=("$h"/.codex/AGENTS.md.bak.*)
  [[ -f "${bak[0]}" ]] && grep -q "pre-existing user file" "${bak[0]}" \
    && pass "links: existing ~/.codex/AGENTS.md backed up with its content" || fail "links: no backup of existing file"
  HOME="$h" "$repo/bootstrap.sh" --no-plugins >"$out/links-run2.txt" 2>&1 \
    && pass "links: second run exit 0" || fail "links: second run exit $?"
  if grep -qv '^ok ' "$out/links-run2.txt"; then fail "links: second run changed something (see links-run2.txt)"
  else pass "links: second run printed only 'ok' lines (idempotent)"; fi
  (cd "$h" && find . -mindepth 1 -printf '%p %l\n' | sort) >"$out/links-home-tree.txt"
}

# Claim (README, global/pstack.md): bootstrap keeps a sparse read-only pstack copy at
# ~/.local/share/cursor-plugins/pstack with skills at skills/<name>/SKILL.md; re-runs update it.
pstack() {
  echo "== pstack (network: clones github.com/cursor/plugins)" | tee -a "$out/summary.txt"
  local h="$scratch/home-pstack" share
  share="$h/.local/share/cursor-plugins"
  HOME="$h" PATH=/usr/bin:/bin "$repo/bootstrap.sh" >"$out/pstack-run1.txt" 2>&1 \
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
  HOME="$h" PATH=/usr/bin:/bin "$repo/bootstrap.sh" >"$out/pstack-run2.txt" 2>&1 \
    && pass "pstack: second run exit 0" || fail "pstack: second run exit $?"
  grep -q "^updated $share" "$out/pstack-run2.txt" && pass "pstack: second run updated in place" \
    || fail "pstack: second run did not report 'updated'"
}

# Claim (README, global/pstack.md): bootstrap keeps a sparse giggle-stack clone at
# ~/.local/share/cursor-plugins/giggle-stack, inside the pstack checkout, and only after
# that checkout exists. Re-runs update it. Creating it first makes the pstack clone fail.
giggle() {
  echo "== giggle (network: clones github.com/cursor/plugins and github.com/nessamurmur/giggle-stack)" | tee -a "$out/summary.txt"
  local h="$scratch/giggle-home" share giggle p_line g_line
  share="$h/.local/share/cursor-plugins"
  giggle="$share/giggle-stack"
  p_line=$(grep -n 'https://github.com/cursor/plugins ' "$repo/bootstrap.sh" | head -1 | cut -d: -f1)
  g_line=$(grep -n 'https://github.com/nessamurmur/giggle-stack ' "$repo/bootstrap.sh" | head -1 | cut -d: -f1)
  if [[ -n "$p_line" && -n "$g_line" && "$p_line" -lt "$g_line" ]]; then
    pass "giggle: bootstrap clones pstack before giggle-stack"
  else
    fail "giggle: bootstrap clones giggle-stack before pstack (pstack line ${p_line:-missing}, giggle line ${g_line:-missing})"
  fi
  HOME="$h" PATH=/usr/bin:/bin "$repo/bootstrap.sh" >"$out/giggle-run1.txt" 2>&1 \
    && pass "giggle: first run exit 0" || fail "giggle: first run exit $? (see giggle-run1.txt)"
  grep -q "^cloned  $giggle" "$out/giggle-run1.txt" && pass "giggle: reported clone" || fail "giggle: no 'cloned' line"
  [[ "$(git -C "$giggle" sparse-checkout list 2>/dev/null)" == "giggle-stack" ]] \
    && pass "giggle: sparse checkout is exactly 'giggle-stack'" || fail "giggle: sparse checkout is not 'giggle-stack'"
  [[ -f "$giggle/giggle-stack/skills/giggle-mode/SKILL.md" ]] \
    && pass "giggle: giggle-stack/skills/giggle-mode/SKILL.md present" \
    || fail "giggle: giggle-stack/skills/giggle-mode/SKILL.md missing"
  if [[ -d "$share/.git" && -d "$share/pstack" && -d "$giggle/.git" ]]; then
    pass "giggle: pstack copy is present with the giggle-stack copy"
  else
    fail "giggle: pstack copy is not present with the giggle-stack copy"
  fi
  local second=0
  HOME="$h" PATH=/usr/bin:/bin "$repo/bootstrap.sh" >"$out/giggle-run2.txt" 2>&1 || second=$?
  if [[ "$second" -eq 0 ]]; then
    pass "giggle: second run exit 0"
  else
    fail "giggle: second run exit $second (see giggle-run2.txt)"
  fi
  if [[ "$second" -eq 0 ]] && grep -q "^updated $giggle" "$out/giggle-run2.txt"; then
    pass "giggle: second run updated in place"
  else
    fail "giggle: second run did not update in place"
  fi

  # Wrong order: the giggle-stack clone exists and the pstack checkout does not.
  local bad="$scratch/giggle-order-home" bad_share bad_giggle
  bad_share="$bad/.local/share/cursor-plugins"
  bad_giggle="$bad_share/giggle-stack"
  mkdir -p "$bad_share"
  if ! isolated "$bad" git clone --quiet --depth 1 --filter=blob:none --sparse https://github.com/nessamurmur/giggle-stack "$bad_giggle" >"$out/giggle-order-seed.txt" 2>&1 \
    || ! isolated "$bad" git -C "$bad_giggle" sparse-checkout set giggle-stack >>"$out/giggle-order-seed.txt" 2>&1; then
    fail "giggle: could not seed a giggle-stack copy before pstack (see giggle-order-seed.txt)"
    return
  fi
  if isolated "$bad" "$repo/bootstrap.sh" >"$out/giggle-order.txt" 2>&1; then
    fail "giggle: wrong order (giggle-stack before pstack) was accepted"
  elif grep -q 'already exists and is not an empty directory' "$out/giggle-order.txt"; then
    pass "giggle: wrong order (giggle-stack before pstack) makes bootstrap fail"
  else
    fail "giggle: wrong order failed without the existing-directory clone error (see giggle-order.txt)"
  fi
  if [[ -d "$bad_share/.git" ]]; then
    fail "giggle: pstack copy was created after giggle-stack"
  else
    pass "giggle: pstack copy stays absent when giggle-stack is created first"
  fi
}

# The order fixture ignores a caller's gitconfig and locale.
order-env() {
  echo "== order-env" | tee -a "$out/summary.txt"
  local hostile="$scratch/order-env-home" evidence="$scratch/order-env-evidence"
  mkdir -p "$hostile"
  git config --file "$hostile/.gitconfig" url."ssh://git@github.invalid/".insteadOf "https://github.com/"
  if HOME="$hostile" LC_ALL=fr_FR.UTF-8 VERIFY_HOME_OUT="$evidence" \
      "$repo/.claude/skills/verify-home/verify.sh" giggle >"$out/order-env.txt" 2>&1; then
    pass "order-env: giggle passes with a hostile gitconfig and LC_ALL=fr_FR.UTF-8"
  else
    fail "order-env: giggle failed with a hostile gitconfig or a non-C locale (see order-env.txt)"
  fi
  if grep -q 'already exists and is not an empty directory' "$evidence/giggle-order.txt" 2>/dev/null; then
    pass "order-env: wrong-order refusal is the C-locale git message"
  else
    fail "order-env: wrong-order log is missing the C-locale git message"
  fi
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
  giggle) doctor; giggle ;;
  docs) doctor; docs ;;
  order-env) doctor; order-env ;;
  all) doctor; links; pstack; giggle; docs; order-env ;;
  *) echo "usage: $0 [doctor|links|pstack|giggle|docs|order-env|all]" >&2; exit 2 ;;
esac

fails=$(grep -c '^FAIL' "$out/summary.txt")
echo "== $fails FAIL(s). Evidence: $out" | tee -a "$out/summary.txt"
exit "$fails"
