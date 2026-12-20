"""Unit tests for pr_lint.py. Run: python3 -m unittest discover -s <this folder> -p 'test_*.py'"""
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import pr_lint  # noqa: E402

CFG = pr_lint.load_config()
SCAN = "Public-safety scan: 0 grep hits, 0 fixed, 0 kept\nBlockers left: none\n"
GIT_ENV = dict(os.environ, GIT_AUTHOR_NAME="pr-lint test", GIT_AUTHOR_EMAIL="pr-lint-test",
               GIT_COMMITTER_NAME="pr-lint test", GIT_COMMITTER_EMAIL="pr-lint-test",
               GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")


def rules(findings, level="error"):
    return sorted({f.rule for f in findings if f.level == level})


class FixtureTests(unittest.TestCase):
    def test_fixtures(self):
        paths = sorted((HERE / "fixtures").glob("*.json"))
        self.assertTrue(any(p.name.startswith("good") for p in paths))
        self.assertTrue(any(p.name.startswith("bad") for p in paths))
        for path in paths:
            with self.subTest(fixture=path.name):
                fx = json.loads(path.read_text(encoding="utf-8"))
                found = pr_lint.metadata_findings(fx["title"], fx["body"], fx["branch"],
                                                  [tuple(c) for c in fx["commits"]], CFG)
                self.assertEqual(rules(found), sorted(fx["expect"]), found)


class RuleTests(unittest.TestCase):
    def meta(self, title="Tidy the docs", body=SCAN, branch="garden/tidy-docs", commits=()):
        return rules(pr_lint.metadata_findings(title, body, branch, list(commits), CFG))

    def test_branch_allow_list(self):
        for ok in ("nes-7-x", "nes-245-verify-giggle-stack", "docs/readme", "garden/no-private-context"):
            self.assertEqual(pr_lint.branch_findings(ok, CFG), [], ok)
        for bad in ("main", "nes-x-slug", "docs/", "Docs/Readme", "garden/Upper", "claude/thing", "feature/x"):
            self.assertEqual(rules(pr_lint.branch_findings(bad, CFG)), ["branch-name"], bad)

    def test_ticket_ids_case_insensitive_with_boundaries(self):
        self.assertEqual(self.meta(title="Close sam-3"), ["ticket-id"])
        self.assertEqual(self.meta(title="Uses SAM-30x"), ["ticket-id"])
        self.assertEqual(self.meta(title="Uses BASAM-3 and SAMPLE-3"), [])

    def test_own_branch_name_may_carry_ticket_key(self):
        merge = [("abc1234", "Merge branch 'main' into nes-9-thing\n")]
        self.assertEqual(self.meta(branch="nes-9-thing", commits=merge), [])
        self.assertEqual(self.meta(branch="nes-9-thing", title="Do nes-9 work"), ["ticket-id"])
        self.assertEqual(self.meta(branch="nes-9-thing", title="Port nes-9-thingy"), ["ticket-id"])
        self.assertEqual(self.meta(branch="nes-9-thing", title="Pair nes-9-thing with nes-10"), ["ticket-id"])

    def test_branch_reference_does_not_hide_other_rules(self):
        self.assertEqual(self.meta(branch="docs/shipley", body=SCAN + "From docs/shipley.\n"), ["deny-name"])
        self.assertEqual(self.meta(branch="nes-9-samwise", title="Merge nes-9-samwise"), ["deny-name"])
        merge = [("abc1234", "Merge branch 'main' into docs/shipley\n")]
        self.assertEqual(self.meta(branch="docs/shipley", commits=merge), ["deny-name"])

    def test_decision_ids(self):
        self.assertEqual(self.meta(title="Per D-ops-12"), ["decision-id"])
        self.assertEqual(self.meta(title="Per D-7"), ["decision-id"])
        self.assertEqual(self.meta(title="Draw a 3D-7 cube in a 2-D plot"), [])

    def test_names_use_word_boundaries(self):
        self.assertEqual(self.meta(title="Thanks Shipley"), ["deny-name"])
        self.assertEqual(self.meta(title="Shipleyish and samwiseness"), [])
        self.assertEqual(self.meta(title="Add a pre-commit hook with gingerbread"), [])
        self.assertEqual(self.meta(title="Hook runs first"), ["deny-name"])
        self.assertEqual(self.meta(title="Ask dr   eggbot"), ["deny-name"])

    def test_scan_block_needs_both_lines(self):
        self.assertEqual(self.meta(body="Public-safety scan: 0 grep hits\n"), ["scan-block"])
        self.assertEqual(self.meta(body="Blockers left: none\n"), ["scan-block"])
        self.assertEqual(self.meta(body="Text that says Public-safety scan: inline\nBlockers left: none"), ["scan-block"])

    def test_config_lists_are_labelled_deny_lists(self):
        self.assertIn("deny list", CFG["_about"])
        self.assertIn("Deny list", CFG["deny_list"]["_about"])
        for _, _, rx in pr_lint.text_rules(CFG):
            self.assertIsInstance(rx, re.Pattern)


class GitTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = self.tmp.name
        self.git("init", "-q", "-b", "main")
        self.write("README.md", "# demo\n")
        self.base = self.commit("Start")

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.repo, env=GIT_ENV, check=True,
                              capture_output=True, text=True).stdout.strip()

    def write(self, path, text):
        p = Path(self.repo, path)
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")

    def commit(self, msg):
        self.git("add", "-A")
        self.git("commit", "-q", "-m", msg)
        return self.git("rev-parse", "HEAD")

    def commit_quoted_as_sha(self, msg):
        """Commit, and amend until the short id has a hex letter.

        The doc-sha rule skips a hex string with no letter a-f, so it does not
        flag plain numbers. A random short id is all digits about 4% of the
        time, and a test that quotes one as a commit id then fails.
        """
        sha = self.commit(msg)
        n = 0
        while not re.search(r"[a-f]", sha[:7]):
            n += 1
            self.git("-c", f"core.hooksPath={os.devnull}", "commit", "-q", "--amend", "--no-edit",
                     "--date", f"2000-01-01T00:00:{n:02d}Z")
            sha = self.git("rev-parse", "HEAD")
        return sha

    def run_main(self, *extra, body=SCAN, branch="garden/demo", title="Add a demo", actions=False):
        bodyfile = Path(self.repo, ".git", "body.md")
        bodyfile.write_text(body, encoding="utf-8")
        out = io.StringIO()
        env = {k: v for k, v in os.environ.items() if k != "GITHUB_ACTIONS"}
        if actions:
            env["GITHUB_ACTIONS"] = "true"
        with mock.patch.dict(os.environ, env, clear=True), redirect_stdout(out):
            code = pr_lint.main(["pr", "--repo", self.repo, "--branch", branch, "--title", title,
                                 "--body-file", str(bodyfile), *extra])
        return code, out.getvalue()

    def test_good_pr_passes_and_bad_pr_fails(self):
        self.git("checkout", "-q", "-b", "garden/demo")
        self.write("a.txt", "a\n")
        head = self.commit("Add a")
        code, out = self.run_main("--head", head, "--base-sha", self.base)
        self.assertEqual(code, 0, out)
        code, out = self.run_main("--head", head, "--base-sha", self.base, body="none", title="SAM-1")
        self.assertEqual(code, 1, out)
        self.assertIn("[scan-block]", out)
        self.assertIn("[ticket-id]", out)

    def test_actions_output_keeps_plain_lines(self):
        self.git("checkout", "-q", "-b", "garden/demo")
        self.write("a.txt", "a\n")
        head = self.commit("Add a")
        for actions in (False, True):
            with self.subTest(actions=actions):
                code, out = self.run_main("--head", head, "--base-sha", self.base, body="none", actions=actions)
                self.assertEqual(code, 1, out)
                self.assertIn("ERROR [scan-block]", out)
                self.assertEqual("::error title=pr-lint scan-block::" in out, actions, out)

    def test_commit_messages_are_scanned(self):
        self.git("checkout", "-q", "-b", "garden/demo")
        self.write("a.txt", "a\n")
        head = self.commit("Add a\n\nNotes live in /home/box/notes")
        commits = pr_lint.commits_in(self.base, head, cwd=self.repo)
        self.assertEqual(len(commits), 1)
        found = pr_lint.metadata_findings("t", SCAN, "garden/demo", commits, CFG)
        self.assertEqual(rules(found), ["box-path"])

    def test_behind_base(self):
        self.git("checkout", "-q", "-b", "garden/demo")
        self.write("a.txt", "a\n")
        head = self.commit("Add a")
        self.git("checkout", "-q", "main")
        self.write("b.txt", "b\n")
        new_base = self.commit("Add b")
        self.assertEqual(rules(pr_lint.behind_findings(new_base, head, "main", cwd=self.repo)), ["behind-base"])
        self.git("checkout", "-q", "garden/demo")
        self.git("rebase", "-q", "main")
        rebased = self.git("rev-parse", "HEAD")
        self.assertEqual(pr_lint.behind_findings(new_base, rebased, "main", cwd=self.repo), [])

    def test_size_warning_skips_test_paths(self):
        self.git("checkout", "-q", "-b", "garden/demo")
        self.write("tests/test_big.py", "x = 1\n" * 900)
        head = self.commit("Add tests")
        self.assertEqual(pr_lint.size_findings(self.base, head, CFG, cwd=self.repo), [])
        self.write("src/big.py", "y = 2\n" * 401)
        head = self.commit("Add code")
        found = pr_lint.size_findings(self.base, head, CFG, cwd=self.repo)
        self.assertEqual(rules(found, "warning"), ["size"])
        self.assertEqual(rules(found), [])
        code, out = self.run_main("--head", head, "--base-sha", self.base)
        self.assertEqual(code, 0, out)
        self.assertIn("WARNING [size]", out)

    def test_doc_shas(self):
        good = self.base
        self.git("checkout", "-q", "-b", "side")
        self.write("s.txt", "s\n")
        side = self.commit_quoted_as_sha("Side work")
        self.git("checkout", "-q", "main")
        self.write("NOTES.md", f"Landed in {good[:7]} and {good}.\nDeadline 2026, colour deadbee, id 1234567.\n")
        head = self.commit("Notes")
        self.assertEqual(pr_lint.doc_sha_findings(head, head, CFG, cwd=self.repo), [])
        self.write("NOTES.md", f"Side {side[:7]}. Gone 4ba69d4.\n")
        head = self.commit("More notes")
        found = pr_lint.doc_sha_findings(head, head, CFG, cwd=self.repo)
        self.assertEqual([f.where for f in found], ["NOTES.md:1", "NOTES.md:1"])
        self.assertIn("not reachable", found[0].message)
        self.assertIn("does not name a commit", found[1].message)
        cfg = json.loads(json.dumps(CFG))
        cfg["doc_shas"]["ignore_values"] = ["4ba69d4"]
        cfg["doc_shas"]["ignore_paths"] = ["NOTES.md"]
        self.assertEqual(pr_lint.doc_sha_findings(head, head, cfg, cwd=self.repo), [])

    def test_doc_shas_any_case(self):
        good = self.base
        self.git("checkout", "-q", "-b", "side")
        self.write("s.txt", "s\n")
        side = self.commit_quoted_as_sha("Side work")
        self.git("checkout", "-q", "main")
        self.write("NOTES.md", f"Landed in {good[:7].upper()} and {good.upper()}.\n")
        head = self.commit("Notes")
        self.assertEqual(pr_lint.doc_sha_findings(head, head, CFG, cwd=self.repo), [])
        self.write("NOTES.md", f"Side {side[:7].upper()}.\nFull {side.upper()}.\nGone 4BA69D4.\n")
        head = self.commit("More notes")
        found = pr_lint.doc_sha_findings(head, head, CFG, cwd=self.repo)
        self.assertEqual([f.where for f in found], ["NOTES.md:1", "NOTES.md:2", "NOTES.md:3"])
        self.assertIn(f"{side[:7].upper()} is not reachable", found[0].message)
        self.assertIn(f"{side.upper()} is not reachable", found[1].message)
        self.assertIn("4BA69D4 does not name a commit", found[2].message)

    def test_doc_shas_skip_css_colours(self):
        self.write("NOTES.md", "Use #1a2b3c4d or #1A2B3C4D for the overlay.\nGone 1a2b3c4d and #4ba69d4.\n")
        head = self.commit("Notes")
        found = pr_lint.doc_sha_findings(head, head, CFG, cwd=self.repo)
        self.assertEqual([f.where for f in found], ["NOTES.md:2", "NOTES.md:2"])
        self.assertIn("1a2b3c4d does not name a commit", found[0].message)
        self.assertIn("4ba69d4 does not name a commit", found[1].message)


if __name__ == "__main__":
    unittest.main()
