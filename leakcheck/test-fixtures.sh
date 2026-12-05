#!/usr/bin/env bash
# Prove the leak scan catches the fixture files and ignores the negative file.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(git -C "$root" rev-parse --show-toplevel)"
fail=0

say() { printf '%s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*" >&2; fail=1; }

"$root/install-gitleaks.sh" >/dev/null

if grep -R -n --exclude=test-fixtures.sh --exclude-dir=fixtures -e '--no-verify' "$root" "$repo/bootstrap.sh"; then
  bad "a script mentions --no-verify"
fi

empty=$(mktemp)
trap 'rm -f "$empty"' EXIT
if ! LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$repo" --no-git >"$empty.hits"; then
  bad "home tree is not clean"
  cat "$empty.hits" >&2
fi

# A missing explicit denylist is a configuration error.
if LEAKCHECK_DENYLIST="$empty.missing" "$root/scan.sh" --source "$repo" --no-git >/dev/null 2>"$empty.err"; then
  bad "missing denylist was accepted"
fi
grep -q 'denylist not found' "$empty.err" || bad "missing denylist did not name the file"

# Allowlist entries without a reason fail the check.
# shellcheck source=scan.sh
source "$root/scan.sh"
if check_reasons "$root/gitleaks.toml" 2>"$empty.reason"; then
  :
else
  bad "the shipped config failed the reason check"
  cat "$empty.reason" >&2
fi
stripped=$(mktemp)
grep -v '^[[:space:]]*# reason:' "$root/gitleaks.toml" >"$stripped"
if check_reasons "$stripped" 2>/dev/null; then
  bad "an allowlist without a reason was accepted"
fi
rm -f "$stripped"

work=$(mktemp -d)
trap 'rm -rf "$work"; rm -f "$empty"' EXIT
cp "$root"/fixtures/*.md "$work/"
hits="$work/hits.txt"
if LEAKCHECK_DENYLIST="$root/fixtures/denylist.txt" "$root/scan.sh" --source "$work" --no-git >"$hits"; then
  bad "fixtures produced no hits"
fi

need() {
  local file=$1 rule=$2
  if ! grep -q "^${file}:[0-9][0-9]*:${rule}$" "$hits"; then
    bad "missing ${file} ${rule}"
  fi
}

need CONTRIBUTING.md denylist
need CONTRIBUTING.md bare-nj
need README.md denylist
need CHANGELOG.md denylist
need canaries.md github-pat
need canaries.md email-address
need canaries.md ts-net-host
need canaries.md private-box-path
paths=$(grep -c '^canaries\.md:[0-9][0-9]*:private-box-path$' "$hits" || true)
[[ "$paths" -eq 3 ]] || bad "expected 3 private paths, got $paths"
need canaries.md private-ipv4
need canaries.md tracker-id
need canaries.md session-marker
need README.md denylist-context
need CONTRIBUTING.md denylist-context

if grep -q '^negatives\.md:' "$hits"; then
  bad "negatives.md produced a hit"
  grep '^negatives\.md:' "$hits" >&2
fi

if grep -q '^judgment\.md:' "$hits"; then
  bad "judgment.md is left to the second stage"
  grep '^judgment\.md:' "$hits" >&2
fi

mkdir -p "$work/plugin"
cp "$root/fixtures/plugin.json" "$work/plugin/plugin.json"
phits="$work/plugin-hits.txt"
if LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$work/plugin" --no-git >"$phits"; then
  bad "plugin.json note was not caught"
fi
grep -q '^plugin\.json:3:bare-nj$' "$phits" || bad "expected bare-nj on the note line"
if grep -q '^plugin\.json:2:' "$phits"; then
  bad "author field was flagged"
  cat "$phits" >&2
fi

# The hook refuses a real push of a canary commit.
bare=$(mktemp -d)
git init -q --bare "$bare/remote.git"
git init -q "$bare/src"
git -C "$bare/src" config user.email "test@example.com"
git -C "$bare/src" config user.name "test"
printf 'clean\n' >"$bare/src/README.md"
git -C "$bare/src" add README.md
git -C "$bare/src" commit -q -m clean
git -C "$bare/src" remote add origin "$bare/remote.git"
git -C "$bare/src" -c core.hooksPath="$root/hooks" push -q origin HEAD:refs/heads/main
cat "$root/fixtures/canaries.md" >>"$bare/src/README.md"
git -C "$bare/src" add README.md
git -C "$bare/src" commit -q -m leak
set +e
git -C "$bare/src" -c core.hooksPath="$root/hooks" push origin HEAD:refs/heads/scratch >"$bare/push.txt" 2>&1
push_code=$?
set -e
[[ $push_code -ne 0 ]] || bad "canary push was accepted"
grep -q 'README\.md:[0-9][0-9]*:github-pat' "$bare/push.txt" || bad "hook output missed file:line:rule"
if git --git-dir "$bare/remote.git" rev-parse --verify --quiet refs/heads/scratch >/dev/null; then
  bad "scratch branch exists on the remote"
fi
rm -rf "$bare"

# Added doc lines reach the second-stage function.
docrepo=$(mktemp -d)
git init -q "$docrepo"
git -C "$docrepo" config user.email "test@example.com"
git -C "$docrepo" config user.name "test"
printf 'one\n' >"$docrepo/README.md"
git -C "$docrepo" add README.md
git -C "$docrepo" commit -q -m base
printf 'two\n' >>"$docrepo/README.md"
git -C "$docrepo" add README.md
git -C "$docrepo" commit -q -m add
sha=$(git -C "$docrepo" rev-parse HEAD)
lines=$(added_doc_lines "$docrepo" "$sha")
printf '%s\n' "$lines" | grep -q '^README\.md:2:two$' || bad "added doc line was not path:line:text"
printf 'README.md:1:hello\n' | review_added_doc_lines || bad "doc stage did not pass"
rm -rf "$docrepo"

if [[ $fail -ne 0 ]]; then
  say "hits:"
  cat "$hits" >&2 || true
  exit 1
fi

say "fixture hits:"
cat "$hits"
say "PASS"
