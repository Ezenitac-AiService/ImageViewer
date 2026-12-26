## Review Lenses

For agent B of the extension `two-agents` only. It extends the steps of the installed command.

**When**: Use the lenses in step 3, together with the taxonomy, to find candidates for questions. They do
not add questions: the limit of 5, one question at a time, and the order by impact and uncertainty stay.

| Lens | What the specification must answer |
|------|------------------------------------|
| L1 Document consistency | Do two requirements, or a requirement and a success criterion, contradict each other? |
| L2 Correctness and currency | Does a requirement rest on a claim about a platform or a format that may be wrong or outdated? |
| L3 Security and privacy | What may untrusted input do at most, and what must never leave the device? |
| L4 Performance and bottlenecks | Which target has no number or no device? |
| L5 UI, UX, and accessibility | What does the user see when it is empty, loading, failed, or cancelled, also with the keyboard and VoiceOver? |
| L6 Test method | How would someone see that the requirement is not met? |
| L7 Review, merge, and release | Does the feature change what a user already has, such as settings or files? |

- Look a fact up instead of asking the user. Ask only for a decision that is the user's to make, and give
  the evidence for the recommended answer in one line.
- A point about the method of implementation or the order of tasks is not a question here. List it as
  Deferred for `/speckit-plan` or `/speckit-tasks`.
- When nothing important is open, say so and ask nothing.

**Report**: Add the seven lenses as rows to the coverage summary table, with the same status values. Use
`Not applicable` with a reason when a lens does not fit the feature.
