#!/usr/bin/env python3
"""pr-lint: deterministic checks on pull request metadata and docs.

Commands:
  pr_lint.py pr --github            read the GitHub Actions pull_request event
  pr_lint.py pr --gitlab            read the GitLab merge request pipeline variables
  pr_lint.py pr --branch B --title T --body-file F --head SHA --base-sha SHA
  pr_lint.py doc-shas --base-sha SHA [--head SHA]
  (--github, --gitlab and --base-ref BRANCH fetch the base branch tip first)

Exit 0 passes, 1 fails, 2 is a usage or git error. Warnings never fail.
Rules and lists live in config.json next to this file. Python standard
library only.
"""
import argparse
import fnmatch
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path
from urllib.parse import quote

HERE = Path(__file__).resolve().parent
DEFAULT_CONFIG = HERE / "config.json"
HEX = re.compile(r"(?<![0-9A-Za-z])[0-9a-fA-F]{7,40}(?![0-9A-Za-z])")


class Finding:
    def __init__(self, rule, message, level="error", where=""):
        self.rule, self.message, self.level, self.where = rule, message, level, where

    def __repr__(self):
        return f"Finding({self.rule!r}, {self.level!r}, {self.where!r})"


def load_config(path=None):
    with open(path or DEFAULT_CONFIG, encoding="utf-8") as fh:
        return json.load(fh)


# ---------- metadata rules (no git) ----------

def scan_block_findings(body):
    out = []
    if not re.search(r"^[ \t]*(?:[-*>][ \t]*)?Public-safety scan:", body or "", re.M):
        out.append(Finding("scan-block", "The description has no line starting 'Public-safety scan:'."))
    if not re.search(r"^[ \t]*(?:[-*>][ \t]*)?Blockers left:", body or "", re.M):
        out.append(Finding("scan-block", "The description has no 'Blockers left:' line."))
    return out


def branch_findings(branch, cfg):
    for pattern in cfg["branch_patterns"]:
        if re.fullmatch(pattern, branch or ""):
            return []
    allowed = ", ".join(cfg.get("branch_examples", cfg["branch_patterns"]))
    return [Finding("branch-name", f"Branch '{branch}' does not match the allow list ({allowed}).")]


def name_pattern(name, case_sensitive):
    flags = 0 if case_sensitive else re.IGNORECASE
    body = r"\s+".join(re.escape(part) for part in name.split())
    return re.compile(r"(?<![A-Za-z0-9_])" + body + r"(?![A-Za-z0-9_])", flags)


def text_rules(cfg):
    """Return (rule id, label, compiled regex) for every banned pattern."""
    rules = []
    prefixes = "|".join(re.escape(p) for p in cfg["ticket_prefixes"])
    rules.append(("ticket-id", "ticket id", re.compile(r"(?<![A-Za-z0-9])(?:%s)-\d+(?![0-9])" % prefixes, re.I)))
    for rule_id, entry in cfg["patterns"].items():
        flags = 0 if entry.get("case_sensitive") else re.IGNORECASE
        for rx in entry["regexes"]:
            rules.append((rule_id, entry["label"], re.compile(rx, flags)))
    deny = cfg["deny_list"]
    for name in deny["names"]:
        rules.append(("deny-name", "internal name", name_pattern(name, False)))
    for name in deny["names_case_sensitive"]:
        rules.append(("deny-name", "internal name", name_pattern(name, True)))
    return rules


def names_branch(line, start, branch):
    """True when line quotes the whole branch name starting at start."""
    end = start + len(branch)
    return bool(branch) and line.startswith(branch, start) and not re.match(r"[A-Za-z0-9_/-]", line[end:end + 1])


def text_findings(where, text, cfg, branch=""):
    """Scan one piece of text. A ticket key that starts a quote of the PR's own branch is allowed."""
    out, seen = [], set()
    for rule_id, label, rx in text_rules(cfg):
        for lineno, line in enumerate((text or "").splitlines(), 1):
            for m in rx.finditer(line):
                if rule_id == "ticket-id" and names_branch(line, m.start(), branch):
                    continue
                key = (rule_id, lineno, m.group(0).lower())
                if key in seen:
                    continue
                seen.add(key)
                out.append(Finding(rule_id, f"{where} line {lineno}: {label} '{m.group(0)}'.", where=where))
    return out


def metadata_findings(title, body, branch, commits, cfg):
    """commits: list of (short sha, full message)."""
    out = scan_block_findings(body)
    out += branch_findings(branch, cfg)
    out += text_findings("title", title or "", cfg, branch)
    out += text_findings("description", body or "", cfg, branch)
    for sha, message in commits:
        out += text_findings(f"commit {sha}", message, cfg, branch)
    return out


# ---------- git rules ----------

def git(*args, cwd=None, check=True):
    res = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True)
    if check and res.returncode:
        raise RuntimeError(f"git {' '.join(args)}: {res.stderr.strip()[:300]}")
    return res


def commits_in(base_sha, head, cwd=None):
    log = git("log", "--format=%h%x1f%B%x1e", f"{base_sha}..{head}", cwd=cwd).stdout
    out = []
    for rec in log.split("\x1e"):
        rec = rec.strip("\n")
        if rec:
            sha, _, msg = rec.partition("\x1f")
            out.append((sha, msg))
    return out


def behind_findings(base_sha, head, base_name, cwd=None):
    if git("merge-base", "--is-ancestor", base_sha, head, cwd=cwd, check=False).returncode == 0:
        return []
    return [Finding("behind-base", f"The branch is behind {base_name} ({base_sha[:7]} is not in it). Rebase onto {base_name}.")]


def is_test_path(path, globs):
    return any(fnmatch.fnmatch(path, g) for g in globs)


def size_findings(base_sha, head, cfg, cwd=None):
    mb = git("merge-base", base_sha, head, cwd=cwd, check=False).stdout.strip() or base_sha
    total = 0
    for line in git("diff", "--numstat", "--no-renames", mb, head, cwd=cwd).stdout.splitlines():
        added, deleted, path = line.split("\t", 2)
        if added == "-" or is_test_path(path, cfg["test_globs"]):
            continue
        total += int(added) + int(deleted)
    limit = cfg["size_warn_lines"]
    if total > limit:
        return [Finding("size", f"{total} changed non-test lines (budget {limit}). Consider splitting the change.", level="warning")]
    return []


def doc_sha_findings(base_sha, head, cfg, cwd=None):
    ignore_paths = cfg["doc_shas"]["ignore_paths"]
    ignore_values = {v.lower() for v in cfg["doc_shas"]["ignore_values"]}
    files = git("ls-tree", "-r", "--name-only", head, cwd=cwd).stdout.splitlines()
    out, cache = [], {}
    for path in files:
        if not path.endswith(".md") or any(fnmatch.fnmatch(path, g) for g in ignore_paths):
            continue
        text = git("show", f"{head}:{path}", cwd=cwd).stdout
        for lineno, line in enumerate(text.splitlines(), 1):
            for m in HEX.finditer(line):
                token, sha = m.group(0), m.group(0).lower()
                if sha in ignore_values or not re.search(r"[a-f]", sha) or not re.search(r"[0-9]", sha):
                    continue
                if len(sha) == 8 and line[m.start() - 1:m.start()] == "#":
                    continue
                if sha not in cache:
                    res = git("rev-parse", "--verify", "-q", f"{sha}^{{commit}}", cwd=cwd, check=False)
                    if res.returncode:
                        cache[sha] = "does not name a commit in this repository"
                    elif git("merge-base", "--is-ancestor", res.stdout.strip(), base_sha, cwd=cwd, check=False).returncode:
                        cache[sha] = "is not reachable from the base branch"
                    else:
                        cache[sha] = ""
                if cache[sha]:
                    out.append(Finding("doc-sha", f"{path}:{lineno}: {token} {cache[sha]}.", where=f"{path}:{lineno}"))
    return out


# ---------- context ----------

def fetch_base(ref, cwd=None):
    git("fetch", "--no-tags", "--quiet", "origin", f"+refs/heads/{ref}:refs/remotes/origin/{ref}", cwd=cwd)
    return git("rev-parse", f"refs/remotes/origin/{ref}", cwd=cwd).stdout.strip()


def github_context():
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as fh:
        event = json.load(fh)
    pr = event["pull_request"]
    return dict(title=pr.get("title") or "", body=pr.get("body") or "", branch=pr["head"]["ref"],
                head=pr["head"]["sha"], base_ref=pr["base"]["ref"])


def gitlab_description():
    """GitLab cuts CI_MERGE_REQUEST_DESCRIPTION at 2700 characters; read the API instead."""
    api = os.environ["CI_API_V4_URL"].rstrip("/")
    url = f"{api}/projects/{quote(os.environ['CI_PROJECT_ID'], safe='')}/merge_requests/{quote(os.environ['CI_MERGE_REQUEST_IID'], safe='')}"
    for token in (os.environ.get("CI_JOB_TOKEN", ""), ""):
        req = urllib.request.Request(url)
        if token:
            req.add_header("JOB-TOKEN", token)
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                return json.loads(resp.read().decode("utf-8")).get("description") or ""
        except urllib.error.HTTPError as exc:
            if exc.code not in (401, 403):
                break
        except urllib.error.URLError:
            break
    if os.environ.get("CI_MERGE_REQUEST_DESCRIPTION_IS_TRUNCATED", "").lower() == "true":
        raise RuntimeError("the full merge request description could not be read from the GitLab API")
    return os.environ.get("CI_MERGE_REQUEST_DESCRIPTION", "")


def gitlab_context():
    return dict(title=os.environ.get("CI_MERGE_REQUEST_TITLE", ""), body=gitlab_description(),
                branch=os.environ["CI_MERGE_REQUEST_SOURCE_BRANCH_NAME"], head=os.environ["CI_COMMIT_SHA"],
                base_ref=os.environ["CI_MERGE_REQUEST_TARGET_BRANCH_NAME"])


def resolve_context(args):
    if args.github:
        ctx = github_context()
    elif args.gitlab:
        ctx = gitlab_context()
    else:
        body = Path(args.body_file).read_text(encoding="utf-8") if getattr(args, "body_file", None) else ""
        ctx = dict(title=getattr(args, "title", "") or "", body=body, branch=getattr(args, "branch", "") or "",
                   head=args.head, base_ref=args.base_ref or "")
    if args.base_sha:
        ctx["base_sha"] = args.base_sha
    else:
        ctx["base_sha"] = fetch_base(ctx["base_ref"], cwd=args.repo)
    ctx["base_name"] = ctx["base_ref"] or ctx["base_sha"][:7]
    ctx["head"] = git("rev-parse", "--verify", f"{ctx['head']}^{{commit}}", cwd=args.repo).stdout.strip()
    return ctx


# ---------- output ----------

def report(findings, fmt):
    errors = [f for f in findings if f.level == "error"]
    for f in findings:
        print(f"{f.level.upper()} [{f.rule}] {f.message}")
        if fmt == "github":
            msg = f.message.replace("%", "%25").replace("\r", "").replace("\n", "%0A")
            print(f"::{f.level} title=pr-lint {f.rule}::{msg}")
    warnings = len(findings) - len(errors)
    print(f"pr-lint: {len(errors)} error(s), {warnings} warning(s). {'FAIL' if errors else 'PASS'}")
    return 1 if errors else 0


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("command", choices=["pr", "doc-shas"])
    src = p.add_mutually_exclusive_group()
    src.add_argument("--github", action="store_true")
    src.add_argument("--gitlab", action="store_true")
    p.add_argument("--config")
    p.add_argument("--repo", default=None, help="git checkout (default: current directory)")
    p.add_argument("--branch")
    p.add_argument("--title")
    p.add_argument("--body-file")
    p.add_argument("--head", default="HEAD")
    p.add_argument("--base-ref")
    p.add_argument("--base-sha")
    args = p.parse_args(argv)
    fmt = "github" if os.environ.get("GITHUB_ACTIONS") == "true" else "plain"
    cfg = load_config(args.config)
    try:
        ctx = resolve_context(args)
        if args.command == "doc-shas":
            findings = doc_sha_findings(ctx["base_sha"], ctx["head"], cfg, cwd=args.repo)
        else:
            commits = commits_in(ctx["base_sha"], ctx["head"], cwd=args.repo)
            findings = metadata_findings(ctx["title"], ctx["body"], ctx["branch"], commits, cfg)
            findings += behind_findings(ctx["base_sha"], ctx["head"], ctx["base_name"], cwd=args.repo)
            findings += size_findings(ctx["base_sha"], ctx["head"], cfg, cwd=args.repo)
    except (RuntimeError, KeyError, OSError) as exc:
        print(f"pr-lint: error: {exc}", file=sys.stderr)
        return 2
    return report(findings, fmt)


if __name__ == "__main__":
    sys.exit(main())
