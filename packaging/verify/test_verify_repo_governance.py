"""Tests for packaging/verify/verify-repo-governance.py (US1 / SC-001, SC-002, SC-006, SC-007, 019 T146)."""

from __future__ import annotations

import contextlib
import importlib.util
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock


def load_verifier():
    script_path = pathlib.Path(__file__).with_name("verify-repo-governance.py")
    spec = importlib.util.spec_from_file_location("verify_repo_governance", script_path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"Unable to load {script_path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class VerifyRepoGovernanceTests(unittest.TestCase):
    def setUp(self) -> None:
        self.verifier = load_verifier()

    def test_detects_retired_paths(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            (root / "Cargo.toml").write_text("[workspace]\n", encoding="utf-8")
            (root / "packaging" / "linux").mkdir(parents=True)
            errors = self.verifier.check_retired_paths(root)
            self.assertTrue(any("Cargo.toml" in e for e in errors))
            self.assertTrue(any("packaging/linux" in e for e in errors))

    def test_detects_external_swift_dependencies(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            (root / "Package.swift").write_text(
                'dependencies: [\n    .package(url: "https://example.com/pkg.git", from: "1.0.0"),\n]\n',
                encoding="utf-8",
            )
            errors = self.verifier.check_zero_external_swift_deps(root)
            self.assertGreaterEqual(len(errors), 1)

    def test_accepts_zero_external_swift_dependencies(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            (root / "Package.swift").write_text(
                "// swift-tools-version: 6.0\nlet package = Package(name: \"App\", dependencies: [], targets: [])\n",
                encoding="utf-8",
            )
            self.assertEqual(self.verifier.check_zero_external_swift_deps(root), [])

    def test_detects_missing_ko_en_string_parity(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            ko = root / "Sources/ImageViewerMacApp/Resources/ko.lproj"
            en = root / "Sources/ImageViewerMacApp/Resources/en.lproj"
            ko.mkdir(parents=True)
            en.mkdir(parents=True)
            (ko / "Localizable.strings").write_text('"app.title" = "이미지 뷰어";\n"only.ko" = "하나";\n', encoding="utf-8")
            (en / "Localizable.strings").write_text('"app.title" = "ImageViewer";\n', encoding="utf-8")
            errors = self.verifier.check_localization_parity(root)
            self.assertTrue(any("only.ko" in e for e in errors))

    def test_detects_missing_bidirectional_doc_links(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            (root / "README.md").write_text("# 제목\n본문만 있음\n", encoding="utf-8")
            (root / "README.en.md").write_text("# Title\n[한국어](README.md)\n", encoding="utf-8")
            errors = self.verifier.check_bilingual_doc_links(root)
            self.assertTrue(any("README.md" in e for e in errors))


def _write(root: pathlib.Path, rel: str, text: str) -> None:
    path = root / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def _write_compliant_baseline(root: pathlib.Path) -> None:
    """A minimal repo that satisfies the macOS 27.3 platform baseline (018 US1 contract C10, 019 T160)."""
    _write(root, "Package.swift", "// swift-tools-version: 6.4\nlet package = Package(name: \"App\", platforms: [.macOS(\"27.3\")], dependencies: [], targets: [])\n")
    plist = "<dict>\n    <key>LSMinimumSystemVersion</key>\n    <string>27.3</string>\n</dict>\n"
    _write(root, "packaging/macos/Info.plist.in", plist)
    _write(root, "packaging/macos/DecoderService.Info.plist.in", plist)
    _write(root, "packaging/macos/FileReaderService.Info.plist.in", plist)
    _write(root, "README.md", "- **지원**: Apple Silicon(`arm64`), **macOS 27.3 이상**. `macOS 27.2` 이하는 지원하지 않습니다.\n")
    _write(root, "README.en.md", "- **Supported**: Apple Silicon (`arm64`), **macOS 27.3+**. `macOS 27.2` and earlier, and macOS 27.0–27.2, are excluded.\n")
    _write(root, "Sources/App/Feature.swift", "if #available(macOS 27.4, *) { newerAPI() }\nif #available(macOS 28, *) { newerAPI() }\n")


class PlatformBaselineTests(unittest.TestCase):
    """018 US1 / FR-001–FR-004, data-model.md §8 `PlatformBaseline`."""

    def setUp(self) -> None:
        self.verifier = load_verifier()

    def test_accepts_compliant_baseline(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            self.assertEqual(self.verifier.check_platform_baseline(root), [])

    def test_detects_another_plist_minimum(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            for version in ("26.0", "27.0", "27.3.1"):
                _write(root, "packaging/macos/DecoderService.Info.plist.in", f"<dict><key>LSMinimumSystemVersion</key>\n<string>{version}</string></dict>\n")
                errors = self.verifier.check_platform_baseline(root)
                self.assertTrue(any("DecoderService.Info.plist.in" in e and repr(version) in e for e in errors), errors)

    def test_detects_a_package_with_another_minimum(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            for platforms in ("[.macOS(.v26)]", "[.macOS(.v27)]", '[.macOS("27.2")]', '[.macOS("27.3.1")]', '[.macOS("27.3"), .iOS(.v26)]', "[]"):
                _write(root, "Package.swift", f'// swift-tools-version: 6.4\nlet package = Package(name: "App", platforms: {platforms}, targets: [])\n')
                errors = self.verifier.check_platform_baseline(root)
                self.assertTrue(any("Package.swift" in e for e in errors), (platforms, errors))

    def test_a_minimum_that_only_a_comment_names_does_not_count(self) -> None:
        right = 'platforms: [.macOS("27.3")]'
        for text in (f"// {right}\nlet package = Package(name: \"App\", platforms : [.macOS(.v26)])\n", f"// {right}\nlet package = Package(name: \"App\")\n",
                     f"/* {right} */\nlet package = Package(name: \"App\")\n", f"let package = Package(name: \"App\", {right})\npackage.platforms = [.macOS(.v26)]\n"):
            with self.subTest(text), tempfile.TemporaryDirectory() as tmp:
                root = pathlib.Path(tmp)
                _write_compliant_baseline(root)
                _write(root, "Package.swift", text)
                self.assertEqual(len(self.verifier.check_platform_baseline(root)), 1)
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            key = "<key>LSMinimumSystemVersion</key>"
            _write(root, "packaging/macos/Info.plist.in", f"<dict><!-- {key}<string>27.3</string> -->{key}<string>26.0</string></dict>")
            self.assertEqual(len(self.verifier.check_platform_baseline(root)), 1)
            _write(root, "packaging/macos/Info.plist.in", f"<dict>{key}<string>26.0</string>{key}<string>27.3</string></dict>")
            self.assertEqual(len(self.verifier.check_platform_baseline(root)), 1)
            # Other ways to write the same key, which would be the one that counts.
            for hidden in ("<key>LSMinimumSystem&#86;ersion</key>", f"<key>a</key><string><![CDATA[<!--]]></string>{key}<string>26.0</string><key>b</key><string><![CDATA[-->]]></string>"):
                _write(root, "packaging/macos/Info.plist.in", f"<dict>{hidden}<string>26.0</string>{key}<string>27.3</string></dict>")
                self.assertEqual(len(self.verifier.check_platform_baseline(root)), 1, hidden)

    def test_detects_another_minimum_in_the_check_of_the_bundle(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            script = (pathlib.Path(__file__).resolve().parents[2] / "packaging/verify/assert-macos-bundle.sh").read_text(encoding="utf-8")
            _write(root, "packaging/verify/assert-macos-bundle.sh", script)
            self.assertEqual(self.verifier.check_platform_baseline(root), [])
            for other in (script.replace('"27.3"', '"27.0"'), f'{script}\ntrue && EXPECTED_MIN_OS="26.0"\n'):
                _write(root, "packaging/verify/assert-macos-bundle.sh", other)
                self.assertEqual(len(self.verifier.check_platform_baseline(root)), 1)

    def test_accepts_a_text_that_excludes_older_versions(self) -> None:
        self.assertIsNone(self.verifier.OLD_SUPPORT_CLAIM_RE.search("macOS 27.0부터 27.2까지는 지원하지 않습니다"))
        for claim in ("macOS 27.0부터 지원합니다", "macOS 27.0부터 최신 버전까지 지원합니다", "macOS 26부터 macOS 27까지 지원", "macOS 27부터 지원합니다. 27.3까지 확인"):
            self.assertIsNotNone(self.verifier.OLD_SUPPORT_CLAIM_RE.search(claim), claim)

    def test_many_open_brackets_take_no_time(self) -> None:
        started = time.monotonic()
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            _write(root, "Sources/App/Old.swift", "@available(" * 20_000)
            _write(root, "packaging/macos/Info.plist.in", "<!--" * 40_000)
            self.assertTrue(self.verifier.check_platform_baseline(root))
        self.assertLess(time.monotonic() - started, 2)

    def test_detects_every_form_of_an_availability_guard(self) -> None:
        old = ("#unavailable(macOS 27.1)", "@available(macOS 27.1, *)", "#available(iOS 27, macOS 26, *)", "#available(\n    macOS 27.0, *)", "#available(macOS 27.3.0, *)",
               "@available(macOS, introduced: 26.0)", "@available(macOS, deprecated: 28, introduced: 26.0)", f'@available(macOS 26, *, message: "{"a" * 600}")',
               "@available(macOSApplicationExtension 27, *)", "#available(OSX 26, *)", "#available(anyAppleOS 26.1, *)")
        new = ("#unavailable(macOS 27.4)", "@available(macOS 28, *)", "@available(*, unavailable)", "case .available(let place)", "@available(macOS 27.3.1, *)")
        for text in (*old, *new):
            with self.subTest(text), tempfile.TemporaryDirectory() as tmp:
                root = pathlib.Path(tmp)
                _write_compliant_baseline(root)
                _write(root, "Sources/App/Old.swift", f"\n{text}\n")
                errors = self.verifier.check_platform_baseline(root)
                self.assertEqual(len(errors), text in old, errors)
                self.assertTrue(all("Old.swift:2 " in error for error in errors), errors)

    def test_detects_old_support_claims_in_docs(self) -> None:
        for claim in ("`macOS 15+ arm64`", "**macOS 15 Sequoia 이상**", "Native Swift release for **macOS 15 (Sequoia)+**",
                      "`macOS 26+`", "**macOS 26 이상**", "**macOS 26 or later**", "macOS 26 Tahoe 이상", "`macOS 26` or later", "`macOS 26` (`arm64`)를 최소",
                      "`macOS 27+ arm64`", "**macOS 27 이상**", "`macOS 27` or later", "macOS 27.0+", "macOS 27.2.1 이상",
                      "macOS 27 and later", "macOS 27 or newer", "`macOS 27`부터", "최소 `macOS 27`", "macOS 26부터"):
            for doc in ("README.md", "docs/CAPABILITIES.en.md", ".github/ISSUE_TEMPLATE/bug_report.yml", "packaging/release-notes.md.in"):
                with self.subTest(claim=claim, doc=doc), tempfile.TemporaryDirectory() as tmp:
                    root = pathlib.Path(tmp)
                    _write_compliant_baseline(root)
                    _write(root, doc, claim + "\n")
                    errors = self.verifier.check_platform_baseline(root)
                    self.assertTrue(any(doc in e for e in errors), errors)

    def test_detects_availability_guards_at_or_below_baseline(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            _write(root, "Sources/App/Old.swift", "if #available(macOS 15.0, *) { a() }\nguard #available(macOS 27, *) else { return }\nif #available(macOS 27.3, *) { a() }\n")
            errors = self.verifier.check_platform_baseline(root)
            self.assertEqual(sum("Old.swift" in e for e in errors), 3, errors)

    def test_detects_a_public_text_that_hides_which_macs_are_checked(self) -> None:
        """019 T163: the form for a fault asks for the Mac, and the release notes name the checked ones."""
        form, notes = ".github/ISSUE_TEMPLATE/bug_report.yml", "packaging/release-notes.md.in"
        public = "MacBook Pro, MacBook Air, MacBook Neo, Mac mini\n"
        good = {"README.md": public, "docs/FIRST_LAUNCH.en.md": public, form: f"# {public}  - type: input\n    id: mac\n    validations:\n      required: true\n  - type: input\n    id: macos\n    validations:\n      required: true\n",
                notes: "MacBook Pro 14-inch (M5), MacBook Air (M5): not checked, MacBook Neo, Mac mini (M1)\n"}
        cases = [(form, "", "", 0), (form, "id: macos", "id: os", 1), (form, "id: mac\n", "id: model\n", 1), (form, "required: true", "required: false", 2),
                 (form, "  - type", "        - iOS (arm64)\n  - type", 1), (notes, "MacBook Pro 14-inch (M5)", "Mac", 1), (notes, "MacBook Air (M5): not checked", "", 1),
                 (notes, "MacBook Neo", "", 1), (notes, "Mac mini (M1)", "", 1),
                 ("README.md", "Mac mini", "", 1), ("docs/FIRST_LAUNCH.en.md", "MacBook Neo", "", 1), (form, "MacBook Air", "", 1)]
        for name, old, new, count in cases:
            with self.subTest(old=old, new=new), tempfile.TemporaryDirectory() as tmp:
                root = pathlib.Path(tmp)
                for file, text in good.items():
                    _write(root, file, text.replace(old, new, -1 if count == 2 else 1) if file == name and old else text)
                self.assertEqual(len(self.verifier.check_target_devices(root)), count, self.verifier.check_target_devices(root))
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(len(self.verifier.check_target_devices(pathlib.Path(tmp))), 2)

    def test_the_repository_itself_names_the_checked_macs(self) -> None:
        root = pathlib.Path(__file__).resolve().parents[2]
        self.assertEqual([name for name in self.verifier.MACS_NAMED_IN if not (root / name).is_file()], [])
        self.assertEqual(self.verifier.check_target_devices(root) + self.verifier.check_platform_baseline(root), [])

    def _write_entitlements(self, root: pathlib.Path, app: str = "", helper: str = "", reader: str = "") -> None:
        for name, extra in (("ImageViewer", app), ("DecoderService", helper), ("FileReaderService", reader)):
            _write(
                root,
                f"packaging/macos/{name}.entitlements",
                '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>'
                f"<key>com.apple.security.app-sandbox</key><true/>{extra}</dict></plist>\n",
            )

    def test_detects_network_entitlements(self) -> None:
        """019 FR-019: neither the app nor the helper can reach a network."""
        for target in ("app", "helper"):
            for right in ("client", "server"):
                with tempfile.TemporaryDirectory() as tmp:
                    root = pathlib.Path(tmp)
                    self._write_entitlements(root, **{target: f"<key>com.apple.security.network.{right}</key><true/>"})
                    errors = self.verifier.check_recognition_boundary(root)
                    self.assertEqual(len(errors), 1, errors)
                    self.assertIn(f"com.apple.security.network.{right}", errors[0])

    def test_detects_missing_or_broken_entitlements(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            self._write_entitlements(root)
            (root / "packaging/macos/ImageViewer.entitlements").unlink()
            _write(root, "packaging/macos/DecoderService.entitlements", "not a plist")
            errors = self.verifier.check_recognition_boundary(root)
            self.assertEqual(len(errors), 2, errors)

    def test_detects_vision_outside_the_decoder_service(self) -> None:
        """019 FR-021: untrusted pictures are read only in the isolated helper."""
        lines = ("import Vision", "@preconcurrency import Vision", "  internal import Vision", "import struct Vision.RecognizeTextRequest", "import VisionKit", "import Foundation; import Vision")
        for line in lines:
            with tempfile.TemporaryDirectory() as tmp:
                root = pathlib.Path(tmp)
                self._write_entitlements(root)
                _write(root, "Sources/ImageViewerMacApp/App/Reader.swift", f"import AppKit\n{line}\n")
                errors = self.verifier.check_recognition_boundary(root)
                self.assertTrue(len(errors) == 1 and "Reader.swift:2" in errors[0], (line, errors))

    def test_accepts_vision_in_the_decoder_service(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            self._write_entitlements(root)
            _write(root, "Sources/ImageViewerDecoderService/ImageRecognizer.swift", "import Vision\n")
            _write(root, "Sources/ImageViewerMacApp/App/Note.swift", "// import Vision only in the helper\nimport VisionaryThing\nlet revision = 1\n")
            self.assertEqual(self.verifier.check_recognition_boundary(root), [])

    def test_detects_pictures_read_outside_the_decoder_service(self) -> None:
        """019 T193, Constitution VII: the app never parses a picture in its own process."""
        calls = ("CGImageSourceCreateWithURL(url as CFURL, nil)", "CGImageSourceCreateWithData(data, nil)", "CGImageSourceCreateIncremental(nil)",
                 "NSImage(contentsOf: url)", "NSImage(\n    data: data)", "NSImage.init(contentsOfFile: path)", "CIImage(contentsOf: url)", "NSBitmapImageRep(data: data)",
                 "CGImage(jpegDataProviderSource: p, decode: nil)", "CGImage(pngDataProviderSource: p, decode: nil)",
                 "CGAnimateImageAtURLWithBlock(url as CFURL, nil) { _, _, _ in }", "CGAnimateImageDataWithBlock(data, nil, block)",
                 "try loader.newTexture(URL: url, options: nil)", "try await loader.newTexture(data: data)", "loader.newTextures(URLs: urls, options: nil, error: nil)",
                 "NSImage(pasteboard: board)", "NSImageRep(contentsOf: url)", "NSImageRep.imageReps(withContentsOf: url)", "NSBitmapImageRep.imageReps(with: data)",
                 "CIRAWFilter(imageURL: url)", "NSImage\n    .init(contentsOf: url)", "NSImage( // from the disk\n    contentsOf: url)")
        for folder in ("ImageViewerMacApp/Rendering", "ImageViewerCore/Media"):
            for call in calls:
                with self.subTest(folder=folder, call=call), tempfile.TemporaryDirectory() as tmp:
                    root = pathlib.Path(tmp)
                    self._write_entitlements(root)
                    _write(root, f"Sources/{folder}/Player.swift", f"import AppKit\nlet picture = {call}\n")
                    errors = self.verifier.check_recognition_boundary(root)
                    self.assertTrue(len(errors) == 1 and "Player.swift:2" in errors[0], errors)

    def test_detects_a_picture_read_through_an_inferred_type(self) -> None:
        for line in ("let picture: NSImage = .init(contentsOf: url)", "let picture: CIImage? = .init(data: data)", "let picture: NSImage? = try .init(data: data)",
                     "let picture: NSImage? = try? .init(contentsOf: url)", "let picture: NSImage = try await .init(data: data)"):
            with self.subTest(line=line), tempfile.TemporaryDirectory() as tmp:
                root = pathlib.Path(tmp)
                self._write_entitlements(root)
                _write(root, "Sources/ImageViewerMacApp/App/Player.swift", f"// First\n{line}\n")
                errors = self.verifier.check_recognition_boundary(root)
                self.assertTrue(len(errors) == 1 and "Player.swift:2" in errors[0], errors)

    def test_accepts_pictures_read_in_the_decoder_service(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            self._write_entitlements(root)
            _write(root, "Sources/ImageViewerDecoderService/Decoder.swift", "let source = CGImageSourceCreateWithData(data, nil)\n")
            _write(root, "Sources/ImageViewerMacApp/App/Shown.swift", "// CGImageSourceCreateWithURL(url) only in the helper\nlet a = NSImage(cgImage: picture, size: .zero)\n"
                   "let b = NSBitmapImageRep(cgImage: picture)\nlet c = CGImageSourceSetAllowableTypes(types)\nlet d = NSImage(systemSymbolName: name, accessibilityDescription: nil)\n"
                   "let e = 1 // never NSImage(data: data) here\nlet f = loader.newTexture(cgImage: picture, options: nil)\nlet g: Data = .init(contentsOf: url)\n"
                   'let h = URL(string: "https://example.com")\n')
            self.assertEqual(self.verifier.check_recognition_boundary(root), [])

    def test_the_repository_itself_passes_the_recognition_boundary(self) -> None:
        self.assertEqual(self.verifier.check_recognition_boundary(pathlib.Path(__file__).resolve().parents[2]), [])


class DivisionOfChecksTests(unittest.TestCase):
    """019 T146 (Constitution v7.0.0): GitHub runs the governance checks on Linux and no macOS job. Each test breaks one
    rule in a copy of the real workflow."""

    AUDIT = "dependency-audit.yml"
    JOB = "    name: Governance Audit\n"

    def setUp(self) -> None:
        self.verifier = load_verifier()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name)
        self.workflows = self.root / ".github/workflows"
        shutil.copytree(pathlib.Path(__file__).resolve().parents[2] / ".github/workflows", self.workflows)

    def errors(self) -> list[str]:
        return self.verifier.check_division_of_checks(self.root)

    def errors_after(self, old: str, new: str) -> list[str]:
        path = self.workflows / self.AUDIT
        text = path.read_text(encoding="utf-8")
        self.assertIn(old, text)
        path.write_text(text.replace(old, new), encoding="utf-8")
        found = self.errors()
        path.write_text(text, encoding="utf-8")
        return found

    def errors_with(self, workflow: str, name: str = "other.yml") -> list[str]:
        """Another workflow beside the real one."""
        path = self.workflows / name
        path.write_text(workflow, encoding="utf-8")
        found = self.errors()
        path.unlink()
        return found

    def assert_error(self, errors: list[str], *words: str) -> None:
        self.assertTrue(any(all(word in error for word in words) for error in errors), (words, errors))

    def other(self, job: str = "    runs-on: ubuntu-24.04\n    steps:\n      - run: echo\n", top: str = "permissions:\n  contents: read\n") -> str:
        return f"name: Other\non:\n  pull_request:\n{top}jobs:\n  one:\n{job}"

    def test_accepts_the_workflows(self) -> None:
        self.assertEqual(self.errors(), [])

    def test_accepts_another_workflow_on_linux(self) -> None:
        self.assertEqual(self.errors_with(self.other()), [])

    def test_detects_every_other_runner(self) -> None:
        for runner in ("xcode-27", "macos-latest", "ubuntu-latest", "[self-hosted, macOS]", "${{ matrix.os }}", "\n      group: macs", "\n      - macos-15"):
            with self.subTest(runner):
                self.assert_error(self.errors_with(self.other(f"    runs-on: {runner}\n    steps:\n      - run: echo\n")), "other.yml", "ubuntu-24.04")
        self.assert_error(self.errors_after("runs-on: ubuntu-24.04", "runs-on: ubuntu-latest"), self.AUDIT, "ubuntu-24.04")

    def test_detects_a_job_of_another_file(self) -> None:
        """Such a job names no runner here, so nobody sees where it runs."""
        self.assert_error(self.errors_with(self.other("    uses: someone/else/.github/workflows/build.yml@v1\n")), "other.yml", "ubuntu-24.04")

    def test_detects_jobs_that_it_cannot_read(self) -> None:
        head = "on:\n  push:\npermissions:\n  contents: read\n"
        for jobs in ("jobs: {a: {runs-on: macos-15}}\n", 'jobs:\n  "a":\n    runs-on: macos-15\n', "jobs:\n    a:\n        runs-on: macos-15\n",
                     '"jobs":\n  a:\n    runs-on: macos-15\n', "jobs:\n  a: {runs-on: macos-15}\n"):
            with self.subTest(jobs):
                self.assert_error(self.errors_with(head + jobs), "other.yml")
                self.assert_error(self.errors_with(head + jobs, "other.yaml"), "other.yaml")

    def test_detects_swift_and_xcode(self) -> None:
        for command in ("swift build", "swift test --filter A", "xcodebuild test", "xcrun swift-format lint"):
            with self.subTest(command):
                self.assert_error(self.errors_with(self.other(f"    runs-on: ubuntu-24.04\n    steps:\n      - run: {command}\n")), "other.yml", "development Mac")

    def test_detects_every_form_that_it_does_not_know(self) -> None:
        """YAML has many spellings for the same thing. What is not written plainly is refused, so that nothing hides in it."""
        steps = "    steps:\n      - run: echo\n"
        for line in ('    "permissions": write-all\n', "    permissions : write-all\n", "    'permissions':\n      statuses: write\n", "    ? permissions\n    : write-all\n",
                     "    permissions: *all\n", "    permissions: &all\n      contents: read\n", "    <<: *all\n", '    permissions:\n      contents: "wr\\x69te"\n',
                     "    permissions: !!str write-all\n", "    name: a\u2028    permissions: write-all\n", "    name: |\n      a\n", '    name: "a\n      b"\n',
                     "    container: evil\n", "    env:\n      BASH_ENV: a\n", "    defaults:\n      run:\n        shell: true {0}\n"):
            with self.subTest(line):
                self.assert_error(self.errors_with(self.other(f"    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n{line}{steps}")), "other.yml")
        for top in ("env:\n  A: b\n", "defaults:\n  run:\n    shell: true {0}\n", '"defaults":\n  run:\n    shell: true {0}\n'):
            with self.subTest(top):
                self.assert_error(self.errors_with(self.other(top=f"permissions:\n  contents: read\n{top}")), "other.yml")
        two = "    runs-on: ubuntu-24.04\n    timeout-minutes: 5\n    timeout-minutes: 6\n    steps:\n      - run: echo\n"
        self.assert_error(self.errors_with(self.other(two)), "other.yml", "timeout-minutes")
        self.assert_error(self.errors_with(self.other("    runs-on: ubuntu-24.04\n    steps:\n      - run: echo\n        run: ls\n")), "other.yml", "run: ls")
        self.assert_error(self.errors_with(self.other(f"   needs:\n    runs-on: ubuntu-24.04\n{steps}")), "other.yml", "needs")
        for step in ('      - run: "echo # "; swift build\n', "      - run: |\n          echo\n", "      - {run: echo}\n"):
            with self.subTest(step):
                self.assert_error(self.errors_with(self.other(f"    runs-on: ubuntu-24.04\n    steps:\n{step}")), "other.yml")

    def test_detects_an_action_that_is_not_pinned(self) -> None:
        self.assert_error(self.errors_with(self.other("    runs-on: ubuntu-24.04\n    steps:\n      - Uses: evil/x@main\n")), "other.yml", "full commit")
        for action in ("evil/x@main", "actions/checkout@v7", "./.github/actions/a", "docker://alpine", "actions/checkout@3d3c42e"):
            with self.subTest(action):
                self.assert_error(self.errors_with(self.other(f"    runs-on: ubuntu-24.04\n    steps:\n      - uses: {action}\n")), "other.yml", "full commit")

    def test_a_comment_does_not_count(self) -> None:
        self.assertEqual(self.errors_with("# swift build ran here, with contents: write\n" + self.other()), [])

    def test_detects_write_access(self) -> None:
        for top in ("permissions: write-all\n", "permissions:\n  contents: write\n", "permissions:\n  contents: read\n  statuses: write\n",
                    "permissions: {contents: write}\n", "permissions:\n  contents: 'write'\n", "permissions: read-all\n", "permissions:\n  actions: read\n"):
            with self.subTest(top):
                self.assert_error(self.errors_with(self.other(top=top)), "other.yml", "write access")
        in_job = "    runs-on: ubuntu-24.04\n    permissions:\n      contents: write\n    steps:\n      - run: echo\n"
        self.assert_error(self.errors_with(self.other(in_job)), "other.yml", "write access")

    def test_detects_missing_permissions(self) -> None:
        """Without them the setting of the repository decides, and it can allow writing."""
        self.assert_error(self.errors_with(self.other(top="")), "other.yml", "permissions")

    def test_detects_a_trigger_that_gives_a_foreign_change_the_rights_of_the_project(self) -> None:
        for trigger in ("pull_request_target", "workflow_run", "issue_comment", "issues", "discussion_comment", "repository_dispatch"):
            self.assert_error(self.errors_with(self.other().replace("pull_request", trigger)), "other.yml", trigger)
        for form in ("on: issue_comment\n", "on: [push, issue_comment]\n", "on:\n  - issue_comment\n", 'on:\n  "pull_request\\x5ftarget":\n'):
            with self.subTest(form):
                self.assert_error(self.errors_with(self.other().replace("on:\n  pull_request:\n", form)), "other.yml")

    def test_detects_a_missing_workflow(self) -> None:
        (self.workflows / self.AUDIT).unlink()
        self.assert_error(self.errors(), self.AUDIT, "missing")

    def test_detects_a_required_name_that_is_gone(self) -> None:
        """The ruleset of `main` waits forever for a check that nothing reports."""
        for new in ("    name: Audit\n", "    # name: Governance Audit\n"):
            self.assert_error(self.errors_after(self.JOB, new), self.AUDIT, "Governance Audit")

    def test_detects_a_required_job_that_can_be_skipped(self) -> None:
        """GitHub counts a skipped job as passed, and a failure that is ignored as well."""
        for line in ("    if: github.event_name == 'push'\n", "    needs: other\n", "    continue-on-error: true\n", '    "if": false\n', "    if : false\n",
                     '    timeout-minutes: 5\n    "continue-on-error": true\n', "    defaults:\n      run:\n        shell: true {0}\n"):
            with self.subTest(line):
                self.assert_error(self.errors_after(self.JOB, self.JOB + line), self.AUDIT)
        for line in ("        if: false\n", "        continue-on-error: true\n", "        shell: true {0}\n", "        env:\n          BASH_ENV: a\n", "        working-directory: a\n"):
            with self.subTest(line):
                step = "      - name: Verify repository governance\n"
                self.assert_error(self.errors_after(step, step + line), self.AUDIT, "Governance Audit")

    def test_an_empty_line_or_a_comment_ends_nothing(self) -> None:
        step = "      - name: Verify repository governance\n"
        for line in ("\n", "# c\n", "  # c\n", "    # c\n"):
            with self.subTest(line):
                self.assertEqual(self.errors_after(step, line + step), [])
                self.assert_error(self.errors_after(step, line + step + "        if: false\n"), self.AUDIT, "'if'")
                self.assert_error(self.errors_with(self.other(f"    runs-on: ubuntu-24.04\n{line}    permissions: write-all\n    steps:\n      - run: echo\n")),
                                  "other.yml", "write access")

    def test_detects_a_command_that_is_gone(self) -> None:
        for command in ("python3 -m unittest discover -s packaging/verify -p 'test_*.py' -v", "python3 packaging/verify/verify-repo-governance.py"):
            with self.subTest(command):
                self.assert_error(self.errors_after(command, "echo"), self.AUDIT, "does not run")
                self.assert_error(self.errors_after(command, command + " || true"), self.AUDIT, "does not run")

    def test_detects_a_command_that_goes_on_in_the_next_line(self) -> None:
        """In YAML a plain value goes on in every deeper line, also when that looks like an entry of a list."""
        for command in self.verifier.AUDIT_COMMANDS:
            for more in ("          - ok || true\n", "          - ok || true # c\n", "\n          - ok || true\n", "          ok: true\n"):
                with self.subTest(command=command, more=more):
                    self.assert_error(self.errors_after(f"run: {command}\n", f"run: {command}\n{more}"), self.AUDIT, "only")
        for job in ("    name: One\n      - two\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo\n",
                    "    runs-on: ubuntu-24.04\n    steps:\n      - run: echo\n          - a\n",
                    "    runs-on: ubuntu-24.04\n    needs:\n      - one\n        - two\n    steps:\n      - run: echo\n"):
            with self.subTest(job):
                self.assert_error(self.errors_with(self.other(job)), "other.yml", "cannot be read")

    def test_the_steps_of_the_required_job_are_exactly_these(self) -> None:
        for old, new in (("actions/checkout@", "actions/checkout/sub@"), ("      - name: Run the tests of the checks\n        run", "      - run"),
                         ("        run: python3 -m", "        run: exec python3 -m")):
            with self.subTest(new):
                self.assert_error(self.errors_after(old, new), self.AUDIT, "only")
        self.assertEqual(self.errors_after("@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1", f"@{'a' * 40} # v8.0.0"), [])

    def test_detects_a_second_job_with_the_required_name(self) -> None:
        """The ruleset knows only the name, and one of the two could do nothing."""
        for name in ("Governance Audit", "'Governance Audit'", '"Governance Audit"', "governance audit", "${{ 'Governance Audit' }}"):
            with self.subTest(name):
                job = f"    name: {name}\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo\n"
                self.assert_error(self.errors_with(self.other(job)), "other.yml", "name")
                self.assert_error(self.errors_after("jobs:\n", f"jobs:\n  one:\n{job}"), self.AUDIT, "name")
                self.assert_error(self.errors_after("        run: python3 packaging/verify/verify-repo-governance.py\n",
                                                    f"        run: python3 packaging/verify/verify-repo-governance.py\n  one:\n{job}"), self.AUDIT, "name")

    def test_detects_a_list_with_an_open_apostrophe(self) -> None:
        """YAML then takes the next lines for a part of the text, and this check reads them as keys."""
        text = "name: Other\non:\n  push:\n    branches: ['x]\npermissions: {}\nname: b']\njobs:\n  one:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo\n"
        self.assert_error(self.errors_with(text), "other.yml", "['x]", "no quotes in a list")

    def test_detects_an_invisible_character(self) -> None:
        """Some of them end a comment in YAML, and what follows is read as keys."""
        for sign in "\r\t\v\f\0\x1c\x1d\x1e\x7f\x85\xa0\xad\u200b\u2028\u2029\u202e\ufeff":
            for line in (f"  # a{sign}    permissions: write-all\n", f"{sign}\n", f"# {sign}\n"):
                with self.subTest(line=ascii(line)):
                    self.assert_error(self.errors_after("jobs:\n", f"jobs:\n{line}"), self.AUDIT, "cannot be read")
        self.assertEqual(self.errors_after("jobs:\n", "jobs:\n  # \ud55c\uad6d\uc5b4, \u201cquotes\u201d \u2014 and more\n"), [])

    def test_detects_a_required_job_in_a_comment(self) -> None:
        """The whole job stands in one comment, and YAML reads another one that checks nothing."""
        path = self.workflows / self.AUDIT
        head, job = path.read_text(encoding="utf-8").split("jobs:\n")
        for sign in "\r\x85\u2028\u2029":
            with self.subTest(sign=ascii(sign)):
                hidden = job.replace('"', "'").replace("\n", sign)
                path.write_text(f"{head}jobs:\n  audit:\n    name: Governance Audit\n    runs-on: ubuntu-24.04\n    # {sign}    permissions: write-all\n"
                                f'    steps:\n      - run: echo\n        # {sign}        "name": "x{sign}{hidden}{sign}    timeout-minutes: 5"\n', encoding="utf-8")
                self.assert_error(self.errors(), self.AUDIT, "cannot be read")

    def test_detects_a_workflow_with_another_ending(self) -> None:
        for name in ("other.YML", "other.Yaml"):
            with self.subTest(name):
                self.assert_error(self.errors_with(self.other(), name), name, ".yml")

    def test_says_what_to_write_in_place_of_several_lines(self) -> None:
        self.assert_error(self.errors_with(self.other("    runs-on: ubuntu-24.04\n    steps:\n      - run: |\n          echo\n")), "other.yml", "one command", "script")

    def test_detects_a_step_that_could_change_the_checks(self) -> None:
        step = "      - name: Verify repository governance\n"
        for more in ("      - run: echo > packaging/verify/verify-repo-governance.py\n", f"      - uses: someone/else@{'a' * 40}\n"):
            with self.subTest(more):
                self.assert_error(self.errors_after(step, more + step), self.AUDIT, "only")

    def test_detects_a_trigger_that_is_gone_or_limited(self) -> None:
        pull, push = "  pull_request:\n    branches: [ main ]\n", "  push:\n    branches: [ main ]\n"
        for old, new in ((pull, ""), (push, ""), (pull, pull + "    paths: [ Sources/** ]\n"), (push, push + "    paths-ignore: [ docs/** ]\n"),
                         (pull, pull + "    types: [ labeled ]\n"), (pull, "  pull_request:\n    branches: [ release ]\n")):
            with self.subTest(old=old, new=new):
                self.assert_error(self.errors_after(old, new), self.AUDIT)

    def test_detects_a_push_that_checks_a_commit_twice(self) -> None:
        for new in ("  push:\n", "  push:\n    branches: [ main, '[0-9][0-9][0-9]-*' ]\n"):
            self.assert_error(self.errors_after("  push:\n    branches: [ main ]\n", new), self.AUDIT, "twice")


class PrivateFoldersTests(unittest.TestCase):
    """The specifications and the settings of the agents have a history of their own and are not published."""

    def setUp(self) -> None:
        self.verifier = load_verifier()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name)
        _write(self.root, ".gitignore", "".join(f"{name}/\n" for name in self.verifier.PRIVATE_FOLDERS))
        _write(self.root, "README.md", "a\n")

    def git(self, *arguments: str) -> None:
        subprocess.run(["git", *arguments], cwd=self.root, check=True, capture_output=True)

    def test_ignored_folders_on_the_disk_pass(self) -> None:
        self.git("init", "-q")
        _write(self.root, "specs/019-a/spec.md", "a\n")
        self.git("add", ".")
        self.assertEqual(self.verifier.check_private_folders(self.root), [])

    def test_a_tracked_file_is_an_error_in_every_folder(self) -> None:
        self.git("init", "-q")
        for name in self.verifier.PRIVATE_FOLDERS:
            _write(self.root, f"{name}/한 글.md", "a\n")
            self.git("add", "-f", f"{name}/한 글.md")
        errors = self.verifier.check_private_folders(self.root)
        self.assertEqual(len(errors), len(self.verifier.PRIVATE_FOLDERS), errors)
        for name, error in zip(self.verifier.PRIVATE_FOLDERS, errors):
            self.assertIn(f"{name}/", error)

    def test_a_copy_without_git_has_only_what_was_committed(self) -> None:
        self.assertEqual(self.verifier.check_private_folders(self.root), [])
        _write(self.root, ".specify/memory/constitution.md", "a\n")
        self.assertEqual(len(self.verifier.check_private_folders(self.root)), 1)

    def test_every_folder_has_to_be_ignored(self) -> None:
        self.git("init", "-q")
        _write(self.root, ".gitignore", ".agents/\n.claude/\n.specify/\n# specs/\n")
        errors = self.verifier.check_private_folders(self.root)
        self.assertTrue(any("specs/" in e for e in errors), errors)
        self.assertTrue(any(".meta.git/" in e for e in errors), errors)

    def test_gitignore_negation_is_rejected(self) -> None:
        self.git("init", "-q")
        base = "".join(f"{name}/\n" for name in self.verifier.PRIVATE_FOLDERS)
        _write(self.root, ".gitignore", base + "!.agents/\n!specs/foo.md\n")
        errors = self.verifier.check_private_folders(self.root)
        self.assertTrue(any("!.agents/" in e for e in errors), errors)
        self.assertTrue(any("!specs/foo.md" in e for e in errors), errors)

    def test_missing_gitignore_fails(self) -> None:
        self.git("init", "-q")
        (self.root / ".gitignore").unlink()
        errors = self.verifier.check_private_folders(self.root)
        for name in self.verifier.PRIVATE_FOLDERS:
            self.assertTrue(any(f"{name}/" in e for e in errors), errors)

    def test_case_variant_and_nested_tracked_paths_are_rejected(self) -> None:
        self.git("init", "-q")
        _write(self.root, "Specs/leak.md", "a\n")
        _write(self.root, "sub/.agents/secret.md", "a\n")
        self.git("add", "-f", "Specs/leak.md", "sub/.agents/secret.md")
        errors = self.verifier.check_private_folders(self.root)
        self.assertTrue(any("Specs/" in e for e in errors), errors)
        self.assertTrue(any(".agents/" in e for e in errors), errors)

    def test_dangling_symlink_without_git_fails(self) -> None:
        (self.root / ".agents").symlink_to(self.root / "nonexistent-target")
        errors = self.verifier.check_private_folders(self.root)
        self.assertEqual(len(errors), 1, errors)
        self.assertIn(".agents/", errors[0])

    def test_git_ls_files_failure_fails_closed(self) -> None:
        (self.root / ".git").mkdir()
        with self.assertRaises(subprocess.CalledProcessError):
            self.verifier.check_private_folders(self.root)


class TestsOfTheChecksTests(unittest.TestCase):
    """019 T146: `test_*.py` runs on Linux too, so what needs macOS or Xcode belongs in `mac_test_*.py`."""

    def errors(self, text: str, name: str = "test_a.py") -> list[str]:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write(root, f"packaging/verify/{name}", text)
            return load_verifier().check_tests_of_the_checks(root)

    def test_the_repository_itself_passes(self) -> None:
        self.assertEqual(load_verifier().check_tests_of_the_checks(pathlib.Path(__file__).resolve().parents[2]), [])

    def test_detects_a_tool_of_macos(self) -> None:
        for call in ("subprocess.run(['codesign', '-v'])", "subprocess.check_output(['/usr/libexec/PlistBuddy', '-c'])", "subprocess.Popen(['lipo'])",
                     "subprocess.run('launchctl list', shell=True)", "os.system('swift --version')", "run(['xcrun', 'swift-format'])",
                     "subprocess.run(args=['sw_vers'])", "self.call('hdiutil', 'attach')"):
            with self.subTest(call):
                errors = self.errors(f"import os, subprocess\n{call}\n")
                self.assertTrue(len(errors) == 1 and "test_a.py:2" in errors[0] and "mac_test_" in errors[0], errors)

    def test_accepts_the_name_of_a_tool_elsewhere(self) -> None:
        """A stand-in for `swift` that a test writes itself runs everywhere."""
        text = "(folder / 'swift').write_text('#!/bin/sh')\nself.assertIn('codesign', text)\nsubprocess.run(['git', 'log', 'swift'])\n"
        self.assertEqual(self.errors(text), [])

    def test_accepts_the_tools_in_a_test_for_the_mac(self) -> None:
        self.assertEqual(self.errors("subprocess.run(['codesign'])\n", "mac_test_a.py"), [])

    def test_detects_a_test_that_skips_itself(self) -> None:
        for name in ("test_a.py", "mac_test_a.py"):
            for text in ("from unittest import skip as later\n@later('x')\ndef a(): pass\n", "@unittest.expectedFailure\ndef a(): pass\n",
                         "@unittest.skipUnless(sys.platform == 'darwin', '')\ndef a(): pass\n", "def a(self):\n    self.skipTest('x')\n", "raise unittest.SkipTest('x')\n"):
                with self.subTest(name=name, text=text):
                    errors = self.errors(text, name)
                    self.assertTrue(errors and "skip" in errors[0], errors)


class CommandTests(unittest.TestCase):
    """019 T153: the ruleset of `main` requires this command, so it has to end with an error."""

    def test_every_check_counts(self) -> None:
        verifier = load_verifier()
        names = [name for name in dir(verifier) if name.startswith("check_")]
        self.assertGreater(len(names), 8)
        with contextlib.ExitStack() as stack:
            for name in names:
                stack.enter_context(mock.patch.object(verifier, name, return_value=[name]))
            self.assertEqual(sorted(verifier.run_all(pathlib.Path())), names)

    def test_the_command_ends_with_an_error_when_a_rule_is_broken(self) -> None:
        repository = pathlib.Path(__file__).resolve().parents[2]
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            for name in subprocess.run(["git", "ls-files", "-z"], cwd=repository, check=True, capture_output=True, text=True).stdout.split("\0"):
                if name and (repository / name).is_file():
                    (root / name).parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy(repository / name, root / name)

            def command() -> subprocess.CompletedProcess:
                return subprocess.run([sys.executable, str(root / "packaging/verify/verify-repo-governance.py")], capture_output=True, text=True)

            whole = command()
            self.assertEqual(whole.returncode, 0, whole.stderr)
            workflow = root / ".github/workflows/dependency-audit.yml"
            workflow.write_text(workflow.read_text(encoding="utf-8").replace("ubuntu-24.04", "macos-latest"), encoding="utf-8")
            _write(root, "packaging/verify/test_b.py", "import unittest\n@unittest.skip('x')\ndef a(): pass\n")
            broken = command()
            self.assertEqual(broken.returncode, 1)
            self.assertIn("macos-latest", broken.stderr)
            self.assertIn("test_b.py:2 can skip itself", broken.stderr)


class FileReaderBoundaryTests(unittest.TestCase):
    """027 T060: FileReaderService.xpc and DiskReading.swift stay strictly read-only with app-sandbox alone."""

    def setUp(self) -> None:
        self.verifier = load_verifier()

    def test_refuses_write_move_delete_and_extra_entitlements(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write(
                root,
                "packaging/macos/FileReaderService.entitlements",
                '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
                '<key>com.apple.security.app-sandbox</key><true/>'
                '<key>com.apple.security.files.user-selected.read-write</key><true/>'
                '</dict></plist>',
            )
            _write(root, "Sources/ImageViewerFileReaderService/main.swift", 'try Data().write(to: url)\n')
            _write(root, "Sources/ImageViewerCore/IPC/DiskReading.swift", 'try FileManager.default.removeItem(at: url)\n')
            errors = self.verifier.check_file_reader_boundary(root)
            joined = "\n".join(errors)
            self.assertIn("FileReaderService.entitlements", joined)
            self.assertIn("Sources/ImageViewerFileReaderService/main.swift", joined)
            self.assertIn("Sources/ImageViewerCore/IPC/DiskReading.swift", joined)

    def test_accepts_sandbox_only_and_read_only_code(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write(
                root,
                "packaging/macos/FileReaderService.entitlements",
                '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
                '<key>com.apple.security.app-sandbox</key><true/>'
                '</dict></plist>',
            )
            _write(root, "Sources/ImageViewerFileReaderService/main.swift", 'let fd = Darwin.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)\n')
            _write(root, "Sources/ImageViewerCore/IPC/DiskReading.swift", 'let x = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)\n')
            self.assertEqual(self.verifier.check_file_reader_boundary(root), [])

    def test_plist_baselines_include_file_reader_service(self) -> None:
        self.assertIn("packaging/macos/FileReaderService.Info.plist.in", self.verifier.BASELINE_PLIST_TEMPLATES)


if __name__ == "__main__":
    unittest.main()
