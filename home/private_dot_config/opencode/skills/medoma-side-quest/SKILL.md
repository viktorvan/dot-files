---
name: medoma-side-quest
description: USER-INVOKED ONLY. Use only when the user explicitly asks for the medoma-side-quest skill. Never invoke automatically. Moves a side issue found during current work into a new Linear issue, worktree, and OpenCode session.
---

# Medoma side quest

Move the side issue that the user and you identified into its own Linear issue, branch, worktree, and session. Do not implement it in the current session.

The user invokes this skill after the side issue and its plan are discussed and approved. The invocation is the approval for the full workflow. Do not stop to ask for approval at any step. Stop only for blockers, such as a failed command, or a duplicate issue (step 1.2).

## 1. Prepare the issue

1. Collect the side issue and its implementation plan from this conversation. If the conversation has no plan, stop and report it.
2. Search for duplicates with `list_issues`. If an open issue clearly matches, stop and report it. The user decides whether to use that issue or create a new one.
3. Write the issue for human readers. Say why the change is necessary and how it will be fixed at a high level. Do not include the implementation plan.
   - Team: same team as the current issue, unless the user says otherwise.
   - A `related` link to the current issue, if there is one.
   - Assignee: me.
   - Status: In progress. If the exact name is unknown, find the team's started status with `list_issue_statuses`.

## 2. Create the issue and worktree

1. Create the issue with `save_issue`. Read `gitBranchName` from the result.
2. Base branch: `main`. Use the current branch only if the fix depends on its unmerged changes. State the choice.
3. Load the `worktrees` skill and follow "Create or open" up to the step that starts the session.

## 3. Hand off

1. Write the handoff to `/tmp/side-quests/<ISSUE-ID>.md`. Make it self-contained, because the new session has no context:
   - Linear issue ID and a summary of the problem.
   - The full implementation plan: files, steps, and test targets.
   - Relevant findings and constraints from this conversation.
   - Scope limits: what is out of scope.
2. Start the session in the root pane:
   ```sh
   herdr pane run '<root-pane-id>' "oc --prompt 'Read /tmp/side-quests/<ISSUE-ID>.md and implement <ISSUE-ID>. Use the implementation-defaults skill. The user approved the plan in the handoff file.'"
   ```
3. Verify that the session started, then name it after the issue, for example `med-1234`:
   ```sh
   herdr agent wait '<root-pane-id>' --until working --timeout 60000
   herdr agent rename '<root-pane-id>' '<agent-name>'
   ```
   The wait returns `agent_not_found` until Herdr detects OpenCode in the pane. If it does, wait 5 seconds and retry, for a maximum of 60 seconds. For other failures, stop and report the problem.

## 4. Report and return

Report the issue ID, branch, checkout path, Herdr workspace ID, agent name, and handoff file path. Do not monitor the new session. Then continue the original task in this session.
