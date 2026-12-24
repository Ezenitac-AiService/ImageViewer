#!/usr/bin/env python3
"""Repository governance verifier for macOS-native ImageViewer (Constitution v4.1.0).

Checks:
- SC-001: Zero retired Rust/Linux/Android/Intel paths on main.
- SC-002: Zero stale claims of active Linux/Android/Intel/Rust support in current root docs
  (excluding historical CHANGELOG*, NOTICE*, and archived specs/001-*..006-*).
- SC-006: Synchronized Korean/English root doc pairs with bidirectional links and ko/en string parity.
- SC-007: Zero external Swift package dependencies in Package.swift / Package.resolved.
- 018 US1 (Constitution v5.0.0): macOS 26+ platform baseline. No `macos-15` runners in workflows,
  `LSMinimumSystemVersion` 26.0 in both plist templates, `.macOS(.v26)` in Package.swift, no
  macOS 15 support claims in current docs, and no `#available` guard at or below the baseline.
- 019 FR-019, FR-021: no network entitlement for the app or the helper, and `Vision` only in the isolated helper.
"""

from __future__ import annotations

import pathlib
import plistlib
import re
import sys

RETIRED_PATHS = (
    "Cargo.toml",
    "Cargo.lock",
    "deny.toml",
    "crates",
    "packaging/linux",
    "packaging/verify/component-count.sh",
)

BILINGUAL_DOC_PAIRS = (
    ("README.md", "README.en.md"),
    ("CONTRIBUTING.md", "CONTRIBUTING.en.md"),
    ("SECURITY.md", "SECURITY.en.md"),
    ("CHANGELOG.md", "CHANGELOG.en.md"),
    ("THIRD_PARTY_NOTICES.md", "THIRD_PARTY_NOTICES.en.md"),
    ("NOTICE", "NOTICE.en.md"),
)

# Current root docs scanned for stale active-support claims (excludes historical CHANGELOG* & NOTICE*).
ACTIVE_CLAIM_DOCS = (
    "README.md",
    "README.en.md",
    "CONTRIBUTING.md",
    "CONTRIBUTING.en.md",
    "SECURITY.md",
    "SECURITY.en.md",
    "THIRD_PARTY_NOTICES.md",
    "THIRD_PARTY_NOTICES.en.md",
    "docs/CAPABILITIES.md",
    "docs/CAPABILITIES.en.md",
    "docs/FIRST_LAUNCH.md",
    "docs/FIRST_LAUNCH.en.md",
    ".github/ISSUE_TEMPLATE/bug_report.yml",
    ".github/ISSUE_TEMPLATE/feature_request.yml",
)

STALE_ACTIVE_PATTERNS = (
    re.compile(r"cargo\s+(?:build|test|clippy|deny|run)", re.IGNORECASE),
    re.compile(r"ImageViewer-linux-x64", re.IGNORECASE),
    re.compile(r"ImageViewer-macos-universal", re.IGNORECASE),
    re.compile(r"libgtk-3-dev|libwayland-dev", re.IGNORECASE),
    re.compile(r"v3\.0\.0"),
    re.compile(r"크로스 플랫폼 Rust"),
)

# 018 US1: platform baseline (data-model.md §8 `PlatformBaseline`).
BASELINE_MAJOR = 26
BASELINE_MIN_OS = "26.0"
BASELINE_PLIST_TEMPLATES = (
    "packaging/macos/Info.plist.in",
    "packaging/macos/DecoderService.Info.plist.in",
)
MACOS15_RUNNER_RE = re.compile(r"\bmacos-15\b")
PLIST_MIN_OS_RE = re.compile(r"<key>LSMinimumSystemVersion</key>\s*<string>([^<]*)</string>")
PACKAGE_MACOS_PLATFORM_RE = re.compile(r"\.macOS\(\s*\.v(\d+)")
# Claims that macOS 15 is *supported*. Statements that it is excluded ("macOS 15 ... 이하",
# "and earlier") do not match.
MACOS15_SUPPORT_CLAIM_RES = (
    re.compile(r"macOS 15\s*(?:\(Sequoia\)\s*)?\+"),
    re.compile(r"macOS 15 Sequoia\s*(?:\+|이상|or later)"),
)
AVAILABLE_MACOS_RE = re.compile(r"#available\(\s*macOS\s+(\d+)")

STRINGS_KEY_RE = re.compile(r'^\s*"([^"]+)"\s*=\s*"((?:\\.|[^"\\])*)"\s*;')


def check_retired_paths(root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    for rel in RETIRED_PATHS:
        if (root / rel).exists():
            errors.append(f"Retired path still exists: {rel}")
    return errors


def check_zero_external_swift_deps(root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    package_swift = root / "Package.swift"
    if not package_swift.exists():
        errors.append("Missing Package.swift")
        return errors
    content = package_swift.read_text(encoding="utf-8")
    if re.search(r"\.package\s*\(", content):
        errors.append("Package.swift declares an external .package(...) dependency")
    resolved = root / "Package.resolved"
    if resolved.exists():
        res_text = resolved.read_text(encoding="utf-8")
        if '"identity"' in res_text:
            errors.append("Package.resolved contains external pinned dependencies")
    return errors


def _parse_strings_file(path: pathlib.Path) -> dict[str, str]:
    entries: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        match = STRINGS_KEY_RE.match(line)
        if match:
            entries[match.group(1)] = match.group(2)
    return entries


def check_localization_parity(root: pathlib.Path) -> list[str]:
    ko_path = root / "Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings"
    en_path = root / "Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings"
    if not ko_path.exists() or not en_path.exists():
        return [f"Missing localization strings file: {ko_path} or {en_path}"]
    ko = _parse_strings_file(ko_path)
    en = _parse_strings_file(en_path)
    errors: list[str] = []
    for key in sorted(set(ko) - set(en)):
        errors.append(f"Localization key missing in en.lproj: {key}")
    for key in sorted(set(en) - set(ko)):
        errors.append(f"Localization key missing in ko.lproj: {key}")
    for key in sorted(set(ko) & set(en)):
        if not ko[key].strip() or not en[key].strip():
            errors.append(f"Empty localization value for key: {key}")
    return errors


def check_bilingual_doc_links(root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    for ko_name, en_name in BILINGUAL_DOC_PAIRS:
        ko_path = root / ko_name
        en_path = root / en_name
        if not ko_path.exists() or not en_path.exists():
            errors.append(f"Missing bilingual doc pair: {ko_name} / {en_name}")
            continue
        ko_text = ko_path.read_text(encoding="utf-8")
        en_text = en_path.read_text(encoding="utf-8")
        if f"({en_name})" not in ko_text:
            errors.append(f"{ko_name} is missing link to counterpart ({en_name})")
        if f"({ko_name})" not in en_text:
            errors.append(f"{en_name} is missing link to counterpart ({ko_name})")
    return errors


def check_stale_active_claims(root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    for rel in ACTIVE_CLAIM_DOCS:
        path = root / rel
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8")
        for pat in STALE_ACTIVE_PATTERNS:
            match = pat.search(text)
            if match:
                errors.append(f"Stale active claim in {rel}: '{match.group(0)}'")
    return errors


def check_platform_baseline(root: pathlib.Path) -> list[str]:
    """018 US1 / FR-001–FR-004: enforce the macOS 26+ baseline (contract C10)."""
    errors: list[str] = []

    workflows = root / ".github/workflows"
    if workflows.is_dir():
        for path in sorted(workflows.glob("*.y*ml")):
            for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                if MACOS15_RUNNER_RE.search(line):
                    rel = path.relative_to(root)
                    errors.append(f"{rel}:{lineno} references a macos-15 runner (baseline is macOS {BASELINE_MAJOR})")

    for rel in BASELINE_PLIST_TEMPLATES:
        path = root / rel
        if not path.exists():
            errors.append(f"Missing plist template: {rel}")
            continue
        match = PLIST_MIN_OS_RE.search(path.read_text(encoding="utf-8"))
        found = match.group(1).strip() if match else None
        if found != BASELINE_MIN_OS:
            errors.append(f"{rel}: LSMinimumSystemVersion must be {BASELINE_MIN_OS}, found {found!r}")

    package_swift = root / "Package.swift"
    if package_swift.exists():
        versions = PACKAGE_MACOS_PLATFORM_RE.findall(package_swift.read_text(encoding="utf-8"))
        if versions != [str(BASELINE_MAJOR)]:
            errors.append(f"Package.swift must declare platforms [.macOS(.v{BASELINE_MAJOR})], found {versions or 'none'}")

    for rel in ACTIVE_CLAIM_DOCS:
        path = root / rel
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8")
        for pat in MACOS15_SUPPORT_CLAIM_RES:
            match = pat.search(text)
            if match:
                errors.append(f"Stale macOS 15 support claim in {rel}: '{match.group(0)}'")

    sources = root / "Sources"
    if sources.is_dir():
        for path in sorted(sources.rglob("*.swift")):
            for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                for version in AVAILABLE_MACOS_RE.findall(line):
                    if int(version) <= BASELINE_MAJOR:
                        rel = path.relative_to(root)
                        errors.append(f"{rel}:{lineno} has #available(macOS {version}) at or below the macOS {BASELINE_MAJOR} baseline (FR-003)")
    return errors


RELEASE_TAG_VERSION_RE = re.compile(r'IMAGEVIEWER_VERSION="\$\{TAG#v\}"\s+packaging/macos/package-macos\.sh')


def check_release_version(root: pathlib.Path) -> list[str]:
    """research R5: release.yml passes the tag (minus the leading `v`) as the bundle version."""
    release = root / ".github/workflows/release.yml"
    if not release.exists():
        return []
    text = release.read_text(encoding="utf-8")
    if "packaging/macos/package-macos.sh" in text and not RELEASE_TAG_VERSION_RE.search(text):
        return ["release.yml must run package-macos.sh with IMAGEVIEWER_VERSION=\"${TAG#v}\" (bundle version from the tag)"]
    return []


ENTITLEMENTS = ("packaging/macos/ImageViewer.entitlements", "packaging/macos/DecoderService.entitlements")
VISION_IMPORT_RE = re.compile(r"(?:^|;)\s*(?:@\w+\s+)*(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+(?:\w+\s+)?Vision(?:Kit)?\b")


def check_recognition_boundary(root: pathlib.Path) -> list[str]:
    """019 FR-019, FR-021: recognition needs no network and reads untrusted pictures only in the isolated helper."""
    errors: list[str] = []
    for rel in ENTITLEMENTS:
        try:
            with (root / rel).open("rb") as file:
                rights = plistlib.load(file)
        except (OSError, ValueError, plistlib.InvalidFileException) as error:
            errors.append(f"{rel} cannot be read: {type(error).__name__}")
            continue
        errors.extend(f"{rel} must not have the network entitlement {key}" for key in rights if key.startswith("com.apple.security.network"))
    for path in sorted((root / "Sources").rglob("*.swift")):
        rel = path.relative_to(root)
        if rel.parts[1] == "ImageViewerDecoderService":
            continue
        for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
            if VISION_IMPORT_RE.search(line):
                errors.append(f"{rel}:{lineno} imports Vision outside Sources/ImageViewerDecoderService")
    return errors


def run_all(root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    errors.extend(check_retired_paths(root))
    errors.extend(check_zero_external_swift_deps(root))
    errors.extend(check_localization_parity(root))
    errors.extend(check_bilingual_doc_links(root))
    errors.extend(check_stale_active_claims(root))
    errors.extend(check_platform_baseline(root))
    errors.extend(check_release_version(root))
    errors.extend(check_recognition_boundary(root))
    return errors


def main() -> int:
    root = pathlib.Path(__file__).resolve().parents[2]
    errors = run_all(root)
    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1
    print("OK: Repository governance checks passed (SC-001, SC-002, SC-006, SC-007, 018 macOS 26 baseline, 019 recognition boundary).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
