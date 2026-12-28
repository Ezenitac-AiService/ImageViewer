"""Tests for packaging/verify/local-check.py (019 T123, T159, Constitution v7.0.0 "Local full run")."""

from __future__ import annotations

import contextlib
import importlib.util
import json
import os
import pathlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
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
        # The record goes into a public pull request.
        self.assertNotIn(str(self.root), problems[0])

    def test_a_run_without_a_report_is_a_failure(self) -> None:
        self.assertTrue(self.checker.compare([OTHER], self.root / "none.xml"))

    # MARK: The lint and the warnings of the compiler

    def lint(self, text: str, own=None, defaults=None) -> tuple:
        rules = {"OrderedImports": True, "DoNotUseSemicolons": True, "NeverForceUnwrap": False}
        own = {**rules, "DoNotUseSemicolons": False} if own is None else own
        return self.checker.lint_problems(text, json.dumps({"rules": own}), json.dumps({"rules": rules if defaults is None else defaults}), pathlib.Path("/copy"))

    LAYOUT = "/copy/Sources/a.swift:1:1: warning: [Indentation] indent by 4 spaces\n"

    def test_counts_differences_in_layout_and_fails_for_every_other_finding(self) -> None:
        self.assertEqual(self.lint(self.LAYOUT * 2), ([], 2))
        finding = "/copy/Sources/a.swift:2:1: warning: [OrderedImports] sort import statements\n"
        note = "/copy/Sources/a.swift:3:1: note: add it here\n"
        self.assertEqual(self.lint(self.LAYOUT + finding * 2 + note), (["Sources/a.swift:2:1: warning: [OrderedImports] sort import statements"], 1))
        for other in ("/copy/a.swift:1:11: error: expected ')'\n", "/copy/a.swift:1:1: error: [Indentation] a\n", "Unable to open\n"):
            self.assertEqual(len(self.lint(self.LAYOUT + other)[0]), 1, other)

    def test_a_linter_that_says_nothing_is_a_failure(self) -> None:
        self.assertEqual(len(self.lint("")[0]), 1)
        self.assertEqual(self.checker.lint_problems(self.LAYOUT, "{", "{}", self.root)[1], 0)
        self.assertEqual(len(self.checker.lint_problems(self.LAYOUT, "{", "{}", self.root)[0]), 1)

    def test_every_rule_is_named_and_none_is_off_without_a_reason(self) -> None:
        own = {"OrderedImports": True, "DoNotUseSemicolons": False, "NeverForceUnwrap": False}
        for change, words in (({"OrderedImports": None}, "does not name the rule OrderedImports"), ({"NeverForceUnwrap": None}, "does not name"),
                              ({"OrderedImports": False}, "without a reason"), ({"Other": True}, "does not know: Other")):
            rules = {rule: on for rule, on in {**own, **change}.items() if on is not None}
            problems = self.lint(self.LAYOUT, own=rules)[0]
            self.assertTrue(len(problems) == 1 and words in problems[0], problems)

    def test_a_configuration_in_another_form_is_a_failure_and_no_crash(self) -> None:
        rules = json.dumps({"rules": {"OrderedImports": True}})
        for own in ('{"rules": ["OrderedImports"]}', '{"rules": null}', "[]", "[" * 100_000, '{"rules": {"OrderedImports": 0}}',
                    '{"rules": {"OrderedImports": false, "OrderedImports": true}}'):
            problems = self.checker.lint_problems(self.LAYOUT, own, rules, pathlib.Path("/copy"))[0]
            self.assertEqual(len(problems), 1, own[:80])

    def test_a_name_that_looks_like_a_finding_hides_nothing(self) -> None:
        for name in ("a:1:1: note: x.swift", "a:1:1: warning: [Indentation] x.swift"):
            self.assertEqual(len(self.lint(f"{self.LAYOUT}/copy/Sources/{name}:2:1: warning: [OrderedImports] sort\n")[0]), 1, name)

    def test_finds_what_the_linter_does_not_look_at(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            for name in ("Sources", "Tests", "packaging/verify", ".git"):
                (root / name).mkdir(parents=True)
            for name in ("Package.swift", "Sources/a.swift", "packaging/verify/window-probe.swift", ".git/a.swift"):
                (root / name).write_text("let a = 1\n", encoding="utf-8")
            self.assertEqual(self.checker.not_linted(root), [])
            (root / "Sources/off.swift").write_text("// swift-format-ignore-file\n", encoding="utf-8")
            (root / "Sources/link.swift").symlink_to(root / "Package.swift")
            (root / "Tests/folder").symlink_to(root / "Sources")
            (root / "Sources/a:1:1: note: x.swift").write_text("", encoding="utf-8")
            (root / "other.swift").write_text("", encoding="utf-8")
            (root / "Sources/upper.SWIFT").write_text("", encoding="utf-8")
            # The lint comes before the first build in a new copy, so only a commit can have put something there.
            for name in (".hidden", ".build"):
                (root / name).mkdir()
                (root / name / "b.swift").write_text("", encoding="utf-8")
            (root / "packaging/verify/window-probe.swift").unlink()
            problems = self.checker.not_linted(root)
            self.assertEqual(len(problems), 9, problems)
            for name in ("upper.SWIFT", ".build/b.swift", ".hidden/b.swift", "off.swift", "link.swift", "Tests/folder", "note: x.swift", "other.swift", "window-probe.swift"):
                self.assertTrue(any(name in problem for problem in problems), name)

    def test_foreign_text_in_the_record_is_only_text(self) -> None:
        bad = "x` </code></details> @someone | \x1b[2J \u202e /Users/someone/b " + "y" * 1_000
        row = self.checker.Row(bad, 1, 2, "ms", [1], 1)
        text = self.checker.record({}, [self.checker.Result("Lint", False, 1, problems=[bad])], {"normal": [row]}, [bad])
        for part in ("\x1b", "\u202e", "/Users/", "y" * 500):
            self.assertNotIn(part, text)
        # What is left stands in a pair of backticks of its own, where GitHub shows no link, no picture, and no name.
        lines = [line for line in text.splitlines() if "@someone" in line]
        self.assertEqual(len(lines), 3)
        for line in lines:
            self.assertEqual(line.count("`"), 2, line)
            self.assertNotIn("@someone", re.sub(r"`[^`]*`", "", line))
        self.assertEqual([line.count("|") for line in lines if line.startswith("| ")], [6])

    def test_a_long_list_in_the_record_is_cut(self) -> None:
        many = [f"place {index}" for index in range(100_000)]
        text = self.checker.record({}, [self.checker.Result("Lint", False, 1, problems=many)], {}, many)
        self.assertLess(len(text), 10_000)
        self.assertEqual(text.count("and 99950 more"), 2)
        self.assertIn("Warnings of the compiler: 100000<", text)

    def test_a_line_full_of_unfinished_links_takes_no_time(self) -> None:
        started = time.monotonic()
        self.checker.compiler_warnings("\x1b]8;;" * 40_000, pathlib.Path("/copy"))
        self.assertLess(time.monotonic() - started, 1)

    def test_a_warning_names_no_folder_of_this_mac(self) -> None:
        log = "/copy/a.swift:7:3: warning: also in /copy/Sources/b.swift\n"
        self.assertEqual(self.checker.compiler_warnings(log, pathlib.Path("/copy")), ["a.swift:7: also in Sources/b.swift"])

    def test_lists_the_warnings_of_the_compiler_once_and_without_the_folder(self) -> None:
        log = ("/copy/Sources/a.swift:7:3: \x1b[1;33mwarning: \x1b[1;39mold\x1b[0;0m [#\x1b]8;;https://x\x1b\\Old\x1b]8;;\x1b\\]\n"
               "  7 | warning: no line of the compiler\nBuild complete!\n")
        warnings = self.checker.compiler_warnings(log, pathlib.Path("/copy"))
        self.assertEqual(warnings, ["Sources/a.swift:7: old [#Old]"])
        self.assertIn("compiler: 1", self.checker.record({}, [self.checker.Result("Lint", True, 1, note="2 places")], {}, warnings))
        self.assertIn("pass, 2 places", self.checker.record({}, [self.checker.Result("Lint", True, 1, note="2 places")], {}))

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

    def test_a_unit_that_no_test_uses_is_a_damaged_value(self) -> None:
        for unit in ("ms @someone [a](https://example.com)", "\x1b[2J", ""):
            output = self.checker.read_values(f"PERF | {TIMING} | switch | 1 | 2 | {unit} | 1\n")
            self.assertEqual((len(output.damaged), output.values), (1, []), unit)

    def test_a_long_table_in_the_record_is_cut(self) -> None:
        rows = [self.checker.Row(f"value {index}", 1, 2, "ms", [1.0] * 1_000, 1) for index in range(10_000)]
        text = self.checker.record({}, [self.checker.Result("Timing", True, 1)], {"normal": rows})
        self.assertLess(len(text), 50_000)
        self.assertIn("\nand 9950 more", text)

    def test_a_failed_test_comes_before_all_that_did_not_run(self) -> None:
        problems = self.compare([NESTED, *(f"A.B/t{index}()" for index in range(100))], xunit(NESTED, failed=NESTED))
        self.assertEqual((len(problems), problems[0]), (101, f"failed: {NESTED}"))
        self.assertIn(NESTED, self.checker.record({}, [self.checker.Result("Other", False, 1, problems=problems)], {}))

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

    def test_without_a_list_of_the_programs_every_step_is_ended_itself(self) -> None:
        steps = [self.step(name, "import os, time; print(os.getpid(), flush=True); time.sleep(60)", seconds=1.5) for name in ("one", "two")]
        with mock.patch.object(self.checker, "programs", side_effect=subprocess.CalledProcessError(1, "ps")), mock.patch("builtins.print"):
            results = self.checker.run_together(steps, self.root)
        for result in results:
            self.assertTrue(any("did not end" in problem for problem in result.problems), result.problems)
            with self.assertRaises(ProcessLookupError):
                os.kill(int((self.root / f"{result.name}.log").read_text(encoding="utf-8")), 0)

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

    def test_a_test_that_did_not_count_is_a_failure(self) -> None:
        for mark in ("@unittest.skip('x')", "@unittest.expectedFailure"):
            with self.subTest(mark):
                text = f"import unittest\nclass A(unittest.TestCase):\n    def test_a(self): pass\n    {mark}\n    def test_b(self): self.fail()\n"
                self.assertFalse(list(self.checks(test_a=text).values())[0].ok)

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


def default_signals() -> None:
    """For a program that a test starts. `nohup` and a shell in the background pass on that they ignore some."""
    for number in (signal.SIGTERM, signal.SIGHUP, signal.SIGQUIT):
        signal.signal(number, signal.SIG_DFL)
    signal.signal(signal.SIGINT, signal.default_int_handler)


class ProjectTests(unittest.TestCase):
    """019 T159, with a small project and small programs in place of `swift`, the packaging, and GitHub."""

    def setUp(self) -> None:
        self.checker = load_checker()
        self.checker.PAUSE = self.checker.WAIT = 0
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

    def stand_in(self, name: str, value: str) -> None:
        os.environ[f"STAND_IN_{name}"] = value
        self.addCleanup(os.environ.pop, f"STAND_IN_{name}", None)

    def record(self) -> str:
        return (self.root / ".build/local-check/record.md").read_text(encoding="utf-8")

    def full_run(self, sign_off: bool = False) -> int:
        with mock.patch("builtins.print"):
            return self.checker.full_run(self.root, {"Commit": self.head(), **MAC}, sign_off)

    def documents(self) -> int:
        with mock.patch("builtins.print"):
            return self.checker.sign_documents(self.root)

    def calls(self) -> list[str]:
        return self.project.calls.read_text(encoding="utf-8").splitlines()

    # MARK: What belongs to a full run

    def test_the_run_has_exactly_these_parts_in_this_order(self) -> None:
        """What is taken away, changed, or moved beside something else changes this list."""
        together, steps = [], []

        def watch(chosen, root, real=self.checker.run_together):
            together.append([step.name for step in chosen])
            steps.extend(chosen)
            return real(chosen, root)

        with mock.patch.object(self.checker, "run_together", side_effect=watch):
            self.assertEqual(self.full_run(), 0)
        swift_6 = "-Xswiftc -swift-version -Xswiftc 6"
        options = {"normal": "", "TSan": "--scratch-path .build-tsan --sanitize=thread ", "ASan": "--scratch-path .build-asan --sanitize=address "}
        recognition, timing = "ImageRecognizerTests", "PerfTests"
        parts = {"Text recognition": f"--filter {recognition}", "Timing tests": f"--filter {timing} --skip {recognition}",
                 "All other tests": f"--skip {recognition} --skip {timing}"}
        checks = ["Tests of the checks", "Governance", "Packaging", "Bundle and entitlements", "Copy for the launch", "Launch", "Launch record"]
        self.assertEqual(together, [["Lint"], [f"Build, {name}" for name in options],
                                    *[[f"{part}, {name}"] for part in ("Text recognition", "Timing tests") for name in options],
                                    [f"All other tests, {name}" for name in options], *[[name] for name in checks]])
        commands = {step.name: " ".join(step.command) for step in steps}
        for name, option in options.items():
            self.assertEqual(commands[f"Build, {name}"], f"swift build --build-tests {option}{swift_6}")
            for part, selection in parts.items():
                report = next(step.log for step in steps if step.name == f"{part}, {name}").with_suffix(".xml")
                self.assertEqual(commands[f"{part}, {name}"], f"swift test --skip-build --no-parallel {selection} --xunit-output {report} {option}{swift_6}")
        self.assertEqual(commands["Lint"], "swift format lint --recursive --parallel --no-color-diagnostics --configuration .swift-format Sources Tests Package.swift packaging/verify/window-probe.swift")
        self.assertTrue(commands["Governance"].endswith(" packaging/verify/verify-repo-governance.py"))
        self.assertTrue(commands["Launch record"].endswith(f" packaging/verify/e2e-acceptance-check.py {self.checker.LAUNCH}"))

    def test_a_finding_of_the_linter_fails_the_run_before_the_builds(self) -> None:
        self.stand_in("FINDS", "OrderedImports")
        self.assertEqual(self.full_run(), 1)
        self.assertIn("Sources/a.swift:1:1: warning: [OrderedImports]", self.record())
        self.assertNotIn(str(self.temporary), self.record())
        self.assertFalse(any("build" in call.split()[1:] for call in self.calls()))

    def test_a_linter_that_crashes_after_a_line_fails_the_run(self) -> None:
        self.stand_in("CRASHES", "yes")
        self.assertEqual(self.full_run(), 1)
        self.assertIn("exit code", self.record())

    def test_the_record_lists_the_warnings_of_the_compiler(self) -> None:
        self.stand_in("WARNS", "old")
        self.assertEqual(self.full_run(), 0)
        self.assertIn("Warnings of the compiler: 1<", self.record())
        self.assertIn("- `Sources/a.swift:7: old`", self.record())

    def test_a_missing_configuration_of_the_linter_fails_the_run(self) -> None:
        self.project.git("rm", "--quiet", ".swift-format")
        self.project.commit()
        self.assertEqual(self.full_run(), 1)

    def test_a_test_that_did_not_run_fails_the_run(self) -> None:
        self.stand_in("OMITS", stand_ins.TESTS[2])
        self.assertEqual(self.full_run(), 1)
        self.assertIn(f"did not run: {stand_ins.TESTS[2]}", self.record())

    def test_a_variant_that_lacks_a_test_fails_the_run(self) -> None:
        self.stand_in("TSAN_LACKS", stand_ins.TESTS[2])
        self.assertEqual(self.full_run(), 1)
        self.assertIn("different ones", self.record())

    def test_a_timing_test_without_a_value_fails_the_run(self) -> None:
        self.stand_in("SILENT", "1")
        self.assertEqual(self.full_run(), 1)
        self.assertIn("left no measured value", self.record())

    def test_a_copy_at_another_commit_fails_the_run(self) -> None:
        self.project.commit({"packaging/verify/test_a.py": "import subprocess, unittest\nclass A(unittest.TestCase):\n    def test_a(self):\n"
                             "        subprocess.run(['git', '-c', 'user.name=t', '-c', 'user.email=t@example.invalid', '-c', 'commit.gpgsign=false',\n"
                             "                        'commit', '--quiet', '--allow-empty', '-m', 'x'], check=True)\n"})
        self.assertEqual(self.full_run(), 1)
        self.assertIn("the commit changed", self.record())

    def test_nothing_is_started_whose_part_before_has_failed(self) -> None:
        """A copy that could not be signed may still have the identifier of the app in daily use."""
        self.project.commit({"packaging/verify/check-copy.sh": 'cp -R "$1" "$2"\nexit 1\n'})
        self.assertEqual(self.full_run(), 1)
        self.assertFalse(any(call.startswith("launch-check.sh") for call in self.calls()))
        self.assertIn("not started", self.record())

    # MARK: The new copy and the app that stays

    def test_an_older_app_is_gone_before_the_run_and_replaced_after_it(self) -> None:
        old = self.dist / "ImageViewer.app/old"
        old.parent.mkdir(parents=True)
        old.write_text("old", encoding="utf-8")
        for name in ("ImageViewer-macos-arm64.dmg", pathlib.Path(self.checker.LAUNCH).name, self.checker.COMMIT_FILE):
            (self.dist / name).write_text("old", encoding="utf-8")
        run = self.checker.Run.all

        def watch(this):
            self.assertEqual(list(self.dist.iterdir()), [])
            run(this)

        with mock.patch.object(self.checker.Run, "all", watch):
            self.assertEqual(self.full_run(), 0)
        self.assertEqual([path.name for path in (self.dist / "ImageViewer.app").iterdir()], ["program"])

    def test_an_app_that_somebody_packages_meanwhile_does_not_get_the_commit(self) -> None:
        run = self.checker.Run.all

        def package(this):
            run(this)
            (self.dist / "ImageViewer.app").mkdir(parents=True)
            (self.dist / "ImageViewer.app/program").write_text("another\n", encoding="utf-8")

        with mock.patch.object(self.checker.Run, "all", package):
            self.assertEqual(self.full_run(), 0)
        self.assertEqual((self.dist / "ImageViewer.app/program").read_text(encoding="utf-8"), "one\n")
        self.assertEqual([path.name for path in (self.dist / "ImageViewer.app").iterdir()], ["program"])

    def test_packaging_by_hand_takes_the_commit_of_the_older_app_away(self) -> None:
        """With the real script, which ends here right after that, because the stand-in for `swift` builds nothing."""
        macos = pathlib.Path(__file__).resolve().parents[1] / "macos"
        for name in ("package-macos.sh", "bundle-version.sh"):
            shutil.copy(macos / name, self.root / "packaging/macos" / name)
        self.dist.mkdir()
        for name in (self.checker.COMMIT_FILE, pathlib.Path(self.checker.LAUNCH).name):
            (self.dist / name).write_text("old", encoding="utf-8")
        (self.root / "swift-output").mkdir()
        (self.project.programs / "swift").write_text("#!/bin/sh\necho swift-output\n", encoding="utf-8")
        subprocess.run(["bash", "packaging/macos/package-macos.sh"], cwd=self.root, capture_output=True)
        self.assertEqual([path.name for path in self.dist.iterdir()], ["ImageViewer.app"])

    def test_refuses_to_write_through_a_link(self) -> None:
        """`dist/` in .gitignore means a folder, so a commit can hold a link of this name, and Git shows no change."""
        other = self.folder / "other"
        (other / "ImageViewer.app").mkdir(parents=True)
        self.signed()
        for name in ("dist", ".build"):
            with self.subTest(name):
                shutil.rmtree(self.root / name, ignore_errors=True)
                (self.root / name).symlink_to(other)
                self.assertEqual(self.full_run(), 2)
                self.assertEqual([path.name for path in other.iterdir()], ["ImageViewer.app"])
                (self.root / name).unlink()
        self.assertEqual(self.calls(), [])
        # Without the link this commit can be signed.
        self.change({"README.md": "two\n"})
        shutil.rmtree(self.root / ".build", ignore_errors=True)
        (self.root / ".build").symlink_to(other)
        self.assertEqual(self.documents(), 2)
        self.assertEqual([path.name for path in other.iterdir()], ["ImageViewer.app"])
        (self.root / ".build").unlink()
        self.assertEqual(self.documents(), 0)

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

    def test_a_program_that_was_started_from_the_copy_does_not_stay(self) -> None:
        """Launch Services starts the app, so it is no child of the run."""
        note = self.folder / "left"
        self.project.commit({"packaging/verify/launch-check.sh": f'(exec -a "$PWD/dist/app" sleep 60) >/dev/null 2>&1 &\necho $! > "{note}"\nexit 1\n'})
        self.assertEqual(self.full_run(), 1)
        with self.assertRaises(ProcessLookupError):
            for _ in range(100):
                os.kill(int(note.read_text(encoding="utf-8")), 0)
                time.sleep(0.05)

    def test_no_other_program_on_the_mac_changes_the_result(self) -> None:
        """Its command can hold any byte, and it can belong to another user, also when its name begins with the folder of the run."""
        listing = self.folder / "listing"
        ps = self.project.programs / "ps"
        ps.write_text(f'#!/bin/sh\ncat "{listing}"\n', encoding="utf-8")
        ps.chmod(0o755)
        folder = self.folder / "copy"
        listing.write_bytes(b"11 perl caf\xe9\n12 " + os.fsencode(folder) + b"/app\n13 " + os.fsencode(folder) + b"/\xff\n14\n")
        with mock.patch.object(os, "kill", side_effect=PermissionError) as ended:
            self.checker.stop_below(folder)
        self.assertEqual([call.args[0] for call in ended.call_args_list], [12, 13])
        ps.write_text("#!/bin/sh\nexit 1\n", encoding="utf-8")
        self.assertEqual(self.full_run(), 0)
        self.assertTrue((self.dist / "ImageViewer.app").exists())
        self.assertEqual(list(self.temporary.iterdir()), [])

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
        self.assertEqual(self.full_run(sign_off=True), 2)
        self.assertEqual(self.calls(), [])

    def test_an_earlier_sign_off_is_taken_back_before_the_run(self) -> None:
        """Nothing can take it back after a crash or without a network."""
        self.signed()
        run = self.checker.Run.all

        def ends_without_network(this):
            self.assertEqual(self.project.statuses(self.head())[0]["state"], "failure")
            self.project.change(refuses=99)
            run(this)

        with mock.patch.object(self.checker.Run, "all", ends_without_network):
            self.assertEqual(self.full_run(sign_off=True), 1)
        status = self.project.statuses(self.head())[0]
        self.assertEqual((status["state"], status["description"]), ("failure", "Full run failed: it did not end"))

    def test_a_passed_run_waits_for_the_network(self) -> None:
        """Three tries take 10 seconds, and the run took 13 minutes. A failure is stored already and waits for nothing."""
        self.checker.WAIT = 60
        self.project.push()
        real = self.checker.Run.all

        def network_goes(this):
            real(this)
            self.project.change(refuses=7)

        with mock.patch.object(self.checker.Run, "all", network_goes):
            self.assertEqual(self.full_run(sign_off=True), 0)
            self.assertEqual(self.project.statuses(self.head())[0]["state"], "success")
            self.stand_in("FAILS", stand_ins.TESTS[2])
            self.assertEqual(self.full_run(sign_off=True), 1)
        self.assertEqual(self.project.known()["refuses"], 4)

    BEGUN = {"state": "failure", "description": "Full run failed: it did not end"}

    def sign(self, github, state: str = "success", seconds: float = 0) -> tuple:
        """The end of a run, with `github` in place of the answers. Returns the result, what was said, and how long it took."""
        self.checker.PAUSE, self.checker.WAIT = 5, 300
        clock = [0.0]

        def wait(more: float) -> None:
            clock[0] += more

        def answer(root, *arguments):
            wait(seconds)
            return github(*arguments)

        with mock.patch.object(self.checker, "github", answer), mock.patch.object(self.checker, "time") as time_there, mock.patch("builtins.print") as said:
            time_there.sleep, time_there.monotonic = wait, lambda: clock[0]
            try:
                result = self.checker.sign(self.root, stand_ins.SLUG, "a" * 40, state, "Full run: 3 tests", self.BEGUN["description"])
            except KeyboardInterrupt:
                result = KeyboardInterrupt
        return result, " ".join(str(word) for call in said.call_args_list for word in call.args), clock[0]

    def test_a_passed_run_waits_only_a_limited_time(self) -> None:
        """Also when no request ends before its own limit."""
        def no_answer(*_):
            raise self.checker.GitHubError("no answer")

        for seconds, least, most in ((0, 200, 300), (190, 300, 490)):
            with self.subTest(seconds):
                result, said, took = self.sign(no_answer, seconds=seconds)
                self.assertFalse(result)
                self.assertIn("NOT signed off", said)
                self.assertTrue(least <= took <= most, took)
        self.assertEqual(self.sign(no_answer, state="failure")[2], 0)

    def test_a_late_report_does_not_cover_that_of_another_run(self) -> None:
        for newest, expected in ((self.BEGUN, True), ({"state": "failure", "description": "Full run failed: 1 of 9 parts"}, False),
                                 ({"state": "success", "description": "Full run: 3 tests"}, True)):
            with self.subTest(newest):
                told, tries = [], []

                def github(*arguments):
                    tries.append(arguments)
                    if len(tries) < 3:
                        raise self.checker.GitHubError("no answer")
                    if "-f" not in arguments:
                        return [{"context": "Local Full Run", **newest}]
                    told.append(arguments)
                    return dict(word.split("=", 1) for word in arguments if "=" in word)

                result, said, _ = self.sign(github)
                self.assertEqual(result, expected)
                self.assertEqual(len(told), 1 if newest is self.BEGUN else 0)
                self.assertEqual("NOT signed off" in said, not expected)

    def test_a_status_that_is_gone_is_not_called_another_result(self) -> None:
        result, said, _ = self.sign(lambda *arguments: [])
        self.assertFalse(result)
        self.assertIn("NOT signed off", said)
        self.assertIn("no result", said)
        self.assertNotIn("None", said)

    def test_an_end_from_outside_during_the_wait_says_that_nothing_is_signed(self) -> None:
        def ended(*_):
            raise KeyboardInterrupt

        result, said, _ = self.sign(ended)
        self.assertIs(result, KeyboardInterrupt)
        self.assertIn("GitHub did not confirm", said)

    def test_a_failed_run_without_the_option_says_that_a_sign_off_stays(self) -> None:
        self.stand_in("FAILS", stand_ins.TESTS[2])
        with mock.patch("builtins.print") as said:
            self.checker.full_run(self.root, {"Commit": self.head(), **MAC})
        self.assertTrue(any("sign-off" in str(call) for call in said.call_args_list))

    # MARK: The command itself

    def command(self, *options: str) -> subprocess.Popen:
        """The real `main`, on any system."""
        script = self.root / "packaging/verify/local-check.py"
        if not script.exists():
            shutil.copy(pathlib.Path(__file__).with_name("local-check.py"), script)
            self.project.commit()
            self.project.push()
        code = ("import importlib.util, sys\nspec = importlib.util.spec_from_file_location('local_check', sys.argv[1])\n"
                "module = importlib.util.module_from_spec(spec)\nsys.modules['local_check'] = module\nspec.loader.exec_module(module)\n"
                "module.platform.system, module.platform.machine = lambda: 'Darwin', lambda: 'arm64'\n"
                f"module.machine = lambda root: {{'Commit': module.output(['git', 'rev-parse', 'HEAD'], root), **{MAC!r}}}\n"
                "sys.argv = sys.argv[1:]\nsys.exit(module.main())\n")
        return subprocess.Popen([sys.executable, "-c", code, str(script), *options], cwd=self.root, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True, preexec_fn=default_signals)

    def test_an_end_from_outside_leaves_no_sign_off_no_copy_and_no_program(self) -> None:
        """SIGHUP comes when the window of the terminal is closed. A signal can go to the command alone or to its whole group."""
        # `nohup` ignores it for everything below, so also for the tests of a full run that was started this way.
        self.addCleanup(signal.signal, signal.SIGHUP, signal.signal(signal.SIGHUP, signal.SIG_IGN))
        waits = self.folder / "waits"
        self.stand_in("WAITS", str(waits))
        # The `ps` of Linux ends at SIGHUP and SIGTERM also when it was started with both ignored, and a program in Go, as `gh` is, at SIGTERM.
        for name, program in (("ps", shutil.which("ps")), ("gh", self.project.programs / "gh.real")):
            path = self.project.programs / name
            if path.exists():
                path.rename(program)
            wrapper = self.project.programs / f"{name}-ends-at-a-signal.py"
            wrapper.write_text("import os, signal, sys, time\nnumbers = signal.SIGHUP, signal.SIGTERM\nfor number in numbers:\n"
                               "    signal.signal(number, lambda *_: os._exit(1))\ntime.sleep(0.2)\nfor number in numbers:\n"
                               f"    signal.signal(number, signal.SIG_IGN)\nos.execv({str(program)!r}, sys.argv)\n", encoding="utf-8")
            path.write_text(f'#!/bin/sh\nexec "{sys.executable}" "{wrapper}" "$@"\n', encoding="utf-8")
            path.chmod(0o755)
        for number, send in ((signal.SIGTERM, os.kill), (signal.SIGHUP, os.kill), (signal.SIGHUP, os.killpg), (signal.SIGTERM, os.killpg), (signal.SIGINT, os.killpg),
                             (signal.SIGQUIT, os.killpg)):
            with self.subTest(number=number, send=send.__name__):
                waits.write_text("", encoding="utf-8")
                process = self.command("--sign-off")
                for _ in range(600):
                    if len(waits.read_text(encoding="utf-8").splitlines()) == 3 or process.poll() is not None:
                        break
                    time.sleep(0.05)
                # Somebody who presses Ctrl-C presses it again, also while this command tells GitHub that the run has failed.
                for _ in range(600):
                    if process.poll() is not None:
                        break
                    with contextlib.suppress(ProcessLookupError, PermissionError):
                        send(process.pid, number)
                    time.sleep(0.05)
                errors = process.communicate(timeout=30)[1]
                self.assertNotEqual(process.returncode, 0)
                self.assertNotIn("GitHub gave no usable answer", errors)
                self.assertEqual(self.project.statuses(self.head())[0]["state"], "failure")
                self.assertEqual(list(self.temporary.iterdir()), [])
                children = [int(line) for line in waits.read_text(encoding="utf-8").splitlines()]
                self.assertEqual(len(children), 3)
                for child in children:
                    with self.assertRaises(ProcessLookupError):
                        for _ in range(100):
                            os.kill(child, 0)
                            time.sleep(0.05)

    def test_a_second_signal_does_not_disturb_the_end_and_an_ignored_one_stays_ignored(self) -> None:
        numbers = (signal.SIGTERM, signal.SIGHUP, signal.SIGINT, signal.SIGQUIT)
        for number in numbers:
            self.addCleanup(signal.signal, number, signal.signal(number, signal.SIG_DFL))
        self.checker.end_cleanly()
        with self.assertRaises(SystemExit), mock.patch.object(os, "write"):
            signal.getsignal(signal.SIGINT)(signal.SIGINT, None)
        self.assertEqual([signal.getsignal(number) for number in numbers], [signal.SIG_IGN] * 4)
        signal.signal(signal.SIGTERM, signal.SIG_DFL)
        self.checker.end_cleanly()
        self.assertEqual(signal.getsignal(signal.SIGHUP), signal.SIG_IGN)
        self.assertTrue(callable(signal.getsignal(signal.SIGTERM)))

    def test_the_launch_check_leaves_no_app_when_it_is_ended(self) -> None:
        """With the real script. The app is no child of it, as Launch Services starts it."""
        app = self.folder / "Some.app"
        older = subprocess.Popen([f"{app}/Contents/MacOS/ImageViewerMacApp", "60"], executable=shutil.which("sleep"))
        self.addCleanup(older.wait)
        self.addCleanup(older.kill)
        (app / "Contents/MacOS").mkdir(parents=True)
        note, looked = self.folder / "started", self.folder / "looked"
        for name, code in (("sw_vers", "echo 27"), ("codesign", "true"), ("swift", f'touch "{looked}"; echo onscreen=0'),
                           ("open", f'(exec -a "{app}/Contents/MacOS/ImageViewerMacApp" sleep 60) >/dev/null 2>&1 &\necho $! > "{note}"\n[ -z "$SLOW" ] || sleep 1')):
            (self.project.programs / name).write_text(f"#!/bin/bash\n{code}\n", encoding="utf-8")
            (self.project.programs / name).chmod(0o755)
        script = pathlib.Path(__file__).with_name("launch-check.sh")
        # It looks for a window when it knows the app, and before that `open` can still run.
        for number, slow, sign in ((signal.SIGTERM, "", looked), (signal.SIGHUP, "", looked), (signal.SIGINT, "", looked), (signal.SIGTERM, "1", note)):
            with self.subTest(number=number, slow=slow):
                for file in (looked, note):
                    file.unlink(missing_ok=True)
                process = subprocess.Popen(["bash", str(script), str(app), str(self.root / "source"), str(self.folder / "out")],
                                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, preexec_fn=default_signals, env={**os.environ, "SLOW": slow})
                for _ in range(600):
                    if sign.exists() and note.read_text(encoding="utf-8").endswith("\n"):
                        break
                    time.sleep(0.05)
                started = int(note.read_text(encoding="utf-8"))
                os.kill(started, 0)
                process.send_signal(number)
                self.assertNotEqual(process.wait(timeout=30), 0)
                with self.assertRaises(ProcessLookupError):
                    for _ in range(100):
                        os.kill(started, 0)
                        time.sleep(0.05)
                self.assertFalse((self.folder / "out").exists())
                self.assertIsNone(older.poll())

    def test_the_launch_check_takes_only_the_app_that_it_started(self) -> None:
        """With the real script, and an app that does not start. Neither one that ran before nor a program that only names the app is its app."""
        app = self.folder / "Some.app"
        program = f"{app}/Contents/MacOS/ImageViewerMacApp"
        (app / "Contents/MacOS").mkdir(parents=True)
        for name, code in (("sw_vers", "echo 27"), ("codesign", "true"), ("swift", "echo onscreen=1"), ("seq", "echo 1"),
                           ("sleep", "exec /bin/sleep 0.01"), ("open", '[ -z "$NAMES" ] || { bash -c "$NAMES" >/dev/null 2>&1 & }\n/bin/sleep 0.3')):
            (self.project.programs / name).write_text(f"#!/bin/bash\n{code}\n", encoding="utf-8")
            (self.project.programs / name).chmod(0o755)
        script = pathlib.Path(__file__).with_name("launch-check.sh")
        note = self.folder / "other"
        cases = {"ran before": "", "names it": f"echo $$ > '{note}'; exec '{sys.executable}' -c 'import time; time.sleep(60)' '{program}'"}
        for case, names in cases.items():
            with self.subTest(case):
                note.unlink(missing_ok=True)
                before = None if names else subprocess.Popen([program, "60"], executable="/bin/sleep")
                try:
                    result = subprocess.run(["bash", str(script), str(app), str(self.root / "source"), str(self.folder / "out")],
                                            capture_output=True, text=True, timeout=30, env={**os.environ, "NAMES": names})
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("did not start", result.stderr)
                    if before:
                        self.assertIsNone(before.poll())
                    else:
                        os.kill(int(note.read_text(encoding="utf-8")), 0)
                finally:
                    if before:
                        before.kill()
                        before.wait()
                    elif note.exists():
                        with contextlib.suppress(ProcessLookupError):
                            os.kill(int(note.read_text(encoding="utf-8")), signal.SIGKILL)

    def test_nothing_of_the_shell_changes_the_app_without_a_word(self) -> None:
        names = {"GIT_DIR": "a", "GIT_NO_REPLACE_OBJECTS": "1", "IMAGEVIEWER_VERSION": "9.9.9", "MACOS_SIGNING_IDENTITY": "a",
                 "SDKROOT": "a", "TOOLCHAINS": "a", "BASH_ENV": "a", "GREP_OPTIONS": "a", "PYTHONPATH": "a", "CPATH": "a", "LIBRARY_PATH": "a",
                 "BASH_FUNC_mkdir%%": "() { :; }", "DYLD_INSERT_LIBRARIES": "a"}
        with mock.patch.dict(os.environ, {**names, "IMAGEVIEWER_OTHER": "a"}):
            self.checker.clean_environment()
            self.assertEqual([name for name in names if name in os.environ], [])
            self.assertIn("PATH", os.environ)
            self.assertIn("IMAGEVIEWER_OTHER", os.environ)

    def test_the_command_stops_at_uncommitted_files(self) -> None:
        self.command().communicate(timeout=60)
        self.project.calls.write_text("", encoding="utf-8")
        (self.root / "new").write_text("1", encoding="utf-8")
        process = self.command()
        _, problem = process.communicate(timeout=60)
        self.assertEqual(process.returncode, 2, problem)
        self.assertIn("new", problem)
        self.assertEqual(self.calls(), [])

    def test_settings_of_the_shell_do_not_change_the_run(self) -> None:
        """Git sets GIT_DIR in a hook, and then every command of Git would work on that repository and not on the copy."""
        self.command().communicate(timeout=60)
        before = self.project.git("symbolic-ref", "HEAD")
        with mock.patch.dict(os.environ, {"GIT_DIR": str(self.root / ".git"), "GIT_WORK_TREE": str(self.root)}):
            process = self.command()
            _, problem = process.communicate(timeout=60)
        self.assertEqual(process.returncode, 0, problem)
        self.assertEqual(self.project.git("symbolic-ref", "HEAD"), before)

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

    def merged(self, status, same: bool = True, **changes) -> str:
        """A squash commit on `main`, which has no status, and the last commit of its pull request, which has this one."""
        last = "a" * 40
        commit = self.change({"source": "merged\n"})
        tree = self.project.git("rev-parse", "HEAD^{tree}") if same else "b" * 40
        pull = {"number": 1, "merged_at": "2026-12-25T13:49:49Z", "merge_commit_sha": commit, "head": {"sha": last}, **changes}
        self.project.answer(f"commits/{commit}/pulls", [pull])
        self.project.answer(f"git/commits/{last}", {"sha": last, "tree": {"sha": tree}})
        self.project.answer(f"commits/{last}/statuses?per_page=100", [status] if status else [])
        return last

    PASSED = {"state": "success", "context": "Local Full Run", "description": "Full run: 3 tests in 3 variants"}

    def test_the_same_content_as_a_signed_pull_request_counts(self) -> None:
        """A squash commit is a new one, so it has no status although everything in it was checked."""
        last = self.merged(self.PASSED)
        self.change({"README.md": "two\n"})
        self.assertEqual(self.documents(), 0)
        self.assertEqual(self.project.statuses(self.head())[0]["description"], f"Documents only since the full run of {last}")
        self.change({"source": "changed after the merge\n"})
        self.assertEqual(self.documents(), 2)

    def test_a_pull_request_that_ended_with_documents_counts_with_its_full_run(self) -> None:
        full = "c" * 40
        self.merged({**self.PASSED, "description": f"Documents only since the full run of {full}"})
        self.change({"README.md": "two\n"})
        path = f"commits/{full}/statuses?per_page=100"
        for answer, expected in ((None, 2), ([], 2), ([{**self.PASSED, "state": "failure"}], 2), ([self.PASSED], 0)):
            with self.subTest(answer=answer):
                self.project.answer(path, answer)
                self.assertEqual(self.documents(), expected)
        self.assertIn(full, self.project.statuses(self.head())[0]["description"])

    def test_no_other_pull_request_counts(self) -> None:
        for name, status, same, changes in (("other content", self.PASSED, False, {}), ("not merged", self.PASSED, True, {"merged_at": None}),
                                            ("another commit", self.PASSED, True, {"merge_commit_sha": "d" * 40}), ("no status", None, True, {}),
                                            ("failed", {**self.PASSED, "state": "failure", "description": "Full run failed"}, True, {}),
                                            ("damaged", self.PASSED, True, {"head": None}), ("no commit", self.PASSED, True, {"head": {"sha": "../x"}}),
                                            ("no known text", {**self.PASSED, "description": "Documents only"}, True, {})):
            with self.subTest(name):
                self.merged(status, same, **changes)
                self.change({"README.md": f"{name}\n"})
                self.assertEqual(self.documents(), 2)
                self.project.git("reset", "--quiet", "--hard", "HEAD~2")

    def test_refuses_a_document_that_is_not_pushed(self) -> None:
        self.signed()
        commit = self.project.commit({"README.md": "two\n"})
        for question in ("statuses?per_page=100", "pulls"):
            self.project.answer(f"commits/{commit}/{question}", [])
        self.assertEqual(self.documents(), 2)

    def test_a_document_that_fails_the_tests_of_the_checks_is_signed_as_failed(self) -> None:
        self.project.commit({"packaging/verify/test_a.py": "import pathlib, unittest\nclass A(unittest.TestCase):\n"
                             "    def test_a(self): self.assertNotIn('broken', pathlib.Path('README.md').read_text())\n"})
        self.signed()
        self.change({"README.md": "broken\n"})
        self.assertEqual(self.documents(), 1)
        self.assertEqual(self.project.statuses(self.head())[0]["state"], "failure")

    def test_a_check_of_documents_that_does_not_end_is_signed_as_failed(self) -> None:
        self.signed()
        self.change({"README.md": "two\n"})
        real = self.checker.Run.tests_of_the_checks

        def without_network(this):
            self.project.change(refuses=99)
            real(this)

        with mock.patch.object(self.checker.Run, "tests_of_the_checks", without_network):
            self.assertEqual(self.documents(), 1)
        self.assertEqual(self.project.statuses(self.head())[0]["state"], "failure")

    def test_settings_of_git_do_not_hide_a_change(self) -> None:
        self.signed()
        self.project.git("config", "diff.ignoreSubmodules", "all")
        self.project.git("update-index", "--add", "--cacheinfo", f"160000,{self.head()},module")
        self.project.git("commit", "--quiet", "-m", "c")
        self.project.push()
        self.assertEqual(self.documents(), 2)

    def test_a_replaced_object_does_not_hide_a_change(self) -> None:
        """`git replace` shows another content under the name of a commit, only in this repository."""
        self.merged(self.PASSED, same=False)
        real = self.head()
        self.project.answer(f"git/commits/{'a' * 40}", {"sha": "a" * 40, "tree": {"sha": self.project.git("rev-parse", "HEAD~1^{tree}")}})
        self.change({"README.md": "two\n"})
        self.project.git("replace", real, f"{real}~1")
        self.assertEqual(self.documents(), 2)
        self.project.git("replace", "-d", real)
        self.assertEqual(self.documents(), 2)

    def test_a_replaced_full_run_does_not_hide_a_change(self) -> None:
        full = self.signed()
        self.project.git("replace", full, self.change({"source": "two\n"}))
        self.assertEqual(self.documents(), 2)

    def test_a_replaced_commit_does_not_hide_a_failed_full_run(self) -> None:
        full = self.signed()
        failed = self.change({"README.md": "two\n"})
        self.project.answer(f"commits/{failed}/statuses?per_page=100",
                            [{"state": "failure", "context": "Local Full Run", "description": "Full run failed: 1 of 9 parts"}])
        last = self.change({"README.md": "three\n"})
        self.project.git("replace", last, self.project.git("commit-tree", f"{last}^{{tree}}", "-p", full, "-m", "c"))
        self.assertEqual(self.documents(), 2)

    def test_a_replaced_object_does_not_hide_who_reads_a_document(self) -> None:
        self.project.commit({"Tests/A.swift": 'let text = read("docs/used.md")\n', "docs/used.md": "one\n"})
        self.signed()
        self.change({"docs/used.md": "two\n"})
        self.project.git("replace", self.project.git("rev-parse", "HEAD:Tests/A.swift"), self.project.git("rev-parse", "HEAD:README.md"))
        self.assertEqual(self.documents(), 2)

    def test_says_that_the_search_for_the_full_run_takes_a_while(self) -> None:
        with mock.patch("builtins.print") as said, mock.patch.object(self.checker, "full_run_before", side_effect=self.checker.GitHubError("x")) as search:
            search.side_effect = lambda *_: self.assertTrue(any("last full run" in str(call) for call in said.call_args_list)) or self.fail("searched")
            self.project.push()
            with self.assertRaisesRegex(AssertionError, "searched"):
                self.checker.sign_documents(self.root)

    def test_a_name_cannot_change_what_the_terminal_shows(self) -> None:
        self.signed()
        self.change({"docs/\x1b[2Jq.txt": "x"})
        with mock.patch("builtins.print") as said:
            self.checker.sign_documents(self.root)
        self.assertNotIn("\x1b", "".join(str(word) for call in said.call_args_list for word in call.args))
        self.assertTrue(any("q.txt" in str(word) for call in said.call_args_list for word in call.args))

    def test_refuses_what_is_no_document(self) -> None:
        self.signed()
        for name in ("source", "Package.swift", "packaging/verify/test_b.py", "packaging/notes.md", "Sources/App/Help.md", "Tests/Data/a.md",
                     "packaging/NOTES.md", "sources/A.md", "Packaging/a.md", "CLAUDE.md", "docs/AGENTS.md",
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


class KeepDisplayOnTests(unittest.TestCase):
    """US2 (T037): local-check.py keeps the display on with caffeinate -dimsu -w <pid>."""

    def setUp(self) -> None:
        self.checker = load_checker()

    def test_starts_caffeinate_with_pid_and_ends_on_success_and_failure(self) -> None:
        calls: List[Tuple[list, dict]] = []
        terminated: List[bool] = []

        class FakeProcess:
            def __init__(self, args: list, **kwargs: object) -> None:
                calls.append((list(args), dict(kwargs)))
                self.pid = 4242

            def poll(self) -> Optional[int]:
                return None

            def terminate(self) -> None:
                terminated.append(True)

            def wait(self, timeout: Optional[float] = None) -> int:
                return 0

        with mock.patch.object(subprocess, "Popen", side_effect=FakeProcess):
            with self.checker.keep_display_on():
                self.assertEqual(len(calls), 1)
                args, kwargs = calls[0]
                self.assertEqual(args, ["caffeinate", "-dimsu", "-w", str(os.getpid())])
                self.assertTrue(kwargs.get("start_new_session"))
        self.assertEqual(len(terminated), 1)

        calls.clear()
        terminated.clear()
        with mock.patch.object(subprocess, "Popen", side_effect=FakeProcess):
            with self.assertRaises(RuntimeError):
                with self.checker.keep_display_on():
                    raise RuntimeError("boom")
        self.assertEqual(len(terminated), 1)

    def test_exits_with_2_when_caffeinate_cannot_start(self) -> None:
        with mock.patch.object(subprocess, "Popen", side_effect=FileNotFoundError("no caffeinate")):
            with self.assertRaises(SystemExit) as ctx:
                with self.checker.keep_display_on():
                    self.fail("must not enter body")
            self.assertEqual(ctx.exception.code, 2)

    def test_documents_mode_does_not_start_caffeinate(self) -> None:
        with mock.patch.object(self.checker, "keep_display_on") as keep, \
             mock.patch.object(self.checker, "changed_files", return_value=[]), \
             mock.patch.object(self.checker, "sign_documents", return_value=0), \
             mock.patch("platform.system", return_value="Darwin"), \
             mock.patch("platform.machine", return_value="arm64"), \
             mock.patch.object(sys, "argv", ["local-check.py", "--documents"]):
            self.assertEqual(self.checker.main(), 0)
        keep.assert_not_called()

    def test_help_names_what_is_not_covered(self) -> None:
        self.assertIn("lid", self.checker.__doc__.lower())
        self.assertIn("lock", self.checker.__doc__.lower())


if __name__ == "__main__":
    unittest.main()
