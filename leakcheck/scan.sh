#!/usr/bin/env bash
# Scan a checkout with leakcheck/gitleaks.toml plus the out-of-tree denylist.
# Hits print as file:line:rule. Exit 0 is clean. Exit 1 is a hit or a scan that did not finish.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=docstage.sh
source "$root/docstage.sh"
# shellcheck source=install-gitleaks.sh
source "$root/install-gitleaks.sh"

usage() {
  echo "usage: scan.sh --source DIR (--no-git | --range A..B | --new-branch SHA [--remote NAME])" >&2
  exit 2
}

gitleaks_bin() {
  local bin ver
  if [[ -n "${LEAKCHECK_GITLEAKS:-}" ]]; then
    bin=$LEAKCHECK_GITLEAKS
    # Tests set LEAKCHECK_ALLOW_SCANNER=1 to substitute a fake scanner.
    # Anything else must be the pinned gitleaks binary.
    if [[ "${LEAKCHECK_ALLOW_SCANNER:-}" == 1 ]]; then
      printf '%s\n' "$bin"
      return 0
    fi
    ver=$("$bin" version 2>/dev/null || true)
    if [[ "$ver" == "8.30.1" ]]; then
      printf '%s\n' "$bin"
      return 0
    fi
    echo "leak check: scanner must be gitleaks 8.30.1" >&2
    return 1
  fi
  printf '%s\n' "$HOME/.local/share/leakcheck/gitleaks"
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

# One ASCII space between words. Tabs and repeated spaces in the term collapse.
collapse_ws() {
  local s=$1 out="" prev=0 i c
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    if [[ "$c" == [[:space:]] || "$c" == $'\t' ]]; then
      if [[ $prev -eq 0 ]]; then
        out+=" "
        prev=1
      fi
    else
      out+="$c"
      prev=0
    fi
  done
  printf '%s' "$out"
}

# Whitespace inside a denylist term: space, tab, newline, or a non-breaking space.
ws_class='[ \t\n\r\f\x{00A0}]+'

flex_ws() {
  local s=$1
  s=${s// /$ws_class}
  printf '%s' "$s"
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

# Git runs a hook with its own repository variables set, and a push from a
# linked worktree sets an absolute GIT_DIR. Those win over -C, so clearing every
# variable Git names leaves the directory as the only thing that decides.
dir_git() {
  local dir=$1 v
  shift
  (
    while IFS= read -r v; do
      unset "$v"
    done < <(git rev-parse --local-env-vars)
    git -C "$dir" "$@"
  )
}

# bootstrap.sh installs the hook for every repository, so the rules that belong
# to this one recognize it by a root commit of the checkout that holds this
# script, not by path. A separate clone shares that commit wherever it sits, a
# symlinked path reaches it, and a repository nested inside the checkout has its
# own root. One shared root is enough, so a repository with several roots counts.
# A shallow clone's oldest commit is not a real root, so a shallow clone reads as
# another repository and CI catches its text instead.
# Exit 0 is this repository, 1 is another, and 2 means the checkout's history
# could not be read, so the caller decides which way to fail.
is_this_repository() {
  local dir=$1 r found=
  while IFS= read -r r; do
    [[ -n $r ]] || continue
    found=1
    if dir_git "$dir" cat-file -e "${r}^{commit}" 2>/dev/null; then
      return 0
    fi
  done < <(dir_git "$root/.." rev-list --max-parents=0 --all 2>/dev/null)
  [[ -n $found ]] || return 2
  return 1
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
  local line term ctx esc first rest cap kw tick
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
    # A word ends at anything that is not a letter or digit, so an underscore
    # does not hide the term. Spaces in the term match any run of whitespace,
    # including a line break after paragraphs are joined.
    term=$(collapse_ws "$term")
    esc=$(flex_ws "$(escape_re "$term")")
    kw=$(printf '%s' "$term" | awk '{ print tolower($1) }')
    if [[ $ctx -eq 1 ]]; then
      first=$(printf '%s' "$term" | cut -c1 | tr '[:lower:]' '[:upper:]')
      rest=$(flex_ws "$(escape_re "$(printf '%s' "$term" | cut -c2-)")")
      cap="${first}${rest}"
      tick=$(flex_ws "$(ci_re "$term")")
      context+=("\`${tick}\`|(?:^|[^A-Za-z0-9])(?i:by|named|called|from|via)${ws_class}${cap}(?:[^A-Za-z0-9]|$)")
      keywords_context+=("$kw")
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
  local allow_root=${2-}
  local deny="" base
  deny=$(denylist_path) || return 1
  ensure_default_config
  base="$HOME/.local/share/leakcheck/gitleaks-default.toml"
  {
    printf 'title = "leakcheck"\n'
    printf '[extend]\n'
    printf 'path = "%s"\n' "$base"
    awk '/^title = / { next } { print }' "$root/gitleaks.toml"
    # The fixture path is allowlisted only for this repository. Another
    # repository can contain the same directory and still be scanned.
    if [[ -n "$allow_root" ]] && is_this_repository "$allow_root"; then
      printf '\n[[allowlists]]\n'
      printf 'description = "Fixture files in the home checkout"\n'
      printf 'paths = [\n'
      printf '  # reason: fixture files are the cases the scanner should catch, and the fixture test scans them on purpose\n'
      printf '  %s,\n' "'''(?:^|/)leakcheck/fixtures/'''"
      printf '  # reason: the pull request check lists these patterns as its deny list and tests them on synthetic text\n'
      printf '  %s\n' "'''(?:^|/)\\.github/pr-lint/(?:config\\.json|test_pr_lint\\.py|fixtures/[^/]+\\.json)$'''"
      printf ']\n'
    fi
    if [[ -n "$deny" ]]; then
      append_denylist "$deny"
    fi
  } >"$dest"
}

# Fixture files are the cases the checks should catch. The doc stage runs on
# this checkout only, so leakcheck/fixtures is always skipped.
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
      if (path !~ /(^|\/)leakcheck\/fixtures\//) {
        if (path ~ /\.md$/ || path ~ /(^|\/)docs\// || path ~ /(^|\/)AGENTS\.md$/) {
          printf "%s:%d:%s\n", path, line, text
        }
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
    # core.quotePath would print a non-ASCII name in quotes and C escapes, and
    # the extension check below would read the quoted spelling instead.
    git -C "$repo" -c core.quotePath=false diff -U0 --no-color "$parent" "$c" -- | awk "$path_filter"
  done
}

# One commit:<sha>:text record per paragraph, the unit the scanner reads a message in.
commit_message_records() {
  local repo=$1 c
  shift
  for c in "$@"; do
    [[ -z "$c" ]] && continue
    git -C "$repo" log -1 --format=%B "$c" | join_paragraphs | awk -v c="$c" '{ printf "commit:%s:%s\n", c, $0 }'
  done
}

run_gitleaks() {
  local source=$1
  local logopts=${2-}
  local nogit=${3-}
  local allow_root=${4-$source}
  local bin report cfg status
  bin=$(gitleaks_bin) || return 1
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
  build_config "$cfg" "$allow_root"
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

join_paragraphs() {
  awk '
    function flush() {
      if (n > 0) {
        line = p[1]
        for (i = 2; i <= n; i++) line = line " " p[i]
        print line
        n = 0
      }
    }
    /^[[:space:]]*$/ { flush(); next }
    { n++; p[n] = $0 }
    END { flush() }
  '
}

denylist_active() {
  local deny
  deny=$(denylist_path) || return 1
  [[ -n "$deny" && -s "$deny" ]]
}

parent_of() {
  local source=$1 c=$2 parent
  parent=$(git -C "$source" rev-parse --verify --quiet "${c}^" || true)
  if [[ -z "$parent" ]]; then
    parent=$(git -C "$source" hash-object -t tree --stdin </dev/null)
  fi
  printf '%s\n' "$parent"
}

extract_strings() {
  python3 -c '
import sys
data = sys.stdin.buffer.read()
cur = []
for b in data:
    if 32 <= b < 127 or b in (9, 10, 13):
        cur.append(chr(b))
    else:
        if len(cur) >= 8:
            sys.stdout.write("".join(cur) + "\n")
        cur = []
if len(cur) >= 8:
    sys.stdout.write("".join(cur) + "\n")
'
}

file_has_nul() {
  python3 -c '
import sys
d = open(sys.argv[1], "rb").read(8192)
sys.exit(0 if b"\x00" in d else 1)
' "$1"
}

# Paragraph scans only apply the denylist. The other rules already saw each line.
run_denylist_scan() {
  local source=$1
  local bin report cfg status deny
  denylist_active || return 0
  bin=$(gitleaks_bin) || return 1
  deny=$(denylist_path) || return 1
  report=$(mktemp)
  cfg=$(mktemp)
  {
    printf 'title = "denylist"\n'
    append_denylist "$deny"
  } >"$cfg"
  set +e
  "$bin" detect --source "$source" --config "$cfg" --no-git --no-banner --redact \
    --ignore-gitleaks-allow --report-format template \
    --report-template "$root/hit.tmpl" --report-path "$report" >/dev/null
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
  rm -f "$report" "$cfg"
}

scan_joined_dir() {
  local joined=$1
  [[ -d "$joined" ]] || return 0
  [[ -n "$(find "$joined" -type f -size +0 -print -quit)" ]] || return 0
  run_denylist_scan "$joined"
}

scan_paragraphs_tree() {
  local source=$1 f rel tmp
  denylist_active || return 0
  tmp=$(mktemp -d)
  while IFS= read -r -d '' f; do
    if file_has_nul "$f"; then
      continue
    fi
    rel=${f#"$source"/}
    mkdir -p "$tmp/$(dirname "$rel")"
    join_paragraphs <"$f" >"$tmp/$rel"
  done < <(find "$source" -type f ! -path '*/.git/*' -print0)
  scan_joined_dir "$tmp" "$source"
  rm -rf "$tmp"
}

scan_binary_tree() {
  local source=$1 f rel tmp
  tmp=$(mktemp -d)
  while IFS= read -r -d '' f; do
    if file_has_nul "$f"; then
      rel=${f#"$source"/}
      mkdir -p "$tmp/$(dirname "$rel")"
      extract_strings <"$f" >"$tmp/$rel"
    fi
  done < <(find "$source" -type f ! -path '*/.git/*' -print0)
  if [[ -n "$(find "$tmp" -type f -size +0 -print -quit)" ]]; then
    run_gitleaks "$tmp" "" 1 "$source"
  fi
  rm -rf "$tmp"
}

scan_text_blob() {
  local allow_root=$1 kind=$2 id=$3
  local tmp line rule status
  tmp=$(mktemp -d)
  join_paragraphs >"$tmp/text"
  set +e
  run_gitleaks "$tmp" "" 1 "$allow_root" >"$tmp/hits"
  status=$?
  set -e
  if [[ $status -ne 0 ]]; then
    rm -rf "$tmp"
    return "$status"
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" ]] && continue
    rule=${line##*:}
    printf '%s:%s:%s\n' "$kind" "$id" "$rule"
  done <"$tmp/hits"
  rm -rf "$tmp"
}

scan_path_names() {
  local allow_root=$1 names=$2
  local tmp line rule rest lineno path status
  [[ -s "$names" ]] || return 0
  tmp=$(mktemp -d)
  cp "$names" "$tmp/names.txt"
  set +e
  run_gitleaks "$tmp" "" 1 "$allow_root" >"$tmp/hits"
  status=$?
  set -e
  if [[ $status -ne 0 ]]; then
    rm -rf "$tmp"
    return "$status"
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" ]] && continue
    rule=${line##*:}
    rest=${line%:*}
    lineno=${rest##*:}
    path=$(sed -n "${lineno}p" "$names")
    [[ -n "$path" ]] || continue
    printf 'path:%s:%s\n' "$path" "$rule"
  done <"$tmp/hits"
  rm -rf "$tmp"
}

scan_added_paragraphs() {
  local source=$1
  shift
  local tmp c parent rel f
  denylist_active || return 0
  tmp=$(mktemp -d)
  for c in "$@"; do
    [[ -z "$c" ]] && continue
    parent=$(parent_of "$source" "$c")
    git -C "$source" diff -U0 --no-color --no-renames "$parent" "$c" -- | awk -v dest="$tmp/raw" '
      function quote(s) { gsub(/\047/, "\047\\\047\047", s); return "\047" s "\047" }
      /^\+\+\+ / {
        path = substr($0, 5)
        sub(/^b\//, "", path)
        if (path == "/dev/null") path = ""
        next
      }
      /^\+/ && !/^\+\+\+/ {
        if (path == "") next
        file = dest "/" path
        dir = file
        sub(/\/[^\/]*$/, "", dir)
        if (dir != "" && dir != file) system("mkdir -p " quote(dir))
        text = substr($0, 2)
        print text >> file
        close(file)
      }
    '
  done
  if [[ -d "$tmp/raw" ]]; then
    while IFS= read -r -d '' f; do
      rel=${f#"$tmp/raw/"}
      mkdir -p "$tmp/joined/$(dirname "$rel")"
      join_paragraphs <"$f" >"$tmp/joined/$rel"
    done < <(find "$tmp/raw" -type f -print0)
    scan_joined_dir "$tmp/joined" "$source"
  fi
  rm -rf "$tmp"
}

scan_commit_extras() {
  local source=$1
  shift
  local c parent names added deleted path blob tmp
  for c in "$@"; do
    [[ -z "$c" ]] && continue
    parent=$(parent_of "$source" "$c")
    git -C "$source" log -1 --format=%B "$c" | strip_identity_trailers | scan_text_blob "$source" commit "$c"
    names=$(mktemp)
    git -C "$source" diff --name-only --no-renames --diff-filter=A "$parent" "$c" >"$names" || true
    scan_path_names "$source" "$names"
    rm -f "$names"
    tmp=$(mktemp -d)
    while IFS=$'\t' read -r added deleted path; do
      [[ "$added" == "-" ]] || continue
      [[ -n "$path" ]] || continue
      blob=$(git -C "$source" rev-parse "$c:$path")
      mkdir -p "$tmp/$(dirname "$path")"
      git -C "$source" cat-file blob "$blob" | extract_strings >"$tmp/$path"
    done < <(git -C "$source" diff --numstat --no-renames "$parent" "$c")
    if [[ -n "$(find "$tmp" -type f -size +0 -print -quit)" ]]; then
      run_gitleaks "$tmp" "" 1 "$source"
    fi
    rm -rf "$tmp"
  done
  scan_added_paragraphs "$source" "$@"
}

# Drop an email in <> on these two lines. Scan the rest of the line, and every other line.
strip_identity_trailers() {
  awk '
    tolower($0) ~ /^(co-authored-by|signed-off-by): / {
      gsub(/<[^<> ][^<>]*@[^<> ][^<>]*>/, "")
    }
    { print }
  '
}

scan_tag_object() {
  local source=$1 sha=$2 name=$3
  git -C "$source" cat-file tag "$sha" | awk 'p { print } /^$/ { p = 1 }' | strip_identity_trailers | scan_text_blob "$source" tag "$name"
}

# Hits stay file:line:rule. The fix for a public-context rule goes to stderr.
explain_hits() {
  local file=$1 line rule checkout=0 ledger=0
  [[ -s $file ]] || return 0
  sort -u "$file"
  while IFS= read -r line; do
    rule=${line##*:}
    case $rule in
      private-checkout) checkout=1 ;;
      decision-ledger) ledger=1 ;;
    esac
  done < <(sort -u "$file")
  if [[ $checkout -eq 1 ]]; then
    echo "leak check: private-checkout: use ~/code/home for the public checkout." >&2
  fi
  if [[ $ledger -eq 1 ]]; then
    echo "leak check: decision-ledger: remove the ledger reference." >&2
  fi
}

main() {
  local source="" mode="" range="" newbranch="" remote="" tag_sha="" tag_name=""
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
      --tag)
        tag_sha=$2
        shift 2
        ;;
      --tag-name)
        tag_name=$2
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

  local hits left right
  hits=$(mktemp)
  trap 'rm -f "$hits"' RETURN

  if [[ "$mode" == range ]]; then
    if [[ "$range" == .* || "$range" == *. || "$range" != *..* ]]; then
      echo "leak check: range must name both ends: $range" >&2
      return 1
    fi
    left=${range%%..*}
    right=${range#*..}
    if ! git -C "$source" cat-file -e "${left}^{commit}" 2>/dev/null; then
      echo "leak check: $left is not in this repository" >&2
      mode=new
      newbranch=$right
    fi
  fi

  if [[ "$mode" == nogit ]]; then
    run_gitleaks "$source" "" 1 >>"$hits"
    scan_paragraphs_tree "$source" >>"$hits"
    scan_binary_tree "$source" >>"$hits"
  else
    local commits logopts c
    local -a rev_args=() commit_list=()
    local doc_status=0
    # --diff-merges=first-parent includes lines that exist only in a merge
    # resolution. --no-renames shows a moved file as added lines.
    # A new branch drops commits already on the destination remote, and keeps
    # commits that exist only on some other remote.
    if [[ "$mode" == range ]]; then
      commits=$(git -C "$source" rev-list "$range")
      logopts="--no-renames --diff-merges=first-parent $range"
      if [[ -z "$commits" ]]; then
        echo "leak check: no commits in $range" >&2
      fi
    else
      rev_args=("$newbranch")
      if [[ -n "$remote" && "$remote" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
        rev_args+=(--not "--remotes=${remote}")
      fi
      commits=$(git -C "$source" rev-list "${rev_args[@]}")
      logopts="--no-renames --diff-merges=first-parent ${rev_args[*]}"
    fi
    if [[ -n "$commits" ]]; then
      run_gitleaks "$source" "$logopts" "" >>"$hits"
      while IFS= read -r c; do
        if [[ -n $c ]]; then
          commit_list+=("$c")
        fi
      done <<<"$commits"
      if [[ ${#commit_list[@]} -gt 0 ]]; then
        scan_commit_extras "$source" "${commit_list[@]}" >>"$hits"
        # The doc stage rules are about this repository's text, so another
        # repository skips them. When this checkout's history cannot be read,
        # every repository gets them rather than none.
        local identity=0
        is_this_repository "$source" || identity=$?
        if [[ $identity -eq 2 ]]; then
          echo "leak check: cannot read the history of $(cd "$root/.." && pwd), so the doc stage runs for this push" >&2
        fi
        if [[ $identity -ne 1 ]]; then
          set +e
          {
            added_doc_lines "$source" "${commit_list[@]}"
            commit_message_records "$source" "${commit_list[@]}"
          } | review_added_doc_lines >>"$hits"
          doc_status=$?
          set -e
        fi
      fi
    fi
    if [[ -n "$tag_sha" ]]; then
      scan_tag_object "$source" "$tag_sha" "${tag_name:-tag}" >>"$hits"
    fi
    if [[ $doc_status -ne 0 ]]; then
      explain_hits "$hits"
      return 1
    fi
  fi

  if [[ -s "$hits" ]]; then
    explain_hits "$hits"
    return 1
  fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
