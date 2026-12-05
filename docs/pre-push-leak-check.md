# Check pushes for leaks

A push is refused when the leak scan finds a hit. The scan runs on your machine before the commits leave it. The same rules run in CI as a backstop.

## Set up the hook

The hook is `leakcheck/hooks/pre-push` in this repo. `bootstrap.sh` points Git at that directory.

1. Clone this repo and keep the clone. The hook path points at the checkout you run bootstrap from.
2. Run `bootstrap.sh` from that checkout.
3. Run `git config --global --get core.hooksPath`.
4. Confirm the printed path ends in `leakcheck/hooks`.

`bootstrap.sh --no-plugins` sets the hook path and skips the scanner download. A push is refused until the scanner is installed. Run `leakcheck/install-gitleaks.sh` to install the pinned scanner and check its checksum.

Run `bootstrap.sh` again after you move the clone. The path should follow the checkout you just used.

Git reads that directory instead of `.git/hooks`. `pre-push` runs the leak check first. When the check passes, it runs the repository's own `pre-push` with the same remote name, remote URL, and ref list. Git LFS installs that hook, and the upload still happens after a clean check. A failed check does not run it. Every other name in the directory runs the repository's hook of the same name.

The push is also refused when the scanner exits without a report, and when the tree contains a `.gitleaksignore` file. A `gitleaks:allow` comment does not hide a hit. A new branch is scanned even when another remote already has the commits. Lines added only in a merge resolution are part of the scan.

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
| `denylist` | A whole word from your denylist, any case. |
| `denylist-context` | A denylist term marked `context`. It matches inside backticks, or as a capitalized word after by, named, called, from, or via. |
| A gitleaks rule id | A credential pattern from gitleaks defaults, such as `github-pat`. |

Some lines stay for a later check. That includes a heading about where to install, the words my computer, the words the shared machine, and a sentence about the author not taking clients. It also includes the two words cloud and agent, and the word the followed by the word box. Those phrases also appear in ordinary writing.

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
  # reason: fixture files are the cases the scanner should catch, and the fixture test scans them on purpose
  '''(?:^|/)leakcheck/fixtures/''',
]
```

## Run the same check in CI

Call the composite action from the repository you want to scan. Check out the full history first so the range is available.

```yaml
jobs:
  leakcheck:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - uses: nessamurmur/home/leakcheck@main
        with:
          range: ${{ github.event.pull_request.base.sha }}..${{ github.sha }}
```

Leave `range` empty to scan the working tree instead of a commit range. CI uses the public rules only. Do not put the denylist, or hashes of it, in the workflow.

This repository runs the action on pull requests and pushes. The workflow is `.github/workflows/leakcheck.yml`.
