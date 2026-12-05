#!/usr/bin/env bash
# Scan a checkout with leakcheck/gitleaks.toml plus the out-of-tree denylist.
# Hits print as file:line:rule. Exit 0 is clean. Exit 1 is a hit or a scan that did not finish.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=docstage.sh
source "$root/docstage.sh"

usage() {
  echo "usage: scan.sh --source DIR (--no-git | --range A..B | --new-branch SHA [--remote NAME])" >&2
  exit 2
}

gitleaks_bin() {
  if [[ -n "${LEAKCHECK_GITLEAKS:-}" ]]; then
    printf '%s\n' "$LEAKCHECK_GITLEAKS"
  else
    printf '%s\n' "$HOME/.local/share/leakcheck/gitleaks"
  fi
}

check_reasons() {
  local file=$1
  # Reason text is checked by length, not by a brace interval, so an awk that
  # treats {n} as literal characters still accepts a real reason line.
  awk '
    function reason_ok(s,    line, rest, n, c) {
      line = s
      sub(/^[[:space:]]*/, "", line)
      if (index(line, "# reason: ") != 1) return 0
      rest = substr(line, 11)
      n = length(rest)
      if (n < 12) return 0
      c = substr(rest, 1, 1)
      if (c ~ /[[:space:]]/) return 0
      return 1
    }
    BEGIN { in_al = 0; last = ""; fail = 0 }
    /^[[:space:]]*#/ { last = $0; next }
    /^[[:space:]]*$/ { next }
    /^\[\[allowlists\]\]$/ || /^\[\[rules\.allowlists\]\]$/ || /^\[allowlist\]$/ {
      in_al = 1
      last = $0
      next
    }
    /^\[\[/ { in_al = 0; last = $0; next }
    /^\[[A-Za-z]/ { in_al = 0; last = $0; next }
    {
      if (in_al && index($0, "\047\047\047") > 0) {
        if (!reason_ok(last)) {
          printf "leak check: %s: allowlist entry needs a # reason: line above %s\n", FILENAME, $0 > "/dev/stderr"
          fail = 1
        }
      }
      last = $0
    }
    END { exit fail }
  ' "$file"
}

escape_re() {
  printf '%s' "$1" | sed -e 's/[][\.^$*+?(){}|\\]/\\&/g'
}

# Case-insensitive literal with no (?i) flag, so the flag cannot leak into later alternatives.
ci_re() {
  local s=$1 i c out=""
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case "$c" in
      [[:alpha:]])
        out+="[$(printf '%s' "$c" | tr '[:upper:]' '[:lower:]')$(printf '%s' "$c" | tr '[:lower:]' '[:upper:]')]"
        ;;
      *)
        out+="$(escape_re "$c")"
        ;;
    esac
  done
  printf '%s' "$out"
}

denylist_path() {
  if [[ -n "${LEAKCHECK_DENYLIST+x}" ]]; then
    if [[ ! -f "$LEAKCHECK_DENYLIST" ]]; then
      echo "leak check: denylist not found: $LEAKCHECK_DENYLIST" >&2
      return 1
    fi
    printf '%s\n' "$LEAKCHECK_DENYLIST"
    return 0
  fi
  local def="$HOME/.config/leakcheck/denylist.txt"
  if [[ -f "$def" ]]; then
    printf '%s\n' "$def"
  fi
}

append_denylist() {
  local file=$1
  local plain=() context=() keywords_plain=() keywords_context=()
  local line term ctx esc first rest cap kw
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    ctx=0
    if [[ "$line" == *" context" ]]; then
      ctx=1
      term="${line% context}"
      term="${term%"${term##*[![:space:]]}"}"
    else
      term=$line
    fi
    [[ -z "$term" ]] && continue
    if [[ ${#term} -gt 200 || "$term" == *"'''"* ]]; then
      echo "leak check: refused a denylist term" >&2
      return 1
    fi
    esc=$(escape_re "$term")
    kw=$(printf '%s' "$term" | tr '[:upper:]' '[:lower:]')
    if [[ $ctx -eq 1 ]]; then
      first=$(printf '%s' "$term" | cut -c1 | tr '[:lower:]' '[:upper:]')
      rest=$(escape_re "$(printf '%s' "$term" | cut -c2-)")
      cap="${first}${rest}"
      context+=("\`$(ci_re "$term")\`|(?:^|[^A-Za-z0-9])(?:by|named|called|from|via)[ \\t]+${cap}\\b")
      keywords_context+=("$kw")
    elif [[ "$term" =~ ^[A-Za-z0-9_]+$ ]]; then
      plain+=("(?i)\\b${esc}\\b")
      keywords_plain+=("$kw")
    else
      plain+=("(?i)(?:^|[^A-Za-z0-9])${esc}(?:[^A-Za-z0-9]|$)")
      keywords_plain+=("$kw")
    fi
  done <"$file"

  write_rule() {
    local id=$1
    shift
    local -a parts=("$@")
    [[ ${#parts[@]} -eq 0 ]] && return 0
    local joined="" p
    for p in "${parts[@]}"; do
      if [[ -n "$joined" ]]; then
        joined+="|"
      fi
      joined+="$p"
    done
    printf '[[rules]]\n'
    printf 'id = "%s"\n' "$id"
    printf 'description = "Out-of-tree denylist term"\n'
    printf "regex = '''%s'''\n" "$joined"
  }

  write_keywords() {
    local -a words=("$@")
    [[ ${#words[@]} -eq 0 ]] && return 0
    local out="keywords = [" first=1 w escaped
    for w in "${words[@]}"; do
      escaped=${w//\\/\\\\}
      escaped=${escaped//\"/\\\"}
      if [[ $first -eq 1 ]]; then
        first=0
      else
        out+=", "
      fi
      out+="\"$escaped\""
    done
    out+="]"
    printf '%s\n' "$out"
  }

  if [[ ${#plain[@]} -gt 0 ]]; then
    write_rule denylist "${plain[@]}"
    write_keywords "${keywords_plain[@]}"
  fi
  if [[ ${#context[@]} -gt 0 ]]; then
    write_rule denylist-context "${context[@]}"
    write_keywords "${keywords_context[@]}"
  fi
}

build_config() {
  local dest=$1
  local deny=""
  deny=$(denylist_path) || return 1
  {
    printf 'title = "leakcheck"\n'
    printf '[extend]\n'
    printf 'path = "%s"\n' "$root/gitleaks.toml"
    if [[ -n "$deny" ]]; then
      append_denylist "$deny"
    fi
  } >"$dest"
}

added_doc_lines() {
  local repo=$1
  shift
  local c parent path_filter
  path_filter='
    /^\+\+\+ / {
      path = substr($0, 5)
      sub(/^b\//, "", path)
      if (path == "/dev/null") path = ""
      next
    }
    /^@@ / {
      plus = $0
      sub(/^.*\+/, "", plus)
      sub(/[, ].*/, "", plus)
      line = plus + 0
      next
    }
    /^\+/ && !/^\+\+\+/ {
      text = substr($0, 2)
      if (path ~ /\.md$/ || path ~ /(^|\/)docs\// || path ~ /(^|\/)AGENTS\.md$/) {
        printf "%s:%d:%s\n", path, line, text
      }
      line++
    }
  '
  for c in "$@"; do
    [[ -z "$c" ]] && continue
    parent=$(git -C "$repo" rev-parse --verify --quiet "${c}^" || true)
    if [[ -z "$parent" ]]; then
      parent=$(git -C "$repo" hash-object -t tree --stdin </dev/null)
    fi
    git -C "$repo" diff -U0 --no-color "$parent" "$c" -- | awk "$path_filter"
  done
}

run_gitleaks() {
  local source=$1
  local logopts=${2-}
  local nogit=${3-}
  local bin report cfg status
  bin=$(gitleaks_bin)
  if [[ ! -x "$bin" ]]; then
    echo "leak check: scanner missing at $bin" >&2
    echo "leak check: run leakcheck/install-gitleaks.sh" >&2
    return 1
  fi
  if [[ -e "$source/.gitleaksignore" ]]; then
    echo "leak check: .gitleaksignore is present and would hide findings" >&2
    return 1
  fi
  report=$(mktemp)
  cfg=$(mktemp)
  build_config "$cfg"
  local args=(
    detect
    --source "$source"
    --config "$cfg"
    --no-banner
    --redact
    --ignore-gitleaks-allow
    --report-format template
    --report-template "$root/hit.tmpl"
    --report-path "$report"
  )
  if [[ -n "$nogit" ]]; then
    args+=(--no-git)
  elif [[ -n "$logopts" ]]; then
    args+=(--log-opts "$logopts")
  fi
  set +e
  "$bin" "${args[@]}" >/dev/null
  status=$?
  set -e
  if [[ -s "$report" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ -z "$line" ]] && continue
      printf '%s\n' "${line#"$source/"}"
    done <"$report" | sort -u
  fi
  if [[ $status -ne 0 && ! -s "$report" ]]; then
    echo "leak check: scanner failed ($status)" >&2
    rm -f "$report" "$cfg"
    return 1
  fi
  if [[ $status -gt 1 ]]; then
    echo "leak check: scanner failed ($status)" >&2
    rm -f "$report" "$cfg"
    return "$status"
  fi
  rm -f "$report" "$cfg"
  return 0
}

main() {
  local source="" mode="" range="" newbranch="" remote=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --source)
        source=$2
        shift 2
        ;;
      --range)
        mode=range
        range=$2
        shift 2
        ;;
      --new-branch)
        mode=new
        newbranch=$2
        shift 2
        ;;
      --remote)
        remote=$2
        shift 2
        ;;
      --no-git)
        mode=nogit
        shift
        ;;
      *)
        usage
        ;;
    esac
  done
  [[ -n "$source" && -n "$mode" ]] || usage
  source=$(cd "$source" && pwd)
  check_reasons "$root/gitleaks.toml"

  local hits
  hits=$(mktemp)
  trap 'rm -f "$hits"' RETURN

  if [[ "$mode" == nogit ]]; then
    run_gitleaks "$source" "" 1 >>"$hits"
  else
    local commits logopts
    local -a rev_args=()
    local doc_status=0
    # --diff-merges=first-parent includes lines that exist only in a merge
    # resolution. A new branch drops commits already on the destination
    # remote, and keeps commits that exist only on some other remote.
    if [[ "$mode" == range ]]; then
      commits=$(git -C "$source" rev-list "$range")
      logopts="--diff-merges=first-parent $range"
    else
      rev_args=("$newbranch")
      if [[ -n "$remote" && "$remote" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
        rev_args+=(--not "--remotes=${remote}")
      fi
      commits=$(git -C "$source" rev-list "${rev_args[@]}")
      logopts="--diff-merges=first-parent ${rev_args[*]}"
    fi
    if [[ -n "$commits" ]]; then
      run_gitleaks "$source" "$logopts" "" >>"$hits"
      # shellcheck disable=SC2086
      set +e
      added_doc_lines "$source" $commits | review_added_doc_lines >>"$hits"
      doc_status=$?
      set -e
    fi
    if [[ $doc_status -ne 0 ]]; then
      cat "$hits"
      return 1
    fi
  fi

  if [[ -s "$hits" ]]; then
    cat "$hits"
    return 1
  fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
