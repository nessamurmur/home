#!/usr/bin/env bash
# Layer-1 (deterministic) fact checks for the home repo. Usage: verify.sh [doctor|links|pstack|giggle|docs|order-env|comment-order|update-fail|commands|all]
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
# core.hooksPath is written with git config --global. That file is the throwaway
# home's, because /dev/null cannot be locked.
isolated() { # isolated <home> <command...>
  local home="$1"
  shift
  HOME="$home" PATH=/usr/bin:/bin LC_ALL=C LANG=C \
    GIT_CONFIG_GLOBAL="$home/.gitconfig" GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1 \
    GIT_CONFIG_COUNT=0 XDG_CONFIG_HOME="$home/.config" \
    "$@"
}

# Move a clone one commit behind its tip. Prints that tip. A later pull must return to it.
stale_copy() { # stale_copy <home> <git-dir>
  local home="$1" dir="$2" tip
  isolated "$home" git -C "$dir" fetch --deepen=1 origin >/dev/null 2>&1 || return 1
  tip=$(isolated "$home" git -C "$dir" rev-parse HEAD) || return 1
  isolated "$home" git -C "$dir" reset --hard HEAD~1 >/dev/null 2>&1 || return 1
  printf '%s\n' "$tip"
}

# True when transcript records a clone of $earlier before a clone of $later.
clone_order() { # clone_order <transcript> <earlier-path> <later-path>
  local file="$1" earlier="$2" later="$3" a b
  a=$(grep -n "^cloned  ${earlier}$" "$file" | head -1 | cut -d: -f1)
  b=$(grep -n "^cloned  ${later}$" "$file" | head -1 | cut -d: -f1)
  [[ -n "$a" && -n "$b" && "$a" -lt "$b" ]]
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
  # isolated writes git config inside the throwaway home, so this file stays put.
  XDG_CONFIG_HOME="$outside" isolated "$h" "$repo/bootstrap.sh" --no-plugins >"$out/links-run1.txt" 2>&1 \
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
  isolated "$h" "$repo/bootstrap.sh" --no-plugins >"$out/links-run2.txt" 2>&1 \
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
  isolated "$h" "$repo/bootstrap.sh" >"$out/pstack-run1.txt" 2>&1 \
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
  local tip="" second=0 after=""
  if ! tip=$(stale_copy "$h" "$share"); then
    fail "pstack: could not step the clone back one commit"
    second=1
  else
    isolated "$h" "$repo/bootstrap.sh" >"$out/pstack-run2.txt" 2>&1 || second=$?
  fi
  after=$(isolated "$h" git -C "$share" rev-parse HEAD 2>/dev/null || true)
  if [[ "$second" -eq 0 ]]; then
    pass "pstack: second run exit 0"
  else
    fail "pstack: second run exit $second (see pstack-run2.txt)"
  fi
  if [[ "$second" -eq 0 ]] && grep -q "^updated $share" "$out/pstack-run2.txt" && [[ -n "$tip" && "$after" == "$tip" ]]; then
    pass "pstack: second run updated in place"
  else
    fail "pstack: second run did not update in place"
  fi
  [[ -x "$h/.local/share/leakcheck/gitleaks" ]] && pass "pstack: pinned scanner installed" \
    || fail "pstack: pinned scanner missing"
  [[ "$("$h/.local/share/leakcheck/gitleaks" version 2>/dev/null || true)" == "8.30.1" ]] \
    && pass "pstack: scanner version is 8.30.1" || fail "pstack: scanner version is not 8.30.1"
  grep -q "^ok      gitleaks" "$out/pstack-run2.txt" && pass "pstack: second run left the scanner in place" \
    || fail "pstack: second run did not report 'ok      gitleaks'"
}

# Claim (README, global/pstack.md): bootstrap keeps a sparse giggle-stack clone at
# ~/.local/share/cursor-plugins/giggle-stack, inside the pstack checkout, and only after
# that checkout exists. Re-runs update it. Creating it first makes the pstack clone fail.
giggle() {
  echo "== giggle (network: clones github.com/cursor/plugins and github.com/nessamurmur/giggle-stack)" | tee -a "$out/summary.txt"
  local h="$scratch/giggle-home" share giggle
  share="$h/.local/share/cursor-plugins"
  giggle="$share/giggle-stack"
  isolated "$h" "$repo/bootstrap.sh" >"$out/giggle-run1.txt" 2>&1 \
    && pass "giggle: first run exit 0" || fail "giggle: first run exit $? (see giggle-run1.txt)"
  if clone_order "$out/giggle-run1.txt" "$share" "$giggle"; then
    pass "giggle: bootstrap clones pstack before giggle-stack"
  else
    fail "giggle: bootstrap did not clone pstack before giggle-stack"
  fi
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
  local tip="" second=0 after=""
  if ! tip=$(stale_copy "$h" "$giggle"); then
    fail "giggle: could not step the clone back one commit"
    second=1
  else
    isolated "$h" "$repo/bootstrap.sh" >"$out/giggle-run2.txt" 2>&1 || second=$?
  fi
  after=$(isolated "$h" git -C "$giggle" rev-parse HEAD 2>/dev/null || true)
  if [[ "$second" -eq 0 ]]; then
    pass "giggle: second run exit 0"
  else
    fail "giggle: second run exit $second (see giggle-run2.txt)"
  fi
  if [[ "$second" -eq 0 ]] && grep -q "^updated $giggle" "$out/giggle-run2.txt" && [[ -n "$tip" && "$after" == "$tip" ]]; then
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

# One giggle run under extra environment. The label is the evidence-file slug.
order_cell() { # order_cell <slug> <pass text> <env assignments...>
  local slug="$1" text="$2"
  shift 2
  local evidence="$scratch/order-env-$slug"
  mkdir -p "$evidence"
  if env "$@" VERIFY_HOME_OUT="$evidence" "$repo/.claude/skills/verify-home/verify.sh" giggle >"$out/order-env-$slug.txt" 2>&1; then
    pass "order-env: $text"
  else
    fail "order-env: $text failed (see order-env-$slug.txt)"
  fi
}

# The order fixture ignores a caller's gitconfig and locale.
order-env() {
  echo "== order-env" | tee -a "$out/summary.txt"
  local cfg="$scratch/hostile.gitconfig" xdg="$scratch/xdg" hostile="$scratch/order-env-home"
  git config --file "$cfg" url."ssh://git@github.invalid/".insteadOf "https://github.com/"
  mkdir -p "$hostile" "$xdg/git"
  cp "$cfg" "$hostile/.gitconfig"
  cp "$cfg" "$xdg/git/config"
  order_cell home "hostile gitconfig leaves the giggle checks green" HOME="$hostile"
  order_cell xdg "XDG_CONFIG_HOME leaves the giggle checks green" XDG_CONFIG_HOME="$xdg"
  order_cell git-config-global "GIT_CONFIG_GLOBAL leaves the giggle checks green" GIT_CONFIG_GLOBAL="$cfg"
  order_cell git-config-system "GIT_CONFIG_SYSTEM leaves the giggle checks green" GIT_CONFIG_SYSTEM="$cfg"
  order_cell git-config-count "GIT_CONFIG_COUNT leaves the giggle checks green" \
    GIT_CONFIG_COUNT=1 \
    GIT_CONFIG_KEY_0="url.ssh://git@github.invalid/.insteadof" \
    GIT_CONFIG_VALUE_0="https://github.com/"
  if locale -a | grep -qiE '^fr_FR\.(utf8|utf-8)$'; then
    order_cell locale "giggle passes with LC_ALL=fr_FR.UTF-8" LC_ALL=fr_FR.UTF-8
    if grep -q 'already exists and is not an empty directory' "$scratch/order-env-locale/giggle-order.txt" 2>/dev/null; then
      pass "order-env: wrong-order refusal is the C-locale git message"
    else
      fail "order-env: wrong-order log is missing the C-locale git message"
    fi
  else
    note "order-env: fr_FR.UTF-8 is not installed, so the locale half was not exercised"
  fi
}

# A comment that names a clone URL must not fail the order check.
comment-order() {
  echo "== comment-order" | tee -a "$out/summary.txt"
  local copy="$scratch/comment-repo"
  cp -a "$repo" "$copy"
  sed -i 's|^  # Shared read-only pstack copy|  # The giggle-stack copy comes from https://github.com/nessamurmur/giggle-stack and goes inside this one.\n&|' "$copy/bootstrap.sh"
  if VERIFY_HOME_OUT="$scratch/comment-evidence" "$copy/.claude/skills/verify-home/verify.sh" giggle >"$out/comment-order.txt" 2>&1; then
    pass "comment-order: a comment that names the giggle-stack URL still passes"
  else
    fail "comment-order: a comment that names the giggle-stack URL failed giggle (see comment-order.txt)"
  fi
}

# A failed update of an existing copy must fail bootstrap.
# da81b6b and 7e60d16 exit 0: `git pull && echo` hides the pull under `set -e`.
update-fail() {
  echo "== update-fail" | tee -a "$out/summary.txt"
  local scanner_src=""

  git_identity() { # git_identity <home> <repo>
    isolated "$1" git -C "$2" config user.email "test@example.com"
    isolated "$1" git -C "$2" config user.name "test"
  }

  broken_repo() { # broken_repo <home> <path>
    isolated "$1" git init -q -b main "$2"
    git_identity "$1" "$2"
    echo x >"$2/f"
    isolated "$1" git -C "$2" add f
    isolated "$1" git -C "$2" commit -qm init
    isolated "$1" git -C "$2" remote add origin "$2.missing.git"
  }

  good_repo() { # good_repo <home> <path>
    local bare="$2.origin.git"
    isolated "$1" git init -q --bare "$bare"
    isolated "$1" git init -q -b main "$2"
    git_identity "$1" "$2"
    echo x >"$2/f"
    isolated "$1" git -C "$2" add f
    isolated "$1" git -C "$2" commit -qm init
    isolated "$1" git -C "$2" remote add origin "$bare"
    isolated "$1" git -C "$2" push -q -u origin HEAD:refs/heads/main
  }

  # A caller git config that signs commits, or points hooks at the leak check,
  # must not fail these repos. The failure line would name bootstrap.sh.
  fixture_ignores_caller_git() {
    local poison="$scratch/git-poison" home="$scratch/home-sign"
    local share="$home/.local/share/cursor-plugins"
    local giggle="$share/giggle-stack"
    mkdir -p "$poison" "$(dirname "$share")"
    printf '%s\n' \
      '[commit]' '	gpgsign = true' \
      '[gpg]' '	program = /bin/false' \
      '[core]' '	hooksPath = /no/such/hooks' \
      '[init]' '	templateDir = /no/such/template' \
      '[url "https://example.invalid/"]' '	insteadOf = https://github.com/' \
      >"$poison/.gitconfig"
    (
      HOME="$poison" GIT_CONFIG_GLOBAL="$poison/.gitconfig" \
        broken_repo "$home" "$share"
      HOME="$poison" GIT_CONFIG_GLOBAL="$poison/.gitconfig" \
        good_repo "$home" "$giggle"
    )
    if git --git-dir "$share/.git" rev-parse --verify --quiet HEAD >/dev/null \
      && git --git-dir "$giggle/.git" rev-parse --verify --quiet HEAD >/dev/null \
      && git --git-dir "$giggle/.git" rev-parse --verify --quiet refs/remotes/origin/main >/dev/null; then
      pass "update-fail: fixture repos ignore the caller git config"
    else
      fail "update-fail: fixture repos used the caller git config (signing, hooks, or template)"
    fi
  }

  run_past() { # run_past <commit> <slug> <giggle 0|1> <what failed>
    local commit=$1 slug=$2 with_giggle=$3 what=$4
    local tree="$scratch/past-$slug" home="$scratch/home-past-$slug"
    local share log code=0
    share="$home/.local/share/cursor-plugins"
    mkdir -p "$tree" "$(dirname "$share")"
    if ! git -C "$repo" archive "$commit" bootstrap.sh global/AGENTS.md | tar -x -C "$tree"; then
      fail "update-fail: could not extract $slug"
      return
    fi
    chmod +x "$tree/bootstrap.sh"
    broken_repo "$home" "$share"
    if [[ "$with_giggle" -eq 1 ]]; then
      broken_repo "$home" "$share/giggle-stack"
    fi
    log="$out/update-fail-past-$slug.txt"
    GIT_TERMINAL_PROMPT=0 isolated "$home" "$tree/bootstrap.sh" >"$log" 2>&1 || code=$?
    if grep -q '^cloned  ' "$log"; then
      fail "update-fail: $slug cloned instead of updating (see update-fail-past-$slug.txt)"
      return
    fi
    if ! grep -q '^fatal: ' "$log"; then
      fail "update-fail: $slug did not attempt the pull (see update-fail-past-$slug.txt)"
      return
    fi
    if [[ "$code" -eq 0 ]]; then
      pass "update-fail: $slug exits 0 when $what"
    else
      fail "update-fail: $slug exited $code; that commit exits 0 when $what (see update-fail-past-$slug.txt)"
    fi
  }

  run_current() { # run_current <pstack|giggle> <what failed>
    local mode=$1 what=$2
    local home="$scratch/home-current-$mode" share giggle log code=0
    share="$home/.local/share/cursor-plugins"
    giggle="$share/giggle-stack"
    mkdir -p "$(dirname "$share")"
    if [[ -n "$scanner_src" ]]; then
      mkdir -p "$home/.local/share/leakcheck"
      cp -a "$scanner_src/." "$home/.local/share/leakcheck/"
    fi
    if [[ "$mode" == pstack ]]; then
      broken_repo "$home" "$share"
    else
      good_repo "$home" "$share"
      broken_repo "$home" "$giggle"
    fi
    log="$out/update-fail-$mode.txt"
    GIT_TERMINAL_PROMPT=0 isolated "$home" "$repo/bootstrap.sh" >"$log" 2>&1 || code=$?
    if ! grep -Eq '^(ok      gitleaks|installed gitleaks)$' "$log"; then
      fail "update-fail: $mode did not finish scanner install (see update-fail-$mode.txt)"
      return
    fi
    if [[ "$mode" == giggle ]] && ! grep -q "^updated $share$" "$log"; then
      fail "update-fail: pstack copy did not update before the giggle-stack failure (see update-fail-$mode.txt)"
    fi
    if grep -q '^cloned  ' "$log"; then
      fail "update-fail: $mode cloned instead of updating (see update-fail-$mode.txt)"
    fi
    if [[ "$mode" == pstack ]] && grep -q "^updated $share$" "$log"; then
      fail "update-fail: bootstrap reported a pstack update that did not happen (see update-fail-$mode.txt)"
    fi
    if [[ "$mode" == giggle ]] && grep -q "^updated $giggle$" "$log"; then
      fail "update-fail: bootstrap reported a giggle-stack update that did not happen (see update-fail-$mode.txt)"
    fi
    if [[ "$code" -ne 0 ]]; then
      pass "update-fail: bootstrap exits non-zero when $what"
    else
      fail "update-fail: bootstrap exited 0 when $what (see update-fail-$mode.txt)"
    fi
    if [[ "$mode" == pstack && -d "$home/.local/share/leakcheck" ]]; then
      scanner_src="$scratch/scanner"
      mkdir -p "$scanner_src"
      cp -a "$home/.local/share/leakcheck/." "$scanner_src/"
    fi
  }

  fixture_ignores_caller_git
  run_past da81b6b7ba79046774bf5ef0d173788373b0c751 da81b6b 0 \
    "the pstack copy cannot be updated"
  run_past 7e60d16c385a5d30e82a0960766f43ac1150fcf0 7e60d16 1 \
    "the pstack and giggle-stack copies cannot be updated"
  run_current pstack "the pstack copy cannot be updated"
  run_current giggle "the giggle-stack copy cannot be updated"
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

# One word as the shell would pass it, with the home directory written as ~.
# The shell expands only an unquoted ~, so a quoted one is kept as written
# and cannot match a home path. Single quotes keep $HOME as text.
expand_setup_token() {
  local t=$1
  if [[ $t == [\"\']\~* ]]; then
    printf '%s\n' "$t"
    return
  fi
  if [[ $t == \'*\' ]]; then
    printf '%s\n' "${t:1:${#t}-2}"
    return
  fi
  t=${t//\"/}
  t=${t//\$HOME/\~}
  [[ -n $share_val ]] && t=${t//\$share/$share_val}
  [[ -n $giggle_val ]] && t=${t//\$giggle/$giggle_val}
  printf '%s\n' "$t"
}

# One canonical line per sparse clone and per sparse-checkout set.
# A function body runs with its caller's arguments, so it is skipped and
# each update_copy <dir> <url> <sparse path> call stands for both commands.
# $HOME is ~. A share= or giggle= assignment applies to the lines after it,
# as it would in a shell.
parse_setup() {
  local file=$1 line in_fn=0
  local -a call=()
  share_val=""
  giggle_val=""
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $in_fn -eq 1 ]]; then
      [[ $line == \}* ]] && in_fn=0
      continue
    fi
    if [[ $line =~ ^[A-Za-z_][A-Za-z0-9_]*\(\)[[:space:]]*\{ ]]; then
      in_fn=1
      continue
    fi
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -z $line || $line == \#* ]] && continue
    if [[ $line =~ ^(share|giggle)=(\"[^\"]*\")$ ]]; then
      printf -v "${BASH_REMATCH[1]}_val" '%s' "$(expand_setup_token "${BASH_REMATCH[2]}")"
    elif [[ $line == update_copy\ * ]]; then
      read -r -a call <<<"$line"
      printf 'clone %s %s\n' "$(expand_setup_token "${call[2]}")" "$(expand_setup_token "${call[1]}")"
      printf 'sparse %s %s\n' "$(expand_setup_token "${call[1]}")" "$(expand_setup_token "${call[3]}")"
    elif [[ $line == git\ clone\ * && $line == *--sparse* ]]; then
      parse_setup_clone "$line"
    elif [[ $line == git\ -C\ * && $line == *sparse-checkout\ set\ * ]]; then
      parse_setup_sparse "$line"
    fi
  done <"$file"
}

parse_setup_clone() {
  local line=$1 i=2 url="" dest="" t
  local -a tokens=()
  read -r -a tokens <<<"$line"
  while [[ $i -lt ${#tokens[@]} ]]; do
    t=${tokens[$i]}
    case $t in
      --depth|--filter)
        i=$((i + 2))
        ;;
      --*)
        i=$((i + 1))
        ;;
      *)
        if [[ -z $url ]]; then
          url=$(expand_setup_token "$t")
        elif [[ -z $dest ]]; then
          dest=$t
        fi
        i=$((i + 1))
        ;;
    esac
  done
  [[ -n $url ]] || return 0
  if [[ -z $dest ]]; then
    dest=${url##*/}
    dest=${dest%.git}
  else
    dest=$(expand_setup_token "$dest")
  fi
  printf 'clone %s %s\n' "$url" "$dest"
}

parse_setup_sparse() {
  local line=$1 dir paths="" i t seen=0
  local -a tokens=()
  read -r -a tokens <<<"$line"
  dir=$(expand_setup_token "${tokens[2]}")
  for ((i = 3; i < ${#tokens[@]}; i++)); do
    t=${tokens[$i]}
    if [[ $seen -eq 1 ]]; then
      paths="$paths $(expand_setup_token "$t")"
    elif [[ $t == set ]]; then
      seen=1
    fi
  done
  paths=${paths# }
  printf 'sparse %s %s\n' "$dir" "$paths"
}

# setup_diffs <bootstrap> <doc> [all]. By default only the checkouts the doc
# names count: a bootstrap clone of the same URL, or into a directory the doc
# runs sparse-checkout in. With all, the doc must show every checkout.
setup_diffs() {
  local boot=$1 doc=$2 scope=${3-} tmp
  tmp=$(mktemp -d)
  parse_setup "$boot" | sort >"$tmp/boot"
  parse_setup "$doc" | sort >"$tmp/doc"
  if [[ $scope != all ]]; then
    # The doc is read first, then bootstrap twice. FNR == 1 counts the passes.
    awk '
      FNR == 1 { pass++ }
      pass == 1 { if ($1 == "clone") url[$2] = 1; else dir[$2] = 1; next }
      pass == 2 { if ($1 == "clone" && ($2 in url || $3 in dir)) keep[$3] = 1; next }
      ($1 == "clone" && $3 in keep) || ($1 == "sparse" && $2 in keep)
    ' "$tmp/doc" "$tmp/boot" "$tmp/boot" >"$tmp/named"
    mv "$tmp/named" "$tmp/boot"
  fi
  comm -23 "$tmp/boot" "$tmp/doc" | sed 's/^/missing /'
  comm -13 "$tmp/boot" "$tmp/doc" | sed 's/^/extra /'
  rm -rf "$tmp"
}

setup_messages() { # setup_messages <rel> <diffs>
  local rel=$1 diffs=$2 line
  [[ -n $diffs ]] || return 0
  while IFS= read -r line; do
    [[ -z $line ]] && continue
    printf '%s %s. Copy the URL, destination, and sparse-checkout path from bootstrap.sh.\n' "$rel" "$line"
  done <<<"$diffs"
}

# commands_case <bootstrap> <name> <want: accepted|caught> [all]. The doc is on stdin.
commands_case() {
  local boot=$1 name=$2 want=$3 scope=${4-} doc="$scratch/commands-case.md" diffs got=accepted
  cat >"$doc"
  diffs=$(setup_diffs "$boot" "$doc" "$scope")
  [[ -n $diffs ]] && got=caught
  printf '== %s: %s\n%s\n' "$name" "$got" "$diffs" >>"$out/commands-cases.txt"
  if [[ $got == "$want" ]]; then
    pass "commands: case '$name' is $want"
  else
    fail "commands: case '$name' is $got, want $want"
  fi
}

# Claim: a doc that shows bootstrap's sparse clone uses the same URL, destination, and sparse path.
commands() {
  echo "== commands" | tee -a "$out/summary.txt"
  local rel f diffs msgs line saw=0 parent hist parsed boot scope
  # A path, not a launch. The fixture scan flags a launch of bootstrap.sh that is not isolated.
  boot="${repo}/bootstrap.sh"
  while IFS= read -r rel; do
    [[ $rel == leakcheck/fixtures/* ]] && continue
    f="$repo/$rel"
    # grep -q would close the pipe early, and pipefail would treat that as a miss.
    parsed=$(parse_setup "$f")
    [[ -n $parsed ]] || continue
    saw=1
    scope=""
    # The canonical guide shows every checkout bootstrap keeps.
    [[ $rel == global/pstack.md ]] && scope=all
    diffs=$(setup_diffs "$boot" "$f" "$scope")
    msgs=$(setup_messages "$rel" "$diffs")
    if [[ -z $msgs ]]; then
      pass "commands: $rel matches bootstrap.sh"
    else
      while IFS= read -r line; do
        [[ -z $line ]] && continue
        fail "commands: $line"
      done <<<"$msgs"
    fi
  done < <(git -C "$repo" ls-files '*.md')
  [[ $saw -eq 1 ]] || fail "commands: no doc shows the sparse clone commands from bootstrap.sh"

  # Synthetic docs, compared with the current bootstrap.sh. Each case's diff is in commands-cases.txt.
  : >"$out/commands-cases.txt"
  commands_case "$boot" "wrong pstack destination" caught <<'DOC'
git clone --depth 1 --filter=blob:none --sparse https://github.com/cursor/plugins ~/plugins
git -C ~/plugins sparse-checkout set pstack
git clone --depth 1 --filter=blob:none --sparse https://github.com/nessamurmur/giggle-stack ~/plugins/giggle-stack
git -C ~/plugins/giggle-stack sparse-checkout set giggle-stack
DOC
  commands_case "$boot" "quoted ~ in the pstack commands" caught <<'DOC'
git clone --depth 1 --filter=blob:none --sparse https://github.com/cursor/plugins "~/.local/share/cursor-plugins"
git -C "~/.local/share/cursor-plugins" sparse-checkout set pstack
git clone --depth 1 --filter=blob:none --sparse https://github.com/nessamurmur/giggle-stack ~/.local/share/cursor-plugins/giggle-stack
git -C ~/.local/share/cursor-plugins/giggle-stack sparse-checkout set giggle-stack
DOC
  commands_case "$boot" "quoted \$HOME in every command" accepted <<'DOC'
git clone --depth 1 --filter=blob:none --sparse https://github.com/cursor/plugins "$HOME/.local/share/cursor-plugins"
git -C "$HOME/.local/share/cursor-plugins" sparse-checkout set pstack
git clone --depth 1 --filter=blob:none --sparse https://github.com/nessamurmur/giggle-stack "$HOME/.local/share/cursor-plugins/giggle-stack"
git -C "$HOME/.local/share/cursor-plugins/giggle-stack" sparse-checkout set giggle-stack
DOC
  commands_case "$boot" "pstack recipe only" accepted <<'DOC'
git clone --depth 1 --filter=blob:none --sparse https://github.com/cursor/plugins ~/.local/share/cursor-plugins
git -C ~/.local/share/cursor-plugins sparse-checkout set pstack
DOC
  commands_case "$boot" "global/pstack.md without the giggle-stack recipe" caught all <<'DOC'
git clone --depth 1 --filter=blob:none --sparse https://github.com/cursor/plugins ~/.local/share/cursor-plugins
git -C ~/.local/share/cursor-plugins sparse-checkout set pstack
DOC
  commands_case "$boot" "a later share= hides a wrong pstack destination" caught <<'DOC'
share="$HOME/wrong"
git clone --depth 1 --filter=blob:none --sparse https://github.com/cursor/plugins "$share"
git -C "$share" sparse-checkout set pstack
share="$HOME/.local/share/cursor-plugins"
git clone --depth 1 --filter=blob:none --sparse https://github.com/nessamurmur/giggle-stack "$share/giggle-stack"
git -C "$share/giggle-stack" sparse-checkout set giggle-stack
DOC

  parent=$(git -C "$repo" rev-parse '7e60d16^')
  hist="$scratch/commands-hist"
  mkdir -p "$hist"
  git -C "$repo" show "$parent:bootstrap.sh" >"$hist/bootstrap.sh"
  git -C "$repo" show "$parent:global/pstack.md" >"$hist/pstack.md"
  diffs=$(setup_diffs "$hist/bootstrap.sh" "$hist/pstack.md" all)
  msgs=$(setup_messages "global/pstack.md" "$diffs")
  printf '%s\n' "$msgs" >"$out/commands-7e60d16-parent.txt"
  if [[ -z $msgs ]]; then
    fail "commands: parent of 7e60d16 matched bootstrap.sh"
  elif grep -q 'cursor/plugins' <<<"$msgs"; then
    fail "commands: parent of 7e60d16 mismatched the pstack commands"
  elif grep -q 'giggle-stack' <<<"$msgs" && grep -q 'Copy the URL, destination, and sparse-checkout path from bootstrap.sh.' <<<"$msgs"; then
    pass "commands: parent of 7e60d16 is caught on giggle-stack, and the pstack commands still match"
  else
    fail "commands: parent of 7e60d16 was not caught on giggle-stack"
  fi
}

case "${1:-all}" in
  doctor) doctor ;;
  links) doctor; links ;;
  pstack) doctor; pstack ;;
  giggle) doctor; giggle ;;
  docs) doctor; docs ;;
  order-env) doctor; order-env ;;
  comment-order) doctor; comment-order ;;
  update-fail) doctor; update-fail ;;
  commands) doctor; commands ;;
  all) doctor; links; pstack; giggle; docs; order-env; comment-order; update-fail; commands ;;
  *) echo "usage: $0 [doctor|links|pstack|giggle|docs|order-env|comment-order|update-fail|commands|all]" >&2; exit 2 ;;
esac

fails=$(grep -c '^FAIL' "$out/summary.txt")
echo "== $fails FAIL(s). Evidence: $out" | tee -a "$out/summary.txt"
exit "$fails"
