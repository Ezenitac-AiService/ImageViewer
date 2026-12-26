"""The real launch check with a small program in place of the app, which opens no window (019 T164). It writes into the real log of the
system, so these tests need `clang` and `log` and run only on the development Mac (T146)."""

from __future__ import annotations

import concurrent.futures
import contextlib
import json
import os
import pathlib
import shutil
import signal
import subprocess
import tempfile
import unittest

import release_parts as parts

FOLDER = pathlib.Path(__file__).resolve().parent
# Writes the entry of the app, or another one, and then waits. SIGUSR1 stands for the request to quit.
PROGRAM = r"""
#include <fcntl.h>
#include <os/log.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
static void quit(int number) {
    if (getenv("REPORT")) close(creat(getenv("REPORT"), 0600));
    if (!getenv("STAYS")) _exit(0);
}
int main(void) {
    signal(SIGUSR1, quit);
    if (getenv("STAYS")) signal(SIGTERM, SIG_IGN);
    os_log_t log = os_log_create("com.ezenitac.imageviewer", getenv("CATEGORY") ? getenv("CATEGORY") : "launch");
    if (!getenv("NO_PICTURE")) os_log(log, "first picture drawn");
    if (getenv("ENDS_ITSELF")) { sleep(4); return 0; }
    for (int i = 0; i < 90; i++) sleep(1);
}
"""


class LaunchCheckTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(folder.cleanup)
        root = cls.root = pathlib.Path(folder.name).resolve()
        (root / "a.c").write_text(PROGRAM, encoding="utf-8")
        subprocess.run(["clang", str(root / "a.c"), "-o", str(root / "program")], check=True)
        (root / "programs").mkdir()
        start = '"$(cd "$3" && pwd -P)/Contents/MacOS/ImageViewerMacApp" >/dev/null 2>&1 &\necho $! > "$NOTE"'
        probe = 'if [[ "$3" == end ]]; then kill -USR1 "$2"; elif [[ -n "$BROKEN" ]]; then echo "error in print(\\"onscreen=(count)\\")"; exit 1; else [[ "${WINDOWS:-1}" -ge 1 ]]; fi'
        for name, code in (("swift", probe), ("open", start)):
            (root / "programs" / name).write_text(f"#!/bin/bash\n{code}\n", encoding="utf-8")
            (root / "programs" / name).chmod(0o755)

    def check(self, name: str, **values: str) -> dict:
        home = self.root / name
        reports = home / "Library/Logs/DiagnosticReports"
        reports.mkdir(parents=True)
        (reports / "ImageViewerMacApp-old.ips").write_text("", encoding="utf-8")
        note, out = home / "note", home / "out"
        # In a folder that a link names and that is not ASCII. Linux shows such a path in another way.
        program = home / "한글 é/Some.app/Contents/MacOS/ImageViewerMacApp"
        program.parent.mkdir(parents=True)
        shutil.copy(self.root / "program", program)
        (home / "link").symlink_to(home / "한글 é")
        environment = {**os.environ, "PATH": f"{self.root}/programs:{os.environ['PATH']}", "HOME": str(home), "NOTE": str(note), **values}
        result = subprocess.run(["bash", str(FOLDER / "launch-check.sh"), str(home / "link/Some.app"), str(FOLDER / "reference.png"), str(out)],
                                capture_output=True, text=True, timeout=100, env=environment)
        started = int(note.read_text(encoding="utf-8"))
        try:
            with self.assertRaises(ProcessLookupError):
                os.kill(started, 0)
        finally:
            with contextlib.suppress(ProcessLookupError):
                os.kill(started, signal.SIGKILL)
        record = json.loads(out.read_text(encoding="utf-8"))
        passed = not parts.launch_problems(record)
        self.assertEqual((result.returncode == 0, record["status"] == "pass"), (passed, passed), result.stderr)
        return record

    def check_all(self, cases: list) -> None:
        """Side by side, because each of them waits most of the time."""
        with concurrent.futures.ThreadPoolExecutor(len(cases)) as pool:
            records = [pool.submit(self.check, name, **values) for name, values, _ in cases]
        for (name, _, expected), record in zip(cases, records):
            with self.subTest(name):
                self.assertEqual([record.result()[part] for part in parts.PROVEN], expected)
                self.assertRegex(record.result()["mac_model"], rf"^{parts.LAUNCH_FIELDS['mac_model']}$")

    def test_passes_in_every_language_when_all_three_are_proven(self) -> None:
        self.check_all([(f"good {language}", {"LC_ALL": language}, [True, True, True]) for language in ("C", "ko_KR.UTF-8")])

    def test_fails_without_each_of_the_three(self) -> None:
        self.check_all([
            ("no window", {"WINDOWS": "0"}, [False, True, True]),
            ("probe that does not compile", {"BROKEN": "1"}, [False, True, True]),
            ("damaged picture", {"NO_PICTURE": "1"}, [True, False, True]),
            ("another entry", {"CATEGORY": "other"}, [True, False, True]),
            ("does not quit", {"STAYS": "1"}, [True, True, False]),
            ("ends by itself", {"ENDS_ITSELF": "1", "NO_PICTURE": "1"}, [True, False, False]),
            ("crash", {"REPORT": str(self.root / "crash/Library/Logs/DiagnosticReports/ImageViewerMacApp-new.ips")}, [True, True, False]),
        ])


if __name__ == "__main__":
    unittest.main()
