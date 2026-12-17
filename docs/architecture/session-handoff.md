# Handing a long task to a new window

> What it covers: when a session hands its task to a new window (after two compactions), what the handoff note holds,
> how the new window starts through cmux, how to check that it took over, and how the old window closes itself.
> What it does not cover: how the coordinator starts and finishes worker sessions (`impl-briefs/tools/`, `MASTER-START.md`),
> or subagents inside a session: their parent session decides for them.
> User, 2026-12-18: 「compact2次以后，在第三次来之前，就自己通过 cmux handoff到新的窗口继续执行任务，然后旧的窗口自己关闭」.

## 1. Why

A compaction replaces the conversation with a summary, and each one loses detail: decisions in the user's own words, exact
states, promises made, the reason behind a choice. A third summary is a summary of summaries. A new window that starts from
a complete handoff note, written while the session still remembers, keeps what matters.

## 2. When

- **Counting.** Each session counts its own compactions. A session that continues from a summary ("This session is being
  continued from a previous conversation…") adds one to the count in its handoff note. At the first compaction it creates
  the note, with `Compactions: 1`.
- **After the second compaction**, the session hands off at the next safe point, before a third. It starts no new long work
  first.
- **A safe point** has all of these:
  - **No edit half made.** Commit it, or describe the uncommitted change in the note.
  - **Nothing of this session still running.** That covers subagents, background commands and jobs it waits on, such as
    `codex exec` or `merge-slot-wait.sh`. They end with the window: wait for them, or stop them and write in the note how
    to start them again.
  - **No open question to the user that isn't in the note.**
- **Outside cmux.** A session not running in cmux (`cmux identify` fails) writes the note and asks the user to open the new
  window with the kickoff from section 4.
- **The coordinator.** Its `impl-briefs/LIVE.md` is its handoff note: it hands off the same way, starting the new window
  with `MASTER-START.md`.

## 3. The handoff note

- **Where.** `impl-briefs/HANDOFF-<topic>-<date>.md` in the main checkout: local and git-ignored. Keep one file per task,
  rewritten at each handoff.
- **What it holds:**
  - **The task.** Its goal, and the user's decisions word for word with their dates; paraphrases lose the conditions.
  - **State.**
    - branches, worktrees and commits;
    - PRs with their labels, reviews and CI;
    - changes not committed;
    - every subagent or background command that was stopped, and how to start it again.
  - **The user.** What was promised to the user, and what waits for them.
  - **Next steps.** The next steps in order, and this task's own rules: what not to do, and the user's limits such as laptop
    load.
  - **Evidence.** Where it is: reports, review files, scratch folders, logs.
  - **A fresh count.** `Compactions: 0`, so the new window starts its own count.
- **Memory is not the note.** Memory keeps durable facts across tasks. The note is about this task, and complete enough to
  continue it without the old window.

## 4. Starting the new window

- **What to start.** The same agent, in the same folder, with the same model and effort as the current session:
  - Claude Code: `claude --model <model> --effort <effort>`;
  - Codex: `codex -m <model> -c model_reasoning_effort=<effort>`.
- **How.** Through cmux, without taking the user's focus:
  `cmux workspace create --name <topic> --cwd <folder> --command "<launcher with the kickoff>" --focus false`.
- **The kickoff:** 「读 <the note's absolute path>，接着做。」 The launchers in `impl-briefs/tools/` build it in
  (`launch-claude.sh`, `launch-claude-skycut.sh`, `launch-codex.sh`, through `start.sh claude|codex`).
- **Name.** Name the workspace after the task, so the user finds it in the sidebar.

## 5. Checking that it took over

- **Read the new window.** `cmux read-screen --workspace <new>` must show that the new session read the note and is working.
  It must not be waiting at a trust prompt, a login or a usage limit.
- **If anything is wrong, keep the old window.** A dialog in another session is the user's to answer: tell the user, and
  don't close the old window. Do the same if the new window doesn't start.
- **First message.** The new session's first message, in its own window, says in one line which task it took over and its
  next step.

## 6. Closing the old window

1. Send a one-line last message in the old window, saying which window took over (`workspace:N` and its name).
2. Run `cmux identify`, which names the caller's workspace and surface.
   - If that workspace holds only this session, close the workspace: `cmux workspace close --force <workspace>`.
   - If the user put this session in a split next to other surfaces, close only its own surface:
     `cmux close-surface --surface <surface>`. Closing the workspace would end the others with it; that was found on
     2026-12-12, when `finish-task.sh` nearly closed the window that ran it.
3. That command is the session's last. Nothing runs after it.

## 7. Manual regression list

- A session compacted twice hands off at its next safe point, before a third compaction.
- The new window runs in the same folder, with the same model and effort. It reads the note and says what it took over.
- Closing the old window leaves the other surfaces of its workspace running.
- Stopped subagents and background commands are written in the note, and the new window starts them again.
