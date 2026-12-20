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

# 366c672 split $commits and disabled SC2086 twice. An array is the fix.
old_scan=$(mktemp)
git -C "$repo" show '366c672906b32cd3503e0823c8e5c47ab4e437e1:leakcheck/scan.sh' >"$old_scan"
old_disables=$(grep -c 'shellcheck disable=SC2086' "$old_scan" || true)
[[ "$old_disables" -eq 2 ]] || bad "the shellcheck ban would not catch 366c672 (got $old_disables)"
if grep -n 'shellcheck disable' "$root/scan.sh"; then
  bad "scan.sh disables shellcheck; pass the words as an array"
fi

# The hook runs whatever bash is on PATH, and macOS ships 3.2. A builtin that
# arrived in bash 4 fails there, and so does expanding an empty array.
if grep -n -E 'mapfile|readarray|declare -A|local -A' "$root/scan.sh" "$root/docstage.sh" "$root/hooks/dispatch" "$root/hooks/scan-push"; then
  bad "a scan script uses a bash 4 builtin; macOS ships bash 3.2"
fi
rm -f "$old_scan"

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
need wrap.md denylist
need wrap.md denylist-context
need edges.md private-box-path
need edges.md tracker-id
need edges.md email-address

if grep -q '^context\.md:' "$hits"; then
  bad "context.md is left to the doc stage"
  grep '^context\.md:' "$hits" >&2
fi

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

# public-context: the doc stage used to drop its input and return 0.
# The same two rules apply to commit messages.
printf 'README.md:1:Use ~/%s/%s\n' code home | review_added_doc_lines || bad "public checkout path was blocked"
printf 'README.md:1:Look in ~/%s for clones\n' projects | review_added_doc_lines || bad "tilde projects was blocked"
printf 'README.md:1:%s-17 stays\n' QR | review_added_doc_lines || bad "two-letter id was blocked"
printf 'README.md:1:%s-256 stays\n' SHA | review_added_doc_lines || bad "hash name was blocked"
# doc_records <file> <name>: one name:line:text record per non-empty line.
doc_records() {
  local n=0 text
  while IFS= read -r text || [[ -n $text ]]; do
    n=$((n + 1))
    [[ -z $text ]] && continue
    printf '%s:%s:%s\n' "$2" "$n" "$text"
  done <"$1"
}
doc_records "$root/fixtures/context.md" context.md | review_added_doc_lines >"$work/stage.txt" || true
paths=$(grep -c '^context\.md:[0-9][0-9]*:private-checkout$' "$work/stage.txt" || true)
[[ "$paths" -eq 3 ]] || bad "expected 3 private checkouts, got $paths"
paths=$(grep -c '^context\.md:[0-9][0-9]*:decision-ledger$' "$work/stage.txt" || true)
[[ "$paths" -eq 2 ]] || bad "expected 2 ledger references, got $paths"
# Every negative line passes the doc stage too.
if ! doc_records "$root/fixtures/negatives.md" negatives.md | review_added_doc_lines >"$work/negatives-stage.txt"; then
  bad "doc stage blocked a line in negatives.md"
  cat "$work/negatives-stage.txt" >&2
fi

# The private-checkout and decision-ledger rules, run on a throwaway repository.
# Its lines come from fixtures/context.md, and printf builds the other ids, so
# no real path or reference is needed. The repository gets its own copy of
# leakcheck/, so that copy's scanner treats it as this checkout.
syn="$work/synthetic"
syn_git() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$syn" -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false "$@"; }
mkdir -p "$syn"
syn_git init -q -b main
syn_git commit -q --allow-empty -m base
base_sha=$(syn_git rev-parse HEAD)
cp -R "$root" "$syn/leakcheck"
own="$syn/leakcheck/scan.sh"
mkdir -p "$syn/global"
sed -n 1p "$root/fixtures/context.md" >"$syn/README.md"
sed -n 3p "$root/fixtures/context.md" >"$syn/global/AGENTS.md"
syn_git add README.md global/AGENTS.md
syn_git commit -q -m "Add setup notes"
path_sha=$(syn_git rev-parse HEAD)
if LEAKCHECK_DENYLIST="$empty" "$own" --source "$syn" --range "${path_sha}^..${path_sha}" >"$work/path-hits.txt" 2>"$work/path-err.txt"; then
  bad "private-checkout: the synthetic commit was clean"
fi
grep -q '^README.md:[0-9][0-9]*:private-checkout$' "$work/path-hits.txt" || bad "private-checkout: README in the synthetic commit was missed"
grep -q '^global/AGENTS.md:[0-9][0-9]*:private-checkout$' "$work/path-hits.txt" || bad "private-checkout: AGENTS in the synthetic commit was missed"
grep -q 'use ~/code/home' "$work/path-err.txt" || bad "private-checkout: error did not name ~/code/home"
if added_doc_lines "$syn" "$path_sha" | review_added_doc_lines >"$work/path-docs.txt"; then
  bad "review_added_doc_lines returned 0 on the synthetic commit"
fi
grep -q '^README.md:[0-9][0-9]*:private-checkout$' "$work/path-docs.txt" || bad "doc stage missed the synthetic README line"
grep -q '^global/AGENTS.md:[0-9][0-9]*:private-checkout$' "$work/path-docs.txt" || bad "doc stage missed the synthetic AGENTS line"

syn_git commit -q --allow-empty -m "Refresh the README" -m "$(sed -n 5p "$root/fixtures/context.md")"
led_sha=$(syn_git rev-parse HEAD)
if LEAKCHECK_DENYLIST="$empty" "$own" --source "$syn" --range "${led_sha}^..${led_sha}" >"$work/led-hits.txt" 2>"$work/led-err.txt"; then
  bad "decision-ledger: the synthetic commit was clean"
fi
grep -q "^commit:${led_sha}:decision-ledger$" "$work/led-hits.txt" || bad "decision-ledger: commit message was not scanned"
grep -q 'remove the ledger reference' "$work/led-err.txt" || bad "decision-ledger: error did not name the fix"

# An id in a doc line and in a commit message blocks in this checkout.
sed -n 7p "$root/fixtures/context.md" >"$syn/notes.md"
syn_git add notes.md
syn_git commit -q -m "$(printf 'Add %s-%s model' B 52)"
id_sha=$(syn_git rev-parse HEAD)
if LEAKCHECK_DENYLIST="$empty" "$own" --source "$syn" --range "${id_sha}^..${id_sha}" >"$work/id-hits.txt" 2>/dev/null; then
  bad "decision-ledger: an id in this checkout was clean"
fi
grep -q '^notes.md:1:decision-ledger$' "$work/id-hits.txt" || bad "decision-ledger: the id in notes.md was missed"
grep -q "^commit:${id_sha}:decision-ledger$" "$work/id-hits.txt" || bad "decision-ledger: the id in the commit message was missed"

# Code in this checkout passes. The two rules read doc lines and commit messages.
printf 'MODEL = "%s-%s"\n' F 16 >"$syn/app.py"
printf '{"supplement": "%s-%s"}\n' B 12 >"$syn/data.json"
printf 'Part %s-%s\n' B 52 >"$syn/notes.txt"
printf 'cd ~/%s/%s/app\n' work projects >"$syn/run.sh"
syn_git add app.py data.json notes.txt run.sh
syn_git commit -q -m "Add the model"
code_sha=$(syn_git rev-parse HEAD)
if ! LEAKCHECK_DENYLIST="$empty" "$own" --source "$syn" --range "${code_sha}^..${code_sha}" >"$work/code-hits.txt" 2>&1; then
  bad "public-context: code in this checkout was blocked"
  cat "$work/code-hits.txt" >&2
fi

# bootstrap.sh installs the hook for every repository. Scanned by this
# checkout's scanner, every commit above comes from another repository and passes.
if ! LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$syn" --range "${base_sha}..${code_sha}" >"$work/other-hits.txt" 2>&1; then
  bad "public-context: another repository was blocked"
  cat "$work/other-hits.txt" >&2
fi

# Scan main's tree with this checkout's allowlists, the ones a push from here gets.
wt=$(mktemp -d)
git -C "$repo" worktree add --detach "$wt" origin/main >/dev/null
if ! LEAKCHECK_DENYLIST="$empty" run_gitleaks "$wt" "" 1 "$repo" >"$work/main-hits.txt" 2>"$work/main-err.txt" || [[ -s $work/main-hits.txt ]]; then
  bad "origin/main tree is not quiet"
  cat "$work/main-hits.txt" "$work/main-err.txt" >&2
fi
git -C "$repo" log -1 --format=%B origin/main | strip_identity_trailers | scan_text_blob "$repo" commit main >"$work/main-msg.txt" || true
if [[ -s $work/main-msg.txt ]]; then
  bad "origin/main commit message is not quiet"
  cat "$work/main-msg.txt" >&2
fi
git -C "$repo" worktree remove --force "$wt" >/dev/null

# A push of this checkout allowlists leakcheck/fixtures. The doc stage must too.
if git -C "$repo" rev-parse --verify --quiet origin/main >/dev/null; then
  if ! LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$repo" --range "origin/main..HEAD" >"$work/push-range.txt" 2>"$work/push-range.err"; then
    bad "home push range is not clean"
    cat "$work/push-range.txt" >&2
  fi
fi

# Which repository the two rules apply to. $own is the synthetic checkout's own
# copy of the scanner, so $syn stands in for this repository and the cases below
# are the ones a path comparison gets wrong.
# A separate clone sits elsewhere on disk and shares the root commit.
clone="$work/clone-of-home"
GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git clone -q "$syn" "$clone"
if LEAKCHECK_DENYLIST="$empty" "$own" --source "$clone" --range "${id_sha}^..${id_sha}" >"$work/clone-hits.txt" 2>/dev/null; then
  bad "scope: a separate clone of this repository was clean"
fi
grep -q '^notes.md:1:decision-ledger$' "$work/clone-hits.txt" || bad "scope: the doc line in a separate clone was missed"
grep -q "^commit:${id_sha}:decision-ledger$" "$work/clone-hits.txt" || bad "scope: the commit message in a separate clone was missed"

# A symlink reaches the same repository. git reports the resolved path and the
# hook path keeps the link, so the two spellings never matched.
ln -s "$syn" "$work/home-by-symlink"
if LEAKCHECK_DENYLIST="$empty" "$own" --source "$work/home-by-symlink" --range "${id_sha}^..${id_sha}" >"$work/link-hits.txt" 2>/dev/null; then
  bad "scope: this repository behind a symlink was clean"
fi
grep -q "^commit:${id_sha}:decision-ledger$" "$work/link-hits.txt" || bad "scope: the commit message behind a symlink was missed"

# A repository nested inside the checkout has its own root commit, so its text
# skips the rules. Its path sits under the checkout.
nested="$syn/vendor-app"
nested_git() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$nested" -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false "$@"; }
mkdir -p "$nested"
nested_git init -q -b main
printf 'Part %s-%s is the one it ships with.\n' B 52 >"$nested/README.md"
nested_git add README.md
nested_git commit -q -m "$(printf 'Add %s-%s model' B 52)"
nested_sha=$(nested_git rev-parse HEAD)
if ! LEAKCHECK_DENYLIST="$empty" "$own" --source "$nested" --new-branch "$nested_sha" >"$work/nested-hits.txt" 2>&1; then
  bad "scope: a repository nested inside the checkout was blocked"
  cat "$work/nested-hits.txt" >&2
fi

# The roots come from every ref, so a checkout on an unborn orphan branch still
# knows which repository it is.
syn_branch=$(syn_git symbolic-ref --short HEAD)
syn_git checkout -q --orphan unborn
if LEAKCHECK_DENYLIST="$empty" "$own" --source "$clone" --range "${id_sha}^..${id_sha}" >"$work/orphan-hits.txt" 2>/dev/null; then
  bad "scope: a clone was clean while this checkout sat on an unborn branch"
fi
syn_git checkout -q -f "$syn_branch"

# A scanner whose checkout history cannot be read runs the rules for every
# repository instead of skipping them, and says why.
nogit="$work/scanner-without-history"
mkdir -p "$nogit"
cp -R "$syn/leakcheck" "$nogit/leakcheck"
if GIT_CEILING_DIRECTORIES="$work" LEAKCHECK_DENYLIST="$empty" "$nogit/leakcheck/scan.sh" --source "$clone" --range "${id_sha}^..${id_sha}" >"$work/nogit-hits.txt" 2>"$work/nogit-err.txt"; then
  bad "scope: a scanner without readable history let a ledger id through"
fi
grep -q "^commit:${id_sha}:decision-ledger$" "$work/nogit-hits.txt" || bad "scope: a scanner without readable history missed the commit message"
grep -q 'cannot read the history' "$work/nogit-err.txt" || bad "scope: a scanner without readable history did not say why"

# core.quotePath wraps a non-ASCII path in quotes and C escapes. The extension
# check read the quoted spelling, so the file's added lines skipped both rules.
utf8=$(printf 'ledger-caf\303\251.md')
sed -n 7p "$root/fixtures/context.md" >"$syn/$utf8"
syn_git add -- "$utf8"
syn_git commit -q -m "Add a short note"
utf8_sha=$(syn_git rev-parse HEAD)
if LEAKCHECK_DENYLIST="$empty" "$own" --source "$syn" --range "${utf8_sha}^..${utf8_sha}" >"$work/utf8-hits.txt" 2>/dev/null; then
  bad "quoted path: a doc file with a non-ASCII name was clean"
fi
grep -q "^${utf8}:1:decision-ledger$" "$work/utf8-hits.txt" || bad "quoted path: the line under a non-ASCII name was missed"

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
if LEAKCHECK_ALLOW_SCANNER=1 LEAKCHECK_GITLEAKS="$fake" LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$repo" --no-git >/dev/null 2>"$empty.scanerr"; then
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
git -C "$chain/src" worktree add -q "$chain/wt"
: >"$trace"
git -C "$chain/wt" -c core.hooksPath="$root/hooks" push -q origin HEAD:refs/heads/wt
grep -q '^PRE-PUSH origin$' "$trace" || bad "chain-repo-hooks: worktree pre-push did not run"
# A push from a linked worktree sets an absolute GIT_DIR, which wins over -C.
# It must not make this unrelated repository look like the one that owns the
# hook, or the rules that belong to that one would reject this push.
printf 'Part %s-%s is the one it ships with.\n' B 52 >"$chain/wt/PARTS.md"
git -C "$chain/wt" add PARTS.md
git -C "$chain/wt" commit -q -m "$(printf 'Add %s-%s model' B 52)"
set +e
LEAKCHECK_DENYLIST="$empty" git -C "$chain/wt" -c core.hooksPath="$root/hooks" push origin HEAD:refs/heads/wt-docs >"$chain/wt-push.txt" 2>&1
wt_code=$?
set -e
if [[ $wt_code -ne 0 ]]; then
  bad "chain-repo-hooks: a worktree push of an unrelated repository was blocked"
  cat "$chain/wt-push.txt" >&2
fi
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
  /\$repo\/bootstrap\.sh/ && $0 !~ /GIT_CONFIG_GLOBAL/ && $0 !~ /isolated / && $0 !~ /-x / { found = 1 }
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

# global-hook-path: git init still works, and updateInstead still updates the work tree.
ghp=$(mktemp -d)
git config --file "$ghp/gc" core.hooksPath "$root/hooks" || true
GIT_CONFIG_GLOBAL="$ghp/gc" git config --global user.email "test@example.com"
GIT_CONFIG_GLOBAL="$ghp/gc" git config --global user.name "test"
GIT_CONFIG_GLOBAL="$ghp/gc" git config --global init.defaultBranch main
if ! GIT_CONFIG_GLOBAL="$ghp/gc" git init -q "$ghp/new" >"$ghp/init.txt" 2>&1; then
  bad "global-hook-path: git init failed"
  cat "$ghp/init.txt" >&2
fi
[[ -f "$ghp/new/.git/HEAD" ]] || bad "global-hook-path: git init wrote no HEAD"
if ! GIT_CONFIG_GLOBAL="$ghp/gc" git init -q --bare "$ghp/bare.git" >"$ghp/bare.txt" 2>&1; then
  bad "global-hook-path: git init --bare failed"
fi
mkdir "$ghp/exist"
if ! GIT_CONFIG_GLOBAL="$ghp/gc" git init -q "$ghp/exist" >"$ghp/exist.txt" 2>&1; then
  bad "global-hook-path: git init in an existing directory failed"
fi
GIT_CONFIG_GLOBAL="$ghp/gc" git init -q -b main "$ghp/dest"
echo base >"$ghp/dest/f"
git -C "$ghp/dest" add f
GIT_CONFIG_GLOBAL="$ghp/gc" git -C "$ghp/dest" commit -qm base
git -C "$ghp/dest" config receive.denyCurrentBranch updateInstead
GIT_CONFIG_GLOBAL="$ghp/gc" git clone -q "$ghp/dest" "$ghp/src"
echo more >"$ghp/src/g"
git -C "$ghp/src" add g
GIT_CONFIG_GLOBAL="$ghp/gc" git -C "$ghp/src" commit -qm more
if ! GIT_CONFIG_GLOBAL="$ghp/gc" git -C "$ghp/src" push -q origin HEAD:main >"$ghp/push.txt" 2>&1; then
  bad "global-hook-path: updateInstead push failed"
  cat "$ghp/push.txt" >&2
fi
[[ -f "$ghp/dest/g" ]] || bad "global-hook-path: updateInstead left the work tree stale"
rm -rf "$ghp"
say "ok global-hook-path"

# saved-hooks-path: the global hook directory bootstrap replaced still runs.
saved=$(mktemp -d)
git init -q -b main "$saved/src"
git_id "$saved/src"
git init -q --bare "$saved/dest.git"
mkdir -p "$saved/old" "$saved/home" "$saved/src/hookdir"
printf '#!/bin/sh\ntouch "%s/ran"\n' "$saved" >"$saved/old/pre-push"
printf '#!/bin/sh\ntouch "%s/committed"\n' "$saved" >"$saved/src/hookdir/commit-msg"
chmod +x "$saved/old/pre-push" "$saved/src/hookdir/commit-msg"
saved_git() {
  HOME="$saved/home" GIT_CONFIG_GLOBAL="$saved/home/.gitconfig" XDG_CONFIG_HOME="$saved/home/xdg" "$@"
}
saved_git git config --global core.hooksPath "$saved/old"
saved_git "$repo/bootstrap.sh" --no-plugins >"$saved/boot.txt"
grep -q 'backup  core.hooksPath' "$saved/boot.txt" || bad "saved-hooks-path: bootstrap did not save the old path"
echo clean >"$saved/src/README.md"
git -C "$saved/src" add README.md
saved_git git -C "$saved/src" commit -q -m clean
git -C "$saved/src" remote add origin "$saved/dest.git"
real_bin="$HOME/.local/share/leakcheck/gitleaks"
if ! saved_git env LEAKCHECK_GITLEAKS="$real_bin" git -C "$saved/src" push -q origin HEAD:refs/heads/main; then
  bad "saved-hooks-path: clean push failed"
fi
[[ -f "$saved/ran" ]] || bad "saved-hooks-path: the replaced pre-push did not run"
# A relative saved path is resolved from the work tree.
saved_git git config --global core.hooksPath hookdir
rm -f "$saved/home/.config/leakcheck/hooksPath.bak"
saved_git "$repo/bootstrap.sh" --no-plugins >/dev/null
printf 'two\n' >>"$saved/src/README.md"
git -C "$saved/src" add README.md
saved_git git -C "$saved/src" commit -q -m two
[[ -f "$saved/committed" ]] || bad "saved-hooks-path: a relative commit-msg hook did not run"
bak=$(cat "$saved/home/.config/leakcheck/hooksPath.bak")
saved_git "$repo/bootstrap.sh" --no-plugins >/dev/null
[[ "$(cat "$saved/home/.config/leakcheck/hooksPath.bak")" == "$bak" ]] || bad "saved-hooks-path: a second bootstrap replaced the saved path"
[[ "$bak" != "$root/hooks" ]] || bad "saved-hooks-path: the saved path is the leakcheck directory"
rm -rf "$saved"
say "ok saved-hooks-path"

# message-tag-path: a commit message, an annotated tag, and a file name are scanned.
mtp=$(mktemp -d)
git init -q -b main "$mtp/src"
git_id "$mtp/src"
git init -q --bare "$mtp/dest.git"
echo clean >"$mtp/src/README.md"
git -C "$mtp/src" add README.md
git -C "$mtp/src" commit -q -m clean
git -C "$mtp/src" -c core.hooksPath="$root/hooks" push -q "$mtp/dest.git" HEAD:refs/heads/main
ticket_key=$(printf '%s-%s' QR 17)
git -C "$mtp/src" commit -q --allow-empty -m "Fixes ticket ${ticket_key}"
set +e
LEAKCHECK_DENYLIST="$empty" git -C "$mtp/src" -c core.hooksPath="$root/hooks" push "$mtp/dest.git" HEAD:refs/heads/msg >"$mtp/msg.txt" 2>&1
msg_code=$?
set -e
[[ $msg_code -ne 0 ]] || bad "message-tag-path: a commit message was not scanned"
grep -q 'commit:.*:tracker-id' "$mtp/msg.txt" || bad "message-tag-path: commit message hit was not commit:sha:rule"
git -C "$mtp/src" reset -q --hard HEAD~1
git -C "$mtp/src" tag -a v2 -m "$(token_line)"
set +e
LEAKCHECK_DENYLIST="$empty" git -C "$mtp/src" -c core.hooksPath="$root/hooks" push "$mtp/dest.git" v2 >"$mtp/tag.txt" 2>&1
tag_code=$?
set -e
[[ $tag_code -ne 0 ]] || bad "message-tag-path: a tag message was not scanned"
grep -q 'tag:v2:github-pat' "$mtp/tag.txt" || bad "message-tag-path: tag hit was not tag:name:rule"
path_name=$(printf '%s@%s.%s.txt' sam.synthetic quinnmail example)
printf 'name\n' >"$mtp/src/$path_name"
git -C "$mtp/src" add "$path_name"
git -C "$mtp/src" commit -q -m name
set +e
LEAKCHECK_DENYLIST="$empty" git -C "$mtp/src" -c core.hooksPath="$root/hooks" push "$mtp/dest.git" HEAD:refs/heads/path >"$mtp/path.txt" 2>&1
path_code=$?
set -e
[[ $path_code -ne 0 ]] || bad "message-tag-path: a file name was not scanned"
grep -q "path:${path_name}:email-address" "$mtp/path.txt" || bad "message-tag-path: path hit was not path:name:rule"
rm -rf "$mtp"
say "ok message-tag-path"

# identity-trailer: Co-authored-by and Signed-off-by drop only an email in <>.
# The name, a Reviewed-by line, a tag message, and a token stay in the scan.
ident_repo() {
  local dir
  dir=$(mktemp -d)
  git init -q -b main "$dir/src"
  git_id "$dir/src"
  git init -q --bare "$dir/dest.git"
  echo clean >"$dir/src/README.md"
  git -C "$dir/src" add README.md
  git -C "$dir/src" commit -q -m base
  printf '%s\n' "$dir"
}
who=$(printf '%s <%s@%s.%s>' Quinn quinn quinnmail example)
ident=$(ident_repo)
git -C "$ident/src" commit -q --allow-empty -m "note" -m "Co-authored-by: ${who}"
if ! LEAKCHECK_DENYLIST="$empty" git -C "$ident/src" -c core.hooksPath="$root/hooks" push -q "$ident/dest.git" HEAD:refs/heads/main; then
  bad "identity-trailer: a co-author mailbox was scanned"
fi
rm -rf "$ident"
ident=$(ident_repo)
git -C "$ident/src" commit -q --allow-empty -m "note" -m "Signed-off-by: ${who}"
if ! LEAKCHECK_DENYLIST="$empty" git -C "$ident/src" -c core.hooksPath="$root/hooks" push -q "$ident/dest.git" HEAD:refs/heads/main; then
  bad "identity-trailer: a signed-off mailbox was scanned"
fi
rm -rf "$ident"
ident=$(ident_repo)
git -C "$ident/src" commit -q --allow-empty -m "write to ${who}"
set +e
LEAKCHECK_DENYLIST="$empty" git -C "$ident/src" -c core.hooksPath="$root/hooks" push "$ident/dest.git" HEAD:refs/heads/main >"$ident/body.txt" 2>&1
ident_code=$?
set -e
[[ $ident_code -ne 0 ]] || bad "identity-trailer: a mailbox in the message body was accepted"
grep -q 'commit:.*:email-address' "$ident/body.txt" || bad "identity-trailer: body mailbox was not reported"
rm -rf "$ident"
ident=$(ident_repo)
git -C "$ident/src" commit -q --allow-empty -m "subject" -m "Reviewed-by: $(token_line)"
set +e
LEAKCHECK_DENYLIST="$empty" git -C "$ident/src" -c core.hooksPath="$root/hooks" push "$ident/dest.git" HEAD:refs/heads/main >"$ident/review.txt" 2>&1
ident_code=$?
set -e
[[ $ident_code -ne 0 ]] || bad "identity-trailer: a Reviewed-by token was accepted"
grep -q 'commit:.*:github-pat' "$ident/review.txt" || bad "identity-trailer: Reviewed-by token was not reported"
rm -rf "$ident"
ident=$(ident_repo)
other=$(printf '%s@%s.%s' zed quinnmail invalid)
git -C "$ident/src" commit -q --allow-empty -m "subject" -m "Reviewed-by: ${other}"
set +e
LEAKCHECK_DENYLIST="$empty" git -C "$ident/src" -c core.hooksPath="$root/hooks" push "$ident/dest.git" HEAD:refs/heads/main >"$ident/reviewmail.txt" 2>&1
ident_code=$?
set -e
[[ $ident_code -ne 0 ]] || bad "identity-trailer: a Reviewed-by mailbox was accepted"
grep -q 'commit:.*:email-address' "$ident/reviewmail.txt" || bad "identity-trailer: Reviewed-by mailbox was not reported"
rm -rf "$ident"
ident=$(ident_repo)
git -C "$ident/src" commit -q --allow-empty -m "subject" -m "Co-authored-by: Shipbot <${other}>"
set +e
LEAKCHECK_DENYLIST="$root/fixtures/denylist.txt" git -C "$ident/src" -c core.hooksPath="$root/hooks" push "$ident/dest.git" HEAD:refs/heads/main >"$ident/named.txt" 2>&1
ident_code=$?
set -e
[[ $ident_code -ne 0 ]] || bad "identity-trailer: a co-author name was accepted"
grep -q 'commit:.*:denylist' "$ident/named.txt" || bad "identity-trailer: co-author name was not reported"
rm -rf "$ident"
ident=$(ident_repo)
git -C "$ident/src" tag -a v9 -m "$(printf 'note\n\nReviewed-by: %s\n' "$(token_line)")"
set +e
LEAKCHECK_DENYLIST="$empty" git -C "$ident/src" -c core.hooksPath="$root/hooks" push "$ident/dest.git" tag v9 >"$ident/tag.txt" 2>&1
ident_code=$?
set -e
[[ $ident_code -ne 0 ]] || bad "identity-trailer: a tag trailer token was accepted"
grep -q 'tag:v9:github-pat' "$ident/tag.txt" || bad "identity-trailer: tag trailer token was not reported"
rm -rf "$ident"
say "ok identity-trailer"

# local-hooks-path: doctor names a repository whose own hooks path hides the scan.
lhp=$(mktemp -d)
mkdir -p "$lhp/home/src"
git init -q -b main "$lhp/home/src/proj"
git -C "$lhp/home/src/proj" config core.hooksPath .husky
git init -q -b main "$lhp/home/src/blank"
git -C "$lhp/home/src/blank" config core.hooksPath ""
git init -q -b main "$lhp/home/src/ok"
git -C "$lhp/home/src/ok" config core.hooksPath "$root/hooks"
if HOME="$lhp/home" "$root/doctor.sh" >"$lhp/out.txt" 2>"$lhp/err.txt"; then
  bad "local-hooks-path: doctor accepted a local hooks path"
fi
grep -q "$lhp/home/src/proj" "$lhp/out.txt" || bad "local-hooks-path: doctor did not name the repository"
grep -q "$lhp/home/src/blank" "$lhp/out.txt" || bad "local-hooks-path: an empty local path was ignored"
if grep -q "$lhp/home/src/ok" "$lhp/out.txt"; then
  bad "local-hooks-path: the leakcheck path was reported"
fi
rm -rf "$lhp"
say "ok local-hooks-path"

# denylist-wrap: a wrapped, double-spaced, or underscored term is still a hit.
# The fixture scan above already requires wrap.md. This block checks the
# spacing that a single fixture line cannot show on its own.
if ! grep -q '^wrap\.md:.*:denylist$' "$hits"; then
  bad "denylist-wrap: wrap.md was not a denylist hit"
fi
if ! grep -q '^wrap\.md:.*:denylist-context$' "$hits"; then
  bad "denylist-wrap: wrap.md was not a denylist-context hit"
fi
wraponly=$(mktemp -d)
printf 'the quux\nferret ran\n\ndone by\nFennel\n' >"$wraponly/a.md"
if LEAKCHECK_DENYLIST="$root/fixtures/denylist.txt" "$root/scan.sh" --source "$wraponly" --no-git >"$wraponly/hits.txt" 2>"$wraponly/err.txt"; then
  bad "denylist-wrap: a wrapped term was clean"
  cat "$wraponly/err.txt" >&2
fi
grep -q '^a\.md:.*:denylist$' "$wraponly/hits.txt" || bad "denylist-wrap: wrapped words were not a denylist hit"
grep -q '^a\.md:.*:denylist-context$' "$wraponly/hits.txt" || bad "denylist-wrap: wrapped by was not a denylist-context hit"
rm -rf "$wraponly"
say "ok denylist-wrap"

# rule-table: the table rows match a backtick path, a key before fixes, and a longer domain.
if ! grep -q '^edges\.md:.*:private-box-path$' "$hits"; then
  bad "rule-table: a backtick path was missed"
fi
if ! grep -q '^edges\.md:.*:tracker-id$' "$hits"; then
  bad "rule-table: a key before fixes was missed"
fi
if ! grep -q '^edges\.md:.*:email-address$' "$hits"; then
  bad "rule-table: a longer reserved domain was ignored"
fi
say "ok rule-table"

# skipped-files: default path skips, binary files, and fixture renames are scanned.
skip=$(mktemp -d)
token_line >"$skip/diagram.svg"
token_line >"$skip/package-lock.json"
token_line >"$skip/go.sum"
mkdir -p "$skip/node_modules"
token_line >"$skip/node_modules/x.js"
{ printf 'xxxx\0'; token_line; printf '\n'; } >"$skip/a.bin"
if LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$skip" --no-git >"$skip/hits.txt" 2>"$skip/err.txt"; then
  bad "skipped-files: an allowlisted or binary file was clean"
  cat "$skip/err.txt" >&2
fi
for skipped in diagram.svg package-lock.json go.sum node_modules/x.js a.bin; do
  grep -q "^${skipped}:.*:github-pat$" "$skip/hits.txt" || bad "skipped-files: $skipped was not reported"
done
attr=$(mktemp -d)
git init -q -b main "$attr"
git_id "$attr"
printf '* binary\n' >"$attr/.gitattributes"
token_line >"$attr/secret.txt"
git -C "$attr" add .gitattributes secret.txt
git -C "$attr" commit -q -m leak
if LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$attr" --new-branch HEAD >"$attr/hits.txt" 2>"$attr/err.txt"; then
  bad "skipped-files: a gitattributes binary file was clean"
fi
grep -q '^secret\.txt:.*:github-pat$' "$attr/hits.txt" || bad "skipped-files: gitattributes binary was not reported"
ren=$(mktemp -d)
git init -q -b main "$ren"
git_id "$ren"
mkdir -p "$ren/leakcheck/fixtures"
token_line >"$ren/leakcheck/fixtures/secret.txt"
git -C "$ren" add leakcheck/fixtures/secret.txt
git -C "$ren" commit -q -m in
if LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$ren" --no-git >"$ren/tree.txt" 2>"$ren/tree.err"; then
  bad "skipped-files: leakcheck/fixtures in another repository was ignored"
fi
mkdir -p "$ren/else"
git -C "$ren" mv leakcheck/fixtures/secret.txt else/secret.txt
git -C "$ren" commit -q -m move
if LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$ren" --range "HEAD~1..HEAD" >"$ren/hits.txt" 2>"$ren/err.txt"; then
  bad "skipped-files: a rename out of leakcheck/fixtures was clean"
fi
grep -q '^else/secret\.txt:.*:github-pat$' "$ren/hits.txt" || bad "skipped-files: renamed file was not reported"
rm -rf "$skip" "$attr" "$ren"
say "ok skipped-files"

# pr-lint-allowlist: the pr-lint fixture exemption covers only the named files in the home checkout.
plx=$(mktemp -d)
mkdir -p "$plx/.github/pr-lint/fixtures"
for f in config.json test_pr_lint.py fixtures/good.json config.json.bak test_pr_lint.py~ fixtures/good.json.orig; do
  token_line >"$plx/.github/pr-lint/$f"
done
LEAKCHECK_DENYLIST="$empty" run_gitleaks "$plx" "" 1 "$repo" >"$plx/home.txt" || true
for f in config.json test_pr_lint.py fixtures/good.json; do
  if grep -q "^\.github/pr-lint/${f//./\\.}:" "$plx/home.txt"; then
    bad "pr-lint-allowlist: $f in the home checkout was scanned"
  fi
done
for f in config.json.bak 'test_pr_lint.py~' fixtures/good.json.orig; do
  grep -q "^\.github/pr-lint/${f//./\\.}:.*:github-pat$" "$plx/home.txt" || bad "pr-lint-allowlist: backup $f was not reported"
done
LEAKCHECK_DENYLIST="$empty" run_gitleaks "$plx" "" 1 "$plx" >"$plx/other.txt" || true
for f in config.json test_pr_lint.py fixtures/good.json; do
  grep -q "^\.github/pr-lint/${f//./\\.}:.*:github-pat$" "$plx/other.txt" || bad "pr-lint-allowlist: $f in another repository was not reported"
done
rm -rf "$plx"
say "ok pr-lint-allowlist"

# scanner-pin: a program that is not gitleaks 8.30.1 does not count as a clean scan.
pin=$(mktemp -d)
token_line >"$pin/a.txt"
if LEAKCHECK_GITLEAKS=/bin/true LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$pin" --no-git >"$pin/out.txt" 2>"$pin/err.txt"; then
  bad "scanner-pin: /bin/true was accepted"
fi
grep -q 'scanner must be gitleaks 8.30.1' "$pin/err.txt" || bad "scanner-pin: missing version refusal"
rm -rf "$pin"
say "ok scanner-pin"

# unfetched-force: a force-push over a commit that was not fetched still scans.
unf=$(mktemp -d)
git init -q -b main "$unf/s"
git_id "$unf/s"
git init -q --bare "$unf/r.git"
git -C "$unf/s" commit -q --allow-empty -m a
git -C "$unf/s" push -q "$unf/r.git" HEAD:refs/heads/main
git -c core.hooksPath= clone -q -b main "$unf/r.git" "$unf/o"
git_id "$unf/o"
git -C "$unf/o" commit -q --allow-empty -m o
git -C "$unf/o" push -q origin HEAD:main
git -C "$unf/s" commit -q --allow-empty -m b
if ! git -C "$unf/s" -c core.hooksPath="$root/hooks" push -f "$unf/r.git" HEAD:refs/heads/main >"$unf/clean.txt" 2>&1; then
  bad "unfetched-force: a clean force-push was refused"
  cat "$unf/clean.txt" >&2
fi
token_line >"$unf/s/leak.txt"
git -C "$unf/s" add leak.txt
git -C "$unf/s" commit -q -m leak
set +e
LEAKCHECK_DENYLIST="$empty" git -C "$unf/s" -c core.hooksPath="$root/hooks" push -f "$unf/r.git" HEAD:refs/heads/main >"$unf/leak.txt" 2>&1
unf_code=$?
set -e
[[ $unf_code -ne 0 ]] || bad "unfetched-force: a canary force-push was accepted"
rm -rf "$unf"
say "ok unfetched-force"

# empty-range: a range with one side missing is refused. An empty real range is not a hit.
emp=$(mktemp -d)
git init -q -b main "$emp"
git_id "$emp"
token_line >"$emp/a.txt"
git -C "$emp" add a.txt
git -C "$emp" commit -qm a
sha=$(git -C "$emp" rev-parse HEAD)
if LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$emp" --range "..$sha" >"$emp/out.txt" 2>"$emp/err.txt"; then
  bad "empty-range: ..sha was accepted"
fi
grep -q 'range must name both ends' "$emp/err.txt" || bad "empty-range: missing refusal for ..sha"
if LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$emp" --range "$sha.." >"$emp/out2.txt" 2>"$emp/err2.txt"; then
  bad "empty-range: sha.. was accepted"
fi
if ! LEAKCHECK_DENYLIST="$empty" "$root/scan.sh" --source "$emp" --range "$sha..$sha" >"$emp/out3.txt" 2>"$emp/err3.txt"; then
  bad "empty-range: a range with no commits was a failure"
  cat "$emp/err3.txt" >&2
fi
grep -q "no commits in $sha..$sha" "$emp/err3.txt" || bad "empty-range: missing empty-range note"
rm -rf "$emp"
say "ok empty-range"

# bash32-empty-array: bash 3.2 with set -u treats "${arr[@]}" as unset when arr
# is empty. A branch push leaves tag_args empty, so an unguarded expansion stops
# every push from a stock macOS shell. Drop each guarded expansion, then any
# array expansion left in scan-push is unguarded.
b32=$(mktemp)
sed -E 's/\$\{([A-Za-z_][A-Za-z0-9_]*)\[@\]\+"\$\{\1\[@\]\}"//g' "$root/hooks/scan-push" >"$b32"
if grep -nE '\$\{[A-Za-z_][A-Za-z0-9_]*\[[@*]\]\}' "$b32"; then
  bad "bash32-empty-array: scan-push expands an array without the empty guard"
fi
rm -f "$b32"
# When a bash 3.2 is on this machine, push through the hook with it on PATH,
# the way git runs the hook on macOS. A clean branch and a clean annotated tag
# must go through, and a leak in either must still be refused.
bash32=""
for cand in bash32 "${LEAKCHECK_BASH32:-}"; do
  if [[ -n "$cand" ]] && command -v "$cand" >/dev/null 2>&1 \
    && [[ "$("$cand" --version 2>/dev/null)" == *"version 3.2"* ]]; then
    bash32=$(command -v "$cand")
    break
  fi
done
if [[ -n "$bash32" ]]; then
  b32d=$(mktemp -d)
  mkdir "$b32d/bin"
  ln -s "$bash32" "$b32d/bin/bash"
  git init -q --bare "$b32d/dest.git"
  git init -q -b main "$b32d/src"
  git_id "$b32d/src"
  echo clean >"$b32d/src/README.md"
  git -C "$b32d/src" add README.md
  git -C "$b32d/src" commit -q -m clean
  if ! PATH="$b32d/bin:$PATH" git -C "$b32d/src" -c core.hooksPath="$root/hooks" push -q "$b32d/dest.git" HEAD:refs/heads/main >"$b32d/clean.txt" 2>&1; then
    bad "bash32-empty-array: a clean branch push was refused under bash 3.2"
    cat "$b32d/clean.txt" >&2
  fi
  git -C "$b32d/src" tag -a clean-tag -m 'clean tag'
  if ! PATH="$b32d/bin:$PATH" git -C "$b32d/src" -c core.hooksPath="$root/hooks" push -q "$b32d/dest.git" clean-tag >"$b32d/clean-tag.txt" 2>&1; then
    bad "bash32-empty-array: a clean tag push was refused under bash 3.2"
    cat "$b32d/clean-tag.txt" >&2
  fi
  token_line >>"$b32d/src/README.md"
  git -C "$b32d/src" add README.md
  git -C "$b32d/src" commit -q -m leak
  set +e
  PATH="$b32d/bin:$PATH" LEAKCHECK_DENYLIST="$empty" git -C "$b32d/src" -c core.hooksPath="$root/hooks" push "$b32d/dest.git" HEAD:refs/heads/leak >"$b32d/leak.txt" 2>&1
  b32_code=$?
  set -e
  [[ $b32_code -ne 0 ]] || bad "bash32-empty-array: a leak push was accepted under bash 3.2"
  grep -q 'README\.md:[0-9][0-9]*:github-pat' "$b32d/leak.txt" || bad "bash32-empty-array: the leak push under bash 3.2 was not refused by the scan"
  git -C "$b32d/src" reset -q --hard HEAD~1
  git -C "$b32d/src" tag -a leak-tag -m "$(token_line)"
  set +e
  PATH="$b32d/bin:$PATH" LEAKCHECK_DENYLIST="$empty" git -C "$b32d/src" -c core.hooksPath="$root/hooks" push "$b32d/dest.git" leak-tag >"$b32d/leak-tag.txt" 2>&1
  b32_tag_code=$?
  set -e
  [[ $b32_tag_code -ne 0 ]] || bad "bash32-empty-array: a tag leak was accepted under bash 3.2"
  grep -q 'tag:leak-tag:github-pat' "$b32d/leak-tag.txt" || bad "bash32-empty-array: the tag leak under bash 3.2 was not refused by the scan"
  rm -rf "$b32d"
else
  say "skip bash32-empty-array pushes: no bash 3.2 on this machine"
fi
say "ok bash32-empty-array"

if [[ $fail -ne 0 ]]; then
  say "hits:"
  cat "$hits" >&2 || true
  exit 1
fi

say "fixture hits:"
cat "$hits"
say "PASS"
