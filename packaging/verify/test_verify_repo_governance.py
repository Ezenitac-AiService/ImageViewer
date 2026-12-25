"""Tests for packaging/verify/verify-repo-governance.py (US1 / SC-001, SC-002, SC-006, SC-007)."""

from __future__ import annotations

import importlib.util
import pathlib
import shutil
import tempfile
import unittest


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
    """A minimal repo that satisfies the macOS 27 platform baseline (018 US1 contract C10, 019 T131)."""
    _write(root, "Package.swift", "// swift-tools-version: 6.4\nlet package = Package(name: \"App\", platforms: [.macOS(.v27)], dependencies: [], targets: [])\n")
    plist = "<dict>\n    <key>LSMinimumSystemVersion</key>\n    <string>27.0</string>\n</dict>\n"
    _write(root, "packaging/macos/Info.plist.in", plist)
    _write(root, "packaging/macos/DecoderService.Info.plist.in", plist)
    _write(root, ".github/workflows/ci.yml", "jobs:\n  build:\n    name: Build\n    runs-on: xcode-27\n")
    _write(root, "README.md", "- **지원**: Apple Silicon(`arm64`), **macOS 27 이상**. `macOS 26 Tahoe` 이하는 지원하지 않습니다.\n")
    _write(root, "README.en.md", "- **Supported**: Apple Silicon (`arm64`), **macOS 27+**. `macOS 26 Tahoe` and earlier are excluded.\n")
    _write(root, "Sources/App/Feature.swift", "if #available(macOS 28, *) { newerAPI() }\n")


class PlatformBaselineTests(unittest.TestCase):
    """018 US1 / FR-001–FR-004, data-model.md §8 `PlatformBaseline`."""

    def setUp(self) -> None:
        self.verifier = load_verifier()

    def test_accepts_compliant_macos27_baseline(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            self.assertEqual(self.verifier.check_platform_baseline(root), [])

    def test_detects_other_runners_in_workflows(self) -> None:
        """Only `xcode-27` runs on macOS 27; GitHub has no runner named `macos-27` (019 R17)."""
        for job in ("runs-on: macos-15", "runs-on: macos-26", "runs-on: macos-latest", "runs-on: macos-27", "runs-on: [self-hosted, macOS]",
                    "strategy:\n      matrix:\n        os: [macos-26]\n    runs-on: ${{ matrix.os }}"):
            with self.subTest(job), tempfile.TemporaryDirectory() as tmp:
                root = pathlib.Path(tmp)
                _write_compliant_baseline(root)
                _write(root, ".github/workflows/release.yml", f"jobs:\n  build:\n    {job}\n")
                errors = self.verifier.check_platform_baseline(root)
                self.assertTrue(any("release.yml" in e and "xcode-27" in e for e in errors), errors)

    def test_detects_plist_minimum_not_27(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            _write(root, "packaging/macos/DecoderService.Info.plist.in", "<key>LSMinimumSystemVersion</key>\n<string>26.0</string>\n")
            errors = self.verifier.check_platform_baseline(root)
            self.assertTrue(any("DecoderService.Info.plist.in" in e for e in errors), errors)

    def test_detects_package_without_macos27_platform(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            _write(root, "Package.swift", "// swift-tools-version: 6.2\nlet package = Package(name: \"App\", platforms: [.macOS(.v26)], targets: [])\n")
            errors = self.verifier.check_platform_baseline(root)
            self.assertTrue(any("Package.swift" in e for e in errors), errors)

    def test_detects_old_support_claims_in_docs(self) -> None:
        for claim in ("`macOS 15+ arm64`", "**macOS 15 Sequoia 이상**", "Native Swift release for **macOS 15 (Sequoia)+**",
                      "`macOS 26+`", "**macOS 26 이상**", "**macOS 26 or later**", "macOS 26 Tahoe 이상", "`macOS 26` or later", "`macOS 26` (`arm64`)를 최소"):
            for doc in ("README.md", "docs/CAPABILITIES.en.md", ".github/ISSUE_TEMPLATE/bug_report.yml", "packaging/release-notes.md.in"):
                with self.subTest(claim=claim, doc=doc), tempfile.TemporaryDirectory() as tmp:
                    root = pathlib.Path(tmp)
                    _write_compliant_baseline(root)
                    _write(root, doc, claim + "\n")
                    errors = self.verifier.check_platform_baseline(root)
                    self.assertTrue(any(doc in e for e in errors), errors)

    def test_detects_release_workflow_without_tag_version(self) -> None:
        """research R5: the bundle version must come from the tag, not the script default."""
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            _write(root, ".github/workflows/release.yml", "jobs:\n  build-macos:\n    runs-on: xcode-27\n    steps:\n      - run: packaging/macos/package-macos.sh\n")
            errors = self.verifier.check_release_version(root)
            self.assertTrue(any("IMAGEVIEWER_VERSION" in e for e in errors), errors)

    def test_accepts_release_workflow_with_tag_version(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write(root, ".github/workflows/release.yml", '      - run: IMAGEVIEWER_VERSION="${TAG#v}" packaging/macos/package-macos.sh\n')
            self.assertEqual(self.verifier.check_release_version(root), [])

    def test_detects_availability_guards_at_or_below_baseline(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            _write(root, "Sources/App/Old.swift", "if #available(macOS 15.0, *) { a() }\nguard #available(macOS 27, *) else { return }\n")
            errors = self.verifier.check_platform_baseline(root)
            self.assertEqual(sum("Old.swift" in e for e in errors), 2, errors)

    def _write_entitlements(self, root: pathlib.Path, app: str = "", helper: str = "") -> None:
        for name, extra in (("ImageViewer", app), ("DecoderService", helper)):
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

    def test_the_repository_itself_passes_the_recognition_boundary(self) -> None:
        self.assertEqual(self.verifier.check_recognition_boundary(pathlib.Path(__file__).resolve().parents[2]), [])


class DivisionOfChecksTests(unittest.TestCase):
    """019 T124: which checks GitHub runs, and when. Each test breaks one rule in a copy of the real workflows."""

    CI, AUDIT, RELEASE = "ci.yml", "dependency-audit.yml", "release.yml"

    def setUp(self) -> None:
        self.verifier = load_verifier()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name)
        self.workflows = self.root / ".github/workflows"
        shutil.copytree(pathlib.Path(__file__).resolve().parents[2] / ".github/workflows", self.workflows)

    def errors_after(self, name: str, old: str, new: str) -> list[str]:
        path = self.workflows / name
        text = path.read_text(encoding="utf-8")
        self.assertIn(old, text)
        path.write_text(text.replace(old, new), encoding="utf-8")
        return self.verifier.check_division_of_checks(self.root)

    def assert_error(self, errors: list[str], *words: str) -> None:
        self.assertTrue(any(all(word in error for word in words) for error in errors), errors)

    def test_accepts_the_workflows(self) -> None:
        self.assertEqual(self.verifier.check_division_of_checks(self.root), [])

    def test_detects_a_missing_workflow(self) -> None:
        (self.workflows / self.CI).unlink()
        self.assert_error(self.verifier.check_division_of_checks(self.root), self.CI, "missing")

    def test_detects_a_required_name_that_is_gone(self) -> None:
        """The ruleset of `main` waits forever for a check that nothing reports."""
        self.assert_error(self.errors_after(self.CI, "name: Build, Test & Package", "name: Build & Test"), self.CI, "Build, Test & Package")
        self.assert_error(self.errors_after(self.AUDIT, "name: Governance Audit", "name: Audit"), self.AUDIT, "Governance Audit")

    def test_a_name_in_a_comment_does_not_count(self) -> None:
        self.assert_error(self.errors_after(self.CI, "name: Build, Test & Package", "# name: Build, Test & Package"), "Build, Test & Package")

    def test_detects_a_required_job_that_can_be_skipped(self) -> None:
        """GitHub counts a skipped job as passed."""
        errors = self.errors_after(self.AUDIT, "    runs-on: xcode-27", "    if: github.event_name == 'push'\n    runs-on: xcode-27")
        self.assert_error(errors, self.AUDIT, "skipped")

    def test_detects_a_missing_sanitizer_on_main(self) -> None:
        self.assert_error(self.errors_after(self.CI, "[thread, address]", "[thread]"), self.CI, "address")

    def test_detects_sanitizers_that_do_not_run_on_main(self) -> None:
        self.assert_error(self.errors_after(self.CI, "if: github.event_name == 'push'", "if: github.event_name == 'schedule'"), self.CI, "thread")

    def test_detects_a_missing_sanitizer_before_a_release(self) -> None:
        self.assert_error(self.errors_after(self.RELEASE, "[thread, address]", "[address]"), self.RELEASE, "thread")

    def test_detects_a_release_that_does_not_wait_for_the_sanitizers(self) -> None:
        self.assert_error(self.errors_after(self.RELEASE, "needs: [verify-macos, governance, sanitizers]", "needs: [verify-macos, governance]"), self.RELEASE, "thread")

    def test_detects_a_release_that_ignores_a_failure(self) -> None:
        errors = self.errors_after(self.RELEASE, "    needs: [verify-macos, governance, sanitizers]", "    needs: [verify-macos, governance, sanitizers]\n    if: always()")
        self.assert_error(errors, self.RELEASE, "publish-draft")

    def test_detects_a_trigger_that_checks_a_commit_twice(self) -> None:
        for name in (self.CI, self.AUDIT):
            errors = self.errors_after(name, "  push:\n    branches: [ main ]", "  push:\n    branches: [ main, '[0-9][0-9][0-9]-*' ]")
            self.assert_error(errors, name, "twice")

    def test_detects_a_push_trigger_for_every_branch(self) -> None:
        self.assert_error(self.errors_after(self.CI, "  push:\n    branches: [ main ]", "  push:"), self.CI, "twice")

    def test_detects_a_check_on_main_that_a_later_push_cancels(self) -> None:
        errors = self.errors_after(self.CI, "cancel-in-progress: ${{ github.event_name == 'pull_request' }}", "cancel-in-progress: true")
        self.assert_error(errors, self.CI, "cancel")

    def test_detects_commits_on_main_that_share_a_group(self) -> None:
        """GitHub keeps one waiting run in a group and cancels the others, also without `cancel-in-progress`."""
        self.assert_error(self.errors_after(self.CI, "github.event.pull_request.number || github.sha", "github.ref"), self.CI, "group")

    def test_detects_a_release_job_without_the_commit_of_the_tag(self) -> None:
        path = self.workflows / self.RELEASE
        ref = "ref: refs/tags/${{ github.event.inputs.tag || github.ref_name }}"
        parts = path.read_text(encoding="utf-8").split(ref)
        self.assertEqual(len(parts), 6)  # Five jobs check out the project.
        for gone in range(1, len(parts)):
            path.write_text(ref.join(parts[:gone]) + "fetch-depth: 1" + ref.join(parts[gone:]), encoding="utf-8")
            self.assertEqual(sum("tag" in error for error in self.verifier.check_division_of_checks(self.root)), 1)

    def test_detects_timing_tests_on_github(self) -> None:
        for name in (self.CI, self.RELEASE):
            self.assert_error(self.errors_after(name, " --skip PerfTests", ""), name, "timing")

    def test_detects_a_test_step_that_leaves_out_other_tests(self) -> None:
        """019 T135 (Constitution v6.1.0): timing and the real text recognition, and nothing else."""
        skips = "--skip PerfTests --skip AccurateImageRecognizerTests"
        for name in (self.CI, self.RELEASE):
            for other in ("--skip PerfTests", skips + " --skip SorterTests", "--skip PerfTests --skip ImageRecognizerTests",
                          skips + " --filter CoreTests", skips + " --skip=SorterTests"):
                with self.subTest(name=name, other=other):
                    self.setUp()
                    self.assert_error(self.errors_after(name, skips, other), name, "leave out")

    def suite_errors(self, old: str, new: str) -> list[str]:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            relative = "Tests/ImageViewerMacAppTests/AccurateImageRecognizerTests.swift"
            text = (pathlib.Path(__file__).resolve().parents[2] / relative).read_text(encoding="utf-8")
            self.assertIn(old, text)
            _write(root, relative, text.replace(old, new, 1))
            return self.verifier.check_tests_left_out(root)

    def test_accepts_the_eight_tests_of_the_real_recognition(self) -> None:
        self.assertEqual(self.suite_errors("func headline()", "func headline()"), [])

    def test_detects_another_test_in_the_suite_that_github_leaves_out(self) -> None:
        self.assert_error(self.suite_errors("func headline()", "func another() {}\n\n    @Test func headline()"), "another")

    def test_detects_a_test_that_is_gone_from_the_suite(self) -> None:
        self.assert_error(self.suite_errors("func headline()", "func title()"), "headline")

    def test_detects_another_suite_with_the_name_that_github_leaves_out(self) -> None:
        self.assert_error(self.suite_errors("struct AccurateImageRecognizerTests", "struct MoreAccurateImageRecognizerTests {}\nstruct AccurateImageRecognizerTests"), "suite")


if __name__ == "__main__":
    unittest.main()
