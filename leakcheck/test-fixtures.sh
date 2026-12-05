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

git_id() {
  git -C "$1" config user.email "test@example.com"
  git -C "$1" config user.name "test"
}

token_line() {
  grep '^Token ghp_' "$root/fixtures/canaries.md"
}

# awk-without-intervals: brace repeats are literal in older mawk, so the pin
# lookup and the reason check must not use them.
if grep -E '\{[0-9]+(,[0-9]*)?\}' "$root/install-gitleaks.sh" "$root/scan.sh" >/dev/null; then
  bad "awk-without-intervals: an awk program uses a brace repeat"
fi
pin_got=$(bash --noprofile --norc -c 'source "$1"; checksum_of "$2" "$3"' bash \
  "$root/install-gitleaks.sh" "gitleaks_8.30.1_linux_x64.tar.gz" "$root/gitleaks.sha256")
pin_want=$(python3 -c '
import pathlib
asset = "gitleaks_8.30.1_linux_x64.tar.gz"
for line in pathlib.Path("'"$root"'/gitleaks.sha256").read_text().splitlines():
    parts = line.split()
    if len(parts) >= 2 and parts[1] == asset and len(parts[0]) == 64 and all(c in "0123456789abcdef" for c in parts[0]):
        print(parts[0])
        break
')
[[ "$pin_got" == "$pin_want" && -n "$pin_got" ]] || bad "awk-without-intervals: checksum lookup"
short_reason=$(mktemp)
printf '%s\n' '[[allowlists]]' 'paths = [' '# reason: short' "'''x'''" ']' >"$short_reason"
if check_reasons "$short_reason" 2>/dev/null; then
  bad "awk-without-intervals: a short reason was accepted"
fi
long_reason=$(mktemp)
printf '%s\n' '[[allowlists]]' 'paths = [' '# reason: 123456789012' "'''x'''" ']' >"$long_reason"
if ! check_reasons "$long_reason" 2>/dev/null; then
  bad "awk-without-intervals: a 12-character reason was rejected"
fi
rm -f "$short_reason" "$long_reason"
say "ok awk-without-intervals"

# scanner-error-refuses: gitleaks exit 1 with no report must not count as clean.
fake=$(mktemp)
cat >"$fake" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$fake"
if LEAKCHECK_GITLEAKS="$fake" LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$repo" --no-git >/dev/null 2>"$empty.scanerr"; then
  bad "scanner-error-refuses: a scanner error was treated as a clean scan"
fi
grep -q 'scanner failed' "$empty.scanerr" || bad "scanner-error-refuses: missing scanner-failed line"
rm -f "$fake"
say "ok scanner-error-refuses"

# suppression-ignored: allow comments and .gitleaksignore must not hide a hit.
supp=$(mktemp -d)
printf '%s gitleaks:allow\n' "$(token_line)" >"$supp/secret.txt"
if LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$supp" --no-git >"$supp/hits.txt" 2>"$supp/err.txt"; then
  bad "suppression-ignored: an allow comment hid the hit"
fi
grep -q '^secret\.txt:[0-9][0-9]*:github-pat$' "$supp/hits.txt" || bad "suppression-ignored: allow comment was not reported"
printf 'fingerprint\n' >"$supp/.gitleaksignore"
if LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$supp" --no-git >/dev/null 2>"$supp/ign.txt"; then
  bad "suppression-ignored: .gitleaksignore was accepted"
fi
grep -q 'gitleaksignore is present' "$supp/ign.txt" || bad "suppression-ignored: missing ignore-file refusal"
rm -rf "$supp"
say "ok suppression-ignored"

# merge-resolution-hit: a line that exists only in the merge result is a hit.
merge=$(mktemp -d)
git init -q -b main "$merge"
git_id "$merge"
echo base >"$merge/file.txt"
git -C "$merge" add file.txt
git -C "$merge" commit -q -m base
git -C "$merge" checkout -q -b feature
echo feature >"$merge/file.txt"
git -C "$merge" add file.txt
git -C "$merge" commit -q -m feature
git -C "$merge" checkout -q main
echo mainline >"$merge/file.txt"
git -C "$merge" add file.txt
git -C "$merge" commit -q -m mainline
git -C "$merge" checkout -q feature
git -C "$merge" merge --no-commit main >/dev/null 2>&1 || true
echo resolved >"$merge/file.txt"
token_line >"$merge/only.txt"
git -C "$merge" add file.txt only.txt
git -C "$merge" commit -q -m 'merge main'
if LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$merge" --range "main..HEAD" >"$merge/hits.txt" 2>"$merge/err.txt"; then
  bad "merge-resolution-hit: merge-only line was missed"
fi
grep -q '^only\.txt:[0-9][0-9]*:github-pat$' "$merge/hits.txt" || bad "merge-resolution-hit: only.txt was not reported"
rm -rf "$merge"
say "ok merge-resolution-hit"

# private-remote-new-branch: a commit that exists only on another remote is scanned.
priv=$(mktemp -d)
git init -q -b main "$priv/src"
git_id "$priv/src"
git init -q --bare "$priv/origin.git"
git init -q --bare "$priv/private.git"
echo clean >"$priv/src/README.md"
git -C "$priv/src" add README.md
git -C "$priv/src" commit -q -m clean
git -C "$priv/src" remote add origin "$priv/origin.git"
git -C "$priv/src" remote add private "$priv/private.git"
git -C "$priv/src" -c core.hooksPath="$root/hooks" push -q origin HEAD:refs/heads/main
token_line >>"$priv/src/README.md"
git -C "$priv/src" add README.md
git -C "$priv/src" commit -q -m leak
git --git-dir "$priv/private.git" fetch -q "$priv/src" HEAD:refs/heads/secret
git -C "$priv/src" fetch -q private
set +e
LEAKCHECK_DENYLIST="$empty" git -C "$priv/src" -c core.hooksPath="$root/hooks" push origin HEAD:refs/heads/scratch >"$priv/push.txt" 2>&1
priv_code=$?
set -e
[[ $priv_code -ne 0 ]] || bad "private-remote-new-branch: the public push was accepted"
grep -q 'README\.md:[0-9][0-9]*:github-pat' "$priv/push.txt" || bad "private-remote-new-branch: hit was not reported"
if git --git-dir "$priv/origin.git" rev-parse --verify --quiet refs/heads/scratch >/dev/null; then
  bad "private-remote-new-branch: scratch ref was created"
fi
rm -rf "$priv"
say "ok private-remote-new-branch"

# bare-push: a bare repository can push, and a leak there is still refused.
barep=$(mktemp -d)
git init -q -b main "$barep/src"
git_id "$barep/src"
echo clean >"$barep/src/README.md"
git -C "$barep/src" add README.md
git -C "$barep/src" commit -q -m clean
git clone -q --bare "$barep/src" "$barep/bare.git"
git init -q --bare "$barep/dest.git"
git -C "$barep/bare.git" remote remove origin
git -C "$barep/bare.git" remote add origin "$barep/dest.git"
git -C "$barep/bare.git" -c core.hooksPath="$root/hooks" push -q origin HEAD:refs/heads/main \
  || bad "bare-push: a clean bare push was refused"
token_line >>"$barep/src/README.md"
git -C "$barep/src" add README.md
git -C "$barep/src" commit -q -m leak
git -C "$barep/bare.git" fetch -q "$barep/src" HEAD:refs/heads/main
set +e
LEAKCHECK_DENYLIST="$empty" git -C "$barep/bare.git" -c core.hooksPath="$root/hooks" push origin HEAD:refs/heads/scratch >"$barep/push.txt" 2>&1
bare_code=$?
set -e
[[ $bare_code -ne 0 ]] || bad "bare-push: a leak in a bare repo was accepted"
grep -q 'README\.md:[0-9][0-9]*:github-pat' "$barep/push.txt" || bad "bare-push: hit was not reported"
rm -rf "$barep"
say "ok bare-push"

# chain-repo-hooks: repository hooks still run, and a failed scan skips pre-push.
chain=$(mktemp -d)
git init -q -b main "$chain/src"
git_id "$chain/src"
git init -q --bare "$chain/dest.git"
mkdir -p "$chain/src/.git/hooks"
trace="$chain/trace"
cat >"$chain/src/.git/hooks/pre-commit" <<EOF
#!/bin/sh
echo PRE-COMMIT >>"$trace"
EOF
cat >"$chain/src/.git/hooks/pre-push" <<EOF
#!/bin/sh
echo "PRE-PUSH \$1" >>"$trace"
cat >>"$trace.stdin"
EOF
chmod +x "$chain/src/.git/hooks/pre-commit" "$chain/src/.git/hooks/pre-push"
for hookname in pre-commit pre-push commit-msg update post-merge; do
  [[ "$(readlink "$root/hooks/$hookname")" == dispatch ]] || bad "chain-repo-hooks: $hookname does not forward"
done
echo clean >"$chain/src/README.md"
git -C "$chain/src" add README.md
git -C "$chain/src" -c core.hooksPath="$root/hooks" commit -q -m clean
grep -q '^PRE-COMMIT$' "$trace" || bad "chain-repo-hooks: pre-commit did not run"
git -C "$chain/src" remote add origin "$chain/dest.git"
git -C "$chain/src" -c core.hooksPath="$root/hooks" push -q origin HEAD:refs/heads/main
grep -q '^PRE-PUSH origin$' "$trace" || bad "chain-repo-hooks: pre-push did not run"
[[ -s "$trace.stdin" ]] || bad "chain-repo-hooks: pre-push did not receive the ref list"
before=$(grep -c '^PRE-PUSH ' "$trace" || true)
token_line >>"$chain/src/README.md"
git -C "$chain/src" add README.md
git -C "$chain/src" commit -q -m leak
set +e
LEAKCHECK_DENYLIST="$empty" git -C "$chain/src" -c core.hooksPath="$root/hooks" push origin HEAD:refs/heads/scratch >"$chain/push.txt" 2>&1
chain_code=$?
set -e
[[ $chain_code -ne 0 ]] || bad "chain-repo-hooks: leak push was accepted"
after=$(grep -c '^PRE-PUSH ' "$trace" || true)
[[ "$before" == "$after" ]] || bad "chain-repo-hooks: repository pre-push ran after a failed scan"
rm -rf "$chain"
say "ok chain-repo-hooks"

# xdg-config-unchanged: verify.sh must not let bootstrap write an inherited git config.
if awk '
  /\$repo\/bootstrap\.sh/ && $0 !~ /GIT_CONFIG_GLOBAL/ && $0 !~ /-x / { found = 1 }
  END { exit (found ? 0 : 1) }
' "$repo/.claude/skills/verify-home/verify.sh"; then
  bad "xdg-config-unchanged: a bootstrap launch is not isolated"
fi
grep -q 'GIT_CONFIG_GLOBAL=' "$repo/.claude/skills/verify-home/verify.sh" || bad "xdg-config-unchanged: missing GIT_CONFIG_GLOBAL"
grep -q 'XDG_CONFIG_HOME=' "$repo/.claude/skills/verify-home/verify.sh" || bad "xdg-config-unchanged: missing XDG_CONFIG_HOME"
vhome=$(mktemp -d)
if ! VERIFY_HOME_OUT="$vhome" "$repo/.claude/skills/verify-home/verify.sh" links >"$vhome/run.txt" 2>&1; then
  bad "xdg-config-unchanged: verify links failed"
  cat "$vhome/run.txt" >&2
fi
grep -q 'PASS  links: caller git config unchanged' "$vhome/summary.txt" || bad "xdg-config-unchanged: sentinel was not checked"
rm -rf "$vhome"
say "ok xdg-config-unchanged"

if [[ $fail -ne 0 ]]; then
  say "hits:"
  cat "$hits" >&2 || true
  exit 1
fi

say "fixture hits:"
cat "$hits"
say "PASS"
