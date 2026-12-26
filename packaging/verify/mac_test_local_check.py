"""The copy of the app that the launch check starts (019 T159), and the linter (019 T157). They need `codesign`, `plutil`, and
`swift format`, so these tests run only on the development Mac (T146)."""

from __future__ import annotations

import contextlib
import json
import os
import pathlib
import plistlib
import shutil
import signal
import subprocess
import tempfile
import unittest
from unittest import mock

from test_local_check import load_checker

FOLDER = pathlib.Path(__file__).resolve().parent
MACOS = FOLDER.parent / "macos"
SCRIPT = FOLDER / "check-copy.sh"
RULES = FOLDER.parents[1] / ".swift-format"
# The shortest code that each rule finds.
FINDINGS = {
    "AlwaysUseLowerCamelCase": "let Some_name = 1\n",
    "AmbiguousTrailingClosureOverload": "func a(b: () -> Void) {}\nfunc a(c: () -> Void) {}\n",
    "AvoidRetroactiveConformances": "extension Int: @retroactive Error {}\n",
    "DontRepeatTypeInStaticProperties": "struct Color {\n    static let redColor = Color()\n}\n",
    "FileScopedDeclarationPrivacy": "fileprivate let a = 1\n",
    "FullyIndirectEnum": "enum A {\n    indirect case b(A)\n    indirect case c(A)\n}\n",
    "GroupNumericLiterals": "let a = 123456789\n",
    "IdentifiersMustBeASCII": "let é = 1\n",
    "NoAccessLevelOnExtensionDeclaration": "public extension Int {\n    var a: Int { 1 }\n}\n",
    "NoAssignmentInExpressions": "func a() {\n    var b = 1\n    return b = 2\n}\n",
    "NoBlockComments": "/* a */\nlet a = 1\n",
    "NoCasesWithOnlyFallthrough": "switch a {\ncase 1: fallthrough\ncase 2: b()\ndefault: break\n}\n",
    "NoEmptyTrailingClosureParentheses": "a() { b }\n",
    "NoLabelsInCasePatterns": "switch a {\ncase .b(c: let c): d(c)\n}\n",
    "NoParensAroundConditions": "if (a) { b() }\n",
    "NoPlaygroundLiterals": "let a = #colorLiteral(red: 1, green: 1, blue: 1, alpha: 1)\n",
    "NoVoidReturnOnFunctionSignature": "func a() -> Void {}\n",
    "OneCasePerLine": "enum A {\n    case b, c(Int)\n}\n",
    "OneVariableDeclarationPerLine": "let a = 1, b = 2\n",
    "OnlyOneTrailingClosureArgument": "a(b: { 1 }) { 2 }\n",
    "OrderedImports": "import B\nimport A\n",
    "ReplaceForEachWithForLoop": "a.forEach { b($0) }\n",
    "ReturnVoidInsteadOfEmptyTuple": "let a: () -> () = {}\n",
    "TypeNamesShouldBeCapitalized": "struct a {}\n",
    "UseExplicitNilCheckInConditions": "if let _ = a { b() }\n",
    "UseLetInEveryBoundCaseVariable": "switch a {\ncase let .b(c, d): e(c, d)\n}\n",
    "UseShorthandTypeNames": "let a: Array<Int> = []\n",
    "UseSingleLinePropertyGetter": "var a: Int {\n    get { 1 }\n}\n",
    "UseSynthesizedInitializer": "struct A {\n    let b: Int\n    init(b: Int) {\n        self.b = b\n    }\n}\n",
    "UseTripleSlashForDocumentationComments": "/** a */\nlet a = 1\n",
}


def run(*command: object, ok: bool = True) -> subprocess.CompletedProcess:
    result = subprocess.run([str(part) for part in command], capture_output=True)
    if ok and result.returncode != 0:
        raise AssertionError(result.stderr.decode())
    return result


def rights(bundle: pathlib.Path) -> dict:
    return plistlib.loads(run("codesign", "-d", "--entitlements", "-", "--xml", bundle).stdout)


def files(folder: pathlib.Path) -> dict:
    return {str(path.relative_to(folder)): path.read_bytes() for path in sorted(folder.rglob("*")) if path.is_file()}


class CheckCopyTests(unittest.TestCase):
    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        # As `package-macos.sh` makes it, with a small program of macOS in place of the app and of its helper.
        self.app = pathlib.Path(folder.name) / "ImageViewer.app"
        self.copy = pathlib.Path(folder.name) / "ImageViewer Check.app"
        self.helper = "Contents/XPCServices/DecoderService.xpc"
        for bundle, template, program, name in [(self.app / self.helper, "DecoderService.Info.plist.in", "ImageViewerDecoderService", "DecoderService"),
                                                (self.app, "Info.plist.in", "ImageViewerMacApp", "ImageViewer")]:
            (bundle / "Contents/MacOS").mkdir(parents=True)
            shutil.copy("/usr/bin/true", bundle / "Contents/MacOS" / program)
            text = (MACOS / template).read_text(encoding="utf-8").replace("@SHORT_VERSION@", "1.2.3").replace("@BUILD_VERSION@", "1.2.301")
            (bundle / "Contents/Info.plist").write_text(text, encoding="utf-8")
            run("codesign", "--force", "--options", "runtime", "--sign", "-", "--entitlements", MACOS / f"{name}.entitlements", bundle)
        self.before = files(self.app)

    def test_the_copy_differs_only_in_its_name_and_identifier(self) -> None:
        run("bash", SCRIPT, self.app, self.copy)
        run("codesign", "--verify", "--deep", "--strict", self.copy)
        old, new = [plistlib.loads((app / "Contents/Info.plist").read_bytes()) for app in (self.app, self.copy)]
        self.assertEqual({key for key in {*old, *new} if old.get(key) != new.get(key)}, {"CFBundleIdentifier", "CFBundleName"})
        self.assertEqual(new["CFBundleIdentifier"], old["CFBundleIdentifier"] + ".check")
        self.assertIn("Identifier=com.ezenitac.imageviewer.check\n", run("codesign", "-dvv", self.copy).stderr.decode())
        self.assertIn("runtime", run("codesign", "-dvv", self.copy).stderr.decode())
        self.assertEqual(rights(self.copy), rights(self.app))
        self.assertTrue(rights(self.copy)["com.apple.security.app-sandbox"])
        changed = {name for name, data in files(self.copy).items() if self.before.get(name) != data}
        self.assertEqual(changed, {"Contents/Info.plist", "Contents/MacOS/ImageViewerMacApp"})

    def test_the_app_itself_does_not_change(self) -> None:
        run("bash", SCRIPT, self.app, self.copy)
        self.assertEqual(files(self.app), self.before)
        run("codesign", "--verify", "--deep", "--strict", self.app)

    def test_refuses_to_write_over_something(self) -> None:
        for target in (self.app, self.copy):
            target.mkdir(exist_ok=True)
            self.assertNotEqual(run("bash", SCRIPT, self.app, target, ok=False).returncode, 0)
        self.assertEqual(files(self.app), self.before)

    def test_refuses_an_app_with_a_broken_signature(self) -> None:
        """Signing the copy again would hide it."""
        with (self.app / "Contents/Info.plist").open("a", encoding="utf-8") as plist:
            plist.write("<!-- changed -->\n")
        self.assertNotEqual(run("bash", SCRIPT, self.app, self.copy, ok=False).returncode, 0)
        self.assertFalse(self.copy.exists())

    def test_refuses_an_app_without_entitlements(self) -> None:
        run("codesign", "--force", "--sign", "-", self.app)
        self.assertNotEqual(run("bash", SCRIPT, self.app, self.copy, ok=False).returncode, 0)
        self.assertFalse(self.copy.exists())

    def test_a_copy_that_cannot_be_signed_does_not_stay(self) -> None:
        """Its signature would still have the identifier of the app in daily use."""
        programs = self.app.parent / "programs"
        programs.mkdir()
        (programs / "codesign").write_text('#!/bin/sh\ncase " $* " in *" --force "*) exit 1 ;; esac\nexec /usr/bin/codesign "$@"\n', encoding="utf-8")
        (programs / "codesign").chmod(0o755)
        with mock.patch.dict(os.environ, {"PATH": f"{programs}:{os.environ['PATH']}"}):
            self.assertNotEqual(run("bash", SCRIPT, self.app, self.copy, ok=False).returncode, 0)
        self.assertFalse(self.copy.exists())


class LintTests(unittest.TestCase):
    """With the configuration of the project and the real linter."""

    def setUp(self) -> None:
        self.checker = load_checker()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name).resolve()
        for name in ("Sources", "Tests", "logs"):
            (self.root / name).mkdir()
        (self.root / "Package.swift").write_text("let layout  = 1\n", encoding="utf-8")
        (self.root / "packaging/verify").mkdir(parents=True)
        (self.root / "packaging/verify/window-probe.swift").write_text("let a = 1\n", encoding="utf-8")
        shutil.copy(RULES, self.root)

    def lint(self):
        run_there = self.checker.Run(self.root, self.root / "logs")
        with mock.patch("builtins.print"):
            run_there.lint()
        return run_there.results[0]

    def test_a_finding_of_every_rule_that_is_turned_on_fails(self) -> None:
        rules = json.loads(RULES.read_text(encoding="utf-8"))["rules"]
        self.assertEqual({rule for rule, on in rules.items() if on}, set(FINDINGS))
        for rule, code in FINDINGS.items():
            (self.root / "Sources" / f"{rule}.swift").write_text(code, encoding="utf-8")
        result = self.lint()
        self.assertFalse(result.ok)
        for rule in FINDINGS:
            self.assertTrue(any(f"Sources/{rule}.swift" in problem and f"[{rule}]" in problem for problem in result.problems), rule)

    def test_a_layout_finding_is_only_counted(self) -> None:
        result = self.lint()
        self.assertEqual((result.ok, result.problems, result.note), (True, [], "1 places differ only in layout"))

    def test_a_long_line_is_layout(self) -> None:
        (self.root / "Package.swift").write_text(f'let a = "{"a" * 100}" + "{"b" * 100}"\n', encoding="utf-8")
        result = self.lint()
        self.assertEqual((result.ok, result.problems), (True, []))

    def test_code_that_cannot_be_read_and_a_clean_tree_fail(self) -> None:
        for code in ("let a = (1\n", "let a = 1\n"):
            (self.root / "Package.swift").write_text(code, encoding="utf-8")
            self.assertFalse(self.lint().ok, code)

    def test_a_rule_that_the_configuration_does_not_name_fails(self) -> None:
        rules = json.loads(RULES.read_text(encoding="utf-8"))
        del rules["rules"]["OrderedImports"]
        (self.root / ".swift-format").write_text(json.dumps(rules), encoding="utf-8")
        self.assertIn("OrderedImports", " ".join(self.lint().problems))

    def test_nothing_in_the_code_turns_the_linter_off(self) -> None:
        for name, code in (("file", "// swift-format-ignore-file\nimport B\nimport A\n"), ("next", "// swift-format-ignore\nlet a = 1, b = 2\n")):
            (self.root / "Sources/a.swift").write_text(code, encoding="utf-8")
            self.assertFalse(self.lint().ok, name)

    def test_a_missing_tool_fails(self) -> None:
        with mock.patch.dict(os.environ, {"PATH": str(self.root)}):
            self.assertFalse(self.lint().ok)


class LaunchTests(unittest.TestCase):
    """The real script with an app that starts, in a folder that a link names and that is not ASCII. Linux shows such a path in another way."""

    def test_finds_and_ends_the_app_in_every_language(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = pathlib.Path(folder.name).resolve()
        app = root / "한글 é/Some.app"
        (app / "Contents/MacOS").mkdir(parents=True)
        (root / "link").symlink_to(app.parent)
        (root / "programs").mkdir()
        start = 'program="$(cd "$3" && pwd -P)/Contents/MacOS/ImageViewerMacApp"\nbash -c \'exec -a "$0" /bin/sleep 30\' "$program" >/dev/null 2>&1 &\necho $! > "$NOTE"'
        for name, code in (("swift", "echo onscreen=1"), ("open", start)):
            (root / "programs" / name).write_text(f"#!/bin/bash\n{code}\n", encoding="utf-8")
            (root / "programs" / name).chmod(0o755)
        for language in ("C", "ko_KR.UTF-8"):
            with self.subTest(language):
                environment = {**os.environ, "PATH": f"{root}/programs:{os.environ['PATH']}", "NOTE": str(root / "note"), "LC_ALL": language}
                result = subprocess.run(["bash", str(FOLDER / "launch-check.sh"), str(root / "link/Some.app"), str(RULES), str(root / "out")],
                                        capture_output=True, text=True, timeout=60, env=environment)
                started = int((root / "note").read_text(encoding="utf-8"))
                try:
                    self.assertEqual(result.returncode, 0, result.stderr)
                    with self.assertRaises(ProcessLookupError):
                        os.kill(started, 0)
                    record = json.loads((root / "out").read_text(encoding="utf-8"))
                    self.assertRegex(record["mac_model"], r"^Mac\d+,\d+$")
                finally:
                    with contextlib.suppress(ProcessLookupError):
                        os.kill(started, signal.SIGKILL)


if __name__ == "__main__":
    unittest.main()
