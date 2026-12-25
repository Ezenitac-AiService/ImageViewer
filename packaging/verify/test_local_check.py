"""Tests for packaging/verify/local-check.py (019 T123, T159, Constitution v7.0.0 "Local full run")."""

from __future__ import annotations

import importlib.util
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

import stand_ins


def load_checker():
    script_path = pathlib.Path(__file__).with_name("local-check.py")
    spec = importlib.util.spec_from_file_location("local_check", script_path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"Unable to load {script_path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules["local_check"] = module
    spec.loader.exec_module(module)
    return module


RECOGNITION = "AppTests.ImageRecognizerTests/reads()"
TIMING = "AppTests.TabPerfTests/switches()"
NESTED = "AppTests.SelectionPerfTests/FolderChangePerfTests/budget()"
OTHER = "CoreTests.SorterTests/sorts(by:)"


def xunit(*tests: str, skipped: str = "", failed: str = "") -> str:
    cases = []
    for test in tests:
        # As the test tool writes it: a dot between nested suites, where its list has a slash.
        suite, _, name = test.rpartition("/")
        suite = suite.replace("/", ".")
        inner = "<skipped/>" if test == skipped else '<failure message="no"/>' if test == failed else ""
        cases.append(f'<testcase classname="{suite}" name="{name}" time="0.1">{inner}</testcase>')
    return f'<?xml version="1.0"?><testsuites><testsuite name="TestResults">{"".join(cases)}</testsuite></testsuites>'


def value(name: str, measured: str, attempt: int, test: str = TIMING, limit: str = "100.0") -> str:
    return f"PERF | {test} | {name} | {measured} | {limit} | ms | {attempt}\n"


class LocalCheckTests(unittest.TestCase):
    def setUp(self) -> None:
        self.checker = load_checker()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name)

    def compare(self, expected: list[str], report: str) -> list[str]:
        path = self.root / "report.xml"
        path.write_text(report, encoding="utf-8")
        return self.checker.compare(expected, path)

    # MARK: Which tests ran

    def test_every_listed_test_belongs_to_exactly_one_part(self) -> None:
        parts = self.checker.split([RECOGNITION, TIMING, NESTED, OTHER])
        self.assertEqual(parts, {"recognition": [RECOGNITION], "timing": [TIMING, NESTED], "other": [OTHER]})

    def test_the_real_text_recognition_belongs_to_its_part(self) -> None:
        real = "ImageViewerMacAppTests.AccurateImageRecognizerTests/headline()"
        self.assertEqual(self.checker.split([real])["recognition"], [real])

    def test_a_complete_run_has_no_problem(self) -> None:
        self.assertEqual(self.compare([TIMING, NESTED], xunit(NESTED, TIMING)), [])

    def test_detects_a_missing_test(self) -> None:
        problems = self.compare([TIMING, OTHER], xunit(TIMING))
        self.assertTrue(any("did not run" in p and OTHER in p for p in problems), problems)

    def test_detects_a_test_that_ran_twice(self) -> None:
        problems = self.compare([OTHER], xunit(OTHER, OTHER))
        self.assertTrue(any("ran 2 times" in p and OTHER in p for p in problems), problems)

    def test_detects_a_test_that_was_not_listed(self) -> None:
        problems = self.compare([OTHER], xunit(OTHER, TIMING))
        self.assertTrue(any("not expected" in p and TIMING in p for p in problems), problems)

    def test_detects_a_skipped_test(self) -> None:
        problems = self.compare([OTHER], xunit(OTHER, skipped=OTHER))
        self.assertTrue(any("skipped" in p and OTHER in p for p in problems), problems)

    def test_names_a_failed_test(self) -> None:
        self.assertEqual(self.compare([OTHER, NESTED], xunit(OTHER, NESTED, failed=NESTED)), [f"failed: {NESTED}"])

    def reports(self, asked: str = "", beside: str = "") -> pathlib.Path:
        """The files that the test tool leaves when it is asked for `run.xml`."""
        for name, text in [("run.xml", asked), ("run-swift-testing.xml", beside)]:
            if text:
                (self.root / name).write_text(text, encoding="utf-8")
        return self.checker.report_beside(self.root / "run.xml")

    def test_reads_the_report_beside_the_one_that_was_asked_for(self) -> None:
        # The asked file then holds only the tests of XCTest, of which there are none.
        self.assertEqual(self.checker.compare([OTHER], self.reports(asked=xunit(), beside=xunit(OTHER))), [])

    def test_reads_the_asked_report_when_the_tool_writes_only_that_one(self) -> None:
        self.assertEqual(self.checker.compare([OTHER], self.reports(asked=xunit(OTHER))), [])

    def test_a_lost_report_beside_an_empty_one_is_a_failure(self) -> None:
        self.assertEqual(self.checker.compare([OTHER], self.reports(asked=xunit())), [f"did not run: {OTHER}"])

    def test_no_report_at_all_is_a_failure(self) -> None:
        problems = self.checker.compare([OTHER], self.reports())
        self.assertTrue(len(problems) == 1 and "no usable test report" in problems[0], problems)

    def test_a_run_without_a_report_is_a_failure(self) -> None:
        self.assertTrue(self.checker.compare([OTHER], self.root / "none.xml"))

    # MARK: Measured values

    def test_reads_values_and_the_attempt_that_met_the_limit(self) -> None:
        text = "other output\n" + value("switch", "130.0", 1) + value("switch", "80.0", 2) + value("switch", "70.0", 3)
        rows = self.checker.summarize(self.checker.read_values(text).values)
        self.assertEqual(len(rows), 1)
        self.assertEqual((rows[0].name, rows[0].best, rows[0].limit, rows[0].met_at), ("switch", 70.0, 100.0, 2))

    def test_a_value_over_its_limit_was_met_by_no_attempt(self) -> None:
        rows = self.checker.summarize(self.checker.read_values(value("switch", "130.0", 1)).values)
        self.assertIsNone(rows[0].met_at)

    def test_equal_names_of_two_tests_stay_apart(self) -> None:
        text = value("change", "10.0", 1) + value("change", "90.0", 1, test=NESTED)
        self.assertEqual([r.best for r in self.checker.summarize(self.checker.read_values(text).values)], [10.0, 90.0])

    def test_detects_a_timing_test_without_a_value(self) -> None:
        problems = self.checker.without_value([TIMING, NESTED], self.checker.read_values(value("switch", "80.0", 1)))
        self.assertEqual(len(problems), 1)
        self.assertIn(NESTED, problems[0])

    def test_a_test_can_say_that_it_measures_nothing_of_the_app(self) -> None:
        output = self.checker.read_values(f"PERF | {NESTED} | none | checks the measuring itself\n")
        self.assertEqual(self.checker.without_value([NESTED], output), [])
        self.assertEqual(output.values, [])

    def test_a_damaged_value_line_is_an_error(self) -> None:
        output = self.checker.read_values(f"PERF | {TIMING} | switch | fast | 100.0 | ms | 1\n")
        self.assertTrue(self.checker.without_value([TIMING], output))
        self.assertTrue(output.damaged)

    # MARK: The tree

    def git(self, *arguments: str) -> None:
        subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *arguments], cwd=self.root, check=True, capture_output=True)

    def test_stops_at_uncommitted_and_new_files(self) -> None:
        self.git("init")
        (self.root / "a").write_text("1", encoding="utf-8")
        self.git("add", "a")
        self.git("commit", "-m", "a")
        self.assertEqual(self.checker.changed_files(self.root), [])
        (self.root / "new").write_text("1", encoding="utf-8")
        self.assertEqual(len(self.checker.changed_files(self.root)), 1)
        (self.root / "a").write_text("2", encoding="utf-8")
        self.assertEqual(len(self.checker.changed_files(self.root)), 2)

    # MARK: Running commands

    def step(self, name: str, code: str, seconds: float = 30):
        return self.checker.Step(name, [sys.executable, "-c", code], self.root / f"{name}.log", seconds)

    def test_runs_steps_side_by_side_and_keeps_every_result(self) -> None:
        results = self.checker.run_together([self.step("good", "print('fine')"), self.step("bad", "import sys; print('why'); sys.exit(3)")], self.root)
        self.assertEqual([(r.name, r.ok) for r in results], [("good", True), ("bad", False)])
        self.assertIn("why", (self.root / "bad.log").read_text(encoding="utf-8"))
        self.assertTrue(any("3" in p for p in results[1].problems))

    def test_a_step_that_never_ends_is_stopped_with_its_children(self) -> None:
        code = "import subprocess, sys; p = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(60)']); print(p.pid, flush=True); p.wait()"
        result = self.checker.run_together([self.step("stuck", code, seconds=1.5)], self.root)[0]
        self.assertFalse(result.ok)
        self.assertTrue(any("did not end" in p for p in result.problems), result.problems)
        child = int((self.root / "stuck.log").read_text(encoding="utf-8").split()[0])
        with self.assertRaises(ProcessLookupError):
            for _ in range(100):
                os.kill(child, 0)
                __import__("time").sleep(0.05)

    # MARK: The tests of the checks

    def checks(self, **files: str):
        folder = self.root / "packaging/verify"
        folder.mkdir(parents=True, exist_ok=True)
        for name, text in files.items():
            (folder / f"{name}.py").write_text(text, encoding="utf-8")
        run = self.checker.Run(self.root)
        run.logs.mkdir(parents=True, exist_ok=True)
        run.tests_of_the_checks()
        return {result.name: result for result in run.results}

    def test_the_tests_for_the_mac_are_a_part_of_their_own(self) -> None:
        """019 T146: `test_*.py` also runs on Linux, `mac_test_*.py` only here."""
        case = "import unittest\nclass A(unittest.TestCase):\n    def test_a(self): self.assertTrue({})\n    def test_b(self): pass\n"
        results = self.checks(test_a=case.format(True), mac_test_a=case.format(False))
        self.assertEqual([(r.ok, r.tests) for r in results.values()], [(True, 2), (False, 2)])

    def test_a_file_without_a_test_is_a_failure(self) -> None:
        """Python 3.9 ends without an error when it finds no test."""
        results = self.checks(test_a="", mac_test_a="def test_a(): pass\n")
        self.assertEqual([r.ok for r in results.values()], [False, False])
        self.assertTrue(all("no test" in r.problems[0] for r in results.values()), results)

    def test_without_a_file_for_the_mac_the_part_is_empty(self) -> None:
        results = self.checks(test_a="import unittest\nclass A(unittest.TestCase):\n    def test_a(self): pass\n")
        self.assertEqual([(r.ok, r.empty) for r in results.values()], [(True, False), (True, True)])

    def test_without_any_test_of_the_checks_the_part_fails(self) -> None:
        self.assertFalse(list(self.checks().values())[0].ok)

    # MARK: The record

    def record(self, results, rows=()):
        machine = {"Commit": "abc123", "Mac": "Mac17,2", "Memory": "32 GB"}
        return self.checker.record(machine, results, {"normal": list(rows)})

    def test_the_record_names_machine_parts_and_values(self) -> None:
        good = self.checker.Result("Timing tests, normal", True, 12.4, tests=41)
        rows = self.checker.summarize(self.checker.read_values(value("switch", "130.0", 1) + value("switch", "96.0", 2)).values)
        text = self.record([good], rows)
        for part in ["abc123", "Mac17,2", "32 GB", "Timing tests, normal", "41", "12 s", "switch", "96", "100", "| 2 |", "PASS"]:
            self.assertIn(part, text)
        self.assertNotIn("FAIL", text)

    def test_the_record_of_a_failed_part_says_so(self) -> None:
        bad = self.checker.Result("Governance", False, 1, problems=["exit code 1"])
        text = self.record([self.checker.Result("Build", True, 1), bad])
        self.assertIn("FAIL", text.splitlines()[0])
        self.assertIn("exit code 1", text)

    def test_an_empty_part_is_named_and_is_no_failure(self) -> None:
        text = self.record([self.checker.Result("Text recognition, normal", True, 0, tests=0, empty=True)])
        self.assertIn("no tests in this tree", text)
        self.assertIn("PASS", text.splitlines()[0])

    def test_a_run_without_any_part_is_a_failure(self) -> None:
        self.assertIn("FAIL", self.record([]).splitlines()[0])


MAC = {"macOS": "27.3.1 (26D70)", "Xcode": "27.3 27C47", "Swift": "Apple Swift version 6.4.4 (swiftlang-6.4.4.1.2 clang-2100.1.1.1)"}


class ProjectTests(unittest.TestCase):
    """019 T159, with a small project and small programs in place of `swift`, the packaging, and GitHub."""

    def setUp(self) -> None:
        self.checker = load_checker()
        self.checker.PAUSE = 0
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name).resolve()
        self.project = stand_ins.Project(self.folder)
        self.root = self.project.root
        self.temporary = self.folder / "temporary"
        self.temporary.mkdir()
        self.use({**self.project.environment, "TMPDIR": str(self.temporary)})
        self.dist = self.root / "dist"

    def use(self, environment) -> None:
        patch = mock.patch.dict(os.environ, environment)
        patch.start()
        self.addCleanup(patch.stop)
        # Python remembers the folder for temporary files.
        folder = mock.patch.object(tempfile, "tempdir", None)
        folder.start()
        self.addCleanup(folder.stop)

    def head(self) -> str:
        return self.project.git("rev-parse", "HEAD")

    def full_run(self, sign_off: bool = False) -> int:
        with mock.patch("builtins.print"):
            return self.checker.full_run(self.root, {"Commit": self.head(), **MAC}, sign_off)

    def documents(self) -> int:
        with mock.patch("builtins.print"):
            return self.checker.sign_documents(self.root)

    def calls(self) -> list[str]:
        return self.project.calls.read_text(encoding="utf-8").splitlines()

    # MARK: The new copy and the app that stays

    def test_the_run_builds_a_new_copy_and_leaves_the_app_of_the_commit(self) -> None:
        self.assertEqual(self.full_run(), 0)
        self.assertEqual((self.dist / "ImageViewer.app/program").read_text(encoding="utf-8"), "one\n")
        self.assertTrue((self.dist / "ImageViewer-macos-arm64.dmg").exists())
        self.assertEqual((self.dist / self.checker.COMMIT_FILE).read_text(encoding="utf-8").strip(), self.head())
        folders = {call.split()[0] for call in self.calls() if ".sh" not in call.split()[0]}
        self.assertEqual(len(folders), 1)
        self.assertTrue(folders.pop().startswith(str(self.temporary)))
        self.assertEqual(list(self.temporary.iterdir()), [])
        record = (self.root / ".build/local-check/record.md").read_text(encoding="utf-8")
        self.assertIn("PASS", record.splitlines()[0])
        self.assertIn(self.head(), record)

    def test_the_run_never_contacts_github_without_the_option(self) -> None:
        self.project.push()
        self.full_run()
        self.assertEqual(self.project.known()["asked"], [])

    def test_a_file_that_git_ignores_makes_the_run_fail(self) -> None:
        """In the working folder the build works, and nobody notices that the file was never committed."""
        self.project.commit({"needs": "made-by-hand.log\n"})
        (self.root / "made-by-hand.log").write_text("x", encoding="utf-8")
        self.assertEqual(self.checker.changed_files(self.root), [])
        self.assertEqual(self.full_run(), 1)

    def test_a_failed_run_removes_its_copy_and_leaves_no_app(self) -> None:
        self.dist.mkdir()
        for name in ("ImageViewer.app", "Other.app"):
            (self.dist / name).mkdir()
        (self.dist / "ImageViewer-macos-arm64.dmg").write_text("old", encoding="utf-8")
        (self.dist / self.checker.COMMIT_FILE).write_text("old", encoding="utf-8")
        os.environ["STAND_IN_FAILS"] = stand_ins.TESTS[2]
        self.addCleanup(os.environ.pop, "STAND_IN_FAILS", None)
        self.assertEqual(self.full_run(), 1)
        # What this command did not make stays.
        self.assertEqual([path.name for path in self.dist.iterdir()], ["Other.app"])
        self.assertEqual(list(self.temporary.iterdir()), [])
        record = (self.root / ".build/local-check/record.md").read_text(encoding="utf-8")
        self.assertIn("FAIL", record.splitlines()[0])
        self.assertNotIn(str(self.folder), record)

    def test_an_error_removes_the_copy_too(self) -> None:
        for error in (KeyboardInterrupt, OSError):
            with self.subTest(error), mock.patch.object(self.checker.Run, "all", side_effect=error), self.assertRaises(error):
                self.full_run()
            self.assertEqual(list(self.temporary.iterdir()), [])

    def test_an_error_while_the_app_is_kept_leaves_no_part_of_it(self) -> None:
        move, moved = self.checker.shutil.move, []

        def fails_at_the_second(*arguments):
            moved.append(arguments)
            if len(moved) == 2:
                raise OSError
            return move(*arguments)

        with mock.patch.object(self.checker.shutil, "move", side_effect=fails_at_the_second), self.assertRaises(OSError):
            self.full_run()
        self.assertEqual(list(self.dist.iterdir()), [])

    def test_a_file_that_the_run_changes_is_a_failure(self) -> None:
        self.project.commit({"packaging/verify/test_a.py": "import pathlib, unittest\nclass A(unittest.TestCase):\n"
                             "    def test_a(self): pathlib.Path('source').write_text('two')\n"})
        self.assertEqual(self.full_run(), 1)

    def test_the_launch_check_gets_the_copy_and_the_bundle_check_the_app(self) -> None:
        self.full_run()
        scripts = {call.split()[0]: call for call in self.calls() if ".sh" in call.split()[0]}
        self.assertEqual(scripts["assert-macos-bundle.sh"], "assert-macos-bundle.sh dist/ImageViewer.app")
        self.assertEqual(scripts["check-copy.sh"], f"check-copy.sh dist/ImageViewer.app {self.checker.CHECK_COPY}")
        self.assertTrue(scripts["launch-check.sh"].startswith(f"launch-check.sh {self.checker.CHECK_COPY} "))
        self.assertFalse((self.dist / pathlib.Path(self.checker.CHECK_COPY).name).exists())

    # MARK: The sign-off of a full run

    def test_signs_a_passed_run(self) -> None:
        self.project.push()
        self.assertEqual(self.full_run(sign_off=True), 0)
        status = self.project.statuses(self.head())[0]
        self.assertEqual((status["state"], status["context"]), ("success", "Local Full Run"))
        self.assertEqual(status["description"], "Full run: 3 tests in 3 variants, macOS 27.3.1, Xcode 27.3, Swift 6.4.4")

    def test_signs_a_failed_run_as_failed(self) -> None:
        self.project.push()
        os.environ["STAND_IN_FAILS"] = stand_ins.TESTS[2]
        self.addCleanup(os.environ.pop, "STAND_IN_FAILS", None)
        self.assertEqual(self.full_run(sign_off=True), 1)
        status = self.project.statuses(self.head())[0]
        self.assertEqual(status["state"], "failure")
        self.assertTrue(status["description"].startswith("Full run failed"), status)

    def test_signs_a_run_that_did_not_end_as_failed(self) -> None:
        self.project.push()
        with mock.patch.object(self.checker.Run, "all", side_effect=KeyboardInterrupt), self.assertRaises(KeyboardInterrupt):
            self.full_run(sign_off=True)
        self.assertEqual(self.project.statuses(self.head())[0]["state"], "failure")

    def test_refuses_a_commit_that_github_does_not_have(self) -> None:
        """Before the run, not after 12 minutes. No answer, another commit, and an empty answer are the same."""
        path = f"commits/{self.head()}/branches-where-head"
        for answer in (None, [], [{"name": "work", "commit": {"sha": "0" * 40}}], {"message": "x"}):
            with self.subTest(answer=answer):
                self.project.answer(path, answer)
                self.assertEqual(self.full_run(sign_off=True), 2)
        self.assertEqual(self.calls(), [])

    def test_a_status_that_github_does_not_confirm_never_counts(self) -> None:
        self.project.push()
        for changes in ({"description": "Full run: 3 te"}, {"state": "pending"}, {"context": "Other"}):
            with self.subTest(changes=changes):
                self.project.change(changes=changes)
                with self.assertRaises(self.checker.GitHubError):
                    self.checker.set_status(self.root, stand_ins.SLUG, self.head(), "success", "Full run: 3 tests")
        self.project.change(changes={}, refuses=99)
        self.assertEqual(self.full_run(sign_off=True), 1)

    def test_asks_github_again_when_the_network_fails(self) -> None:
        """Another try of the message, not of a check."""
        self.project.push()
        self.project.change(refuses=2)
        self.assertEqual(self.full_run(sign_off=True), 0)

    def test_refuses_a_text_that_is_too_long(self) -> None:
        with self.assertRaises(self.checker.GitHubError):
            self.checker.set_status(self.root, stand_ins.SLUG, self.head(), "success", "x" * 141)

    def test_knows_the_project_only_on_github(self) -> None:
        for url, slug in [("https://github.com/a/b.git", "a/b"), ("https://github.com/a/b", "a/b"), ("git@github.com:a/b.git", "a/b"),
                          ("https://github.com.example.org/a/b", None), ("/tmp/github.com/a/b", None), ("https://github.com/a/b/c", None)]:
            with self.subTest(url):
                self.project.git("remote", "set-url", "origin", url)
                if slug:
                    self.assertEqual(self.checker.project_on_github(self.root), slug)
                else:
                    with self.assertRaises(self.checker.GitHubError):
                        self.checker.project_on_github(self.root)

    # MARK: The sign-off of a commit that changed only documents

    def signed(self) -> str:
        """A commit with the status of a passed full run, as `test_signs_a_passed_run` finds it."""
        self.project.push()
        self.project.answer(f"commits/{self.head()}/statuses?per_page=100",
                            [{"state": "success", "context": "Local Full Run", "description": "Full run: 3 tests in 3 variants"}])
        return self.head()

    def change(self, files) -> str:
        commit = self.project.commit(files)
        self.project.push(commit)
        return commit

    def test_signs_a_commit_that_changed_only_documents(self) -> None:
        self.project.push()
        self.assertEqual(self.full_run(sign_off=True), 0)
        self.project.calls.write_text("", encoding="utf-8")
        full = self.head()
        self.change({"README.md": "two\n", "docs/new.md": "new\n", ".github/ISSUE_TEMPLATE/bug.yml": "a: b\n"})
        self.assertEqual(self.documents(), 0)
        status = self.project.statuses(self.head())[0]
        self.assertEqual((status["state"], status["description"]), ("success", f"Documents only since the full run of {full}"))
        self.assertEqual([call for call in self.calls() if "build" in call], [])
        # The next one is compared with the full run, not with the one before it.
        self.change({"README.md": "three\n"})
        self.assertEqual(self.documents(), 0)
        self.assertIn(full, self.project.statuses(self.head())[0]["description"])

    def test_refuses_what_is_no_document(self) -> None:
        self.signed()
        for name in ("source", "Package.swift", "packaging/verify/test_b.py", "packaging/notes.md", "Sources/App/Help.md", "Tests/Data/a.md",
                     ".github/workflows/a.yml", ".claude/skills/a/SKILL.md", ".specify/templates/a.md", "docs/a.png", "NOTICE"):
            with self.subTest(name):
                commit = self.change({name: "changed\n"})
                self.assertEqual(self.documents(), 2)
                self.assertEqual(self.project.statuses(commit), [])
                self.project.git("reset", "--quiet", "--hard", "HEAD~1")

    def test_refuses_a_document_that_the_app_or_a_test_reads(self) -> None:
        self.project.commit({"Tests/A.swift": 'let text = read("docs/used.md")\n', "docs/used.md": "one\n"})
        self.signed()
        self.change({"docs/used.md": "two\n"})
        self.assertEqual(self.documents(), 2)

    def test_a_document_that_only_a_comment_names_can_be_signed(self) -> None:
        self.project.commit({"Tests/A.swift": "// as data-model.md says\nlet a = \"b\"\n", "docs/data-model.md": "one\n"})
        self.signed()
        self.change({"docs/data-model.md": "two\n"})
        self.assertEqual(self.documents(), 0)

    def test_refuses_deleted_renamed_and_special_files(self) -> None:
        self.project.commit({"docs/a.md": "a long enough text to be found again\n"})
        self.signed()
        for command in (["rm", "docs/a.md"], ["mv", "docs/a.md", "docs/b.md"], ["update-index", "--chmod=+x", "docs/a.md"]):
            with self.subTest(command[0]):
                self.project.git(*command)
                self.project.git("commit", "--quiet", "-m", "c")
                self.project.push()
                self.assertEqual(self.documents(), 2)
                self.project.git("reset", "--quiet", "--hard", "HEAD~1")
        (self.root / "docs/link.md").symlink_to("../source")
        self.change({})
        self.assertEqual(self.documents(), 2)

    def test_code_between_the_two_commits_counts_also_when_the_last_one_is_a_document(self) -> None:
        self.signed()
        self.change({"source": "two\n"})
        self.change({"README.md": "two\n"})
        self.assertEqual(self.documents(), 2)

    def test_refuses_without_a_full_run_before(self) -> None:
        self.change({"README.md": "two\n"})
        self.assertEqual(self.documents(), 2)

    def test_refuses_a_signed_commit_that_is_no_ancestor(self) -> None:
        self.signed()
        self.project.git("commit", "--quiet", "--amend", "-m", "another")
        self.project.push()
        self.change({"README.md": "two\n"})
        self.assertEqual(self.documents(), 2)

    def test_does_not_pass_over_a_failed_full_run(self) -> None:
        self.signed()
        failed = self.change({"README.md": "two\n"})
        self.project.answer(f"commits/{failed}/statuses?per_page=100",
                            [{"context": "Local Full Run", "state": "failure", "description": "Full run failed"}])
        self.change({"README.md": "three\n"})
        self.assertEqual(self.documents(), 2)

    def test_only_the_latest_status_of_this_name_counts(self) -> None:
        full = self.signed()
        path = f"commits/{full}/statuses?per_page=100"
        passed = self.project.statuses(full)[0]
        self.change({"README.md": "two\n"})
        self.project.answer(path, [{**passed, "state": "failure"}, passed])
        self.assertEqual(self.documents(), 2)
        self.project.answer(path, [{"context": "Other", "state": "success", "description": "Full run: x"}])
        self.assertEqual(self.documents(), 2)
        self.project.answer(path, [{**passed, "context": "local full run"}])
        self.assertEqual(self.documents(), 0)

    def test_no_answer_about_a_commit_never_counts_as_passed(self) -> None:
        full = self.signed()
        self.change({"README.md": "two\n"})
        for answer in (None, {"message": "x"}, "x", [1]):
            with self.subTest(answer=answer):
                self.project.answer(f"commits/{full}/statuses?per_page=100", answer)
                self.assertEqual(self.documents(), 2)

    def test_a_document_that_fails_the_governance_checks_is_signed_as_failed(self) -> None:
        self.signed()
        self.change({"README.md": "forbidden\n"})
        self.assertEqual(self.documents(), 1)
        self.assertEqual(self.project.statuses(self.head())[0]["state"], "failure")
        # A correction can be signed.
        self.change({"README.md": "good\n"})
        self.assertEqual(self.documents(), 0)
        self.assertEqual(list(self.temporary.iterdir()), [])

    def test_does_not_replace_the_sign_off_of_a_full_run(self) -> None:
        full = self.signed()
        self.assertEqual(self.documents(), 2)
        self.assertEqual(len(self.project.statuses(full)), 1)

    def test_documents_keep_the_app_in_dist(self) -> None:
        """Its commit has the same code."""
        full = self.signed()
        self.dist.mkdir()
        (self.dist / self.checker.COMMIT_FILE).write_text(full, encoding="utf-8")
        record = self.checker.new_logs(self.root) / "record.md"
        record.write_text("of the full run", encoding="utf-8")
        self.change({"README.md": "two\n"})
        self.assertEqual(self.documents(), 0)
        self.assertTrue(record.exists())
        self.assertEqual((self.dist / self.checker.COMMIT_FILE).read_text(encoding="utf-8").strip(), full)


if __name__ == "__main__":
    unittest.main()
