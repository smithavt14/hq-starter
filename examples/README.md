# Examples

These files are examples, written fresh for hq-starter v2. Each one shows the shape of a part that is easy to get wrong, and none of them is a complete connector. Your agent builds the rest from `spec/`, in the order AGENTS.md gives.

| File | Shows | Checked how |
|---|---|---|
| [schema.sql](schema.sql) | The core tables, row-level security, the write gate, the audit trigger and `hq.undo_tx` | Applied to Postgres 15 with pgvector |
| [schema-check.sql](schema-check.sql) | Assertions against the schema: refusals, member isolation, living pages and undo | Run against the schema above; each expectation was also broken on purpose to see it fail |
| [tool-handler.ts](tool-handler.ts) | One write tool (`tasks`) on the MCP TypeScript SDK: the start gate, one transaction per call, refusals that name the rule, the loose entity lookup and the call row | Type-checked against `@modelcontextprotocol/sdk` 1.32, `zod` 4 and `pg` 8, and called through an in-memory MCP client against the schema |
| [start-response.json](start-response.json) | A sample answer from `start`, with invented data | Valid JSON; fields match spec/tools.md |
| [skills/session-wrap/SKILL.md](skills/session-wrap/SKILL.md) | A wrap skill that runs entirely on the connector's tools, so it works in every client | Read against spec/tools.md |

Run the schema check on a throwaway database:

```sh
createdb hq_check
psql -v ON_ERROR_STOP=1 -d hq_check -f examples/schema.sql
psql -v ON_ERROR_STOP=1 -d hq_check -f examples/schema-check.sql
dropdb hq_check
```

The last line of a passing run is `schema-check: all expectations held`.
