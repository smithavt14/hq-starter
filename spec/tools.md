# The tool contract

The connector serves one MCP endpoint over Streamable HTTP. This file lists the tools, what each takes and returns, and the rules every tool follows. `examples/tool-handler.ts` implements one write tool to this contract, and `examples/start-response.json` is a sample `start` answer.

## Rules for every tool

- **One transaction per call.** A read runs in one transaction as `hq_reader` (repeatable read when it reads more than one table), so its answer is one consistent snapshot. The role has no privilege to change content, and the transaction stays writable only so it can insert its own call row. A write runs in one read-write transaction as `hq_writer`, so it lands whole or not at all.
- **A role per transaction.** The transaction starts with `set local role hq_reader` (or `hq_writer`, or `hq_auth`) and names the grant with a transaction-local setting. The connector's login role holds no privilege of its own. Every setting is transaction-local because a pooler in transaction mode does not keep session settings, and some poolers drop connection-time options without an error.
- **Row-level security decides what a grant sees.** A tool never filters by owner or member in code as its only guard. The policies do it, and the tests check them (operations.md).
- **Dates come from the connector.** The connector holds the owner's time zone and computes "today" itself. A client never computes a date, because a date derived from UTC rolls over in the evening and files the day's memory under tomorrow.
- **A call row for every call.** Each call writes a row to `calls` with the grant, the tool, success, the time it took and a small `detail` (the action, counts). The row never holds the arguments' text or the answer. A read inserts it in its own transaction. A write inserts it in a short transaction after the work, because a refused write rolls back and would take the row with it.
- **Errors the model can use.** Validation failures and refusals come back as a normal tool result with `isError: true`, so the model reads them and corrects its call. A protocol error is only for a malformed request.
- **Bounded answers.** Every answer has a bound. Lists page, documents page, and `start` stays well under the size at which clients start truncating or saving results to files (see the note under `start`).

## `start`

The first call in every conversation. The MCP server's `instructions` tell clients to call it first, and the tool description says so too.

Takes `brief` (boolean, default false).

It returns these fields.

| Field | Holds |
|---|---|
| `spec` | The spec version the connector implements, such as `hq-starter 2.0.0` |
| `connector` | The deployed commit and the MCP protocol version, so a scheduled job can check what it talks to |
| `now` | Date, time, weekday and IANA zone, in the owner's time zone |
| `grant` | The caller's principal kind and scopes |
| `manual` | The "Calling HQ's tools" section of `AGENTS.md` in the store: the client-facing rules, short |
| `soul`, `user` | The opening sections of `SOUL.md` and `USER.md` (voice and hard lines; basics and working style). `get_document` reads the rest |
| `memory` | The three newest daily memory files dated today or earlier, newest first. Each file is cut to its last 6,000 characters, with `truncated` set and the full file one `get_day` away |
| `memory_tasks` | The task ids those files mention, newest mention first, with each task's current status and its title cut to 120 characters, so stale mentions are visible. At most 50, with `more` counting the rest |
| `state` | Counts: overdue, due today, owed to others, waiting, stale, writes today. With `brief: true`, the rows behind each count |
| `pickup` | One suggestion for how to open the conversation: the single thing that matters most, or an open question. Never a list of counts |

**The implicit start.** Some clients skip `start` however the instructions are worded. When a conversation's first call is to any other tool, the connector runs `start` first, then the tool, and returns the tool's result followed by the start output. Two first calls at once run one start between them.

**Keying a conversation.** Some clients send a conversation id in each call's `_meta`. Use it when present, because a client may share one MCP session across several conversations or open a new session when a conversation resumes. Fall back to the MCP session id when no conversation id arrives. Store an HMAC of the id under a server secret, never the id itself.

**Size.** Keep the default `start` lean (tens of thousands of characters at most). Claude Code saves a tool result over about 50,000 characters to a file unless the tool declares a larger limit in its `tools/list` entry (`_meta["anthropic/maxResultSizeChars"]`), and other clients have their own limits. Put the large lists behind `brief: true`.

## Reads

| Tool | Takes | Returns |
|---|---|---|
| `now` | nothing | Date, time, weekday and zone in the owner's time zone |
| `search` | `query`, `in` (`all`, `vault`, `memory`, `transcripts`, `entities`), `mode` (`blended`, `text`, `vector`), `limit` (1 to 50, default 10) | Ranked facts and documents, each with a ref (fact id or path), an excerpt, a score, and for documents `updated` and `status`. `in: entities` returns entity paths ready to pass as `entity`. search.md has the ranking |
| `get_entity` | `ref` (path, slug, title or phrase), `history` (boolean) | The entity's summary and its active facts, plus superseded facts when `history` is true. An unplaceable ref refuses with the closest five entities |
| `get_document` | `path`, `offset`, `limit` (at most 200,000 characters), `version` | The body slice, `sha256`, `version`, `chars`, `truncated`. Page by raising `offset` by the length returned until `truncated` is false |
| `list_documents` | `prefix`, `limit`, `offset` | Paths, kinds, sizes and dates under the prefix, no bodies |
| `get_day` | `date` | That day's memory file, its transcripts, and the tasks created, touched or closed on it |
| `list_tasks` | `status`, `section`, `entity`, `owed`, `due_before`, `limit` (default 100, at most 500), `offset` | Tasks and a `total`. Page until `offset` reaches `total` |
| `get_task` | `id` | The task with every field and its comments |

## Writes

Each record kind has one tool with an `action` and typed fields. A small set of tools keeps the tool list cheap for clients that load every tool's schema into context, and the `action` keeps each call readable in the op log.

| Tool | Actions |
|---|---|
| `tasks` | `add` (title, done, entity or `new_entity` with type, name and summary, section, autonomy, owed_to, due, tags), `set` (any field but status), `move` (section), `park` (why), `close` (evidence), `drop` (why), `reopen`, `comment` (body) |
| `notes` | `note` (text, and optionally entity, category, source; with no entity it appends to today's memory), `supersede` (fact id, the corrected sentence) |
| `entities` | `create` (path or type and name, title, summary), `update` (summary, title), `archive` (moves the path under `archives/`, keeps every fact) |
| `documents` | `create` (path, body), `edit` (path, old, new, sha256 of the version read; `old` must occur exactly once), `replace` (path, body, sha256) |
| `undo_writes` | `from`, optional `to` and `grant`. Reverses the caller's write transactions in the window, newest first. audit-and-undo.md has the rules |

The journal layer adds `get_journal` (date or range, needs the journal scope) and `write_journal` (date, text, mode `create` or `append`).

**Several ids in one call.** The task actions that change status or section (`move`, `park`, `close`, `drop`, `reopen`, `set`) take up to 100 ids. They change in one transaction, so one bad id refuses the whole call with one line per problem, and `undo_writes` takes the call back whole.

**What a write returns.** The changed record as stored, with its id, plus any id the write created. An agent reports from this answer and never from what it meant to write.

## Refusals

A refusal is the connector saying no to a write that breaks a rule. Every refusal has three parts, and the text format is the same everywhere.

```
Refused: <what was wrong with this call>
Rule: <the rule, in one sentence>
Fix: <what to send instead>
```

- A refusal never partially applies. The transaction rolls back.
- A refusal that comes from a schema constraint still names the rule. The connector maps the constraint's name to the rule's sentence.
- A refused entity reference lists up to five candidates, so the agent can pick one instead of guessing a path.
- The manual tells agents to correct the arguments and call again, and never to route around a refusal by writing somewhere else.

write-rules.md lists the rules the refusals enforce.

## The call log and activity

The owner can read `calls` and `changes`. A read tool over them is optional and useful for a brief. `activity` with a baseline time returns what the owner did since (task changes, comments, decisions), leaving out the agent's own writes.

## Optional tools

| Tool | Layer | Contract |
|---|---|---|
| `find` | Exact match | `text`, `in`, `prefix`, `match_case`, `after`. Returns every current document, fact and record containing the text exactly, with a `total`, a digest of the whole match set, one page and `next`. A page whose digest differs from its cursor's says `changed`, so the caller starts over. Never reads the journal |
| `pushes`, `deals`, `sequences`, `people` | Optional records | One tool each with actions, as for tasks |
| `dispatch`, `dispatch_status` | Dispatch | Queue an open `auto` or `draft` task for a headless agent run on a machine the owner controls; read its progress |
| `skill` | Skills over the connector | List skills, or return one skill's `SKILL.md` and its files, for clients that load no plugins |
| `mail`, `calendar` | Mail and calendar reads | Owner-only reads with sealed provider tokens; no send tool without an explicit confirmation step the owner answers |
