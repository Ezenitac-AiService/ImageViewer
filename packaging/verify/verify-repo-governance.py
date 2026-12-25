#!/usr/bin/env python3
"""Repository governance verifier for macOS-native ImageViewer (Constitution v6.1.0).

Checks:
- SC-001: Zero retired Rust/Linux/Android/Intel paths on main.
- SC-002: Zero stale claims of active Linux/Android/Intel/Rust support in current root docs
  (excluding historical CHANGELOG*, NOTICE*, and archived specs/001-*..006-*).
- SC-006: Synchronized Korean/English root doc pairs with bidirectional links and ko/en string parity.
- SC-007: Zero external Swift package dependencies in Package.swift / Package.resolved.
- 018 US1, 019 T131 (Constitution v6.0.0): macOS 27+ platform baseline. Only `xcode-27` runners in workflows,
  `LSMinimumSystemVersion` 27.0 in both plist templates, `.macOS(.v27)` in Package.swift, no
  support claims for macOS 15 or 26 in current docs, and no `#available` guard at or below the baseline.
- 019 FR-019, FR-021: no network entitlement for the app or the helper, and `Vision` only in the isolated helper.
- 019 T124, T135 (Constitution v6.1.0): which checks GitHub runs, and when, and which tests it leaves out.
  See `check_division_of_checks` and `check_tests_left_out`.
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
BASELINE_MAJOR = 27
BASELINE_MIN_OS = "27.0"
BASELINE_PLIST_TEMPLATES = (
    "packaging/macos/Info.plist.in",
    "packaging/macos/DecoderService.Info.plist.in",
)
# The image of GitHub that runs on macOS 27. A label such as `macos-27` does not exist there, so a job with it would wait forever.
BASELINE_RUNNER = "xcode-27"
RUNS_ON_RE = re.compile(r"^\s*runs-on:\s*([^#]*?)\s*(?:#.*)?$")
PLIST_MIN_OS_RE = re.compile(r"<key>LSMinimumSystemVersion</key>\s*<string>([^<]*)</string>")
PACKAGE_MACOS_PLATFORM_RE = re.compile(r"\.macOS\(\s*\.v(\d+)")
# Claims that an older version is *supported*. Statements that it is excluded ("macOS 26 ... 이하",
# "and earlier") do not match.
OLD_SUPPORT_CLAIM_RE = re.compile(
    r"macOS (?:15|26)\s*(?:\(?(?:Sequoia|Tahoe)\)?)?`?\s*(?:\(`?arm64`?\)\s*)?(?:\+|이상|or later|를 최소|을 최소|is the minimum)"
)
PLATFORM_CLAIM_DOCS = (*ACTIVE_CLAIM_DOCS, "packaging/release-notes.md.in")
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
    """018 US1 / FR-001–FR-004: enforce the macOS 27+ baseline (contract C10, 019 T131)."""
    errors: list[str] = []

    workflows = root / ".github/workflows"
    if workflows.is_dir():
        for path in sorted(workflows.glob("*.y*ml")):
            for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                match = RUNS_ON_RE.match(line)
                if match and match.group(1) != BASELINE_RUNNER:
                    rel = path.relative_to(root)
                    errors.append(f"{rel}:{lineno} runs on '{match.group(1)}'; only {BASELINE_RUNNER} runs on macOS {BASELINE_MAJOR}")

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

    for rel in PLATFORM_CLAIM_DOCS:
        path = root / rel
        if not path.exists():
            continue
        for match in OLD_SUPPORT_CLAIM_RE.finditer(path.read_text(encoding="utf-8")):
            errors.append(f"Stale support claim in {rel}: '{match.group(0)}' (baseline is macOS {BASELINE_MAJOR})")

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


# 019 T124: the ruleset of `main` requires these names.
REQUIRED_JOBS = {
    "ci.yml": "Build, Test & Package",
    "dependency-audit.yml": "Governance Audit",
}
SANITIZERS = ("thread", "address")

# What GitHub leaves out (Constitution v6.1.0): timing tests, and the tests that need an answer of the accurate text
# recognition, because macOS cannot prepare it on the image `xcode-27` (019 T135, R17). All of them run in local-check.py.
# Try them again there when GitHub changes the image, and take the suite out of this list when they pass.
LEFT_OUT = ("PerfTests", "AccurateImageRecognizerTests")
RECOGNITION_SUITE = pathlib.PurePosixPath("Tests/ImageViewerMacAppTests/AccurateImageRecognizerTests.swift")
RECOGNITION_TESTS = ("archives", "headline", "languages", "nothingToRead", "places", "reducedCopy", "smallText", "turnedPhoto")
RELEASE_TAG_REF = "ref: refs/tags/${{ github.event.inputs.tag || github.ref_name }}"
ONLY_PULL_REQUESTS = "${{ github.event_name == 'pull_request' }}"


def _blocks(text: str, indent: int) -> dict[str, str]:
    """The keys at one depth of a workflow, each with its text. Enough for the plain YAML used here, without a package."""
    blocks: dict[str, str] = {}
    key = None
    for line in text.splitlines():
        depth = len(line) - len(line.lstrip())
        match = re.match(r"\s*([\w-]+):", line)
        if depth == indent and match:
            key = match.group(1)
            blocks[key] = line + "\n"
        elif depth < indent:
            key = None
        elif key is not None:
            blocks[key] += line + "\n"
    return blocks


def _value(job: str, key: str) -> str | None:
    """A one-line value of a job, such as its `name`."""
    text = _blocks(job, 4).get(key)
    return None if text is None else text.split(":", 1)[1].strip()


def _sanitizers(job: str) -> set[str]:
    found = set(re.findall(r"--sanitize=(\w+)", job))
    matrix = re.search(r"^ +sanitizer: \[([^\]]*)\]", job, re.MULTILINE)
    if matrix and "--sanitize=${{ matrix.sanitizer }}" in job:
        found |= {name.strip() for name in matrix.group(1).split(",")}
    return found


def check_division_of_checks(root: pathlib.Path) -> list[str]:
    """019 T124 (Constitution v6.0.0, research R16): GitHub checks each commit of a pull request once and without timing
    tests, runs the sanitizers on `main` and before a release, and releases only the commit of the tag."""
    errors: list[str] = []
    workflows: dict[str, dict[str, str]] = {}
    for name in (*REQUIRED_JOBS, "release.yml"):
        path = root / ".github/workflows" / name
        if not path.exists():
            errors.append(f"{name} is missing")
            continue
        text = "\n".join(re.sub(r"(^|\s)#.*", "", line) for line in path.read_text(encoding="utf-8").splitlines())
        workflows[name] = _blocks(text, 0)
        for line in text.splitlines():
            if "swift test" in line and "--skip PerfTests" not in line:
                errors.append(f"{name} runs timing tests; they belong to packaging/verify/local-check.py")
            if "swift test" in line and (sorted(re.findall(r"--skip[ =](\S+)", line)) != sorted(LEFT_OUT) or "--filter" in line):
                errors.append(f"{name}: a test step must leave out {' and '.join(LEFT_OUT)}, and nothing else")

    for name, required in REQUIRED_JOBS.items():
        if name not in workflows:
            continue
        jobs = _blocks(workflows[name].get("jobs", ""), 2)
        job = next((job for job in jobs.values() if _value(job, "name") == required), None)
        if job is None:
            errors.append(f"{name} has no job named '{required}', which the ruleset of main requires")
        elif _value(job, "if") is not None:
            errors.append(f"{name}: '{required}' can be skipped, and GitHub counts a skipped job as passed")
        push = _blocks(workflows[name].get("on", ""), 2).get("push", "")
        if _value(push, "branches") not in ("[ main ]", "[main]"):
            errors.append(f"{name}: a push must start it only on main, otherwise a commit of a pull request is checked twice")

    if "ci.yml" in workflows:
        ci = workflows["ci.yml"]
        jobs = _blocks(ci.get("jobs", ""), 2).values()
        on_main = [job for job in jobs if _value(job, "if") in (None, "github.event_name == 'push'")]
        for sanitizer in SANITIZERS:
            if not any(sanitizer in _sanitizers(job) for job in on_main):
                errors.append(f"ci.yml does not run the {sanitizer} sanitizer on main")
        concurrency = _blocks(ci.get("concurrency", ""), 2)
        if concurrency:
            if "github.sha" not in concurrency.get("group", ""):
                errors.append("ci.yml: every commit on main needs a concurrency group of its own (github.sha)")
            cancel = concurrency.get("cancel-in-progress", ": false").split(":", 1)[1].strip()
            if cancel not in ("false", ONLY_PULL_REQUESTS):
                errors.append("ci.yml: a later push can cancel a check on main")

    if "release.yml" in workflows:
        jobs = _blocks(workflows["release.yml"].get("jobs", ""), 2)
        for key, job in jobs.items():
            if job.count("actions/checkout@") != job.count(RELEASE_TAG_REF):
                errors.append(f"release.yml: job '{key}' must check out the commit of the tag ({RELEASE_TAG_REF})")
        publish = jobs.get("publish-draft", "")
        if not publish or _value(publish, "if") is not None:
            errors.append("release.yml: 'publish-draft' must exist and have no `if`, so that it runs only when all it needs has passed")
        needs = re.findall(r"[\w-]+", _value(publish, "needs") or "")
        for sanitizer in SANITIZERS:
            if not any(sanitizer in _sanitizers(jobs.get(key, "")) and _value(jobs[key], "if") is None for key in needs):
                errors.append(f"release.yml publishes without waiting for the {sanitizer} sanitizer")
    return errors


def check_tests_left_out(root: pathlib.Path) -> list[str]:
    """019 T135 (Constitution v6.1.0 "Tests of the real text recognition"): GitHub leaves out exactly the named tests."""
    errors: list[str] = []
    path = root / RECOGNITION_SUITE
    text = path.read_text(encoding="utf-8") if path.exists() else ""
    found = re.findall(r"@Test\b.*?\bfunc (\w+)", text, re.DOTALL)
    for name in sorted(set(found) ^ set(RECOGNITION_TESTS)):
        where = "is not one of the tests that GitHub may leave out" if name in found else "is missing"
        errors.append(f"{RECOGNITION_SUITE}: test '{name}' {where}")
    suites = [name for file in sorted((root / "Tests").rglob("*.swift"))
              for name in re.findall(r"\b(?:struct|class|enum|actor|extension) (\w*AccurateImageRecognizerTests\w*)", file.read_text(encoding="utf-8"))]
    if suites != ["AccurateImageRecognizerTests"]:
        errors.append(f"GitHub would leave out more or less than one suite: {suites}")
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
    errors.extend(check_division_of_checks(root))
    errors.extend(check_tests_left_out(root))
    return errors


def main() -> int:
    root = pathlib.Path(__file__).resolve().parents[2]
    errors = run_all(root)
    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1
    print("OK: Repository governance checks passed (SC-001, SC-002, SC-006, SC-007, macOS 27 baseline, 019 recognition boundary and division of checks).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
