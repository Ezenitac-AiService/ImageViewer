---
name: speckit-two-agents-run
description: Run clarify or analyze with two independent agents when the user asks for it
compatibility: Requires spec-kit project structure with .specify/ directory
metadata:
  author: Ezenitac-AiService
  source: two-agents:commands/run.md
  version: 1.0.0
user-invocable: true
disable-model-invocation: false
---

# Two Agents

This runs as a hook before `clarify` and `analyze`. The request of the user for that command, in this
conversation, decides what happens.

$ARGUMENTS

## 1. Decide

- The user asks for two agents, for example "중요하니까 두 에이전트를 사용해" or "use two agents": go on with 2.
- Otherwise: do nothing, say nothing about it, and continue with the command as it is written.
- You were started as agent A or B of this procedure: do nothing and continue with the command.

Do not suggest two agents yourself. They cost about twice as much.

## 2. Start the agents

Start two agents with a fresh context at the same time. Both get the same request without the words about
two agents, the same scope, the same commit, and the path of the project.

- **Agent A** follows the installed skill of the command as it is.
- **Agent B** follows the same skill and also `.specify/extensions/two-agents/lenses/<command>.md`, where
  `<command>` is `analyze` or `clarify`.

Tell each of them:

- that it is agent A or agent B, and that it skips the hook `speckit.two-agents.run`. This is the one
  exception from the rule of the command that a mandatory hook runs;
- nothing about what the other one does or about findings that are already known;
- to read only: no edits, commits, builds, test suites, or contact with GitHub, no agents of its own, and
  `SPECIFY_FEATURE_NO_PERSIST=1` for the scripts of Spec Kit;
- for `clarify`: to stop before the first question, to ask nothing, to write nothing, and to return its
  candidates for questions with the evidence and a recommended answer;
- that it may read official sources on the web and run small read-only commands;
- to return its complete result with file, line, and evidence.

When this coding agent cannot start another agent with a fresh context, tell the user. Do not play both
agents in one context and call it two. Offer to run the command once, and the second run in a new session.

## 3. Check and merge

Wait for both. Then finish the command yourself, with their results in place of your own detection:

1. Check every finding against the code, the documents, or an official source. Drop what is wrong, and mark
   what could not be checked as `Unverified`.
2. Merge the same findings. Keep the format and the limits of the command, and say for each finding whether
   both, only A, or only B reported it. When their severities differ, decide by the evidence and name both.
   Add the lens table of agent B at the end.
3. `clarify`: choose at most 5 questions from both lists, ask them one at a time, and write the answers into
   the specification as the command says.
4. `analyze`: stay read-only. Edits need the approval of the user.

If one agent fails, say so and do not present the result as that of two.