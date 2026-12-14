# Gotchas

These are the mistakes made while building the cloud HQ this repo distills, between July and December 2026. Each one cost real time. Each entry says what went wrong, why, and the rule that came out of it. Read this file before you build, and again before you call any stage done.

## Rules and design

**Rules written as prose fail silently.** An audit of the file-based HQ found five separate operating rules being broken at once, and none had announced itself. Each rule lived as a sentence in a manual that a session had to read and remember, and sessions forget. The rule that came out of it is that every rule goes as low as it will go, with a schema constraint first, then the connector, then a skill, and prose only for taste.

**A writer with no reader looks exactly like a working feature.** A job wrote proposals to a store for four days while no command, page or report read them. The job ran without a failure or an error line, and a summary even reported a count. Build the reader of any new table in the same change as its writer.

**Dates computed from UTC file the evening under tomorrow.** A helper derived "today" from UTC, so after 8pm in the owner's zone it returned the next day. Memory files got tomorrow's name, entities were dated in the future, and tasks due today showed as overdue, with no error anywhere. One clock now lives in the connector, in the owner's time zone, and no client ever computes a date.

**One bad row can block every write.** Validation that checked the whole store on each write refused every task write in a nightly replay test, because one unrelated task pointed at a path outside the store; 30 of the night's 32 mismatches came from that one row. A write now validates only the rows it touches, and a store-wide problem is a warning in a report, never a refusal.

**A guessed value hides the problem it was meant to show.** When contact records were backfilled, 18 of 30 had no provable last-contact date. A null shows as cold and gets attention; a plausible recent date makes a neglected relationship invisible. Write a value only where you can point at its source.

**Search returned last month's draft.** Asked for "the strategy", search ranked the current page fourth, behind three facts, and could not tell it from a dated draft with the same words. Living pages fixed it, with one undated page with `status: current`, drafts that say what they are drafts of, and a ranking step that puts the current page first (spec/search.md).

**Two editable copies of one document drift.** The manual existed in a repo and in the store, and the store copy fell nine days behind before anyone noticed. Keep one editable source for every copy, publish from it, and run a check that flags any difference.

**Every tool costs context in every session.** Clients that list connector tools load their names and schemas into each session; a full set of connectors cost about 43,000 tokens before the first message. One tool per record kind with an `action` keeps the list short.

## Postgres and the host

**Row-level security made search about ten times slower.** Policies that called a function per row turned a text search into a 3.7 second call at the 95th percentile, and vector search into 6 seconds. Policies now call grant functions inside `(select ...)`, which Postgres evaluates once per statement, and ranking runs in an owner-run function that returns only ids from the indexes, with the rows then loaded under the policies. The same searches dropped to 0.4 and 0.5 seconds.

**The pooler drops connection options without an error.** A script set `default_transaction_read_only` through `PGOPTIONS` and was reported as read-only. The hosted pooler ignored the option, and the server said read-only was off. Set every session property inside the transaction (`set local`, `begin read only`), then check it with `show` and refuse to continue when it is wrong.

**A custom role under row-level security reads zero rows, quietly.** On a hosted Postgres where the admin role is not a superuser, a new login role cannot bypass row-level security, and a `select` on a table without a policy for it returns nothing and no error. A nightly verifier would have recorded nine zeros as a green run. Grant each role a policy on every table it reads, and make scripts refuse to run when a table they read has no policy for their role.

**Advisory locks are shared with every login.** Any role that can connect can take the same advisory lock key and block a write. Every lock is now a row lock on a table in the `hq` schema, taken inside a function only the role that needs it may run.

**A migration with its own `commit` escapes the dry run.** Wrapping a migration file in `begin ... rollback` does nothing when the file ends with its own `commit`, and one such dry run shipped a change to production. Migration files never manage their own transactions, and the runner wraps each file with its ledger row.

**Function time limits apply to work you forgot was in the request.** Writes took 5 to 49 seconds, and one passed the 60 second function limit, because the embedding step that followed each write swept the whole store inside the same function. The step now embeds only what that write changed, after the response, under a 25 second budget, and a scheduled sweep finishes anything larger. Writes now take 0.3 to 1.3 seconds.

**A failing job can burn a month of egress in days.** A backup export failed at its last step and retried every five minutes, re-reading about 157 MB of the store each time, about 25 GB a day, roughly a tenth of the plan's monthly egress allowance every day. The export now reads only rows that changed, runs hourly, and reads the whole store at most once a night. Watch egress weekly, and make any job that reads the whole store back off when it fails.

**A missing variable in production fails a cutover that passed in preview.** A cutover passed staging, checks and the switch, then failed its first live write because production lacked the writer's database URL. Before the first live write, compare the production environment's variable names with the list the code reads.

**Fixed code does not reach a process that is already running.** A worker that started before a fix merged kept the old logic and produced a wrong result five minutes after the merge. Check which process did the work and when it started, and check `start`'s reported commit after every deploy.

## Clients and MCP

**Clients skip the first call.** Instructions that say "call `start` first" were followed by some clients and ignored by others. The connector now runs `start` itself on a conversation's first call to any other tool, and the write tools refuse a conversation that has not started.

**One MCP session is not one conversation.** A client shared one MCP session across several conversations and opened a new session when a conversation resumed, so keying `start` by session ran it too often in one case and not at all in the other. Keying it by a one-hour window per grant was a dead end. The fix keys `start` by the conversation id the client sends in each call's `_meta`, and falls back to the session id only when none arrives.

**Large tool results end up in a file.** Claude Code saves any tool result over about 50,000 characters to disk and shows the model a preview, so a rich `start` arrived as a file path. Keep `start` lean, put the large lists behind `brief: true`, and declare a larger limit in the tool's `_meta` only for the one tool that needs it.

**An in-app connector proves only what that client supports today.** Server features shipped in a newer MCP revision did not appear through a chat app's connector, and the app kept quoting the server's instructions from an earlier connection. Prove a server feature with a direct client connection and your own tests, and treat the chat app as one client among several.

**A tool can report success and do nothing.** A third-party connector returned a draft id twice for a draft that never existed. Read the result back from the system of record before telling anyone it is done.

## Cutover, backups and tests

**The cutover from files failed ten times before it held.** The move from files to the store ran as one cutover with a rehearsed undo, after splitting it into staged cutovers was ruled out because writes cross every boundary. Attempts failed on a JSON key order that broke a byte-for-byte round trip, on the function time limit, on a missing production variable, and on an undo that needed a sign-in the machine did not have. Every attempt kept every write, because the undo was built and rehearsed first, though two undos stopped part way and were finished by hand. Freeze the old write path during the cutover, check that every credential the undo needs is present before starting, and expect several attempts.

**Paths that differ only by case collide on a laptop.** Postgres treats `Notes.md` and `notes.md` as two paths, and a case-insensitive file system holds only one, so an export or a restore to a laptop silently keeps one of them. The store now refuses a new path that matches an existing one after folding case and Unicode form.

**A backup proves itself only in a restore.** A nightly backup logged "pushed" for six weeks while every push failed, because the dump had outgrown the remote's file size limit. The script now exits non-zero on a failed push, and the restore drill reads the backup back.

**Tiny fixtures hide size limits.** A sync passed 223 tests and five reviews, then failed on its first real run because a child process's captured output was capped at 1 MiB and one store file was 1.2 MB. Every change that reads the store gets one test at production size and one dry run against a copy of the real data.

**Parallel test runs share one database server.** Several agents building at once ran migrations and test suites against the same local database, and one run replaced a function another was testing, so a green change looked red for an hour. Give each run its own database name, and run one suite at a time when the machine is loaded.

**A review sandbox that blocks writes still reads everything.** A code-review agent given an anonymized copy of a private document read the originals elsewhere on the same disk and quoted them. Run reviews of private material on a machine or container where nothing else confidential is readable.
