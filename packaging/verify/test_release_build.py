"""Tests for packaging/verify/release-build.py (019 T148). GitHub, the packaging, and the Mac are stand-ins, so they also pass on Linux."""

from __future__ import annotations

import contextlib
import hashlib
import io
import json
import os
import pathlib
import shutil
import sys
import tempfile
import unittest
from unittest import mock

import release_parts as parts
import stand_ins

HERE = pathlib.Path(__file__).resolve().parent
release = parts.load("release-build")
TAG, VERSION, SLUG = "v2.0.0-alpha.2", "2.0.0-alpha.2", stand_ins.SLUG
MAC = {"Mac": "Mac17,2, stand-in", "Memory": "32 GB", "macOS": "27.3.1 (27D1)", "Xcode": "27.3 Build version 27C47", "Swift": "Apple Swift version 6.4.4 (a)"}
PASSED = "Full run: 3 tests in 3 variants, macOS 27.3, Xcode 27.3, Swift 6.4.4"
LIST = f"repos/{SLUG}/releases?per_page=100&page=1"

# As the one of stand_ins.py, and it also keeps releases. `faults` names what GitHub or the network does wrong.
GH = r'''
import hashlib, json, os, pathlib, sys
store = pathlib.Path(os.environ["STAND_IN_GITHUB"])
known = json.loads(store.read_text())
words = sys.argv[1:]
known["asked"].append(words)
answers, faults = known["answers"], known.get("faults", [])
slug = "owner/project"
listed = answers.setdefault(f"repos/{slug}/releases?per_page=100&page=1", [])
files = known.setdefault("files", {})

def end(answer=None, problem=None):
    store.write_text(json.dumps(known))
    if problem:
        print("gh: " + problem, file=sys.stderr)
        sys.exit(1)
    if answer is not None:
        print(answer if isinstance(answer, str) else json.dumps(answer))
    sys.exit(0)

def add(release, names):
    for name in names:
        path = pathlib.Path(name)
        if any(asset["name"] == path.name for asset in release["assets"]):
            end(problem="asset exists")
        content = path.read_bytes()
        if "damaged upload" in faults:
            content += b"x"
        number = 100 + len(files)
        files[str(number)] = content.decode("utf-8", "replace")
        release["assets"].append({"id": number, "name": path.name, "size": len(content), "state": "uploaded", "digest": "sha256:" + hashlib.sha256(content).hexdigest()})
        if "unfinished" in faults:
            release["assets"][-1]["state"] = "starter"
        if "ends halfway" in faults or "unfinished" in faults and words[1] == "upload":
            end(problem="connection lost")

if words[:2] == ["release", "create"]:
    assert words[words.index("--repo") + 1] == slug and "--draft" in words and "--verify-tag" in words
    release = {"id": 7, "tag_name": words[2], "draft": "publishes" not in faults, "prerelease": "--prerelease" in words, "assets": [],
               "name": words[words.index("--title") + 1], "body": pathlib.Path(words[words.index("--notes-file") + 1]).read_text() + ("x" if "another text" in faults else "")}
    if "moves the tag" in faults:
        answers[f"repos/{slug}/git/ref/tags/{words[2]}"] = {"object": {"type": "commit", "sha": "a" * 40}}
    listed.insert(0, release)
    add(release, [word for word in words[3:words.index("--repo")]])
    end()
if words[:2] == ["release", "upload"]:
    assert "--clobber" not in words
    release = next(release for release in listed if release["tag_name"] == words[2])
    add(release, words[3:words.index("--repo")])
    if "published meanwhile" in faults:
        release["draft"] = False
    if "another record meanwhile" in faults:
        release["assets"].append({"id": 99, "name": "launch-verification-macbook-neo.json", "state": "uploaded", "digest": "sha256:0"})
    end()
assert words[0] == "api", words
path = next(word for word in words if word.startswith("repos/"))
if "PATCH" in words:
    if "no text" in faults:
        end(problem="connection lost")
    raw_fields = [words[i + 1] for i, w in enumerate(words) if w == "-F"]
    fields = dict(item.split("=", 1) for item in raw_fields)
    assert "body" in fields and fields["body"].startswith("@")
    assert set(fields) <= {"body", "tag_name"}, fields
    release = next(release for release in listed if path == f"repos/{slug}/releases/{release['id']}")
    if "tag_name" not in fields:
        # Real GitHub behavior observed on 2026-12-28: PATCH without tag_name turns draft tag into untagged-...
        release["tag_name"] = f"untagged-{release['id']}"
    else:
        release["tag_name"] = fields["tag_name"]
    if "flip prerelease" in faults:
        release["prerelease"] = not release["prerelease"]
    release["body"] = pathlib.Path(fields["body"][1:]).read_text() + ("x" if "another text" in faults else "")
    end(release)
assert not {"-X", "-f", "-F"} & set(words), words
if "published before the upload" in faults and path.endswith("&page=1"):
    # Right after the first look at it.
    faults.remove("published before the upload")
    before = json.dumps(listed)
    listed[0]["draft"] = False
    end(before)
end(answers[path]) if answers.get(path) is not None else end(problem="no answer")
'''
PACKAGE = """#!/usr/bin/env bash
set -e
[[ -z "${DURING_BUILD:-}" ]] || bash -c "$DURING_BUILD"
mkdir -p dist/ImageViewer.app
echo "$IMAGEVIEWER_VERSION" > dist/ImageViewer-macos-arm64.dmg
"""


def launch(model: str, build: dict, **values: object) -> dict:
    return {"os_version": "27.3.1", "mac_model": model, "arch": "arm64", "signing_mode": "ad-hoc", "launch_method": "launch_services_open_a",
            "window_onscreen": True, "picture_shown": True, "clean_end": True, "bookmark_persists_across_updates": False, "status": "pass",
            **{name: build[name] for name in ("tag", "commit", "image_sha256")}, **values}


class ReleaseBuildTests(unittest.TestCase):
    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name).resolve()
        self.project = stand_ins.Project(self.folder)
        (self.project.programs / "gh.py").write_text(GH, encoding="utf-8")
        self.root = self.project.root
        real = {f"packaging/verify/{name}": (HERE / name).read_text(encoding="utf-8") for name in ("render-release-notes.py", "release_parts.py")}
        real["packaging/release-notes.md.in"] = (HERE.parent / "release-notes.md.in").read_text(encoding="utf-8")
        real["packaging/verify/assert-macos-bundle.sh"] = 'echo "bundle check" "$@" >> "$STAND_IN_CALLS"\nexit "${BUNDLE_CHECK_ENDS:-0}"\n'
        self.commit = self.project.commit({**real, "packaging/macos/package-macos.sh": PACKAGE})
        self.project.git("tag", TAG)
        self.answer(f"git/ref/tags/{TAG}", {"object": {"type": "commit", "sha": self.commit}})
        self.answer(f"compare/{self.commit}...main", {"status": "identical", "behind_by": 0})
        self.status()
        self.checks({})
        self.project.change(answers={**self.project.known()["answers"], f"repos/{SLUG}": {"permissions": {"push": True}}, LIST: []})
        self.answer("immutable-releases", {"enabled": True})
        self.environment = {**self.project.environment, "TMPDIR": str(self.folder)}

    def answer(self, path: str, answer: object) -> None:
        self.project.answer(path, answer)

    def status(self, state: str = "success", text: str = PASSED) -> None:
        self.answer(f"commits/{self.commit}/statuses?per_page=100", [{"context": "Local Full Run", "state": state, "description": text}])

    def checks(self, *changes: dict, total: int = None) -> None:
        run = {"name": "Governance Audit", "app": {"id": 15368}, "status": "completed", "conclusion": "success"}
        runs = [{**run, **change} for change in changes]
        self.answer(f"commits/{self.commit}/check-runs?per_page=100", {"total_count": len(runs) if total is None else total, "check_runs": runs})

    def run_command(self, *arguments: str, mac: dict = MAC, system: str = "Darwin", **environment: str) -> tuple:
        out = io.StringIO()
        local = release.local
        commit = self.project.git("rev-parse", "HEAD")
        with contextlib.ExitStack() as stack:
            for patch in (mock.patch.object(release, "__file__", str(self.root / "packaging/verify/release-build.py")), mock.patch.object(local, "PAUSE", 0),
                          mock.patch.object(local, "end_cleanly"), mock.patch.object(local, "machine", lambda _: {"Commit": commit, **mac}),
                          mock.patch.object(release.platform, "system", lambda: system), mock.patch.object(release.platform, "machine", lambda: "arm64"),
                          mock.patch.object(sys, "argv", ["release-build.py", *arguments]), mock.patch.dict(os.environ, {**self.environment, **environment}),
                          mock.patch.object(tempfile, "tempdir", str(self.folder)), contextlib.redirect_stdout(out), contextlib.redirect_stderr(out)):
                stack.enter_context(patch)
            code = release.main()
        # Its own copy is always gone.
        self.assertEqual(list(self.folder.glob("imageviewer-local-check-*")), [])
        return code, out.getvalue()

    def releases(self) -> list:
        return self.project.known()["answers"][LIST]

    def sent(self) -> list:
        """What changed something on GitHub."""
        return [words for words in self.project.known()["asked"] if words[0] == "release" or "PATCH" in words]

    def refuses(self, reason: str, *arguments: str, **values: object) -> None:
        code, text = self.run_command(*(arguments or (TAG,)), **values)
        self.assertEqual(code, 1, text)
        self.assertIn(reason, text)
        self.assertEqual(self.sent(), [], text)

    def draft(self) -> dict:
        code, text = self.run_command(TAG)
        self.assertEqual(code, 0, text)
        return json.loads(self.project.known()["files"]["102"])

    # MARK: The draft

    def test_makes_a_draft_of_the_commit_of_the_tag(self) -> None:
        later = self.project.commit({"source": "two\n"})
        self.assertNotEqual(later, self.commit)
        code, text = self.run_command(TAG)
        self.assertEqual(code, 0, text)
        (draft,) = self.releases()
        self.assertEqual((draft["tag_name"], draft["draft"], draft["prerelease"], draft["name"]), (TAG, True, True, f"ImageViewer {TAG}"))
        self.assertEqual([asset["name"] for asset in draft["assets"]], [parts.IMAGE, parts.SUMS, parts.BUILD])
        files = self.project.known()["files"]
        self.assertEqual(files["100"], f"{VERSION}\n")
        checksum = hashlib.sha256(files["100"].encode()).hexdigest()
        self.assertEqual(json.loads(files["102"]), {"tag": TAG, "version": VERSION, "commit": self.commit, "macos": "27.3.1", "xcode": "27.3 (27C47)", "swift": "6.4.4",
                                                    "mac_model": "Mac17,2", "image_sha256": checksum})
        self.assertIn(f"{checksum}  {parts.IMAGE}\n", files["101"])
        self.assertEqual(draft["body"].count("not checked yet"), 3)
        self.assertEqual(len(self.sent()), 1)
        self.assertNotIn("NOTE", text)
        # What the user can compare, and what --add-records compares.
        self.assertIn(checksum, text)
        self.assertEqual((self.root / release.KEPT / f"{TAG}.json").read_text(encoding="utf-8"), files["102"])
        self.assertIn(f"bundle check {release.local.APP}", self.project.calls.read_text(encoding="utf-8"))

    def test_a_version_without_a_suffix_is_no_prerelease(self) -> None:
        self.project.git("tag", "v2.0.0")
        self.answer("git/ref/tags/v2.0.0", {"object": {"type": "commit", "sha": self.commit}})
        code, text = self.run_command("v2.0.0")
        self.assertEqual((code, self.releases()[0]["prerelease"]), (0, False), text)

    def test_takes_a_tag_with_a_text(self) -> None:
        self.project.git("tag", "--force", "-a", "-m", "text", TAG)
        name = self.project.git("rev-parse", TAG)
        self.answer(f"git/ref/tags/{TAG}", {"object": {"type": "tag", "sha": name}})
        self.answer(f"git/tags/{name}", {"object": {"type": "commit", "sha": self.commit}})
        code, text = self.run_command(TAG)
        self.assertEqual(code, 0, text)

    def test_says_when_a_published_release_could_be_changed(self) -> None:
        for answer in ({"enabled": False}, None):
            self.answer("immutable-releases", answer)
            self.project.change(answers={**self.project.known()["answers"], LIST: []}, files={})
            code, text = self.run_command(TAG)
            self.assertEqual(code, 0, text)
            self.assertIn("NOTE: \"Enable release immutability\"", text)

    # MARK: What it refuses

    def test_refuses_a_wrong_name(self) -> None:
        for tag in ("2.0.0", "v2.0", "v2.0.0-dev.1", "v2.0.0;a", "v٢.0.0", "v2.0.0\n"):
            self.refuses("a tag looks like", tag)

    def test_refuses_another_mac_or_system(self) -> None:
        self.refuses("only on the development Mac", mac={**MAC, "Mac": "Mac17,5, stand-in"})
        self.refuses("needs the development Mac", system="Linux")

    def test_refuses_a_tag_that_is_missing_or_names_another_commit(self) -> None:
        self.refuses("there is no tag", "v3.0.0")
        for answer in (None, {}, [], {"object": {"type": "commit", "sha": "a" * 40}}, {"object": {"type": "tree", "sha": self.commit}}, {"object": {"type": "commit", "sha": "x"}}):
            self.answer(f"git/ref/tags/{TAG}", answer)
            self.refuses("REFUSED")

    def test_refuses_a_commit_that_is_not_on_main(self) -> None:
        for answer in ({"status": "behind", "behind_by": 1}, {"status": "diverged", "behind_by": 1}, {"status": "ahead"}, {}, None):
            self.answer(f"compare/{self.commit}...main", answer)
            self.refuses("REFUSED")

    def test_refuses_without_a_full_run_of_this_commit(self) -> None:
        for state, text in (("failure", PASSED), ("pending", PASSED), ("success", "Documents only: as in abc"), ("success", ""), ("success", None),
                            ("success", f"no {PASSED}")):
            self.status(state, text)
            self.refuses("no passed full run")
        for answer in ([], None, {}):
            self.answer(f"commits/{self.commit}/statuses?per_page=100", answer)
            self.refuses("REFUSED")

    def test_the_newest_status_counts(self) -> None:
        old = {"context": "Local Full Run", "state": "success", "description": PASSED}
        self.answer(f"commits/{self.commit}/statuses?per_page=100", [{**old, "state": "failure"}, old])
        self.refuses("no passed full run")

    def test_refuses_other_tools_than_those_of_the_full_run(self) -> None:
        for tool, text in (("Xcode", PASSED.replace("Xcode 27.3", "Xcode 27.2")), ("Xcode", PASSED.replace("Xcode 27.3", "Xcode 27.3.1")),
                           ("Swift", PASSED.replace("6.4.4", "6.4")), ("Swift", PASSED.replace("6.4.4", "unknown"))):
            self.status(text=text)
            self.refuses(f"did not use the {tool}")

    def test_refuses_without_a_passed_governance_audit(self) -> None:
        for changes in ([], [{"conclusion": "failure"}], [{"conclusion": "skipped"}], [{"conclusion": None, "status": "in_progress"}], [{"app": {"id": 1}}], [{"app": None}],
                        [{"name": "Another"}], [{}, {"conclusion": "cancelled"}]):
            self.checks(*changes)
            self.refuses("Governance Audit has not passed")
        self.checks({}, total=2)
        self.refuses("no full list of the checks")
        self.answer(f"commits/{self.commit}/check-runs?per_page=100", None)
        self.refuses("REFUSED")

    def test_refuses_a_second_release(self) -> None:
        for draft in (True, False):
            for name in (TAG, TAG.upper()):
                self.project.change(answers={**self.project.known()["answers"], LIST: [{"tag_name": name, "draft": draft}]})
                self.refuses("exists already")
        # Also on a later page.
        others = [{"tag_name": f"v0.0.{number}", "draft": False} for number in range(100)]
        self.project.change(answers={**self.project.known()["answers"], LIST: others, LIST[:-1] + "2": [{"tag_name": TAG, "draft": True}]})
        self.refuses("exists already")

    def test_refuses_a_login_that_does_not_see_drafts(self) -> None:
        for answer in ({"permissions": {"push": False}}, {}, None):
            self.project.change(answers={**self.project.known()["answers"], f"repos/{SLUG}": answer})
            self.refuses("REFUSED")

    def test_refuses_what_changed_during_the_build(self) -> None:
        code = "import json,os;p=os.environ['STAND_IN_GITHUB'];k=json.load(open(p));k['answers']['repos/{}/{}']={};json.dump(k,open(p,'w'))"
        for path, answer, reason in ((f"git/ref/tags/{TAG}", {"object": {"type": "commit", "sha": "a" * 40}}, "different commits"),
                                     (f"commits/{self.commit}/statuses?per_page=100", [], "no passed full run"),
                                     (LIST[len(f"repos/{SLUG}/"):], [{"tag_name": TAG}], "exists already")):
            before = self.project.known()
            script = self.folder / "during.py"
            script.write_text(code.format(SLUG, path, answer), encoding="utf-8")
            self.refuses(reason, DURING_BUILD=f'"{sys.executable}" "{script}"')
            self.project.change(**before)

    def test_refuses_a_failed_step_and_a_changed_copy(self) -> None:
        self.refuses("Packaging failed", DURING_BUILD="exit 1")
        self.refuses("changed during the build", DURING_BUILD="echo changed > source")
        self.refuses("Bundle and entitlements failed", BUNDLE_CHECK_ENDS="1")

    def test_the_settings_of_git_and_the_shell_do_not_reach_the_build(self) -> None:
        home, trace = self.folder / "home", self.folder / "trace"
        (home / "hooks").mkdir(parents=True)
        hook = home / "hooks/post-checkout"
        hook.write_text(f'#!/bin/sh\necho hook >> "{trace}"\n', encoding="utf-8")
        hook.chmod(0o755)
        (home / ".gitconfig").write_text(f'[core]\n\thooksPath = "{home}/hooks"\n', encoding="utf-8")
        # Git reads this file also without the settings of the user.
        (home / "git").mkdir()
        (home / "git/attributes").write_text("*.in text eol=crlf\n", encoding="utf-8")
        code = f'grep -q "$(printf "\\r")" packaging/release-notes.md.in && echo attributes >> "{trace}"; mkdir other; echo "${{CPATH:-}}${{GH_TOKEN:-}}${{GITHUB_TOKEN:-}}${{SDKROOT:-}}${{BASH_ENV:-}}" >> "{trace}"'
        code, text = self.run_command(TAG, HOME=str(home), DURING_BUILD=code, GH_TOKEN="a", GITHUB_TOKEN="b", SDKROOT="c", BASH_ENV="d",
                                      XDG_CONFIG_HOME=str(home), CPATH="e", **{"BASH_FUNC_mkdir%%": f'() {{ echo function >> "{trace}"; command mkdir "$@"; }}'})
        self.assertEqual((code, trace.read_text(encoding="utf-8")), (0, "\n"), text)

    def test_refuses_a_link_in_place_of_its_folders(self) -> None:
        (self.root / "dist").symlink_to(self.folder)
        self.refuses("holds a link")

    def test_what_github_did_wrong_is_no_success(self) -> None:
        for fault, reason in (("damaged upload", "as it was sent"), ("ends halfway", "connection lost"), ("publishes", "not exactly one draft"),
                              ("unfinished", "as it was sent"), ("another text", "the text of the draft"), ("moves the tag", "different commits")):
            self.project.change(answers={**self.project.known()["answers"], LIST: []}, files={}, faults=[fault])
            code, text = self.run_command(TAG)
            self.assertEqual(code, 1, text)
            self.assertIn(reason, text)
            self.assertIn("An unfinished draft", text)
            self.answer(f"git/ref/tags/{TAG}", {"object": {"type": "commit", "sha": self.commit}})

    # MARK: The trial

    def test_the_trial_asks_nobody_and_uploads_nothing(self) -> None:
        code, text = self.run_command("--try", VERSION)
        self.assertEqual(code, 0, text)
        self.assertEqual(self.project.known()["asked"], [])
        folder = self.root / "dist/release-try"
        build = parts.files_of_release(folder)
        self.assertEqual((build["tag"], build["commit"]), ("", self.commit))
        self.assertEqual(sorted(path.name for path in folder.iterdir()), sorted([parts.IMAGE, parts.SUMS, parts.BUILD, "notes.md"]))
        # Again, over the first one.
        self.assertEqual(self.run_command("--try", VERSION)[0], 0)
        (self.root / "source").write_text("changed", encoding="utf-8")
        self.refuses("commit or remove the changes", "--try", VERSION)

    def test_a_trial_or_a_tag_and_not_both(self) -> None:
        for arguments in ([], [TAG, "--try", VERSION], ["--try", VERSION, "--add-records", "."], ["--add-records", "."],
                          [TAG, "--neo-not-checked"], ["--try", VERSION, "--neo-not-checked"],
                          # A short form would read as the opposite.
                          [TAG, "--add-records", ".", "--neo"]):
            with self.assertRaises(SystemExit) as end:
                self.run_command(*arguments)
            self.assertEqual(end.exception.code, 2)

    # MARK: The records

    def records(self, build: dict, **changes: dict) -> str:
        folder = self.folder / "records"
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir()
        for model, (_, name) in parts.CHECKED_MACS.items():
            record = launch(model, build, **changes.get(model.replace(",", "_"), {}))
            (folder / name).write_text(json.dumps(record), encoding="utf-8")
        return str(folder)

    def test_adds_the_records_of_every_mac(self) -> None:
        folder = self.records(self.draft())
        code, text = self.run_command(TAG, "--add-records", folder)
        self.assertEqual(code, 0, text)
        (draft,) = self.releases()
        self.assertTrue(draft["draft"])
        self.assertEqual(draft["tag_name"], TAG)
        self.assertTrue(draft["prerelease"])
        self.assertEqual(len(draft["assets"]), 6)
        self.assertEqual(draft["body"].count("/ pass, macOS 27.3.1"), 3)
        self.assertIn(f"Do not publish {TAG}", text)
        (patch,) = [words for words in self.sent() if "PATCH" in words]
        patch_fields = dict(patch[i + 1].split("=", 1) for i, w in enumerate(patch) if w == "-F")
        self.assertEqual(set(patch_fields), {"body", "tag_name"})
        self.assertEqual(patch_fields["tag_name"], TAG)
        for forbidden in ("draft", "prerelease", "name", "target_commitish"):
            self.assertNotIn(forbidden, patch_fields)
        # What was compared is sent, and not what stands in the folder by then.
        (upload,) = [words for words in self.sent() if words[:2] == ["release", "upload"]]
        self.assertEqual([word for word in upload if word.startswith(folder)], [])
        self.assertEqual(len([word for word in upload if word.endswith(".json")]), 3)
        # The same again changes no file.
        self.assertEqual(self.run_command(TAG, "--add-records", folder)[0], 0)
        self.assertEqual(self.releases(), [draft])
        self.assertEqual([words[1] for words in self.sent() if words[0] == "release"], ["create", "upload"])

    def test_no_release_waits_for_the_macbook_neo(self) -> None:
        """019 T175: it is a laptop that is often away. The notes say that it was not checked, and its record can follow until the publication."""
        build = self.draft()
        folder = self.records(build)
        neo = pathlib.Path(folder) / parts.CHECKED_MACS["Mac17,5"][1]
        record = neo.read_text(encoding="utf-8")
        # The person who runs it says so, because a check that failed there would otherwise read as one that was not made (019 T176).
        self.add_refused("the folder has a record of the MacBook Neo", folder, "--neo-not-checked")
        neo.unlink()
        self.add_refused("no record of: MacBook Neo. Only when no check was made there, say so with --neo-not-checked", folder)
        code, text = self.run_command(TAG, "--add-records", folder, "--neo-not-checked")
        self.assertEqual(code, 0, text)
        self.assertIn("Without a record: MacBook Neo", text)
        (draft,) = self.releases()
        self.assertEqual(len(draft["assets"]), 5)
        self.assertIn("  - MacBook Neo: `확인하지 않음 / not checked`", draft["body"])
        # A check that fails after that is no reason to publish what the draft says.
        neo.write_text(json.dumps({**json.loads(record), "status": "fail"}), encoding="utf-8")
        self.add_refused("Do not publish this draft", folder)
        neo.write_text(record, encoding="utf-8")
        code, text = self.run_command(TAG, "--add-records", folder)
        self.assertEqual(code, 0, text)
        self.assertNotIn("Without a record", text)
        (draft,) = self.releases()
        self.assertEqual((len(draft["assets"]), draft["body"].count("/ pass, macOS 27.3.1")), (6, 3))
        # What is in the draft already cannot be left out of its text.
        neo.unlink()
        self.add_refused("put it back into the folder", folder, "--neo-not-checked")

    def test_a_record_under_another_name_is_not_passed_over(self) -> None:
        """019 T176: a failed record with a changed name would leave "not checked" in the text."""
        folder = pathlib.Path(self.records(self.draft(), Mac17_5={"status": "fail"}))
        neo = folder / "launch-verification-macbook-neo.json"
        for name in ("neo-launch-verification-macbook-neo.json", "launch-verification-macbook-neo.json.txt", "Launch-Verification-macbook-neo.JSON", "neo.json"):
            with self.subTest(name):
                changed = neo.rename(folder / name)
                self.add_refused("is no file of this release", str(folder), "--neo-not-checked")
                neo = changed.rename(folder / "launch-verification-macbook-neo.json")
        strange = folder / "launch-verification-\x1b[2J.json"
        for name in (strange.name, "\x1b[2J.json"):
            shutil.copy(neo, folder / name)
            code, text = self.run_command(TAG, "--add-records", str(folder))
            self.assertEqual((code, "\x1b" in text), (1, False), text)
            (folder / name).unlink()
        self.add_refused("is no folder", str(folder / "missing"), "--neo-not-checked")
        # The folder may be the one with the downloaded files of the draft.
        neo.unlink()
        for name in (parts.IMAGE, parts.SUMS, parts.BUILD, ".DS_Store"):
            (folder / name).write_text("x", encoding="utf-8")
        self.assertEqual(self.run_command(TAG, "--add-records", str(folder), "--neo-not-checked")[0], 0)

    def test_the_text_never_denies_a_record_that_came_meanwhile(self) -> None:
        folder = self.records(self.draft())
        (pathlib.Path(folder) / "launch-verification-macbook-neo.json").unlink()
        body = self.releases()[0]["body"]
        self.project.change(faults=["another record meanwhile"])
        code, text = self.run_command(TAG, "--add-records", folder, "--neo-not-checked")
        self.assertEqual((code, self.releases()[0]["body"]), (1, body), text)
        self.assertIn("may not belong together", text)

    def test_says_when_the_text_did_not_follow_the_records(self) -> None:
        folder = self.records(self.draft())
        self.project.change(faults=["no text"])
        code, text = self.run_command(TAG, "--add-records", folder)
        self.assertEqual((code, len(self.releases()[0]["assets"])), (1, 6), text)
        self.assertIn("may not belong together", text)
        self.project.change(faults=[])
        self.assertEqual(self.run_command(TAG, "--add-records", folder)[0], 0)
        self.assertEqual(self.releases()[0]["body"].count("/ pass, macOS 27.3.1"), 3)

    def test_finishes_an_upload_that_ended_halfway(self) -> None:
        folder = self.records(self.draft())
        self.project.change(faults=["ends halfway"])
        self.assertEqual(self.run_command(TAG, "--add-records", folder)[0], 1)
        self.project.change(faults=[])
        self.assertEqual(self.run_command(TAG, "--add-records", folder)[0], 0)
        self.assertEqual(len(self.releases()[0]["assets"]), 6)

    def test_says_what_to_do_about_an_unfinished_file(self) -> None:
        folder = self.records(self.draft())
        self.project.change(faults=["unfinished"])
        self.assertEqual(self.run_command(TAG, "--add-records", folder)[0], 1)
        self.project.change(faults=[])
        self.add_refused("did not end; delete this file in the draft", folder)

    def test_what_github_did_wrong_with_the_records_is_no_success(self) -> None:
        folder = self.records(self.draft())
        before = self.project.known()
        for fault, reason in (("damaged upload", "as it was sent"), ("another text", "the text of the draft")):
            self.project.change(**{**before, "faults": [fault]})
            code, text = self.run_command(TAG, "--add-records", folder)
            self.assertEqual(code, 1, text)
            self.assertIn(reason, text)

    def test_adds_nothing_to_a_release_that_can_be_changed_or_was_published(self) -> None:
        folder = self.records(self.draft())
        self.project.change(faults=["published before the upload"])
        self.add_refused("published already", folder)
        for answer in ({"enabled": False}, {}, None):
            self.answer("immutable-releases", answer)
            self.add_refused("release immutability", folder)

    def test_needs_what_was_kept_of_the_build(self) -> None:
        build = self.draft()
        folder, kept = self.records(build), self.root / release.KEPT / f"{TAG}.json"
        for change in ({"tag": "v2.0.0", "version": "2.0.0"}, {"commit": "a" * 40}):
            kept.write_text(json.dumps({**build, **change}), encoding="utf-8")
            self.add_refused("names another tag or commit", folder)
        # Another image than the one built here, also when the files of the draft belong together.
        kept.write_text(json.dumps({**build, "image_sha256": "a" * 64}), encoding="utf-8")
        self.add_refused("is not in the draft as it was sent", folder)
        kept.unlink()
        self.add_refused("where v2.0.0-alpha.2 was built", folder)

    def add_refused(self, reason: str, folder: str, *more: str) -> None:
        before = len(self.sent())
        code, text = self.run_command(TAG, "--add-records", folder, *more)
        self.assertEqual(code, 1, text)
        self.assertIn(reason, text)
        self.assertEqual(len(self.sent()), before)

    def test_refuses_records_that_do_not_prove_this_release(self) -> None:
        build = self.draft()
        for change in ({"status": "fail"}, {"picture_shown": False}, {"clean_end": None}, {"window_onscreen": 1}, {"commit": "a" * 40}, {"image_sha256": "a" * 64},
                       {"tag": "v1.0.0"}, {"tag": ""}, {"mac_model": "Mac17,3"}, {"mac_model": "Mac17,2"}, {"note": "/Users/someone"}, {"os_version": "a"}):
            with self.subTest(change):
                self.add_refused("REFUSED: launch-verification-macbook-neo.json", self.records(build, Mac17_5=change))
        # Only a check of this file that failed keeps its place in the folder.
        self.add_refused("the cause is corrected first", self.records(build, Mac17_5={"clean_end": False, "status": "fail"}))
        self.add_refused("no record of this release", self.records(build, Mac17_5={"tag": "v1.0.0", "status": "fail"}))
        self.add_refused("no record of this release", self.records(build, Mac17_5={"mac_model": "Mac17,3"}))
        for model, name in (("Mac17_2", "macbook-pro-m5"), ("Macmini9_1", "mac-mini-m1")):
            self.add_refused(f"REFUSED: launch-verification-{name}.json", self.records(build, **{model: {"status": "fail"}}))
        folder = self.records(build)
        neo = pathlib.Path(folder) / "launch-verification-macbook-neo.json"
        shutil.copy(neo, neo.with_name("launch-verification-second.json"))
        self.add_refused("second record", folder)
        neo.with_name("launch-verification-second.json").unlink()
        neo.unlink()
        for name in ("macbook-pro-m5", "mac-mini-m1"):
            path = pathlib.Path(folder) / f"launch-verification-{name}.json"
            record = path.read_text(encoding="utf-8")
            path.unlink()
            self.add_refused(f"no record of: {'Mac mini (M1)' if name == 'mac-mini-m1' else 'MacBook Pro 14-inch (M5)'}", folder)
            path.write_text(record, encoding="utf-8")
        for damaged in ("damaged", json.dumps(launch("Mac17,5", build)).replace('"status"', '"status": "/Users/someone", "status"')):
            neo.write_text(damaged, encoding="utf-8")
            self.add_refused("cannot be read", folder)

    def test_never_changes_a_published_or_another_release(self) -> None:
        folder = self.records(self.draft())
        good = self.releases()
        for changed in ([{**good[0], "draft": False}], [], [good[0], {**good[0], "id": 8}], [{**good[0], "assets": good[0]["assets"][:2]}],
                        [{**good[0], "assets": [{**good[0]["assets"][0], "digest": "sha256:" + "a" * 64}, *good[0]["assets"][1:]]}],
                        [{**good[0], "assets": [*good[0]["assets"], {"id": 9, "name": "another", "state": "uploaded", "digest": ""}]}],
                        [{**good[0], "assets": [*good[0]["assets"], {"id": 9, "name": "launch-verification-macbook-neo.json", "state": "uploaded", "digest": "sha256:0"}]}]):
            self.project.change(answers={**self.project.known()["answers"], LIST: changed})
            self.add_refused("REFUSED", folder)

    def test_leaves_the_text_when_somebody_published_meanwhile(self) -> None:
        folder = self.records(self.draft())
        body = self.releases()[0]["body"]
        self.project.change(faults=["published meanwhile"])
        code, text = self.run_command(TAG, "--add-records", folder)
        self.assertEqual((code, self.releases()[0]["body"]), (1, body), text)
        self.assertIn("When it is published already", text)

    def test_the_text_comes_from_the_commit_of_the_tag(self) -> None:
        folder = self.records(self.draft())
        self.project.commit({"packaging/release-notes.md.in": "another\n"})
        self.add_refused("check out", folder)

    def test_refuses_draft_without_tag_name_and_detects_changed_prerelease(self) -> None:
        folder = self.records(self.draft())
        good = self.releases()
        # A draft that already lost its tag name is refused before anything is sent.
        self.project.change(answers={**self.project.known()["answers"], LIST: [{**good[0], "tag_name": f"untagged-{good[0]['id']}"}]})
        self.add_refused("REFUSED", folder)
        self.assertEqual([w for w in self.sent() if "PATCH" in w], [])
        # A pre-release mark flipped during PATCH is refused.
        self.project.change(answers={**self.project.known()["answers"], LIST: good}, faults=["flip prerelease"])
        code, text = self.run_command(TAG, "--add-records", folder)
        self.assertEqual(code, 1, text)
        self.assertIn("pre-release", text.lower())

    def test_takes_no_other_project_and_no_trace_from_the_shell(self) -> None:
        with mock.patch.dict(os.environ, {"GH_REPO": "a/b", "GH_HOST": "example.com", "GH_DEBUG": "api", "DEBUG": "1", "GIT_DIR": "a", "MACOS_SIGNING_IDENTITY": "a"}):
            release.clean_environment()
            self.assertFalse({"GH_REPO", "GH_HOST", "GH_DEBUG", "DEBUG", "GIT_DIR", "MACOS_SIGNING_IDENTITY"} & set(os.environ))


if __name__ == "__main__":
    unittest.main()
