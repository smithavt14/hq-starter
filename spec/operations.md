# Operations

How a cloud HQ is hosted, changed, backed up and tested. Prices and limits here were read from the providers' pages on 2026-12-13 and change often, so check them before relying on them.

## Hosting

| Part | Default | Why | Alternatives |
|---|---|---|---|
| Postgres | Supabase | Postgres, pgvector, a built-in embedding model, file storage and a pooler in one project | Neon, or any managed Postgres 15+ with pgvector, with embeddings from another provider |
| Connector | A Next.js or plain TypeScript app on Vercel | Serverless functions, an "after response" hook for embedding, encrypted environment variables, preview deploys | Cloudflare Workers, Fly.io, or a Supabase Edge Function |
| Identity | Google or GitHub OAuth app | Free, and the person already has an account | Any OpenID Connect provider |
| Code | A private GitHub repository the person owns | CI for migrations and tests | Any git host with CI and protected environments |
| Backup export | A second private repository | Text files, readable without the store, a route back to files | Any object store |

Connect to Supabase through its pooler. Session mode (port 5432) keeps session settings; transaction mode (port 6543) does not, and the pooler drops startup options such as `PGOPTIONS` without an error. The connector sets everything with `set local` inside each transaction, which works in both modes. Verify TLS against the provider's root certificate instead of turning verification off.

## Cost

| Item | Free tier (as read 2026-12-13) | When you outgrow it |
|---|---|---|
| Supabase | 2 active projects, 500 MB database, 1 GB file storage, 5 GB egress, 500,000 Edge Function invocations a month. Backups are not included. A free project is paused after a week with no activity | Pro is $25 a month with 8 GB of database disk, 250 GB egress and daily backups kept 7 days |
| Vercel | Hobby is free for personal, non-commercial use, with functions up to 300 s. Cron jobs run at most once a day on Hobby | Pro is $20 a month per member, with cron down to once a minute |
| Google or GitHub OAuth | Free | |
| GitHub private repos and Actions | Free for private repos within the monthly Actions minutes | |

A personal HQ with text only fits the free tiers for a long time. Two things push it out, file uploads (a few hundred photos or PDFs fill 1 GB) and the need for backups, which the free database plan does not include. The export below is a backup either way, and on the free tier it is the only one.

On Vercel Hobby, scheduled jobs that need to run more than once a day (the embedding sweep, an hourly export) run from somewhere else, such as Supabase's `pg_cron` calling the connector's job endpoint with `pg_net`, a scheduled GitHub Actions workflow, or Vercel Pro.

## Migrations only from CI

Schema changes are numbered SQL files in `db/migrations/`, applied in order, each recorded in a ledger table. They apply only from CI.

1. The first migration may be applied from the person's machine once, to prove the pipeline.
2. After that, a workflow applies pending migrations when a pull request merges to `main`. The owner database URL is a secret in a protected CI environment that only `main` can use.
3. Once a migration has applied through CI, delete the owner URL from every laptop.

A migration never manages its own transaction (`begin`/`commit` inside the file). The runner wraps each file in one transaction with its ledger row, so a failed migration leaves nothing behind. A dry run that wraps a file with its own `commit` in `begin ... rollback` commits anyway.

## Deploys

- The connector deploys from `main`. Build it (`next build` or the equivalent) before every push, since a dev server hides build-time errors.
- Before the first production write, read the production environment's variable names (never their values) and compare them with the list the code needs. A missing variable in production is the most common reason a working preview fails live.
- After each deploy, call `start` from a real client and check that `connector.commit` names the commit you pushed. A long-running process keeps old code in memory, so "the fix is merged" is not evidence that the fix is running.

## Backups and the export

1. **The host's backups.** On a paid database plan, daily backups come with it. Turn on point-in-time recovery if the plan offers it and the budget allows.
2. **The export.** A scheduled job writes the store to a private git repository as plain files (`vault/`, `memory/`, `tasks.jsonl`, `facts.jsonl`, the manual), one commit per run at one write checkpoint. The journal is exported sealed or not at all.
3. **Incremental, and cheap when it fails.** Each run opens one repeatable-read transaction, takes `hq.export_upto()`, and asks `hq.changed_rows(<the last run's upto>, <this run's upto>)` for every row that finished changing in between. It re-reads those rows, writes the ones that exist, deletes the files of the ones an undo removed, and stores this run's upto once its commit lands. The cursor is a transaction id below the snapshot's oldest open transaction, because change ids follow insert order, and a transaction still open when a run starts would otherwise slip behind a cursor built from them. A full read runs at most once a day and catches anything the feed missed. A run that fails must not retry a full read on a short schedule; that turns a broken export into gigabytes of egress a day.
4. **Restore drill.** Before the store becomes the only copy of anything, restore the export into a scratch database (or a scratch folder) and compare it with the live store table by table. Repeat after any change to the export.

The export doubles as the route back to a file-based HQ, and as the input to any future migration.

## Testing

- **A throwaway database per test file.** The suite creates a database, applies every migration, runs, and drops it. Give each parallel run (and each agent building in parallel) its own database name, since one run's migration can replace a function another run is testing.
- **Row-level security as each principal.** Run every policy as the owner, a member, a service grant and a revoked grant, and check what each sees and may change.
- **Member isolation.** Sign in as a member of one space and call every tool listed to it with arguments aimed at the owner's rows. Every answer stays inside the member's space, every row outside it stays unchanged, and the journal tools are absent from the member's tool list.
- **Refusals.** One test per rule in write-rules.md that sends the bad call and checks the refusal names the rule.
- **Undo.** Write, undo, and compare every row with the state before. Check that an undo under a later change refuses.
- **Real size.** Write one test with production-sized data (thousands of facts, a 1 MB document, a long transcript), and run one dry run against a copy of the real store before any change that reads everything. Tiny fixtures hide buffer limits and timeouts.
- **Latency.** Measure `start` and each search mode from a client, 50 calls each, and keep the 95th percentile under a second.
- **A real client.** Connect a real client (Claude Code with `claude mcp add --transport http`) and run the cold-boot test in AGENTS.md. A test through a client's in-app connector proves only what that client supports today.

## Watching it

- Read the host's usage page weekly in the first month, for database size, egress and function time. A sudden rise in egress usually means a job is re-reading the store in a loop.
- Log one line per tool call with the tool, the grant's label, success and time, never arguments.
- `start` can carry a short health block for the owner (export age, embedding backlog, disconnected integrations), so problems surface in the next conversation instead of a dashboard nobody opens.
