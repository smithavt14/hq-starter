# Data model

`examples/schema.sql` implements the core of this file and `examples/schema-check.sql` tests it. Everything lives in one Postgres schema, `hq`, which the host's auto-generated REST API does not expose. The connector is the only way in.

## Four kinds of memory

A cloud HQ keeps the same four layers as the file-based v1, moved into tables.

| Layer | Table | Answers | Changes |
|---|---|---|---|
| Knowledge graph | `entities`, `facts` | What is true about a person, project, company or area | When something durable is learned |
| Daily log | `documents` with kind `memory` | What happened, and when | Continuously, one file per day |
| Prose | `documents` with kind `vault`, `transcript` or `manual` | Plans, strategy pages, transcripts, the manual itself | When revised, with every version kept |
| Work that waits | `tasks`, `task_comments` | What needs the owner, or needs time | When work is promised, moved or finished |

The manual (`AGENTS.md`), the agent's voice (`SOUL.md`) and the owner's profile (`USER.md`) are documents of kind `manual`. They live in the store, so `start` serves them to every client and no machine needs a file copy.

## Entities

An entity has a PARA path that says what bucket it lives in.

- `projects/<slug>` is an effort with an end, such as `projects/kitchen-renovation`.
- `areas/<slug>` is an ongoing responsibility, such as `areas/health`. People live under `areas/people/<slug>` and companies under `areas/companies/<slug>`.
- `resources/<topic>` is reference material kept for later.
- `archives/<slug>` is anything finished or dormant. Archiving moves the path and keeps every fact.

Each entity has a `type`, a `title` and a `summary`, the paragraph `get_entity` returns before the facts. The schema checks the path's shape. The connector resolves a loose reference ("dana", "the kitchen") to one entity or refuses with the closest five, so an agent never invents a path.

## Facts

A fact is one sentence about one entity, with a `category` and a `source` that says where it came from (a memory line, a transcript, a message id). The schema fixes the categories as `context`, `decision`, `status`, `milestone`, `lesson`, `preference`, `relationship` and `technical`.

A fact is never edited or deleted. When it changes, the connector writes the new fact and marks the old one `superseded` with `superseded_by` pointing at the new one, so "what did we believe in October" stays answerable. Search and `get_entity` read active facts only, unless asked for history.

## Documents

A document has a unique `path` ending in `.md`, a `kind`, a `body`, a `sha256` of the body and a `version`. Every change to the body adds a row to `document_versions`, and the version number only moves forward by one, which a trigger enforces. An edit names the `sha256` it read, so two sessions editing one page cannot overwrite each other.

- **Daily memory** is `memory/YYYY-MM-DD.md`, dated in the owner's time zone. A `notes` call with no entity appends a timestamped line to today's file and creates it when missing.
- **Living pages** carry a `status` from their front matter, which is `current`, `draft`, `draft of <path>` or `replaced by <path>`. The schema keeps one current page per topic, and only the undated file may be current. write-rules.md has the full rule.
- **Transcripts** hold meeting or voice-memo text by date, so search can reach them.

## Tasks

A task holds work that has to wait, because it needs the owner (a decision, a signature, anything external) or needs time (a reply, a deadline). Work an agent can finish now is done now and never becomes a task.

| Column | Holds |
|---|---|
| `id` | `t_` and six hex characters |
| `title` | What has to happen, as a verb phrase |
| `done_line` | The end state a third party could check, such as "The visit is on the calendar". Required |
| `entity_id` | The entity the task belongs to. Required |
| `status` | `open`, `parked`, `done` or `dropped`. A task is never deleted |
| `section` | `now`, `week`, `next` or `waiting` |
| `autonomy` | `auto` (an agent finishes it), `draft` (an agent stops before anything external) or `owner` (only the owner) |
| `owed_to` | Who the work is owed to, when it is a promise. Owed work outranks the owner's own when due |
| `due` | A real deadline, taken from the data or set by the owner, never a time budget |
| `evidence` | What shows the done line holds. Required to close |

Progress notes go in the entity, and `task_comments` holds the conversation about a task. Comments carry an `author` so a session can tell the owner's words from an agent's.

## The journal (optional layer)

`journal_entries` holds one sealed entry per date. The connector encrypts each entry with AES-256-GCM before it reaches Postgres, using a key that lives only in the host's secret store and in an offline copy, with the entry date as associated data. The database never holds plaintext, and search, exports, embeddings and `find` never read the table. access.md has the scope rules. A lost key loses the journal once the store is its only copy, so the offline copy is part of setup.

## Who and the audit

`principals`, `invites`, `memberships`, `oauth_clients`, `grants`, `access_tokens`, `retired_refresh` and `session_starts` hold sign-in and access, specified in access.md. `calls`, `write_txs`, `changes` and `undone` hold the audit, specified in audit-and-undo.md. `embeddings` holds search vectors, specified in search.md.

## Spaces (optional layer)

Every content row carries a `space_id`. A single-person HQ has one space, `personal`, and never thinks about it. Sharing a project with someone creates a second space, gives that person a membership in it, and assigns the project's entities, facts, documents and tasks to it. A row written later goes to the space of its entity, and the schema holds tasks and facts to it with a foreign key on the entity's id and space together. Row-level security does the rest, so a member's tools see exactly the spaces they belong to. Building the column in from day one means sharing later needs no migration.

## Optional record kinds

Each of these is a table of its own, added by its own migration, with the same audit trigger and policies as the core tables.

- **Pushes** group tasks into one effort with an optional `outcome` and an optional `ends` date, which is a real deadline or empty.
- **Deals** hold anything that gets the owner paid, with a stage, a value and a next step.
- **Sequences** hold the follow-ups to an ask the owner sent, as steps with planned dates. The owner approves each step's text before it can go out.
- **People** hold contact cadence (last contact, how often to be in touch), separate from the person's entity. A `last_contact` is written only when it can be pointed at; a guessed recent date hides a neglected relationship, while a null shows as cold.

## Why tables with columns

The v1 HQ kept tasks in a markdown file and facts in JSON files, and the HQ this repo distills first moved them into Postgres as JSON blobs to stay faithful to those files. A fresh build has no files to stay faithful to, so it uses real columns with `check` constraints. That moves rules like "a task has a done line" from a sentence an agent must remember to a constraint the database enforces, which is the cheapest place a rule can live.
