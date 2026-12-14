---
name: session-wrap
description: Save the session to HQ so the next session, in any client and with no memory of this one, resumes from a clear pause point. Logs what happened to today's memory, files facts on the entities that changed and settles the tasks this session touched, all through the HQ connector's tools. Use when the person says "wrap up", "let's stop here", "checkpoint", "save state" or "that's it for today", or when the context is about to fill mid-task.
---

<!-- EXAMPLE. A sample skill written for hq-starter v2. It assumes the tool
contract in spec/tools.md. Change the trigger phrases and the owner's name to
fit, and keep every step on the connector's tools so the wrap runs the same in
every client. -->

# Session wrap

A wrap writes what this session learned into the HQ store. Every step goes through the HQ connector's tools, so it runs the same in Claude Code, claude.ai, the mobile apps and voice. A write is saved when the call returns, so nothing needs a commit or a sync.

Write for a cold reader. The next session should resume by reading today's memory and one entity, without this conversation. Use absolute dates (2026-12-14, never "today") and name every task by id and every entity by path.

## Steps

1. **Make sure `start` has run in this conversation.** The write tools refuse a conversation that has not called it. Take today's date from its `now` field. A wrap often runs in the evening, when a date worked out from UTC has already rolled over, and today's memory file is the one date the wrap must get right.

2. **Read today's memory.** Call `get_day` with today's date. Skip every event, decision or fact that is already logged there, whether this session wrote it or another one did.

3. **Log the session.** For each new event, decision or dead end, call `notes` with action `note` and the line as `text`, with no `entity`. That appends a timestamped line to `memory/<today>.md`. Give each decision its reason, and log dead ends so nobody retries them. End with one line that starts `Pause point.` and names where work stopped and the next concrete action, with the task id, entity path or file it touches.

4. **File durable facts.** For each person, project, company or area where something durable was learned, call `notes` with action `note`, the fact as one sentence, `entity`, `category` and `source` set to `memory/<today>.md`. When a fact changed, call `notes` with action `supersede`, the old fact's id and the corrected sentence, so the history stays. When an entity's summary no longer matches its facts, read it with `get_entity` and fix it with `entities` action `update`. Skip this step when nothing durable changed.

5. **Settle the tasks this session touched.** Use the `tasks` tool.
   - A finished task gets action `close` with `evidence` (a confirmation number, a commit, a message id).
   - A task worked but not finished keeps its detail in its entity (step 4). Change the task itself only when its next action changed, with action `set` and a new `note`.
   - A task the person put off gets action `park` with `why`.
   - New work gets action `add` with a `title`, a `done` line a third party could check, an `entity`, and `autonomy`. A promise to someone else also carries `owed_to`. When unsure of `autonomy`, choose the more careful value, since a wrong `auto` costs more than a wrong `owner`.
   - A refusal names the rule and the fix. Correct the call and send it again.

6. **Report back in a few lines.** Say what was saved (memory lines, facts, task ids), then quote the pause point word for word, then list anything that needs the person, such as an unsent draft, a secret that was pasted into the chat and should be rotated, work that sits outside the store and any repo. The wrap never sends, posts or pays for anything.

## In a client with a shell

After step 5, check each code repository the session changed. The work is committed and pushed (or on a branch with an open pull request), only the paths this session changed were staged, and no worktree it created is left behind. Name each repo's commit or pull request in the report.
