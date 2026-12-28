#!/usr/bin/env python3
"""The local full run before a merge, as one command (019 T123, T159, Constitution v7.0.0 "Local full run").

    python3 packaging/verify/local-check.py               the full run, without contact to GitHub
    python3 packaging/verify/local-check.py --sign-off    the full run, and its result as a status of the pushed commit
    python3 packaging/verify/local-check.py --documents   signs a pushed commit that changed only documents since a full run

Makes a new copy of the commit, lints it, builds and tests it there in three variants (normal, TSan, ASan), and runs the
governance, packaging, and launch checks. It ends with a record for the pull request, and a passed run leaves its app in dist/.
Recognition and timing tests run alone, because other work on the Mac changes their result
(`019` research R16). A failed test is never repeated. While the full run executes, it keeps the display awake with
`caffeinate -dimsu -w <pid>` without changing Mac settings; closing the lid, locking the screen, or turning the display
off manually is not covered.
"""

from __future__ import annotations

import argparse
import collections
import contextlib
import dataclasses
import json
import os
import pathlib
import platform
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree
from typing import Dict, Iterator, List, Optional, Sequence, Tuple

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
# Apart, so that the record of the full run stays.
DOCUMENT_LOGS = pathlib.Path(".build/local-check-documents")
STEP_LIMIT = 30 * 60
LINT_RULES, LINTED = ".swift-format", ["Sources", "Tests", "Package.swift", "packaging/verify/window-probe.swift"]
# No rule of the linter turns these off. They are only counted, because the code is not formatted as a whole (019 T157).
LAYOUT = {"Indentation", "AddLines", "RemoveLine", "Spacing", "SpacingCharacter", "TrailingComma", "TrailingWhitespace", "EndOfLineComment", "LineLength"}
# The only rules that the toolchain turns on and this project does not, each with its reason.
LINT_OFF = {"DoNotUseSemicolons": "a short guard sets a value and returns in one line, at more than 200 places"}
# What a passed run leaves in dist/, for the checks by hand, with the number of its commit beside it.
APP, IMAGE, LAUNCH = "dist/ImageViewer.app", "dist/ImageViewer-macos-arm64.dmg", "dist/launch-verification-local.json"
COMMIT_FILE = "ImageViewer-commit.txt"
# The launch check starts this copy, so that the app in daily use keeps its saved windows and tabs.
CHECK_COPY = "dist/ImageViewer Check.app"
# The ruleset of `main` requires this name (Constitution "Signed-off commit").
STATUS = "Local Full Run"
FULL, DOCUMENTS = "Full run", "Documents only"
# GitHub names no limit for the text of a status. A longer one would not be read there anyway.
LONGEST_TEXT = 140
# Of each list in the record and on the terminal, and of each line in it.
MOST_LINES, LONGEST_LINE = 50, 300
# Of the measured values. The record shows them, so nothing else may stand there.
UNITS = ("ms", "MB", "threads")
# Between two tries to reach GitHub, in seconds.
PAUSE = 5
# How long a passed run is reported again while GitHub does not answer, in seconds, because the run took longer. The last try starts
# before that and can itself take a few minutes.
WAIT = 300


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
    note: str = ""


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
        # Without the path, because the record goes into a public pull request.
        return [f"no usable test report: {type(error).__name__}, {report.name}"]
    # The report puts a dot between nested suites, and the list a slash.
    listed_as = {test.rpartition("/")[0].replace("/", ".") + "/" + test.rpartition("/")[2]: test for test in expected}
    reported = [f"{case.get('classname')}/{case.get('name')}" for case in cases]
    names = [listed_as.get(name, name) for name in reported]
    ran, listed = collections.Counter(names), collections.Counter(expected)
    # The record shows only the first of a long list, so what failed comes first.
    problems = [f"{outcome}: {name}" for outcome, tag in [("failed", "failure"), ("skipped", "skipped")] for name, case in zip(names, cases) if case.find(tag) is not None]
    problems += [f"did not run: {test}" for test in sorted(listed - ran)]
    problems += [f"ran {ran[test]} times: {test}" for test in sorted(ran) if test in listed and ran[test] > listed[test]]
    return problems + [f"ran, but was not expected: {test}" for test in sorted(ran) if test not in listed]


# MARK: The lint and the warnings of the compiler


def lint_problems(text: str, own: str, defaults: str, root: pathlib.Path) -> Tuple[List[str], int]:
    """What the linter found and a merge does not allow, and how many places differ only in the layout. The linter ends with 0 also
    with findings, and a rule that its configuration does not name is off without a word."""
    def once(pairs: List[Tuple[str, object]]) -> Dict[str, object]:
        # Python would take the last one, and the linter the first.
        if len(dict(pairs)) != len(pairs):
            raise ValueError("a name stands there twice")
        return dict(pairs)

    problems = []
    try:
        rules, known = (dict(json.loads(text_of_rules, object_pairs_hook=once)["rules"].items()) for text_of_rules in (own, defaults))
    except (ValueError, KeyError, TypeError, AttributeError, RecursionError) as error:
        return [f"the rules cannot be read: {type(error).__name__}"], 0
    problems += [f"{LINT_RULES} does not name the rule {rule}" for rule in sorted(set(known) - set(rules))]
    problems += [f"{LINT_RULES} names a rule that the linter does not know: {rule}" for rule in sorted(set(rules) - set(known))]
    problems += [f"{LINT_RULES} turns {rule} off without a reason in LINT_OFF" for rule in sorted(known) if known[rule] and rules.get(rule, True) is not True and rule not in LINT_OFF]
    layout, found = 0, []
    for line in filter(str.strip, text.splitlines()):
        # `not_linted` refuses a name with a colon, so the first number is the place and not a part of the name.
        match = re.fullmatch(r"([^:]+\.swift:\d+:\d+): (warning|error|note): (?:\[(\w+)\] )?(.*)", line)
        if match and match.group(2) == "note":
            continue
        if match and match.group(2) == "warning" and match.group(3) in LAYOUT:
            layout += 1
        else:
            found.append(line.replace(f"{root}/", ""))
    # The linter names some places twice.
    problems += dict.fromkeys(found)
    if not layout and not found:
        problems.append("the linter reported nothing at all, not even the known differences in layout")
    return problems, layout


def not_linted(root: pathlib.Path) -> List[str]:
    """What the linter passes over without a word: links, code that turns it off for itself, and Swift files at another place."""
    problems = [f"{name} is missing" for name in LINTED if not (root / name).exists()]

    def unreadable(error: OSError) -> None:
        problems.append(f"a folder cannot be read: {os.path.relpath(error.filename, root)}")

    for folder, folders, files in os.walk(root, onerror=unreadable):
        if folder == str(root):
            folders[:] = [name for name in folders if name != ".git"]
        for name in sorted(folders + files):
            path = pathlib.Path(folder, name)
            place = path.relative_to(root)
            inside = str(place) in LINTED or place.parts[0] in LINTED
            is_swift = path.suffix.lower() == ".swift"
            if path.is_symlink():
                if inside or is_swift:
                    problems.append(f"{place} is a link, which the linter passes over")
            elif is_swift and path.is_file():
                if not inside or path.suffix != ".swift":
                    problems.append(f"{place} is not linted: it is not below LINTED, or does not end in .swift")
                if ":" in str(place) or not str(place).isprintable():
                    problems.append(f"{place} has a character in its name that can hide a finding")
                if b"swift-format-ignore" in path.read_bytes():
                    problems.append(f"{place} turns the linter off with swift-format-ignore")
    return problems


def compiler_warnings(text: str, root: pathlib.Path) -> List[str]:
    plain = re.sub(r"\x1b(?:\[[0-9;]*m|\]8;;[^\x1b\x07\n]*(?:\x1b\\|\x07))", "", text)
    return [f"{place}: {warning}".replace(f"{root}/", "") for place, warning in re.findall(r"^(\S.*?\.swift:\d+):\d+: warning: (.*)$", plain, re.MULTILINE)]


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
            if unit not in UNITS:
                raise ValueError(unit)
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


# DEVELOPER_DIR stays, because the record names the Xcode that it chooses.
FOREIGN = {"IMAGEVIEWER_VERSION", "MACOS_SIGNING_IDENTITY", "SDKROOT", "TOOLCHAINS", "SWIFT_EXEC", "BASH_ENV", "ENV", "CDPATH", "GREP_OPTIONS", "PYTHONPATH",
           "CPATH", "C_INCLUDE_PATH", "CPLUS_INCLUDE_PATH", "OBJC_INCLUDE_PATH", "LIBRARY_PATH", "COMPILER_PATH", "GCC_EXEC_PREFIX", "CCC_OVERRIDE_OPTIONS",
           "MACOSX_DEPLOYMENT_TARGET", "SHELLOPTS", "BASHOPTS"}


def clean_environment() -> None:
    """Takes away what the shell or a hook of Git may have set, and what would change the run without a word in the record. It names what is
    known to do that. PATH and HOME stay, so this does not stop somebody who controls the shell of the user."""
    for name in list(os.environ):
        if name.startswith(("GIT_", "DYLD_", "BASH_FUNC_")) or name in FOREIGN:
            del os.environ[name]
    # A hook, a filter, or an attribute in the settings of the user could change the files of the new copy, and Git would not show it. Git
    # reads the attributes of the user also without the settings, so they need one of their own.
    os.environ.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1", GIT_ATTR_NOSYSTEM="1",
                      GIT_CONFIG_COUNT="1", GIT_CONFIG_KEY_0="core.attributesFile", GIT_CONFIG_VALUE_0=os.devnull)


@contextlib.contextmanager
def keep_display_on() -> Iterator[subprocess.Popen]:
    """Keeps the display awake with `caffeinate -dimsu -w <pid>` in its own session (US2, T038)."""
    try:
        process = subprocess.Popen(
            ["caffeinate", "-dimsu", "-w", str(os.getpid())],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    except OSError as error:
        print(f"Cannot keep the display on with caffeinate: {error}", file=sys.stderr)
        sys.exit(2)
    try:
        yield process
    finally:
        if process.poll() is None:
            with contextlib.suppress(OSError):
                process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                with contextlib.suppress(OSError):
                    process.kill()
                with contextlib.suppress(OSError):
                    process.wait(timeout=5)


def end_cleanly() -> None:
    """Every end from outside, also Ctrl-C and a closed window of the terminal, runs once through every `finally`. A second signal
    does not disturb that, because the steps run in sessions of their own and nobody else ends them."""
    signals = [number for number in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT, signal.SIGQUIT) if signal.getsignal(number) != signal.SIG_IGN]

    def end(*_: object) -> None:
        for number in signals:
            signal.signal(number, signal.SIG_IGN)
        # Not `print`, which can fail when the signal comes during another one.
        with contextlib.suppress(OSError):
            os.write(2, b"\nEnding what was started; this can take a moment\n")
        sys.exit(1)

    for number in signals:
        signal.signal(number, end)


def links(root: pathlib.Path) -> List[str]:
    """Folders of this command that are links. It would then write and delete somewhere else, and Git does not show such a link."""
    return [str(name) for name in (pathlib.Path("dist"), LOGS.parent, LOGS, DOCUMENT_LOGS) if (root / name).is_symlink()]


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


@contextlib.contextmanager
def new_copy(root: pathlib.Path, commit: str) -> Iterator[pathlib.Path]:
    """The commit in a new folder, without what Git ignores and without earlier results. Goes away at the end, also after an error."""
    folder = pathlib.Path(tempfile.mkdtemp(prefix="imageviewer-local-check-")).resolve()
    try:
        copy = folder / "ImageViewer"
        try:
            output(["git", "clone", "--quiet", "--no-checkout", str(root), str(copy)])
            output(["git", "checkout", "--quiet", "--detach", commit], copy)
        except subprocess.CalledProcessError as error:
            print(f"Could not make the copy: {error.stderr.strip()}", file=sys.stderr)
            raise
        yield copy
    finally:
        try:
            stop_below(folder)
        except (OSError, subprocess.CalledProcessError) as error:
            # Says nothing about the commit, so the result stays.
            print(f"Could not look for programs that are left: {error}", file=sys.stderr)
        finally:
            shutil.rmtree(folder, onerror=lambda _, path, error: print(f"Could not remove {path}: {error[1]}", file=sys.stderr))


def remove_app(root: pathlib.Path) -> None:
    """Only what an earlier run left; dist/ can hold other things."""
    for name in (APP, IMAGE, LAUNCH, f"dist/{COMMIT_FILE}"):
        path = root / name
        if path.is_dir() and not path.is_symlink():
            shutil.rmtree(path)
        elif path.is_symlink() or path.exists():
            path.unlink()


def keep_app(copy: pathlib.Path, root: pathlib.Path, commit: str) -> None:
    # Somebody may have packaged there during the run, and `move` puts a folder into one that exists.
    remove_app(root)
    (root / "dist").mkdir(exist_ok=True)
    for name in (APP, IMAGE, LAUNCH):
        shutil.move(str(copy / name), str(root / name))
    (root / "dist" / COMMIT_FILE).write_text(f"{commit}\n", encoding="utf-8")


# MARK: The sign-off


class GitHubError(Exception):
    """GitHub did not answer, or answered something else than expected. Never counts as passed."""


def github(root: pathlib.Path, *arguments: str) -> object:
    problem = ""
    for attempt in range(3):
        if attempt:
            time.sleep(PAUSE)
        try:
            # In a session of its own, as `ps`. A second signal to the group would end `gh`, and this command would try again for nothing.
            answer = subprocess.run(["gh", "api", *arguments], cwd=root, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60,
                                    start_new_session=True)
            if answer.returncode == 0:
                return json.loads(answer.stdout)
            problem = (answer.stderr.strip().splitlines() or ["no answer"])[0]
        except (OSError, subprocess.TimeoutExpired, ValueError) as error:
            problem = type(error).__name__
    raise GitHubError(f"GitHub gave no usable answer: {problem}")


def project_on_github(root: pathlib.Path) -> str:
    url = output(["git", "remote", "get-url", "origin"], root)
    match = re.fullmatch(r"(?:https://github\.com/|git@github\.com:)([\w.-]+/[\w.-]+?)(?:\.git)?/?", url)
    if not match:
        raise GitHubError("origin is no project on GitHub")
    return match.group(1)


def need_pushed(root: pathlib.Path, project: str, commit: str) -> None:
    """The commit has to be the last one of a branch there, as that of a pull request is."""
    branches = github(root, f"repos/{project}/commits/{commit}/branches-where-head")
    if not isinstance(branches, list) or not any(isinstance(b, dict) and (b.get("commit") or {}).get("sha") == commit for b in branches):
        raise GitHubError("this commit is not the last one of a branch on GitHub; push it first")


def set_status(root: pathlib.Path, project: str, commit: str, state: str, text: str) -> None:
    if len(text) > LONGEST_TEXT:
        raise GitHubError(f"the text of the status is longer than {LONGEST_TEXT} characters")
    sent = {"state": state, "context": STATUS, "description": text}
    fields = [word for key, value in sent.items() for word in ("-f", f"{key}={value}")]
    answer = github(root, "-X", "POST", f"repos/{project}/statuses/{commit}", *fields)
    if not isinstance(answer, dict) or any(answer.get(key) != value for key, value in sent.items()):
        raise GitHubError("GitHub did not store the status as it was sent")
    print(f"Signed {commit[:12]} on GitHub: {state}, {text}", flush=True)


def latest_status(root: pathlib.Path, project: str, commit: str) -> Optional[Dict[str, str]]:
    """The newest status of our name. GitHub returns the newest first and does not distinguish upper and lower case."""
    answer = github(root, f"repos/{project}/commits/{commit}/statuses?per_page=100")
    if not isinstance(answer, list) or not all(isinstance(status, dict) for status in answer):
        raise GitHubError("GitHub gave no list of statuses")
    return next((status for status in answer if str(status.get("context")).lower() == STATUS.lower()), None)


def is_commit(name: object) -> bool:
    return isinstance(name, str) and re.fullmatch(r"[0-9a-f]{40}", name) is not None


def merged_from(root: pathlib.Path, project: str, commit: str) -> Optional[str]:
    """The last commit of the pull request that became this commit of `main`, when both have the same content. A squash commit is
    a new one without a status. Git names a content by its hash, so equal names of the two trees mean equal files."""
    pulls = github(root, f"repos/{project}/commits/{commit}/pulls")
    if not isinstance(pulls, list) or not all(isinstance(pull, dict) for pull in pulls):
        raise GitHubError("GitHub gave no list of pull requests")
    for pull in pulls:
        if not pull.get("merged_at") or pull.get("merge_commit_sha") != commit:
            continue
        last = (pull.get("head") or {}).get("sha")
        if not is_commit(last):
            raise GitHubError("GitHub did not name the last commit of a pull request")
        there = github(root, f"repos/{project}/git/commits/{last}")
        tree = there.get("tree") if isinstance(there, dict) else None
        if isinstance(tree, dict) and tree.get("sha") == output(["git", "--no-replace-objects", "rev-parse", f"{commit}^{{tree}}"], root):
            return last
    return None


def full_run_before(root: pathlib.Path, project: str, commit: str) -> Tuple[str, str]:
    """The last commit up to this one whose content had a full run, and the commit that this run checked. It has to have passed."""
    for before in output(["git", "--no-replace-objects", "rev-list", "--first-parent", "--max-count=50", commit], root).splitlines():
        checked = before
        status = latest_status(root, project, before)
        if status is None:
            checked = merged_from(root, project, before)
            status = checked and latest_status(root, project, checked)
            earlier = re.fullmatch(rf"{DOCUMENTS} since the full run of ([0-9a-f]{{40}})", str((status or {}).get("description")))
            if earlier and status.get("state") == "success":
                # The pull request ended with documents. This command compared them with that full run.
                checked = earlier.group(1)
                status = latest_status(root, project, checked) or {}
        elif str(status.get("description")).startswith(DOCUMENTS):
            continue
        if status is None:
            continue
        if status.get("state") != "success" or not str(status.get("description")).startswith(FULL):
            raise GitHubError(f"the last full run, of {str(checked)[:12]}, has not passed")
        if before == commit:
            raise GitHubError("the content of this commit has a passed full run already")
        return before, str(checked)
    raise GitHubError("no commit before this one has a passed full run")


def is_document(name: str) -> bool:
    """A text for readers. What a build, the packaging, a workflow, or an agent uses is none, whatever its name is."""
    path = pathlib.PurePosixPath(name)
    if path.parts[:2] == (".github", "ISSUE_TEMPLATE"):
        return path.suffix in (".yml", ".md")
    # A Mac does not distinguish upper and lower case in the name of a folder.
    return (path.suffix == ".md" and path.parts[0].lower() not in ("sources", "tests", "packaging")
            and (len(path.parts) == 1 or not path.parts[0].startswith(".")) and path.stem.upper() not in ("CLAUDE", "AGENTS", "GEMINI"))


def no_documents(root: pathlib.Path, before: str, commit: str) -> List[str]:
    """What changed between two commits and is more than the text of a document."""
    # No setting of Git on this Mac hides a change.
    fields = output(["git", "--no-replace-objects", "diff", "--ignore-submodules=none", "--raw", "--no-renames", "--no-abbrev", "-z", before, commit], root).split("\0")
    found = []
    for description, name in zip(fields[::2], fields[1::2]):
        old, new = description.lstrip(":").split()[:2]
        # New or changed, and an ordinary file before and after: not deleted, no link, no program.
        if old not in ("000000", "100644") or new != "100644" or not is_document(name):
            found.append(name)
            continue
        short = pathlib.PurePosixPath(name).name
        lines = subprocess.run(["git", "--no-replace-objects", "grep", "-hF", "-e", short, commit, "--", "Package.swift", "Sources", "Tests",
                                "packaging/macos"], cwd=root, capture_output=True, text=True)
        # In quotes, because a comment may name a document. An error of the search counts as found.
        if lines.returncode > 1 or re.search(rf'"[^"\n]*{re.escape(short)}[^"\n]*"', lines.stdout):
            found.append(f"{name} (the app, a test, or the packaging names it)")
    return found


# MARK: Running commands


def programs(columns: str) -> bytes:
    """The programs of this Mac. In a session of its own, because the `ps` of Linux ends at a second signal to the group, also when this
    command ignores it, and then nobody ends what is left."""
    return subprocess.run(["ps", "-axww", "-o", columns], check=True, capture_output=True, start_new_session=True).stdout


def stop(process: subprocess.Popen) -> None:
    """Ends a process that this command started, with everything below it. The test tool puts its children into
    process groups of their own, so ending one group is not enough."""
    children = collections.defaultdict(list)
    try:
        for line in programs("pid=,ppid=").splitlines():
            pid, parent = map(int, line.split())
            children[parent].append(pid)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        # Then at least the process itself, and the caller goes on with the others.
        print(f"Could not look for what {process.pid} started; it may still run: {error}", file=sys.stderr)
    below = [process.pid]
    for pid in below:
        below.extend(children[pid])
    for pid in reversed(below):
        try:
            os.kill(pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    process.wait()


def stop_below(folder: pathlib.Path) -> None:
    """Ends the programs in this folder. Launch Services starts the app of the launch check, so it is no child of this command."""
    # As bytes, because the list holds every program on the Mac, and a command can hold any byte.
    for line in programs("pid=,command=").split(b"\n"):
        pid, _, command = line.strip().partition(b" ")
        if command.lstrip().startswith(os.fsencode(folder) + os.fsencode(os.sep)):
            # Gone already, or of another user, who only took this name.
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.kill(int(pid), signal.SIGKILL)


def run_together(steps: Sequence[Step], root: pathlib.Path) -> List[Result]:
    started = time.monotonic()
    running = []
    results: Dict[str, Result] = {}
    try:
        for step in steps:
            with step.log.open("wb") as log:
                # In a session of its own, so that Ctrl-C, a closed terminal, or a signal to the group ends only this command. When a
                # step ended by itself then, nobody would find what it started. This command ends the steps with everything below.
                process = subprocess.Popen(step.command, cwd=root, stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)
                running.append((step, process))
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
                    problems.append(f"exit code {process.returncode}, see {step.log.name}")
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
    for row in rows[:MOST_LINES]:
        attempts = ", ".join(shortened([number(value) for value in row.attempts]))
        lines.append(f"| `{harmless(row.name)}` | {number(row.best)} {row.unit} | {number(row.limit)} {row.unit} | {attempts} | {row.met_at or 'never'} |")
    return [*lines, "", f"and {len(rows) - MOST_LINES} more"] if len(rows) > MOST_LINES else lines


def harmless(text: str) -> str:
    """One short line of a text that comes from the commit under test. The record goes into a public pull request and to the terminal, so
    it holds no control or invisible character, no name of a home folder, and nothing that ends a code span or a column."""
    text = re.sub(r"/(?:Users|home)/[^/\s'\"`]+", "~", text[:10_000])
    text = "".join(letter if letter.isprintable() else "?" for letter in text).replace("`", "'").replace("|", "¦")
    return text if len(text) <= LONGEST_LINE else f"{text[:LONGEST_LINE]}…"


def shortened(lines: Sequence[str]) -> List[str]:
    """The first lines, and how many more there are."""
    return [*lines[:MOST_LINES], f"and {len(lines) - MOST_LINES} more"] if len(lines) > MOST_LINES else list(lines)


def record(mac: Dict[str, str], results: Sequence[Result], values: Dict[str, List[Row]], warnings: Sequence[str] = ()) -> str:
    passed = bool(results) and all(result.ok for result in results)
    lines = [f"## Local full run: {'PASS' if passed else 'FAIL'}", ""]
    lines += [f"- {key}: {value}" for key, value in mac.items()]
    lines += ["", "| Part | Result | Tests | Time |", "|------|--------|-------|------|"]
    for result in results:
        outcome = "no tests in this tree" if result.empty else "pass" if result.ok else "**FAIL**"
        outcome += f", {result.note}" if result.note else ""
        lines.append(f"| {result.name} | {outcome} | {'' if result.tests is None else result.tests} | {result.seconds:.0f} s |")
    problems = [f"- {result.name}: `{harmless(problem)}`" for result in results for problem in shortened(result.problems)]
    if problems:
        lines += ["", "Problems:", "", *problems]
    if warnings:
        lines += ["", f"<details><summary>Warnings of the compiler: {len(warnings)}</summary>", "", *(f"- `{harmless(warning)}`" for warning in shortened(warnings)), "", "</details>"]
    if values.get("normal"):
        lines += ["", "Measured values (normal build):", "", *table(values["normal"])]
    for variant in values:
        if variant != "normal" and values[variant]:
            lines += ["", f"<details><summary>{variant}, with the wider limit for sanitizers; no proof of the real one</summary>", "",
                      *table(values[variant]), "", "</details>"]
    return "\n".join(lines) + "\n"


# MARK: The run


class Run:
    def __init__(self, root: pathlib.Path, logs: Optional[pathlib.Path] = None) -> None:
        self.root = root
        self.logs = logs or root / LOGS
        self.results: List[Result] = []
        self.values: Dict[str, List[Row]] = {}
        self.tests: Dict[str, Dict[str, List[str]]] = {}
        self.warnings: List[str] = []

    def step(self, name: str, command: List[str]) -> Step:
        return Step(name, command, self.logs / f"{re.sub(r'[^a-z0-9]+', '-', name.lower())}.log")

    def finish(self, results: Sequence[Result]) -> bool:
        for result in results:
            self.results.append(result)
            count = ("" if result.tests is None else f", {result.tests} tests") + (f", {result.note}" if result.note else "")
            print(f"  {'ok  ' if result.ok else 'FAIL'} {result.name}{count}, {result.seconds:.0f} s", flush=True)
            for problem in shortened(result.problems):
                print(f"       {harmless(problem)}", flush=True)
        return all(result.ok for result in results)

    def lint(self) -> bool:
        """019 T157. Every finding of a rule that is turned on fails. Differences in layout are only counted."""
        step = self.step("Lint", ["swift", "format", "lint", "--recursive", "--parallel", "--no-color-diagnostics", "--configuration", LINT_RULES, *LINTED])
        try:
            own = (self.root / LINT_RULES).read_text(encoding="utf-8")
            defaults = output(["swift", "format", "dump-configuration"], self.root)
            passed_over = not_linted(self.root)
        except (OSError, UnicodeDecodeError, subprocess.CalledProcessError) as error:
            return self.finish([Result("Lint", False, 0, problems=[f"the linter or its rules are missing: {type(error).__name__}"])])
        result = run_together([step], self.root)[0]
        problems, layout = lint_problems(step.log.read_text(encoding="utf-8", errors="replace"), own, defaults, self.root)
        result.problems += passed_over + problems
        result.ok = not result.problems
        result.note = f"{layout} places differ only in layout"
        return self.finish([result])

    def build(self) -> bool:
        """The builds, and the list of all tests in each of them."""
        steps = [self.step(f"Build, {name}", ["swift", "build", "--build-tests", *options, *SWIFT_6]) for name, options in VARIANTS.items()]
        results = run_together(steps, self.root)
        self.warnings = sorted({warning for step in steps for warning in compiler_warnings(step.log.read_text(encoding="utf-8", errors="replace"), self.root)})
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
        """019 T146: `test_*.py` also runs on GitHub, on Linux. `mac_test_*.py` needs tools of macOS or Xcode. Both side by side, because
        they wait most of the time and measure nothing."""
        steps, finished = [], {}
        for name, pattern in [("Tests of the checks", "test_*.py"), ("Tests of the checks that need a Mac", "mac_test_*.py")]:
            if pattern.startswith("mac_") and not list((self.root / "packaging/verify").glob(pattern)):
                finished[name] = Result(name, True, 0, tests=0, empty=True)
                continue
            finished[name] = None
            steps.append((pattern, self.step(name, [sys.executable, "-m", "unittest", "discover", "-s", "packaging/verify", "-p", pattern])))
        for (pattern, step), result in zip(steps, run_together([step for _, step in steps], self.root)):
            ran = re.findall(r"^Ran (\d+) tests?", step.log.read_text(encoding="utf-8", errors="replace"), re.MULTILINE)
            result.tests = int(ran[-1]) if ran else 0
            left_out = re.findall(r"^(?:OK|FAILED) \((.*(?:skipped|expected failures|unexpected successes)=.*)\)$",
                                  step.log.read_text(encoding="utf-8", errors="replace"), re.MULTILINE)
            if left_out:
                result.problems.append(f"not every test counted: {left_out[-1]}")
                result.ok = False
            if not result.tests:
                result.problems.insert(0, f"found no test in {pattern}")
                result.ok = False
            finished[result.name] = result
        self.finish(list(finished.values()))

    def packaging(self, governance: bool = True) -> None:
        """One after another: the later checks look at what the earlier ones made, and do not start without it. A copy whose
        signature failed can still have the identifier of the app in daily use, and its start would empty the saved tabs."""
        failed = set()
        for name, needs, command in [
            ("Governance", None, [sys.executable, "packaging/verify/verify-repo-governance.py"]),
            ("Packaging", None, ["bash", "packaging/macos/package-macos.sh"]),
            ("Bundle and entitlements", "Packaging", ["bash", "packaging/verify/assert-macos-bundle.sh", APP]),
            ("Copy for the launch", "Packaging", ["bash", "packaging/verify/check-copy.sh", APP, CHECK_COPY]),
            ("Launch", "Copy for the launch", ["bash", "packaging/verify/launch-check.sh", CHECK_COPY, "packaging/verify/reference.png", LAUNCH]),
            ("Launch record", "Launch", [sys.executable, "packaging/verify/e2e-acceptance-check.py", LAUNCH]),
        ]:
            if name == "Governance" and not governance:
                continue
            if needs in failed:
                passed = self.finish([Result(name, False, 0, problems=[f"not started, because this failed: {needs}"])])
            else:
                passed = self.finish(run_together([self.step(name, command)], self.root))
            if not passed:
                failed.add(name)

    def all(self) -> None:
        # Takes seconds, so nobody waits for the builds to learn of a finding.
        print("Linting", flush=True)
        if not self.lint():
            return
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


def new_logs(root: pathlib.Path, folder: pathlib.Path = LOGS) -> pathlib.Path:
    logs = root / folder
    shutil.rmtree(logs, ignore_errors=True)
    logs.mkdir(parents=True)
    return logs


def summary(run: Run, mac: Dict[str, str], passed: bool) -> str:
    """The text of the status: numbers and versions, and no name, path, or address."""
    swift = re.search(r"Swift version ([0-9.]+)", mac["Swift"])
    versions = f"macOS {mac['macOS'].split()[0]}, Xcode {mac['Xcode'].split()[0]}, Swift {swift.group(1) if swift else 'unknown'}"
    if passed:
        return f"{FULL}: {sum(map(len, run.tests['normal'].values()))} tests in {len(VARIANTS)} variants, {versions}"
    return f"{FULL} failed: {sum(not result.ok for result in run.results)} of {len(run.results)} parts, {versions}"


def full_run(root: pathlib.Path, mac: Dict[str, str], sign_off: bool = False) -> int:
    commit = mac["Commit"]
    if links(root):
        print("These are links, and the run would write and delete behind them:", *links(root), sep="\n  ", file=sys.stderr)
        return 2
    state, text = "failure", f"{FULL} failed: it did not end"
    begun = text
    if sign_off:
        # Before the run, which takes minutes. An earlier `success` ends here: after a crash or without a network nothing could
        # take it back.
        try:
            project = project_on_github(root)
            need_pushed(root, project, commit)
            set_status(root, project, commit, state, text)
        except (GitHubError, subprocess.CalledProcessError) as error:
            print(f"Cannot sign off: {error}", file=sys.stderr)
            return 2
    logs = new_logs(root)
    remove_app(root)
    started = time.monotonic()
    try:
        with new_copy(root, commit) as copy:
            run = Run(copy, logs)
            run.all()
            moved = output(["git", "rev-parse", "HEAD"], copy) != commit or changed_files(copy)
            run.finish([Result("Copy unchanged since the start", not moved, 0, problems=["files or the commit changed during the run"] if moved else [])])
            passed = all(result.ok for result in run.results)
            if passed:
                keep_app(copy, root, commit)
        mac = {**mac, "Total time": f"{(time.monotonic() - started) / 60:.1f} min"}
        record_text = record(mac, run.results, run.values, run.warnings)
        (logs / "record.md").write_text(record_text, encoding="utf-8")
        print(f"\n{record_text}\nAlso in {LOGS / 'record.md'}")
        state, text = "success" if passed else "failure", summary(run, mac, passed)
    finally:
        # Also after an error or Ctrl-C: no part of the app may stay.
        if state != "success":
            remove_app(root)
            if not sign_off:
                print("GitHub was not told. An earlier sign-off of this commit stays there.", file=sys.stderr)
        signed = not sign_off or sign(root, project, commit, state, text, begun)
    return 0 if passed and signed else 1


def sign(root: pathlib.Path, project: str, commit: str, state: str, text: str, begun: str) -> bool:
    """The result at the end. GitHub has the `failure` of `begun` since the start, so only a `success` is worth the wait."""
    started = time.monotonic()
    try:
        while True:
            try:
                if state == "success":
                    newest = latest_status(root, project, commit) or {}
                    if (newest.get("state"), newest.get("description")) == (state, text):
                        # Stored by the try before, whose answer was lost, or by another run with the same result.
                        return True
                    if not newest:
                        print("The commit is NOT signed off: GitHub has no result for it any more, not even the one of the start. Run it again", file=sys.stderr)
                        return False
                    if (newest.get("state"), newest.get("description")) != ("failure", begun):
                        print(f"The commit is NOT signed off: GitHub has another result since this run began: {ascii(newest.get('description'))}. "
                              "Run it again, one at a time", file=sys.stderr)
                        return False
                set_status(root, project, commit, state, text)
                return True
            except GitHubError as error:
                if state != "success" or time.monotonic() - started + PAUSE * 6 >= WAIT:
                    print(f"The commit is NOT signed off: {error}", file=sys.stderr)
                    return False
                print(f"{error}. The result is not on GitHub yet; trying again", file=sys.stderr, flush=True)
                time.sleep(PAUSE * 6)
    except BaseException:
        # Ctrl-C, or an end from outside.
        print("Take the commit as NOT signed off: this ended, and GitHub did not confirm the result", file=sys.stderr)
        raise


def sign_documents(root: pathlib.Path) -> int:
    """Signs the commit when only documents changed since the last full run, and the governance checks pass."""
    if links(root):
        print("These are links, and the check would write and delete behind them:", *links(root), sep="\n  ", file=sys.stderr)
        return 2
    try:
        commit = output(["git", "rev-parse", "HEAD"], root)
        project = project_on_github(root)
        need_pushed(root, project, commit)
        print("Looking on GitHub for the last full run; this can take a minute or two", flush=True)
        before, checked = full_run_before(root, project, commit)
        others = [ascii(name)[1:-1] for name in no_documents(root, before, commit)]
        begun = f"{DOCUMENTS}, but the checks did not end"
        if not others:
            set_status(root, project, commit, "failure", begun)
    except (GitHubError, subprocess.CalledProcessError) as error:
        print(f"Cannot sign off: {error}", file=sys.stderr)
        return 2
    if others:
        print(f"Needs a full run. More than documents changed since {before[:12]}:", *others, sep="\n  ", file=sys.stderr)
        return 2
    logs = new_logs(root, DOCUMENT_LOGS)
    passed = False
    try:
        with new_copy(root, commit) as copy:
            run = Run(copy, logs)
            run.tests_of_the_checks()
            run.finish(run_together([run.step("Governance", [sys.executable, "packaging/verify/verify-repo-governance.py"])], copy))
            passed = all(result.ok for result in run.results)
    finally:
        text = f"{DOCUMENTS} since the full run of {checked}" if passed else f"{DOCUMENTS}, but the governance checks failed"
        signed = sign(root, project, commit, "success" if passed else "failure", text, begun)
    return 0 if passed and signed else 1


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    chosen = parser.add_mutually_exclusive_group()
    chosen.add_argument("--sign-off", action="store_true", help="report the result to GitHub as a status of the pushed commit")
    chosen.add_argument("--documents", action="store_true", help="sign a pushed commit that changed only documents since a full run")
    options = parser.parse_args()
    clean_environment()
    root = pathlib.Path(__file__).resolve().parents[2]
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        print("The local full run needs a Mac with Apple Silicon.", file=sys.stderr)
        return 2
    changed = changed_files(root)
    if changed:
        print("Commit or remove these changes first; the record names a commit:", *changed, sep="\n  ", file=sys.stderr)
        return 2
    end_cleanly()
    if options.documents:
        return sign_documents(root)
    try:
        mac = machine(root)
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"The local full run needs full Xcode: {error}", file=sys.stderr)
        return 2
    with keep_display_on():
        return full_run(root, mac, options.sign_off)


if __name__ == "__main__":
    sys.exit(main())
