"""A small project with small programs in place of `swift`, the packaging, and GitHub, for the tests of local-check.py and
limits-check.py. Needs only Python, Git, and a shell, so the tests also pass on Linux (019 T146, T159)."""

from __future__ import annotations

import json
import os
import pathlib
import subprocess
import sys
from typing import Dict, List, Optional

TESTS = ["AppTests.ImageRecognizerTests/reads()", "AppTests.TabPerfTests/switches()", "CoreTests.SorterTests/sorts()"]

SWIFT = r'''
import os, pathlib, re, subprocess, sys
arguments = sys.argv[1:]
with open(os.environ["STAND_IN_CALLS"], "a") as calls:
    print(os.getcwd(), *arguments, file=calls)
tests = os.environ["STAND_IN_TESTS"].split(",")
if "--sanitize=thread" in arguments:
    tests = [test for test in tests if test != os.environ.get("STAND_IN_TSAN_LACKS")]
if arguments[:2] == ["format", "dump-configuration"]:
    print('{"rules": {"DoNotUseSemicolons": true, "OrderedImports": true}}')
    sys.exit(0)
if arguments[:2] == ["format", "lint"]:
    print(f"{os.getcwd()}/Sources/a.swift:1:1: warning: [" + os.environ.get("STAND_IN_FINDS", "Indentation") + "] a", file=sys.stderr)
    if os.environ.get("STAND_IN_CRASHES"):
        sys.stderr.flush()
        os.kill(os.getpid(), 9)
    sys.exit(0)
if os.environ.get("STAND_IN_WARNS") and arguments[0] == "build":
    print(f"{os.getcwd()}/Sources/a.swift:7:3: warning: " + os.environ["STAND_IN_WARNS"])
if os.environ.get("STAND_IN_WAITS") and arguments[0] == "build":
    # A child in a process group of its own, as the test tool starts them.
    child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"], start_new_session=True)
    with open(os.environ["STAND_IN_WAITS"], "a") as waiting:
        print(child.pid, file=waiting)
    child.wait()
if arguments[0] == "build":
    # What a project does that needs a file which nobody committed.
    needed = pathlib.Path("needs")
    sys.exit(1 if needed.exists() and not pathlib.Path(needed.read_text().strip()).exists() else 0)
if arguments[1] == "list":
    print("Building for debugging...", *tests, sep="\n")
    sys.exit(0)
pairs = list(zip(arguments, arguments[1:]))
wanted = [pattern for option, pattern in pairs if option == "--filter"]
left_out = [pattern for option, pattern in pairs if option == "--skip"]
chosen = [test for test in tests if all(re.search(w, test) for w in wanted) and not any(re.search(s, test) for s in left_out)]
cases = ""
for test in chosen:
    if test == os.environ.get("STAND_IN_OMITS"):
        continue
    suite, _, name = test.rpartition("/")
    failed = '<failure message="no"/>' if test == os.environ.get("STAND_IN_FAILS") else ""
    cases += f'<testcase classname="{suite}" name="{name}" time="0.1">{failed}</testcase>'
    if "PerfTests" in test and not os.environ.get("STAND_IN_SILENT"):
        print(f"PERF | {test} | switch | 90.0 | 100.0 | ms | 1")
report = next(path for option, path in pairs if option == "--xunit-output")
pathlib.Path(report).write_text(f"<testsuites><testsuite>{cases}</testsuite></testsuites>")
sys.exit(1 if "<failure" in cases else 0)
'''

# Answers from a file, and remembers what it was told. A question without an answer fails, as without a network.
GH = r'''
import json, os, pathlib, sys
store = pathlib.Path(os.environ["STAND_IN_GITHUB"])
known = json.loads(store.read_text())
arguments = sys.argv[1:]
assert arguments.pop(0) == "api"
fields = dict(arguments[i + 1].split("=", 1) for i, word in enumerate(arguments) if word == "-f")
path = next(word for word in arguments if word.startswith("repos/"))
known["asked"].append([path, fields])
if fields:
    answer = {**fields, **known["changes"]}
    if known["refuses"] > 0:
        known["refuses"] -= 1
        answer = None
    else:
        known["answers"].setdefault(path.replace("/statuses/", "/commits/") + "/statuses?per_page=100", []).insert(0, answer)
else:
    answer = known["answers"].get(path)
store.write_text(json.dumps(known))
if answer is None:
    print("gh: no answer", file=sys.stderr)
    sys.exit(1)
print(json.dumps(answer))
'''

CAFFEINATE = r'''
import os, sys, time
arguments = sys.argv[1:]
pid = None
for index, word in enumerate(arguments):
    if word == "-w" and index + 1 < len(arguments):
        pid = int(arguments[index + 1])
while True:
    if pid is not None:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            sys.exit(0)
        except PermissionError:
            pass
    time.sleep(0.05)
'''

PACKAGE = """#!/usr/bin/env bash
set -e
cd "$(dirname "$0")/../.."
mkdir -p dist/ImageViewer.app
cp source dist/ImageViewer.app/program
echo image > dist/ImageViewer-macos-arm64.dmg
"""
NOTE_ARGUMENTS = '#!/usr/bin/env bash\necho "$(basename "$0")" "$@" >> "$STAND_IN_CALLS"\n'
FILES = {
    ".swift-format": '{"rules": {"DoNotUseSemicolons": false, "OrderedImports": true}}\n',
    "Package.swift": "a\n",
    "Sources/a.swift": "a\n",
    "Tests/one.swift": "a\n",
    "packaging/verify/window-probe.swift": "a\n",
    "source": "one\n",
    "README.md": "one\n",
    ".gitignore": ".build/\ndist/\n*.log\n__pycache__/\n",
    "packaging/macos/package-macos.sh": PACKAGE,
    "packaging/verify/assert-macos-bundle.sh": NOTE_ARGUMENTS,
    "packaging/verify/check-copy.sh": NOTE_ARGUMENTS + 'cp -R "$1" "$2"\n',
    "packaging/verify/launch-check.sh": NOTE_ARGUMENTS + 'echo "{}" > "$3"\n',
    "packaging/verify/e2e-acceptance-check.py": "",
    "packaging/verify/verify-repo-governance.py": "import pathlib, sys\nsys.exit(1 if 'forbidden' in pathlib.Path('README.md').read_text() else 0)\n",
    "packaging/verify/test_a.py": "import unittest\nclass A(unittest.TestCase):\n    def test_a(self): pass\n",
}
SLUG = "owner/project"


class Project:
    """A real repository in `folder`, whose `origin` looks like one on GitHub and is never contacted."""

    def __init__(self, folder: pathlib.Path) -> None:
        self.root = folder / "project"
        self.calls = folder / "calls"
        self.github = folder / "github.json"
        self.programs = folder / "programs"
        self.root.mkdir()
        self.programs.mkdir()
        self.calls.write_text("", encoding="utf-8")
        self.github.write_text(json.dumps({"answers": {}, "asked": [], "changes": {}, "refuses": 0}), encoding="utf-8")
        for name, code in [("swift", SWIFT), ("gh", GH), ("caffeinate", CAFFEINATE)]:
            (self.programs / f"{name}.py").write_text(code, encoding="utf-8")
            (self.programs / name).write_text(f'#!/bin/sh\nexec "{sys.executable}" "{self.programs / name}.py" "$@"\n', encoding="utf-8")
            (self.programs / name).chmod(0o755)
        self.git("init", "--quiet", "--initial-branch=work")
        self.git("remote", "add", "origin", f"https://github.com/{SLUG}.git")
        self.commit(FILES)

    @property
    def environment(self) -> Dict[str, str]:
        return {"PATH": f"{self.programs}{os.pathsep}{os.environ['PATH']}", "STAND_IN_CALLS": str(self.calls),
                "STAND_IN_TESTS": ",".join(TESTS), "STAND_IN_GITHUB": str(self.github), "PYTHONDONTWRITEBYTECODE": "1"}

    def git(self, *arguments: str) -> str:
        command = ["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false", *arguments]
        return subprocess.run(command, cwd=self.root, check=True, capture_output=True, text=True).stdout.strip()

    def commit(self, files: Optional[Dict[str, str]] = None, message: str = "c") -> str:
        for name, text in (files or {}).items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")
        self.git("add", "--all")
        self.git("commit", "--quiet", "--allow-empty", "-m", message)
        return self.git("rev-parse", "HEAD")

    # MARK: GitHub

    def known(self) -> dict:
        return json.loads(self.github.read_text(encoding="utf-8"))

    def change(self, **values: object) -> None:
        self.github.write_text(json.dumps({**self.known(), **values}), encoding="utf-8")

    def answer(self, path: str, answer: object) -> None:
        self.change(answers={**self.known()["answers"], f"repos/{SLUG}/{path}": answer})

    def push(self, *commits: str) -> None:
        """GitHub knows these commits, each as the last one of a branch, without a status or a pull request."""
        for commit in commits or [self.git("rev-parse", "HEAD")]:
            self.answer(f"commits/{commit}/branches-where-head", [{"name": "work", "commit": {"sha": commit}}])
            self.answer(f"commits/{commit}/statuses?per_page=100", [])
            self.answer(f"commits/{commit}/pulls", [])

    def statuses(self, commit: str) -> List[dict]:
        return self.known()["answers"].get(f"repos/{SLUG}/commits/{commit}/statuses?per_page=100", [])
