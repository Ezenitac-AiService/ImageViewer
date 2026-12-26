## Review Lenses

For agent B of the extension `two-agents` only. It extends the steps of the installed command.

**When**: Go through the lenses in "4. Detection Passes", after pass F and before severity is assigned.

**Scope**: Read the parts that the Re-Analysis Gate of the constitution names: the changed parts and what
depends on them, or the whole documents for a new feature or when the user asks for it. Say in the report
which parts were read.

| Lens | Reader | Questions |
|------|--------|-----------|
| L1 Document consistency | Someone who implements from these documents alone | Do passes A–F leave a contradiction, a wrong order, or a claim that the code or another document disproves? |
| L2 Correctness and currency | An engineer who trusts no version number | Does every claim about an API, a tool, or a platform match the current official documentation or a command run now? What is deprecated? |
| L3 Security and privacy | An attacker who controls a file, an archive, or a pull request | Which untrusted input lacks a boundary, a limit, or a negative test? What leaves the device or the repository? |
| L4 Performance and bottlenecks | A user of the slowest target device with a very large folder | Which target has no number, no device, or no measurement? What blocks the main thread, fills the memory, or makes work wait? |
| L5 UI, UX, and accessibility | A user with only the keyboard, or with VoiceOver | Which state is missing: empty, loading, error, cancelled? What cannot be reached, undone, or understood in Korean and in English? |
| L6 Test method | A tester who wants the feature to fail | Which requirement could break without a failing test? Which check is only done by hand, and is that written down? |
| L7 Review, merge, and release | The maintainer on the day of the release | Is the order of the pull requests possible? Which gate, record, or way back is missing? |

**Evidence**:

- Every finding names its location, its evidence, and what goes wrong for whom. Evidence is a file and
  line, the output of a command, or an official source with its link.
- For L2, look the claim up. When it cannot be looked up, mark the finding `Unverified`.
- Try to disprove every CRITICAL and HIGH finding before reporting it.
- Report every finding that has evidence, also a small one. Severity sorts them; it does not hide them.
- `No finding` is a valid result. Do not invent a finding to fill a lens, and do not propose an
  abstraction, an option, or a test for a case that cannot happen.
- The readers are points of view for one analysis. Do not start a subagent for them unless the user asks.

**Report**: Put the findings into the findings table above, with the lens after the pass name in the Category column. They
share its limit of 50. Then add:

| Lens | Result | Parts read and sources |
|------|--------|------------------------|

Result is the IDs of the findings, `No finding`, or `Not applicable` with a reason. All seven rows are
present. The analysis stays strictly read-only.
