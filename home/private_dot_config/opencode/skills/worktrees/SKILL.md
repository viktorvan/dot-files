---
name: Worktrees
description: Required before creating, moving, or removing worktrees. Use Worktrunk to manage checkouts, and Herdr or Rex to open them.
---

# Worktrees

Use Worktrunk (`wt`) for worktree operations and path selection. If it fails, stop and report the problem.

## Find the multiplexer

Before you open a checkout, find the multiplexer that runs this session:

- If `REX_BLOCK` is set, use Rex. Follow the Rex steps.
- If `HERDR_PANE_ID` is set, use Herdr. Follow the Herdr steps.
- If neither is set, do not open the checkout. Report the checkout path, and ask the user how to open it.

## Create or open

1. For a new branch, run:
   ```sh
   wt switch --create '<branch>' --base '<base-ref>' --no-cd --format=json
   ```
   If no base was requested, omit `--base` to use Worktrunk's default branch.
2. For an existing branch, run `wt switch '<branch>' --no-cd --format=json`.
3. Read the checkout path from the result and verify its branch.
4. Open the checkout. Use the steps for your multiplexer:
   - **Herdr.** You MUST load Herdr's agent instructions, then run:
     ```sh
     herdr worktree open --path '<checkout-path>' --focus
     ```
     If Herdr returns `linked_worktree_source`, run `herdr workspace list`. Find the unique parent workspace with the same `worktree.repo_key` and `worktree.is_linked_worktree: false`, then retry:
     ```sh
     herdr worktree open --workspace '<parent-workspace-id>' --path '<checkout-path>' --focus
     ```
     This retry does not require user approval. Do not recreate the worktree or change the branch.
     If the parent workspace is missing or ambiguous, or the retry fails, stop and report the problem.
     Verify that the response identifies the requested checkout and a workspace ID. The root pane ID is `root_pane.pane_id`. For other failures, stop and report the problem.
   - **Rex.** You MUST load the `rex` skill, then create a session for the checkout:
     ```sh
     rex new '<agent-name>' -c '<checkout-path>' --json
     ```
     The session ID is `.session_id`. The root pane ID is `.initial_windows[0].block_ids[0]`. Verify the result with `rex session inspect '<session-id>' --json`.
5. If work continues in the new checkout, start a new OpenCode session in the root pane. Then the multiplexer workspace matches the checkout that the session works in. If the new session starts a task, use `oc --prompt '<handoff-prompt>'` in place of `oc`.
   - **Herdr:** `herdr pane run '<root-pane-id>' 'oc'`
   - **Rex:** `rex send -s '<session-id>' -b '<root-pane-id>' 'oc' && rex send-key -s '<session-id>' -b '<root-pane-id>' enter`. Rex finds a pane in another session only with `-s`.

   Do not move the current session with `session_move` unless the user asks for it. A shell directory change does not move the session.
6. Verify that the session started, and give it a unique name. Names must match `[a-z][a-z0-9_-]{0,31}`.
   - **Herdr.** The name follows the agent if the pane moves. A pane ID does not.
     ```sh
     herdr agent wait '<root-pane-id>' --until working --timeout 60000
     herdr agent rename '<root-pane-id>' '<agent-name>'
     ```
     The wait returns `agent_not_found` until Herdr detects OpenCode in the pane. If it does, wait 5 seconds and retry, for a maximum of 60 seconds. For other failures, stop and report the problem.
   - **Rex.** The session name from step 4 is the agent name. Run:
     ```sh
     timeout 60 ~/.config/opencode/skills/worktrees/scripts/rex-agent-wait.sh '<session-id>' '<root-pane-id>' idle,working,blocked
     ```
     The script prints the OpenCode status record. If it times out or prints `exited`, stop and report the problem.
7. Report the branch, checkout path, multiplexer, workspace or session ID, and agent name.

Do not report completion until the checkout is open in the multiplexer and, if work continues there, an OpenCode session runs in the checkout's root pane.

## Monitor a delegated session

Use this section only when the current session must know when the new session finishes.

**Rex.** OpenCode reports its state to Rex. The script reads it from `rex events`, so it does not poll.

1. Run this as a background shell command with a long timeout:
   ```sh
   ~/.config/opencode/skills/worktrees/scripts/rex-agent-wait.sh '<session-id>' '<root-pane-id>'
   ```
   It prints the status record when the state is `idle`, `done`, `blocked`, or `error`. It prints `exited` when OpenCode stops.
2. When notified, read the result with `rex capture -s '<session-id>' -b '<root-pane-id>' --trim | tail -n 80`. For the full conversation, get the OpenCode session ID from the record that has an `id` in `rex block call -s '<session-id>' -b '<root-pane-id>' program_status`. Then read the session with `opencode api`.
3. Interpret the state as for Herdr below. For `blocked`, the `kind` field gives `permission`, `question`, or `auth`.
4. If the agent asks a question, answer it with `rex send -s '<session-id>' -b '<root-pane-id>' '<answer>'`, then `rex send-key -s '<session-id>' -b '<root-pane-id>' enter`. Otherwise, ask the user.
5. If the agent is not finished, start a new wait.

**Herdr:**

1. Run this as a background shell command with a long timeout. The shell tool notifies you when it returns:
   ```sh
   herdr agent wait '<agent-name>' --until idle --until done --until blocked
   ```
2. When notified, read the result with `herdr agent read '<agent-name>' --lines 80`. For the full conversation, get the session ID from `agent_session.value` in `herdr agent get '<agent-name>'`, then read the session with `opencode api`.
3. Interpret the state:
   - `blocked`: the agent waits for a permission or a question answer.
   - `idle` or `done`: the agent finished, or it asks a question in plain text. Always read the output to know which.
4. If the agent asks a question, answer it with `herdr agent prompt` when you can. Otherwise, ask the user.
5. If the agent is not finished, start a new wait.

## Move or remove

- Preview a move with `wt step relocate '<branch>' --dry-run`, then run it without `--dry-run`.
- Update the multiplexer and OpenCode paths after a move. Move active sessions outside a checkout before removal.
- Remove with `wt remove '<branch-or-path>' --no-delete-branch --foreground`. Delete the branch only if requested.
