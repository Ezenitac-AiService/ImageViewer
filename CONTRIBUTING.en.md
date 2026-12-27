**언어 / Language**: [한국어](CONTRIBUTING.md) | **[English](CONTRIBUTING.en.md)**

# Contributing

- Code, tests, and doc comments are written in English. The constitution, the specifications, the plans, and the settings of the agents (`.agents/`, `.claude/`, `.specify/`, `specs/`) stay on the Mac of the maintainer and are not published here. The versions of the constitution and the numbers of the specifications in these documents refer to them.
- User-facing replies, Git commit messages, and default root docs are Korean, paired with synchronized `*.en.md` files.
- **TDD mandatory**: Write failing tests first before minimal implementation (zero external Swift packages in milestone 1).
- **Active target**: Apple Silicon `arm64` **`macOS 27.3+`**. `macOS 27.2` and earlier are not supported (Constitution `v8.0.0`). The targets are the MacBook Pro 14-inch (M5), the MacBook Air (M5), the MacBook Neo, and the Mac mini (M1). Every release is checked on the MacBook Pro and the Mac mini, the MacBook Neo is checked only when it is available, and nothing is checked on a MacBook Air. A fault that appears only on a Mac that is no target is answered and closed, and code only for that Mac is not added. A security report is judged by the code, whatever Mac it comes from. `Linux`, `Android`, Intel `x86_64`, and `Windows` are retired.
- **The full run on the development Mac decides about a merge** (Constitution `v8.0.0`). The last commit of a PR has to pass the full run on the development Mac of the maintainer and to carry the `Local Full Run` sign-off. See "Review and merge" below.

## What contributors do

- You need no sign-off. The maintainer runs the full checks and signs.
- Run the repository checks before you open a PR. With an Apple Silicon Mac and full Xcode you can also try the full run yourself. Both commands send nothing to GitHub. The full run begins with the lint of the Swift code (`.swift-format`) and ends before the builds when it finds something. Layout, such as indentation and line breaks, is only counted, so please do not format the whole code.
  ```bash
  python3 packaging/verify/verify-repo-governance.py # the repository checks
  python3 packaging/verify/local-check.py            # the full run (does not start with uncommitted changes)
  ```
- The maintainer reads every change of a PR of somebody else before building or running it on a Mac of their own. A small PR with one purpose is reviewed sooner.

## Review and merge (maintainer)

1. **Push, and review at once.** Review the code, and also the security when inputs, files, decoders, bookmarks, persistence, entitlements, workflows, or packaging changed. Every fix of code needs a new full run, so fix or answer every finding before the next step.
2. **Run the full checks on the last commit and sign it off.** The commit has to be pushed to a branch of this repository. For a PR from a fork, see below first.
   ```bash
   python3 packaging/verify/local-check.py --sign-off
   ```
   Other work affects the text recognition tests and the timing tests, so do nothing else that is heavy on this Mac meanwhile. A failed test is never repeated by itself.
3. **Put the record into the PR.** The description or a comment gets the record that the command prints (commit, versions, hardware, the result of each part, and the measured values) and the results of the reviews. In a new commit it would leave the signed commit behind. List as unverified which time and memory limits were not checked on the Mac mini (M1). They have to be met on that Mac before a release.
4. **Sign again when another commit follows.** When only documents changed, the command below is enough. When code, tests, packaging, scripts, or workflows changed, or such a change came in with `main`, start again at step 2. The command compares this itself and does not sign when more than documents changed.
   ```bash
   python3 packaging/verify/local-check.py --documents
   ```

   A PR that changes only documents from its start needs this command alone. The squash commit on `main` has no sign-off of its own, so the command looks up the PR it came from and accepts the sign-off of its last commit when both have exactly the same content. Bring a new `main` into such a PR with a rebase and not with a merge ("Update with rebase" on GitHub). After a merge the code from `main` looks like a change of this PR, and it needs a full run.

Only this command leaves the sign-off. No person or agent sets the `Local Full Run` status in another way.

### A PR from a fork

As soon as its commit is on a branch of this repository, its workflows run with the rights of the project, also before a merge. A checkout alone already brings instructions that tools and agents on the Mac may follow.

1. When the PR started from an old commit, ask the author to bring in the new `main` first. Otherwise it brings the workflows of that time, and the change shown in the PR does not contain them. Then read all of the change on GitHub, before you check it out.
2. When it changes `.github/`, `.claude/`, `.agents/`, `.specify/`, `.vscode/`, or `.mcp.json`, or adds instructions for agents such as `CLAUDE.md` or `AGENTS.md`, do not push it here. Make that part yourself.
3. Note the full number (SHA) of the commit you have read, and fetch and push exactly this one. The author can add another commit at any time, and that one has to be read again. Run the third and fourth command only when the second one shows the number that you noted. The fourth one checks this commit out, so that the full checks and the sign-off are for it and not for your own commit.
   ```bash
   git fetch origin pull/<number of the PR>/head
   git rev-parse FETCH_HEAD
   git push origin <SHA of the commit you read>:refs/heads/<name of a new branch>
   git switch --detach <SHA of the commit you read>
   ```

## Release (maintainer)

In this order. What has to be corrected is corrected by a PR, and step 3 starts again.

1. **Decide the version.** Start when every change that belongs into this release has merged.
2. **Open a PR that prepares it.** It changes the changelogs in both languages (the version, the date of the release, the date and the versions of the constitution in the modification notice, and the known limits), the default version in `packaging/macos/package-macos.sh`, the version in the README, the roadmap, the capabilities, and the release notes (`packaging/release-notes.md.in`). It changes a script, so it needs a review and a full run.
3. **Check the merged commit on `main` again.** The merge gives it another number, so `--documents` is not enough. Run these two one after the other.
   ```bash
   python3 packaging/verify/local-check.py --sign-off
   python3 packaging/verify/release-build.py --try <version>
   ```
   Check the time and memory limits and the start of the app for the same commit on the Mac mini (M1), and on the MacBook Neo when it is available. The record goes as a comment into the PR of step 2.
   ```bash
   python3 packaging/verify/limits-check.py
   ```
4. **Look at the settings.** Immutable releases are on in the repository, the documents and the checked Macs use the newest `macOS 27`, and the results of code scanning and of the Dependabot alerts were looked at, if they are on.
5. **The maintainer pushes the tag**, on the date in the changelog. With another date the changelog is corrected first.
6. **Build the files and the draft on the development Mac.**
   ```bash
   python3 packaging/verify/release-build.py v<version>
   ```
7. **Check the files of the draft.** Check out the commit of the tag on the MacBook Pro and the Mac mini, and on the MacBook Neo when it is available, and run the command below in a terminal. On the Mac mini first download the files with a browser, open the app as the [First Launch Guide](docs/FIRST_LAUNCH.en.md) says, see that a picture appears, and quit with `⌘Q`.
   ```bash
   python3 packaging/verify/release-check.py <folder of the files>
   ```
8. **Add the records to the draft.** Use `--neo-not-checked` only when no check was made on the MacBook Neo, never when one failed there.
   ```bash
   python3 packaging/verify/release-build.py v<version> --add-records <folder of the records>
   ```
9. **The maintainer publishes**, after the command of step 8 has ended. No command and no agent publishes.

## What GitHub does

- For each commit of a PR and each push to `main` it runs the repository checks and the tests of the check tools on Linux (`Governance Audit`). They have to pass as well before a merge. There is no macOS job: GitHub neither builds nor tests the app.
- A job that never received a runner has neither passed nor failed; run it again. Explain a job that ran and failed before you start it again.
- Secret scanning and push protection are on. Once a month Dependabot opens a PR for new versions of the actions that the workflows use. It is read, reviewed, checked in full, and signed off like any other. Compare the new commit (SHA) of an action with that of its tag in the original repository of the action. The repository checks see only the form of the number.
