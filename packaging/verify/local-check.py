#!/usr/bin/env python3
"""The local full run before a merge, as one command (019 T123, Constitution v6.0.0 "Local full run").

Builds and tests the committed tree in three variants (normal, TSan, ASan), then runs the governance, packaging, and
launch checks. It ends with a record for the pull request. Recognition and timing tests run alone, because other work
on the Mac changes their result (specs/019-tabs-and-vision-tools/research.md R16). A failed test is never repeated.
"""

from __future__ import annotations

import argparse
import collections
import dataclasses
import os
import pathlib
import platform
import re
import shutil
import signal
import subprocess
import sys
import time
import xml.etree.ElementTree
from typing import Dict, List, Optional, Sequence

SWIFT_6 = ["-Xswiftc", "-swift-version", "-Xswiftc", "6"]
VARIANTS = {
    "normal": [],
    "TSan": ["--scratch-path", ".build-tsan", "--sanitize=thread"],
    "ASan": ["--scratch-path", ".build-asan", "--sanitize=address"],
}
# Every test belongs to the first part whose pattern matches it, and to "other" without a match.
PARTS = {"recognition": "ImageRecognizerTests", "timing": "PerfTests"}
TITLES = {"recognition": "Text recognition", "timing": "Timing tests", "other": "All other tests"}
LOGS = pathlib.Path(".build/local-check")
STEP_LIMIT = 30 * 60


@dataclasses.dataclass
class Step:
    name: str
    command: List[str]
    log: pathlib.Path
    seconds: float = STEP_LIMIT


@dataclasses.dataclass
class Result:
    name: str
    ok: bool
    seconds: float
    tests: Optional[int] = None
    problems: List[str] = dataclasses.field(default_factory=list)
    empty: bool = False


@dataclasses.dataclass
class Value:
    test: str
    name: str
    measured: float
    limit: float
    unit: str
    attempt: int


@dataclasses.dataclass
class Values:
    values: List[Value]
    exempt: Dict[str, str]
    damaged: List[str]


@dataclasses.dataclass
class Row:
    """One measured value over all its attempts."""

    name: str
    best: float
    limit: float
    unit: str
    attempts: List[float]
    met_at: Optional[int]


# MARK: Which tests ran


def split(tests: Sequence[str]) -> Dict[str, List[str]]:
    parts: Dict[str, List[str]] = {**{part: [] for part in PARTS}, "other": []}
    for test in tests:
        parts[next((part for part, pattern in PARTS.items() if re.search(pattern, test)), "other")].append(test)
    return parts


def report_beside(asked: pathlib.Path) -> pathlib.Path:
    """The file with the results of Swift Testing. The test tool of Xcode writes it beside the one that was asked for. The
    one of the Command Line Tools writes everything into the asked file."""
    beside = asked.with_name(f"{asked.stem}-swift-testing.xml")
    return beside if beside.exists() else asked


def compare(expected: Sequence[str], report: pathlib.Path) -> List[str]:
    """The differences between the tests that had to run and those in the report of the test tool."""
    try:
        cases = list(xml.etree.ElementTree.parse(report).iter("testcase"))
    except (OSError, xml.etree.ElementTree.ParseError) as error:
        return [f"no usable test report: {error}"]
    # The report puts a dot between nested suites, and the list a slash.
    listed_as = {test.rpartition("/")[0].replace("/", ".") + "/" + test.rpartition("/")[2]: test for test in expected}
    reported = [f"{case.get('classname')}/{case.get('name')}" for case in cases]
    names = [listed_as.get(name, name) for name in reported]
    ran, listed = collections.Counter(names), collections.Counter(expected)
    problems = [f"did not run: {test}" for test in sorted(listed - ran)]
    problems += [f"ran {ran[test]} times: {test}" for test in sorted(ran) if test in listed and ran[test] > listed[test]]
    problems += [f"ran, but was not expected: {test}" for test in sorted(ran) if test not in listed]
    for outcome, tag in [("skipped", "skipped"), ("failed", "failure")]:
        problems += [f"{outcome}: {name}" for name, case in zip(names, cases) if case.find(tag) is not None]
    return problems


# MARK: Measured values


def read_values(text: str) -> Values:
    """Reads the lines of `PerfBudget.report`: test, name, value, limit, unit, attempt."""
    found = Values([], {}, [])
    for line in text.splitlines():
        if not line.startswith("PERF | "):
            continue
        fields = [field.strip() for field in line.split(" | ")[1:]]
        if len(fields) == 3 and fields[1] == "none":
            found.exempt[fields[0]] = fields[2]
            continue
        try:
            test, name, measured, limit, unit, attempt = fields
            found.values.append(Value(test, name, float(measured), float(limit), unit, int(attempt)))
        except ValueError:
            found.damaged.append(line)
    return found


def without_value(timing_tests: Sequence[str], output: Values) -> List[str]:
    known = {value.test for value in output.values} | set(output.exempt)
    return [f"left no measured value: {test}" for test in timing_tests if test not in known]


def summarize(values: Sequence[Value]) -> List[Row]:
    groups: Dict[tuple, List[Value]] = {}
    for value in values:
        groups.setdefault((value.test, value.name), []).append(value)
    rows = []
    for (_, name), group in groups.items():
        met = next((value.attempt for value in group if value.measured <= value.limit), None)
        measured = [value.measured for value in group]
        rows.append(Row(name, min(measured), group[0].limit, group[0].unit, measured, met))
    return rows


# MARK: The tree and the Mac


def output(command: Sequence[str], root: Optional[pathlib.Path] = None) -> str:
    return subprocess.run(command, cwd=root, check=True, capture_output=True, text=True).stdout.strip("\n")


def changed_files(root: pathlib.Path) -> List[str]:
    return output(["git", "status", "--porcelain", "--untracked-files=all"], root).splitlines()


def machine(root: pathlib.Path) -> Dict[str, str]:
    return {
        "Commit": output(["git", "rev-parse", "HEAD"], root),
        "Mac": f"{output(['sysctl', '-n', 'hw.model'])}, {output(['sysctl', '-n', 'machdep.cpu.brand_string'])}",
        "Memory": f"{int(output(['sysctl', '-n', 'hw.memsize'])) >> 30} GB",
        "macOS": f"{output(['sw_vers', '-productVersion'])} ({output(['sw_vers', '-buildVersion'])})",
        "Xcode": " ".join(output(["xcodebuild", "-version"]).split()[1:]),
        "Swift": output(["swift", "--version"]).splitlines()[0],
    }


# MARK: Running commands


def stop(process: subprocess.Popen) -> None:
    """Ends a process that this command started, with everything below it. The test tool puts its children into
    process groups of their own, so ending one group is not enough."""
    children = collections.defaultdict(list)
    for line in output(["ps", "-axo", "pid=,ppid="]).splitlines():
        pid, parent = map(int, line.split())
        children[parent].append(pid)
    below = [process.pid]
    for pid in below:
        below.extend(children[pid])
    for pid in reversed(below):
        try:
            os.kill(pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    process.wait()


def run_together(steps: Sequence[Step], root: pathlib.Path) -> List[Result]:
    started = time.monotonic()
    running = []
    results: Dict[str, Result] = {}
    try:
        for step in steps:
            with step.log.open("wb") as log:
                running.append((step, subprocess.Popen(step.command, cwd=root, stdin=subprocess.DEVNULL, stdout=log, stderr=log)))
        while len(results) < len(running):
            for step, process in running:
                if step.name in results:
                    continue
                seconds = time.monotonic() - started
                problems = []
                if process.poll() is None:
                    if seconds < step.seconds:
                        continue
                    stop(process)
                    problems.append(f"did not end within {step.seconds:.0f} s and was stopped")
                elif process.returncode != 0:
                    problems.append(f"exit code {process.returncode}, see {step.log}")
                results[step.name] = Result(step.name, not problems, seconds, problems=problems)
            time.sleep(0.05)
    finally:
        # Also after Ctrl-C.
        for _, process in running:
            if process.poll() is None:
                stop(process)
    return [results[step.name] for step in steps]


# MARK: The record


def number(value: float) -> str:
    return f"{value:.0f}" if value >= 100 else f"{value:.3g}"


def table(rows: Sequence[Row]) -> List[str]:
    lines = ["| Value | Best | Limit | All attempts | Limit met at attempt |", "|-------|------|-------|--------------|----------------------|"]
    for row in rows:
        attempts = ", ".join(number(value) for value in row.attempts)
        lines.append(f"| {row.name} | {number(row.best)} {row.unit} | {number(row.limit)} {row.unit} | {attempts} | {row.met_at or 'never'} |")
    return lines


def record(mac: Dict[str, str], results: Sequence[Result], values: Dict[str, List[Row]]) -> str:
    passed = bool(results) and all(result.ok for result in results)
    lines = [f"## Local full run: {'PASS' if passed else 'FAIL'}", ""]
    lines += [f"- {key}: {value}" for key, value in mac.items()]
    lines += ["", "| Part | Result | Tests | Time |", "|------|--------|-------|------|"]
    for result in results:
        outcome = "no tests in this tree" if result.empty else "pass" if result.ok else "**FAIL**"
        lines.append(f"| {result.name} | {outcome} | {'' if result.tests is None else result.tests} | {result.seconds:.0f} s |")
    problems = [f"- {result.name}: {problem}" for result in results for problem in result.problems]
    if problems:
        lines += ["", "Problems:", "", *problems]
    if values.get("normal"):
        lines += ["", "Measured values (normal build):", "", *table(values["normal"])]
    for variant in values:
        if variant != "normal" and values[variant]:
            lines += ["", f"<details><summary>{variant}, with the wider limit for sanitizers; no proof of the real one</summary>", "",
                      *table(values[variant]), "", "</details>"]
    return "\n".join(lines) + "\n"


# MARK: The run


class Run:
    def __init__(self, root: pathlib.Path) -> None:
        self.root = root
        self.logs = root / LOGS
        self.results: List[Result] = []
        self.values: Dict[str, List[Row]] = {}
        self.tests: Dict[str, Dict[str, List[str]]] = {}

    def step(self, name: str, command: List[str]) -> Step:
        return Step(name, command, self.logs / f"{re.sub(r'[^a-z0-9]+', '-', name.lower())}.log")

    def finish(self, results: Sequence[Result]) -> bool:
        for result in results:
            self.results.append(result)
            count = "" if result.tests is None else f", {result.tests} tests"
            print(f"  {'ok  ' if result.ok else 'FAIL'} {result.name}{count}, {result.seconds:.0f} s", flush=True)
            for problem in result.problems:
                print(f"       {problem}", flush=True)
        return all(result.ok for result in results)

    def build(self) -> bool:
        """The builds, and the list of all tests in each of them."""
        steps = [self.step(f"Build, {name}", ["swift", "build", "--build-tests", *options, *SWIFT_6]) for name, options in VARIANTS.items()]
        results = run_together(steps, self.root)
        for result, (name, options) in zip(results, VARIANTS.items()):
            if result.ok:
                tests = output(["swift", "test", "list", "--skip-build", *options, *SWIFT_6], self.root).splitlines()
                self.tests[name] = split([test for test in tests if "/" in test])
        lists = list(self.tests.values())
        if lists and (not any(lists[0].values()) or any(other != lists[0] for other in lists)):
            results[0].ok = False
            results[0].problems.append("the variants list no tests or different ones")
        return self.finish(results)

    def test(self, part: str, variants: Sequence[str]) -> None:
        """Runs one part in the given variants side by side."""
        title = TITLES[part]
        chosen = [name for name in variants if self.tests[name][part]]
        self.finish([Result(f"{title}, {name}", True, 0, tests=0, empty=True) for name in variants if name not in chosen])
        steps, reports = [], []
        for name in chosen:
            selection = ["--filter", PARTS[part]] if part in PARTS else []
            earlier = PARTS.values() if part == "other" else [PARTS["recognition"]] if part == "timing" else []
            for pattern in earlier:
                selection += ["--skip", pattern]
            step = self.step(f"{title}, {name}", [])
            report = step.log.with_suffix(".xml")
            step.command = ["swift", "test", "--skip-build", "--no-parallel", *selection, "--xunit-output", str(report), *VARIANTS[name], *SWIFT_6]
            steps.append(step)
            reports.append(report)
        results = run_together(steps, self.root)
        for name, step, report, result in zip(chosen, steps, reports, results):
            expected = self.tests[name][part]
            result.tests = len(expected)
            result.problems += compare(expected, report_beside(report))
            if part == "timing":
                measured = read_values(step.log.read_text(encoding="utf-8", errors="replace"))
                result.problems += without_value(expected, measured) + [f"damaged value: {line}" for line in measured.damaged]
                self.values[name] = summarize(measured.values)
            result.ok = not result.problems
        self.finish(results)

    def tests_of_the_checks(self) -> None:
        """019 T146: `test_*.py` also runs on GitHub, on Linux. `mac_test_*.py` needs tools of macOS or Xcode."""
        for name, pattern in [("Tests of the checks", "test_*.py"), ("Tests of the checks that need a Mac", "mac_test_*.py")]:
            if pattern.startswith("mac_") and not list((self.root / "packaging/verify").glob(pattern)):
                self.finish([Result(name, True, 0, tests=0, empty=True)])
                continue
            step = self.step(name, [sys.executable, "-m", "unittest", "discover", "-s", "packaging/verify", "-p", pattern])
            result = run_together([step], self.root)[0]
            ran = re.findall(r"^Ran (\d+) tests?", step.log.read_text(encoding="utf-8", errors="replace"), re.MULTILINE)
            result.tests = int(ran[-1]) if ran else 0
            if not result.tests:
                result.problems.insert(0, f"found no test in {pattern}")
                result.ok = False
            self.finish([result])

    def packaging(self) -> None:
        """One after another: the later checks look at what the earlier ones made."""
        app, launch = "dist/ImageViewer.app", "dist/launch-verification-local.json"
        python = sys.executable
        for name, command in [
            ("Governance", [python, "packaging/verify/verify-repo-governance.py"]),
            ("Packaging", ["bash", "packaging/macos/package-macos.sh"]),
            ("Bundle and entitlements", ["bash", "packaging/verify/assert-macos-bundle.sh", app]),
            ("Launch", ["bash", "packaging/verify/launch-check.sh", app, "packaging/verify/reference.png", launch]),
            ("Launch record", [python, "packaging/verify/e2e-acceptance-check.py", launch]),
        ]:
            self.finish(run_together([self.step(name, command)], self.root))

    def all(self) -> None:
        print("Building", flush=True)
        if self.build():
            for part in PARTS:
                print(f"{TITLES[part]}, one variant after another", flush=True)
                for name in VARIANTS:
                    self.test(part, [name])
            print("All other tests, side by side", flush=True)
            self.test("other", list(VARIANTS))
        print("Governance and packaging", flush=True)
        self.tests_of_the_checks()
        self.packaging()


def main() -> int:
    argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter).parse_args()
    root = pathlib.Path(__file__).resolve().parents[2]
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        print("The local full run needs a Mac with Apple Silicon.", file=sys.stderr)
        return 2
    changed = changed_files(root)
    if changed:
        print("Commit or remove these changes first; the record names a commit:", *changed, sep="\n  ", file=sys.stderr)
        return 2
    try:
        mac = machine(root)
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"The local full run needs full Xcode: {error}", file=sys.stderr)
        return 2
    run = Run(root)
    shutil.rmtree(run.logs, ignore_errors=True)
    run.logs.mkdir(parents=True)
    started = time.monotonic()
    run.all()
    moved = output(["git", "rev-parse", "HEAD"], root) != mac["Commit"] or changed_files(root)
    run.finish([Result("Tree unchanged since the start", not moved, 0, problems=["files or the commit changed during the run"] if moved else [])])
    mac["Total time"] = f"{(time.monotonic() - started) / 60:.1f} min"
    text = record(mac, run.results, run.values)
    (run.logs / "record.md").write_text(text, encoding="utf-8")
    print(f"\n{text}\nAlso in {LOGS / 'record.md'}")
    return 0 if all(result.ok for result in run.results) else 1


if __name__ == "__main__":
    sys.exit(main())
