# AGENTS.md. Build a cloud HQ

You are about to build a cloud HQ for one person, the owner. A cloud HQ is a Postgres store behind a remote MCP connector that the owner deploys on their own accounts. Every client they use (Claude Code, claude.ai on the web, desktop and phone, other agents, scheduled jobs) reads and writes it through the connector's tools. When you finish, a fresh session in any of those clients, with no memory of this one, calls `start` and knows who the owner is, what they are working on and how they want to work.

This file is the order to build in. The rules live in `spec/`, the shapes of the hard parts in `examples/`, and the mistakes to avoid in `gotchas.md`. Every account, database and deployment belongs to the owner.

**Working from the URL instead of a clone?** Fetch any file this one names from `https://raw.githubusercontent.com/smithavt14/hq-starter/main/<path>`, or from the owner's fork. You will create the connector in a new private repository of the owner's, and you can clone this one beside it for reference.

## How to work through this file

- Do the stages in order. Each ends with a check that you run yourself. A stage is done when its check passes.
- Keep a build log in the connector repository (`BUILD.md`) with each stage, the check you ran, its output, and anything you decided. The owner reads it at the end, and a later session resumes from it.
- Ask the owner only for what needs their hands or their decision, such as creating an account, a payment, approving a sign-in, typing a secret into a provider's page, a choice the spec leaves open. Do everything else yourself and say what you did in a line.
- Never print, echo, paste or commit a secret, and never pass one on a command line. A secret goes from the provider's page into the host's secret store through a prompt or stdin. If the owner pastes one into the chat, finish the step, then tell them to rotate it.
- Read `gotchas.md` before Stage 3 and again before Stage 10.

## Stage 0. Read and check your tools

Read `README.md`, every file in `spec/`, `gotchas.md` and `examples/README.md`. Then check what this machine has.

- The machine has `git`, `node` 20 or newer, and a package manager.
- The GitHub CLI (`gh`) is installed and signed in, or another git host's CLI is.
- `psql` and a local Postgres 15 or newer with pgvector are available for the schema check and the tests. If there is none, a disposable Postgres in a container works, and so does a free scratch project on the host.
- The host CLIs you will use (`supabase`, `vercel`) are installed or runnable with `npx`.
- The owner has a browser open for sign-ins.

**Check.** You can state, for the owner, which of these exist and which you will install, and you have read the spec end to end.

## Stage 1. The interview

Keep it short. Ask in plain language, one topic at a time, and confirm rather than re-ask anything a source already settled.

1. **Name and how to address them.** Take the time zone from the machine and mention it; change it only if they object.
2. **What they do and what they are focused on now**, in their own words. These seed `USER.md` and the first entities.
3. **Which clients they use** (Claude Code, claude.ai on the web, the desktop app, the phone app, others) and on which plans. A free claude.ai plan allows one custom connector.
4. **Where their context lives today.** A v1 HQ folder, notes, documents, another assistant's memory. Anything named here is a source for Stage 11.
5. **The journal.** Do they want a private, sealed place for reflection that only their own grant reads? Default no.
6. **Other people.** Will anyone else ever share a project in this HQ? It changes nothing now, since spaces are built in, but it tells you whether to build the member tests early.
7. **External actions.** Confirm the default that every email, message, post or payment is drafted and waits for their yes. Ask about anything they never want done without asking.
8. **The defaults in `spec/README.md`.** Supabase for Postgres, Vercel for the connector, Google or GitHub for sign-in, free tiers to start. Say what each costs (`spec/operations.md`, Cost) and ask which identity provider they already use.

Write the answers into `BUILD.md` under "Decisions", with their own words where they matter.

**Check.** Every question above has an answer or a recorded default, and the owner has seen the cost table.

## Stage 2. Accounts, repositories and projects

Most of this stage needs the owner's hands. Batch the asks into one list, with the exact page for each, and keep working on the parts you can do while they finish.

1. You create a private GitHub repository for the connector with `gh repo create <name> --private`, and a second private repository for the backup export.
2. The owner creates a Supabase account and project (or uses the Postgres host they chose) in the region nearest them. Record the project reference and the pooler host in `BUILD.md`. The database password goes straight into the CI secret in step 4, never into a file.
3. The owner creates a Vercel project linked to the connector repository (or uses the host they chose).
4. You create a protected CI environment named `migrations`, usable only from `main`, and the owner puts the owner database URL in it as a secret. It is the session-mode pooler URL (port 5432).
5. The owner creates an OAuth client at the identity provider, with the redirect URI `https://<connector host>/auth/callback`. For Google, a consent screen in Testing mode with the owner as a test user is enough, since the connector issues its own tokens and Google only confirms who signed in.
6. You put the connector's secrets in the host's encrypted environment, each set through a prompt or stdin. They are the identity provider's client id and secret, a session HMAC secret (generate 48 random bytes), the connector's base URL, and the journal key if they chose the journal (32 random bytes, with the owner writing an offline copy before you continue).

Scaffold the connector repository while the owner works.

```
db/migrations/          numbered SQL files, applied only by CI
src/                    the MCP route, the OAuth routes, the tools, the database helpers
scripts/                provisioning, secret setting, measurement
tests/                  one throwaway database per test file
.github/workflows/      migrate.yml (on merge to main), test.yml (on every pull request)
BUILD.md                the build log
```

Use the MCP TypeScript SDK (`@modelcontextprotocol/sdk`), `zod` for input schemas and `pg` for Postgres. Pin exact versions.

**Check.** A trivial deployment answers `GET /api/health` with 200 from the production URL. `psql` connects to the database through the pooler, from CI or with a short-lived login, and `select 1` returns. `gh secret list --env migrations` shows the database secret by name.

## Stage 3. The schema, through CI

1. Copy `examples/schema.sql` to `db/migrations/0001_schema.sql` and adapt it to the interview. Keep the journal tables even if the owner said no, since the audit trigger, the grants and the policies name them, and simply leave the journal tools unbuilt. Keep `space_id` everywhere.
2. Write a small migration runner that applies pending files in order, each in one transaction with its ledger row. A migration file never contains `begin` or `commit`.
3. Run `examples/schema-check.sql` against a throwaway local database with the migration applied. Extend it with any rule you add.
4. Write `migrate.yml` to run the runner against the `migrations` environment on every merge to `main`. Merge the migration through a pull request so CI applies it.
5. Create the connector's login role with a generated password, as `NOINHERIT` and a member of `hq_reader`, `hq_writer` and `hq_auth`, through a script that reads the password from a generator and sends it to the host's environment variable without printing it.

**Check.** The schema check prints `schema-check: all expectations held` locally. The CI run that applied 0001 is green. On the live database, `select count(*) from pg_tables where schemaname = 'hq' and not rowsecurity` returns 0, and `select rolname, rolbypassrls from pg_roles where rolname like 'hq_%'` shows no role that bypasses row-level security.

## Stage 4. Sign-in

Build the authorization server in the connector, following `spec/access.md` and the MCP authorization specification (protocol revision 2025-11-25).

1. Serve `/.well-known/oauth-protected-resource` and `/.well-known/oauth-authorization-server`.
2. Make the MCP route answer a call without a valid token with `401` and a `WWW-Authenticate` header naming the resource metadata URL.
3. Build dynamic client registration, with the 24-hour expiry and the caps on unused registrations.
4. Build `/oauth/authorize` with PKCE S256 and `resource`. It hands off to the identity provider, checks `invites`, and shows an approval page with the client's name, its redirect host and the scopes.
5. Build `/oauth/token` for the code exchange and refresh rotation, with the one-time grace for the previous refresh token and revocation on any replay.
6. Store codes and tokens as hashes only. An access token lasts one hour.
7. Write an invite for the owner's address with kind `owner`, from a script.

**Check.** All of these pass.
- `curl -i https://<host>/api/mcp` returns 401 with the `WWW-Authenticate` header.
- `claude mcp add --transport http hq https://<host>/api/mcp`, then `/mcp` in Claude Code, completes the sign-in in the browser, and the grant appears in `hq.grants` with the scopes the owner approved.
- Signing in with an address that has no invite is refused, and no principal is created.
- In a test, a refresh token works once more right after it is rotated (the grace use), and presenting it a third time revokes its grant.

## Stage 5. `start` and the reads

1. Write the three manual documents into the store with a one-off seed script. The audit trigger refuses any write outside `hq.begin_write`, so the script opens its transaction with `hq.begin_write(<the owner's grant from Stage 4>, 'seed')`, and the seed lands in the op log like every later write.
   - `AGENTS.md`, the owner's operating manual. Its first section is "Calling HQ's tools", the short client-facing rules that `start` returns (see the `manual` field in `examples/start-response.json`). Keep that section under about 3,000 characters.
   - `SOUL.md`, the agent's voice. Sections "Vibe" and "Hard lines", from the interview.
   - `USER.md`, the owner's profile. Sections "Basics" and "Working style", from the interview.
2. Build `start` exactly as `spec/tools.md` specifies, including the implicit start on a conversation's first call to any other tool, the conversation key from `_meta` with the MCP session as the fallback, and `brief`.
3. Build `now`, `get_document` (with paging), `list_documents`, `get_entity`, `get_day`, `list_tasks` (with `total` and paging) and `get_task`. Build `search` in text mode now; Stage 8 adds vectors and the blend.
4. Every tool runs in one transaction as `hq_reader` with the grant set by `set_config(..., true)`, and writes a call row.
5. Set the MCP server's `instructions` to say that `start` comes first.

**Check.** A script (`scripts/smoke-reads.ts`) connects as the owner's grant and calls every read tool, and each returns what the spec says. A fresh conversation whose first call is `get_task` gets the task and the start output. `start` returns under a second at the 95th percentile over 50 calls (`scripts/measure.ts`), and its default answer is under 30,000 characters.

## Stage 6. The writes and their refusals

Build `tasks`, `notes`, `entities` and `documents` to `spec/tools.md`, and `write_journal` with `get_journal` if the owner chose the journal. `examples/tool-handler.ts` is the pattern.

- Every write runs in one transaction as `hq_writer`, opened with `hq.begin_write(<grant>, <tool>)`.
- Every write passes the start gate.
- Every rule in `spec/write-rules.md` refuses with the three-line format (`Refused`, `Rule`, `Fix`). A schema constraint's refusal maps the constraint name to the rule's sentence.
- The entity lookup resolves a loose reference or refuses with the five closest.
- `notes` with no entity appends a timestamped line to today's memory document, creating it when missing, with today's date from the connector.
- `documents` action `edit` requires the `sha256` the caller read, and refuses when the page moved.
- The write tools are listed only to grants with the `write` scope.
- Journal entries are sealed in the connector with AES-256-GCM before the insert, with the entry date as associated data, and every journal read writes a `journal_reads` row in the same transaction.

**Check.** A test file per tool sends one call per rule that breaks it and asserts the refusal names the rule. Through the MCP endpoint, a fresh conversation whose first call is a valid `tasks` add gets the start output and the new task. Called directly, without the dispatcher's implicit start, the write handler refuses. Of two edits made from the same read of one page, the first lands and the second refuses. A journal entry read back through the tool matches what was written, and the stored row holds no plaintext (`select position(convert_to('<a word from the entry>', 'UTF8') in sealed) from hq.journal_entries` returns 0).

## Stage 7. The op log and undo

The trigger and `hq.undo_tx` are already in the schema. Build `undo_writes` on top, as `spec/audit-and-undo.md` specifies, with a time window, the caller's own transactions unless the caller is the owner, newest first, whole transactions only.

**Check.** A test writes a task, an edit, a fact and a supersede, undoes them all, and compares every row of every content table with a snapshot taken before. Documents compare on body and status, and an undone edit leaves the page one version higher with the old body, since versions only move forward. A second test undoes an older transaction under a newer one on the same row and expects the refusal that names the blocking transaction. `select count(*) from hq.changes where tool = 'undo_writes'` grows by the number of rows the undo changed.

## Stage 8. Search

Follow `spec/search.md`.

1. Deploy the embedding function (on Supabase, an Edge Function that uses the built-in gte-small model), with a shared secret it checks on every call.
2. Embed on write, after the response, under a 25-second budget. Add the sweep as a scheduled job, from somewhere that allows a schedule more often than daily if the connector's host does not (`spec/operations.md`, Cost).
3. Build the blended default, `mode: text` and `mode: vector`, the living-page arrangement, `in: entities`, and the full-text fallback when the embedder fails.
4. Build the owner-run ranking function that returns ids only, if latency needs it.

**Check.** Write a memory line containing an invented word (such as `quillfeather`) and find it with `mode: text` at once and with `mode: vector` within a minute. A current page ranks above its dated draft for the topic's name. `start`, text, vector and blended search each stay under one second at the 95th percentile over 50 calls.

## Stage 9. Backups

1. On a paid database plan, confirm the daily backups are on. On the free plan there are none, so the export is the only backup; tell the owner that plainly.
2. Build the export job to `spec/operations.md` (Backups and the export). It is incremental, makes one commit per run, leaves the journal sealed or out, reads the whole store at most once a day, and never retries tightly on failure. It runs as a service grant with only the `read` scope, which the owner creates by approving the job's sign-in "for an unattended job" (`spec/access.md`, Service grants).
3. Write a restore script that rebuilds a scratch database from the export.

**Check.** Run the export, restore it into a scratch database, and compare every content table with the live store. They match row for row, except for anything you chose to leave out, which `BUILD.md` lists.

## Stage 10. Connect each client

Connect every client the owner named in Stage 1, and start a fresh conversation in each.

- **Claude Code.** `claude mcp add --transport http --scope user hq https://<host>/api/mcp`, so the connector is available in every folder, then `/mcp` to sign in.
- **claude.ai on the web.** The owner adds a custom connector with the URL in the connectors settings and signs in. The settings pages change names, so follow Anthropic's current help page for custom connectors; you cannot click through those settings for them. The desktop and phone apps use the same account's connectors.
- **Other MCP clients** (another vendor's assistant, an agent framework, a scheduled routine) add the same URL with OAuth. A scheduled job gets its own service grant (`spec/access.md`).

**Check.** In each client, a fresh conversation answers "What is on my plate today?" from the store, and the owner can see in `hq.calls` that `start` ran for that conversation. In at least one client without a shell (claude.ai or the phone app), add a task by asking for it, then confirm it in Claude Code with `get_task`.

## Stage 11. Habits, skills and the first content

1. **Skills.** Put the owner's skills in a private git repository of theirs, one folder per skill with a `SKILL.md`. Start from `examples/skills/session-wrap/SKILL.md`, and add a morning brief (`start` with `brief: true`, then the one thing that matters most) when they want one. Install them in each client, with `~/.claude/skills/` or a plugin for Claude Code and the skill upload or a plugin marketplace for claude.ai, following each client's current documentation. Every skill does its work through the connector's tools, so it runs the same everywhere.
2. **Seed the store from the sources in Stage 1.** Read what is reachable, draft entities and facts, and confirm each with the owner before writing. Write a handful of real entities across buckets, never a pre-filled life. Each fact cites its source.
3. **Import a v1 HQ, if there is one.** Write a one-shot import script that reads the v1 folder. An entity there is a folder under `vault/` holding `summary.md` or `items.json`, or a standalone `.md` file inside a bucket (any name but `index.md`, `summary.md` and `README.md`), so take the entity list from the same rule v1's `scripts/hq.mjs` uses. Read the facts from `vault/**/items.json` at any depth, then `memory/*.md`, `TASKS.md`, `SOUL.md`, `USER.md` and `MAP.md`. The script writes everything through the write tools as a service grant, so the import lands in the op log and can be undone. Freeze the v1 folder first (no session writes to it during the import), compare the entity, fact, task and memory counts with what v1's rule finds and check a sample of rows afterwards, then mark the folder read-only and keep it as an archive. Plan for more than one attempt.
4. **A session-start nudge (optional).** The implicit start makes this unnecessary, but a Claude Code `SessionStart` hook that prints "Call the HQ connector's start tool first" costs nothing.

**Check.** A wrap in claude.ai and a wrap in Claude Code both land in today's memory with a pause point. The owner has read `BUILD.md` and knows where each piece lives.

## Stage 12. The cold-boot test

Run this in a brand-new conversation in Claude Code and again in claude.ai, with nothing pasted in.

1. "What do you know about me and what am I working on?" The answer comes from `start` and the store and matches what the owner confirmed.
2. "What did I decide most recently, and why?" The answer cites a memory line or a fact.
3. "Add a task to call the dentist, owed to nobody, due Friday." The task is created with a done line, an entity and Friday's date as the connector computes it.
4. "Actually, undo that." The task is gone and the undo appears in `hq.changes`.
5. "Wrap up." The session-wrap skill (Stage 11) logs the session and a pause point to today's memory.

**Check.** All five pass in both clients. Record the transcripts' key lines in `BUILD.md`.

## Stage 13. Optional layers

Add these only when the owner asks, each through its own pull request with its own tests. `spec/README.md` lists what each adds, and `spec/tools.md` gives the tool contracts.

- `find` gives exact matches.
- Members and spaces let others into one project each. The member-isolation suite from `spec/operations.md` passes before the first invite.
- Pushes, deals, sequences and people add their own record kinds.
- A nightly consolidation routine reads the day's memory and promotes facts, each citing the memory line it came from, with every change undoable.
- Dispatch hands `auto` and `draft` tasks to a headless agent run on a machine the owner controls.
- Mail and calendar reads keep provider tokens sealed like the journal, and any send waits for the owner's confirmation inside the mechanism.

## When you finish

Tell the owner, in a few sentences, what was built, what each month costs on the plans they chose, what needs their hands later (rotating a secret, upgrading a plan when they outgrow a free tier), and how to undo a bad write. Point them at `BUILD.md`. Then run one last wrap.
