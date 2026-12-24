"""Tests for packaging/verify/verify-repo-governance.py (US1 / SC-001, SC-002, SC-006, SC-007)."""

from __future__ import annotations

import importlib.util
import pathlib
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
    """A minimal repo that satisfies the macOS 26 platform baseline (018 US1, contract C10)."""
    _write(root, "Package.swift", "// swift-tools-version: 6.2\nlet package = Package(name: \"App\", platforms: [.macOS(.v26)], dependencies: [], targets: [])\n")
    plist = "<dict>\n    <key>LSMinimumSystemVersion</key>\n    <string>26.0</string>\n</dict>\n"
    _write(root, "packaging/macos/Info.plist.in", plist)
    _write(root, "packaging/macos/DecoderService.Info.plist.in", plist)
    _write(root, ".github/workflows/ci.yml", "jobs:\n  build:\n    strategy:\n      matrix:\n        os: [macos-26]\n")
    _write(root, "README.md", "- **지원**: Apple Silicon(`arm64`), **macOS 26 이상**. `macOS 15 Sequoia` 이하는 지원하지 않습니다.\n")
    _write(root, "README.en.md", "- **Supported**: Apple Silicon (`arm64`), **macOS 26+**. `macOS 15 Sequoia` and earlier are excluded.\n")
    _write(root, "Sources/App/Feature.swift", "if #available(macOS 27, *) { newerAPI() }\n")


class PlatformBaselineTests(unittest.TestCase):
    """018 US1 / FR-001–FR-004, data-model.md §8 `PlatformBaseline`."""

    def setUp(self) -> None:
        self.verifier = load_verifier()

    def test_accepts_compliant_macos26_baseline(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            self.assertEqual(self.verifier.check_platform_baseline(root), [])

    def test_detects_macos15_runner_in_workflows(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            _write(root, ".github/workflows/release.yml", "jobs:\n  build:\n    runs-on: macos-15\n")
            errors = self.verifier.check_platform_baseline(root)
            self.assertTrue(any("release.yml" in e and "macos-15" in e for e in errors), errors)

    def test_detects_plist_minimum_not_26(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            _write(root, "packaging/macos/DecoderService.Info.plist.in", "<key>LSMinimumSystemVersion</key>\n<string>15.0</string>\n")
            errors = self.verifier.check_platform_baseline(root)
            self.assertTrue(any("DecoderService.Info.plist.in" in e for e in errors), errors)

    def test_detects_package_without_macos26_platform(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            _write(root, "Package.swift", "// swift-tools-version: 6.0\nlet package = Package(name: \"App\", platforms: [.macOS(.v15)], targets: [])\n")
            errors = self.verifier.check_platform_baseline(root)
            self.assertTrue(any("Package.swift" in e for e in errors), errors)

    def test_detects_macos15_support_claims_in_docs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            _write(root, "README.md", "`macOS 15+ arm64` · **macOS 15 Sequoia 이상**\n")
            _write(root, "docs/CAPABILITIES.en.md", "Native Swift release for **macOS 15 (Sequoia)+**\n")
            errors = self.verifier.check_platform_baseline(root)
            self.assertTrue(any("README.md" in e for e in errors), errors)
            self.assertTrue(any("CAPABILITIES.en.md" in e for e in errors), errors)

    def test_detects_release_workflow_without_tag_version(self) -> None:
        """research R5: the bundle version must come from the tag, not the script default."""
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            _write_compliant_baseline(root)
            _write(root, ".github/workflows/release.yml", "jobs:\n  build-macos:\n    runs-on: macos-26\n    steps:\n      - run: packaging/macos/package-macos.sh\n")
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
            _write(root, "Sources/App/Old.swift", "if #available(macOS 15.0, *) { a() }\nguard #available(macOS 26, *) else { return }\n")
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


if __name__ == "__main__":
    unittest.main()
