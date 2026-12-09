# Check pushes for leaks

A push is refused when the leak scan finds a hit. The scan runs on your machine before the commits leave it. The same rules run in CI as a backstop. Git's `--no-verify` skips the hook. Do not use it, and do not point `LEAKCHECK_GITLEAKS` at another program.

## Set up the hook

The hook is `leakcheck/hooks/pre-push` in this repo. `bootstrap.sh` points Git at that directory.

1. Clone this repo and keep the clone. The hook path points at the checkout you run bootstrap from.
2. Run `bootstrap.sh` from that checkout.
3. Run `git config --global --get core.hooksPath`.
4. Confirm the printed path ends in `leakcheck/hooks`.

`bootstrap.sh --no-plugins` sets the hook path and skips the scanner download. A push is refused until the scanner is installed. Run `leakcheck/install-gitleaks.sh` to install the pinned scanner and check its checksum.

Run `bootstrap.sh` again after you move the clone. The path should follow the checkout you just used.

Git reads that directory instead of `.git/hooks`. `pre-push` runs the leak check first. When the check passes, it runs the repository's own `pre-push` with the same remote name, remote URL, and ref list, including from a linked worktree. It also runs the hook of the same name from the global directory `bootstrap.sh` replaced, when that path was saved. Git LFS installs its hook in the repository, and the upload still happens after a clean check. A failed check does not run it. Every other name in the directory runs the repository's hook of the same name. `reference-transaction` and `push-to-checkout` are not in the directory, because Git changes a built-in step when those names exist.

A repository can set its own `core.hooksPath`. Husky does this, and so does `git -c core.hooksPath=...` or a `GIT_CONFIG_*` override. Git then runs that directory and not this one, so the scan does not start. `leakcheck/doctor.sh` prints each repository under `~/src`, `~/code`, `~/projects`, `~/work`, or `~/dev` whose local path is not `leakcheck/hooks`. The per-repository fix is to call `leakcheck/hooks/scan-push` from that repository's own `pre-push`.

The push is refused when the scanner exits non-zero and writes no report. `LEAKCHECK_GITLEAKS` names the scanner program. That program is used when its `version` output is `8.30.1`. `LEAKCHECK_ALLOW_SCANNER=1` uses the program named by `LEAKCHECK_GITLEAKS` and does not check `version`. When `LEAKCHECK_GITLEAKS` is unset, the scan uses `~/.local/share/leakcheck/gitleaks`. An empty report from the scanner is a clean scan. The push is also refused when the tree contains a `.gitleaksignore` file. A `gitleaks:allow` comment does not hide a hit. A new branch is scanned even when another remote already has the commits. Lines added only in a merge resolution are part of the scan. A force-push whose remote commit is not in this clone is scanned as a new branch.

The scan reads added lines, including the new path of a rename, commit messages, annotated tag messages, added file and directory names, and the printable strings in a binary file. It does not read the author or committer header. On a `Co-authored-by` or `Signed-off-by` line, an email address inside angle brackets is not scanned. The rest of that line is scanned. Every other line is scanned, including a `Reviewed-by` line and a mailbox written in the message body. An annotated tag message is scanned the same way. `HOME` selects `~/.config/leakcheck/denylist.txt` and the installed scanner. An empty denylist file means there are no private terms.

## Read a hit

The hook prints one line per hit: `file:line:rule`.

| Rule | What matched |
| --- | --- |
| `bare-nj` | The capital letters N and J as a whole word. A plugin manifest `author` field is ignored. |
| `email-address` | An email address. Reserved `example.com`, `example.org`, `example.net`, GitHub noreply addresses, and `git@github.com` are ignored. |
| `ts-net-host` | A hostname that ends in `ts.net`. |
| `private-box-path` | A path whose first directories are workspace, home/box, or cursor/stores. |
| `private-ipv4` | An RFC 1918 address, or an address in the 100.64/10 block. |
| `tracker-id` | An uppercase project key, a hyphen, and digits, next to the word ticket, issue, fixes, closes, resolves, or linear. |
| `session-marker` | A claude.ai link, or a cursor.com agents link. |
| `private-checkout` | A tilde, then a directory name, then a directory named projects, in an added doc line or a commit message of this repository. The public checkout is `~/code/home`. |
| `decision-ledger` | An internal ledger reference in an added doc line or a commit message of this repository: the two words for a decision record, or one capital letter, a hyphen, and digits. Remove the reference. |
| `denylist` | A whole word from your denylist, any case. A word is letters and digits, so an underscore ends it. Repeated spaces, tabs, or a line break inside a paragraph still match. |
| `denylist-context` | A denylist term marked `context`. It matches inside backticks, or as a capitalized word after by, named, called, from, or via. |
| A gitleaks rule id | A credential pattern from gitleaks defaults, such as `github-pat`. |

The scan matches patterns and words. It does not judge meaning, so a phrase that is also ordinary writing can pass. In this repository, added lines in a `.md` file or under `docs/`, and commit messages, are also checked for a private checkout path and an internal ledger reference. A push from another repository and a code file skip those two rules. Other judgment stays with the reader.

## Which repository those two rules apply to

`bootstrap.sh` points Git at this repository's hook directory for every repository on the machine, so the hook decides at push time whether the repository being pushed is this one. It is this one when it holds a root commit of any branch in the checkout that holds `scan.sh`. No path is compared, so:

- A separate clone of this repository runs the two rules, wherever it sits on disk. A fork runs them too, because it shares the root commit.
- A repository you push from a symlinked path runs them. Git resolves the link, so the path you typed does not matter.
- An independent repository nested inside the checkout does not run them. It has its own root commit.
- A shallow clone of this repository does not run them. Its oldest commit is not the real root, so the push reads as another repository's and CI catches the text instead. Clone the full history.
- If the checkout's history cannot be read, every push runs the two rules and the hook says so. A broken checkout blocks too much rather than too little.

The same answer decides the `leakcheck/fixtures/` allowlist below.

## Add a denylist entry

Private terms stay out of this repo. The hook reads `$LEAKCHECK_DENYLIST` when that variable is set. Otherwise it reads `~/.config/leakcheck/denylist.txt`. A missing default file means you have no private terms. CI does not receive this file.

Do not commit hashes of those terms. A short term can be guessed from its hash.

1. Create `~/.config/leakcheck/denylist.txt` if it does not exist.
2. Put one term on each line. A line that starts with `#` is a comment.
3. For a short word or a common English word, write `context` after the term.

```text
Examplebot
shortname context
```

`Examplebot` matches in any case. `shortname context` matches `` `shortname` `` in any case. It also matches `Shortname` after `by`, `named`, `called`, `from`, or `via`, as in "done by Shortname". It does not match a lowercase `shortname`. It does not match `Shortname` at the start of a line, in a heading, or after any other word.

## Add an allowlist entry

Allowlist entries live in `leakcheck/gitleaks.toml`. Each entry is a triple-quoted string. The line directly above it is a `# reason:` comment with a short explanation. The scan fails when that comment is missing. Open a pull request so the entry can be reviewed.

```toml
paths = [
  # reason: fixture files in this checkout are the cases the scanner should catch
  '''(?:^|/)leakcheck/fixtures/''',
]
```

`scan.sh` adds that path only for this repository, decided the same way as the two rules above. A `leakcheck/fixtures/` directory in another repository is scanned.

## Run the same check in CI

Call the composite action from the repository you want to scan. Check out the full history first so the range is available. Bind the event values with `env`. The `run` script reads the shell variables.

```yaml
on:
  pull_request:
  push:
jobs:
  leakcheck:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - id: range
        shell: bash
        env:
          EVENT_NAME: ${{ github.event_name }}
          BASE_SHA: ${{ github.event.pull_request.base.sha }}
          HEAD_SHA: ${{ github.event.pull_request.head.sha }}
          BEFORE: ${{ github.event.before }}
          DEFAULT_BRANCH: ${{ github.event.repository.default_branch }}
          SHA: ${{ github.sha }}
        run: |
          if [ "$EVENT_NAME" = "pull_request" ]; then
            printf 'range=%s..%s\n' "$BASE_SHA" "$HEAD_SHA" >> "$GITHUB_OUTPUT"
          elif [ "$BEFORE" = "0000000000000000000000000000000000000000" ]; then
            printf 'range=origin/%s..%s\n' "$DEFAULT_BRANCH" "$SHA" >> "$GITHUB_OUTPUT"
          elif git cat-file -e "${BEFORE}^{commit}" 2>/dev/null; then
            printf 'range=%s..%s\n' "$BEFORE" "$SHA" >> "$GITHUB_OUTPUT"
          else
            printf 'range=origin/%s..%s\n' "$DEFAULT_BRANCH" "$SHA" >> "$GITHUB_OUTPUT"
          fi
      - uses: nessamurmur/home/leakcheck@main
        with:
          range: ${{ steps.range.outputs.range }}
```

On a push event, `pull_request.base.sha` is empty. A range of `..sha` names only one end, and the scan refuses it. Leave `range` empty to scan the working tree instead of a commit range. CI uses the public rules only. Do not put the denylist, or hashes of it, in the workflow.

This repository runs the action on pull requests and pushes. The workflow is `.github/workflows/leakcheck.yml`.
