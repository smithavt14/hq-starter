# The default spec

Version 2.0.0. This folder is the specification an agent builds a cloud HQ from. AGENTS.md at the repo root is the order to build it in, and `examples/` holds short files that show the shape of the hard parts. Where this spec and an example disagree, the spec wins.

A cloud HQ is one Postgres store behind one remote MCP connector. Every client (Claude Code, claude.ai on the web, desktop and phone, other agents and scheduled jobs) reads and writes the store through the connector's tools, and nothing else touches the tables. The connector enforces the rules, so a rule holds in every client whether or not the agent in that client remembers it.

## The files

| File | What it specifies |
|---|---|
| [data-model.md](data-model.md) | The tables, what each holds and why, and the PARA layout of entities |
| [tools.md](tools.md) | The tool contract: `start`, the reads, the writes, paging, refusals and the call log |
| [access.md](access.md) | Sign-in (OAuth 2.1 with dynamic client registration), grants and scopes, the owner, members and services, and the sealed journal |
| [write-rules.md](write-rules.md) | The rules every write passes: done lines, entities, supersede, living pages, the start gate and external actions |
| [audit-and-undo.md](audit-and-undo.md) | The op log, the write gate and `undo_writes` |
| [search.md](search.md) | Full-text and vector search, how they blend, and how embeddings stay current |
| [operations.md](operations.md) | Hosting, migrations only from CI, secrets, backups, testing and cost |

## Core and optional layers

The core is what every cloud HQ needs on day one. An optional layer adds a capability on top of the core without changing it, so it can come later or never. Each file marks its optional parts.

| Layer | Status | What it adds |
|---|---|---|
| Store, connector and sign-in | Core | Postgres, the MCP endpoint, OAuth 2.1, the owner's grant |
| `start` and the read tools | Core | Context at the top of every conversation, recall, paging |
| Write tools with refusals | Core | Tasks, facts, entities, documents, each checked by the connector and the schema |
| Op log and undo | Core | Every write attributed and reversible |
| Search | Core | Full-text search on day one; embeddings and the blended rank in the same build |
| Backups | Core | The host's backups plus an export you can restore from |
| Journal | Optional | A sealed, separately scoped place for private reflection |
| Members and spaces | Optional | Other people invited into one shared project each |
| Exact match (`find`) | Optional | Proof that a string appears, with every match and paging |
| Pushes, deals and sequences | Optional | Grouped efforts, paid work, and follow-ups to asks the owner sent |
| Nightly consolidation | Optional | A scheduled agent that promotes facts from the day's memory, each citing its source line |
| Dispatch | Optional | A task handed to a headless agent run, which reports progress as task comments |
| Mail and calendar reads | Optional | The owner's inbox and calendar through the same connector, with sealed tokens |
| Skills over the connector | Optional | Skills served by a read tool, for clients that load no plugins |

## What this spec decides for you

These defaults are chosen so a fresh agent can build without asking. Each has a reason in the file that sets it, and the person can override any of them in the interview.

- **The store is Postgres 15 or newer with pgvector.** Supabase is the default host because it bundles Postgres, pgvector, a built-in embedding model and file storage. Neon or any managed Postgres works with a different embedding route.
- **The connector is a TypeScript web app** on the official MCP TypeScript SDK, deployed to a serverless host. Vercel is the default. Cloudflare Workers, Fly.io or a Supabase Edge Function also work.
- **Sign-in is OAuth 2.1 run by the connector itself**, with Google or GitHub as the identity provider behind an invite list.
- **Every rule that can live in the schema lives there.** A rule the schema cannot hold lives in the connector. A rule that needs judgment lives in a skill. Prose in a manual holds only taste.

## Version

This is spec 2.0.0. The connector reports the spec version it implements in `start` (`spec`), so a session can tell which rules apply. A change that removes or renames a tool or a field is a major version; a new optional layer or a new field is a minor one.
