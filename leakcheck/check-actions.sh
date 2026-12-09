#!/usr/bin/env bash
# Fail when a GitHub Actions run script contains ${{ }}. Bind the value with env.
set -euo pipefail

root="$(git rev-parse --show-toplevel)"
cd "$root"

python3 - "$root" <<'PY'
import re
import subprocess
import sys
from pathlib import Path

root = Path(sys.argv[1])
run_start = re.compile(r"^([ ]*)-[ ]+run:[ \t]*(.*)$|^([ ]*)run:[ \t]*(.*)$")
expr = re.compile(r"\$\{\{[^}]*\}\}")
block_header = re.compile(r"^(?:[|>][+-]?[0-9]*)?[ \t]*(?:#.*)?$")
fence_start = re.compile(r"^(`{3,})[ \t]*([A-Za-z0-9_-]*)[ \t]*$")

def indent_of(line):
    return len(line) - len(line.lstrip(" "))

def scan_yaml(lines, line_no):
    hits = []
    i = 0
    while i < len(lines):
        match = run_start.match(lines[i])
        if not match:
            i += 1
            continue
        base = len(match.group(1) if match.group(1) is not None else match.group(3))
        rest = (match.group(2) if match.group(2) is not None else match.group(4)).strip()
        number = line_no(i)
        if block_header.fullmatch(rest):
            i += 1
            while i < len(lines):
                line = lines[i]
                if line.strip() == "":
                    i += 1
                    continue
                if indent_of(line) <= base:
                    break
                found = expr.search(line)
                if found:
                    hits.append((line_no(i), found.group(0)))
                i += 1
            continue
        found = expr.search(rest)
        if found:
            hits.append((number, found.group(0)))
        i += 1
    return hits

def scan_text(text, markdown):
    lines = text.splitlines()
    if not markdown:
        return scan_yaml(lines, lambda i: i + 1)
    hits = []
    in_yaml = False
    fence = ""
    block = []
    block_start = 0
    for idx, line in enumerate(lines):
        match = fence_start.match(line.strip())
        if match and not in_yaml:
            lang = match.group(2).lower()
            if lang in ("yaml", "yml"):
                in_yaml = True
                fence = match.group(1)
                block = []
                block_start = idx + 1
            continue
        if in_yaml and line.strip() == fence:
            def line_no(offset, start=block_start):
                return start + offset + 1
            hits.extend(scan_yaml(block, line_no))
            in_yaml = False
            block = []
            continue
        if in_yaml:
            block.append(line)
    return hits

def self_check():
    bad_samples = [
        "run: echo ${{ github.sha }}\n",
        "- run: echo ${{ github.sha }}\n",
        "      - run: |\n          echo ${{ github.sha }}\n",
        "run: | # note\n  echo ${{ github.sha }}\n",
        "run: |2\n  echo ${{ github.sha }}\n",
        "run: |-2 # note\n  echo ${{ github.sha }}\n",
        "run: >-\n  echo ${{ github.sha }}\n",
        "      - run: |2-\n          echo ${{ github.sha }}\n",
        "      - run: >\n          echo ${{\n          github.sha }}\n",
        "      - run: |\n          echo ${{ format('build-{0}', github.sha) }}\n",
    ]
    good_samples = [
        "env:\n  SHA: ${{ github.sha }}\nrun: |\n  echo \"$SHA\"\n",
        "- env:\n    SHA: ${{ github.sha }}\n  run: echo \"$SHA\"\n",
        "with:\n  range: ${{ steps.range.outputs.range }}\n",
        "      - run: |\n          echo hi\n        env:\n          SHA: ${{ github.sha }}\n",
    ]
    ok = True
    for sample in bad_samples:
        hits = scan_text(sample, False)
        if len(hits) != 1:
            print(
                f"actions-run: self-check missed a run script: {sample!r} gave {hits}",
                file=sys.stderr,
            )
            ok = False
    for sample in good_samples:
        hits = scan_text(sample, False)
        if hits:
            print(
                f"actions-run: self-check flagged a value outside run: {sample!r} gave {hits}",
                file=sys.stderr,
            )
            ok = False
    return ok

def history_hits(commit, path):
    spec = f"{commit}:{path}"
    try:
        text = subprocess.check_output(
            ["git", "show", spec], text=True, stderr=subprocess.PIPE
        )
    except subprocess.CalledProcessError as err:
        print(f"actions-run: could not read {spec}", file=sys.stderr)
        if err.stderr:
            print(err.stderr, file=sys.stderr, end="")
        return None
    return scan_text(text, path.endswith(".md"))

def repo_files():
    found = []
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        rel = path.relative_to(root).as_posix()
        if rel.startswith(".git/") or rel.startswith("leakcheck/fixtures/"):
            continue
        if path.suffix in (".yml", ".yaml", ".md"):
            found.append(path)
    return sorted(found)

if not self_check():
    sys.exit(1)

current = []
for path in repo_files():
    text = path.read_text()
    rel = path.relative_to(root).as_posix()
    for line, token in scan_text(text, path.suffix == ".md"):
        current.append(
            f"{rel}:{line}: actions-run: bind `{token}` with env and read the shell variable inside run"
        )

past = "366c672906b32cd3503e0823c8e5c47ab4e437e1"
past_paths = [
    ".github/workflows/leakcheck.yml",
    "leakcheck/action.yml",
    "docs/pre-push-leak-check.md",
]
past_ok = True
for path in past_paths:
    hits = history_hits(past, path)
    if not hits:
        past_ok = False
        print(f"actions-run: {past}:{path} produced no hit", file=sys.stderr)
        continue
    print(f"ok actions-run {past[:12]} {path} ({len(hits)} hits)")

if current:
    print("\n".join(current), file=sys.stderr)
if current or not past_ok:
    sys.exit(1)
print("ok actions-run current tree")
PY
