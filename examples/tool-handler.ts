// EXAMPLE. One write tool for a cloud HQ connector, written for hq-starter v2.
// It is not production code. It shows the shape spec/tools.md asks for:
//
//   * one tool per record kind, with an `action` and typed fields
//   * the start gate: a write refuses a conversation that has not called `start`
//   * one transaction per call, as the hq_writer role, opened by hq.begin_write
//   * validation that refuses with the rule it broke and how to fix the call
//   * a loose entity reference that resolves or refuses with the closest matches
//   * a call row for every call, ok or not, that holds no argument text
//
// It runs against examples/schema.sql with @modelcontextprotocol/sdk 1.x,
// zod and pg. Sign-in, the HTTP transport and `start` itself live elsewhere in
// the connector; here they arrive as the `CallContext` the transport builds
// after it has checked the access token.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import type { CallToolResult } from "@modelcontextprotocol/sdk/types.js";
import type { Pool, PoolClient } from "pg";
import { z } from "zod";

export interface CallContext {
  grantId: string;
  // An HMAC of the client's conversation id, or of its MCP session id when the
  // client names no conversation. Never the raw id.
  conversationKey: string;
  // "agent" for an assistant, or the person's name when they write by hand.
  author: string;
}

// A refusal is an ordinary tool result with isError set, so the model reads it
// and can correct its call. It always names the rule and the fix.
class Refusal extends Error {
  constructor(readonly rule: string, readonly fix: string, readonly what: string) {
    super(what);
  }
}

function refused(r: Refusal): CallToolResult {
  return {
    isError: true,
    content: [{ type: "text", text: `Refused: ${r.what}\nRule: ${r.rule}\nFix: ${r.fix}` }],
  };
}

function ok(result: unknown): CallToolResult {
  return { content: [{ type: "text", text: JSON.stringify(result, null, 2) }] };
}

// Runs fn in one write transaction for the caller's grant. Every setting is
// transaction-local, so this works through a transaction-mode pooler.
async function withWrite<T>(
  pool: Pool,
  ctx: CallContext,
  tool: string,
  fn: (db: PoolClient) => Promise<T>,
): Promise<T> {
  const db = await pool.connect();
  try {
    await db.query("begin");
    await db.query("set local role hq_writer");
    await db.query("select hq.begin_write($1, $2)", [ctx.grantId, tool]);
    const out = await fn(db);
    await db.query("commit");
    return out;
  } catch (err) {
    await db.query("rollback").catch(() => undefined);
    throw err;
  } finally {
    db.release();
  }
}

// Runs fn in one transaction as a read-side role. The connector's login role
// holds no privilege of its own, so every statement runs inside a role.
async function withRole<T>(
  pool: Pool,
  role: "hq_reader" | "hq_auth",
  grantId: string,
  fn: (db: PoolClient) => Promise<T>,
): Promise<T> {
  const db = await pool.connect();
  try {
    await db.query("begin");
    await db.query(`set local role ${role}`);
    await db.query("select set_config('hq.grant_id', $1, true)", [grantId]);
    const out = await fn(db);
    await db.query("commit");
    return out;
  } catch (err) {
    await db.query("rollback").catch(() => undefined);
    throw err;
  } finally {
    db.release();
  }
}

// The dispatcher runs the implicit start (spec/tools.md) before it calls any
// tool handler, so through the MCP endpoint a fresh conversation's first write
// gets start and the write. This gate refuses only a call that skipped it.
async function requireStart(pool: Pool, ctx: CallContext): Promise<void> {
  const { rows } = await withRole(pool, "hq_auth", ctx.grantId, (db) =>
    db.query("select 1 from hq.session_starts where conversation_key = $1 and grant_id = $2", [
      ctx.conversationKey,
      ctx.grantId,
    ]),
  );
  if (rows.length === 0) {
    throw new Refusal(
      "start comes first: a write refuses a conversation that has not called start",
      "call start, read what it returns, then repeat this call",
      "this conversation has not called start",
    );
  }
}

// Resolves "areas/home", "home" or "the boiler" to one entity, or refuses with
// up to five candidates. An exact path wins, then an exact slug (the last part
// of a path), then an exact title. A phrase links only when one entity clearly
// leads. Plain equality throughout, so "_" and "%" in a reference match only
// themselves.
async function resolveEntity(db: PoolClient, ref: string): Promise<{ id: string; spaceId: string; path: string }> {
  let exact = await db.query("select id, space_id, path from hq.entities where path = $1", [ref]);
  if (exact.rows.length === 0) {
    exact = await db.query(
      "select id, space_id, path from hq.entities where right(path, length($1) + 1) = '/' || $1",
      [ref],
    );
  }
  if (exact.rows.length === 0) {
    exact = await db.query("select id, space_id, path from hq.entities where lower(title) = lower($1)", [ref]);
  }
  if (exact.rows.length === 1) {
    const e = exact.rows[0];
    return { id: e.id, spaceId: e.space_id, path: e.path };
  }
  const ranked = await db.query(
    `select id, space_id, path, ts_rank(tsv, websearch_to_tsquery('english', $1)) as score
       from hq.entities
      where tsv @@ websearch_to_tsquery('english', $1)
      order by score desc limit 5`,
    [ref],
  );
  const [first, second] = ranked.rows;
  if (exact.rows.length === 0 && first && (!second || first.score >= second.score * 2)) {
    return { id: first.id, spaceId: first.space_id, path: first.path };
  }
  const near = (exact.rows.length > 1 ? exact.rows : ranked.rows).map((r) => r.path);
  throw new Refusal(
    "every task belongs to one entity, named so it resolves to exactly one",
    near.length
      ? `pass one of these as entity: ${near.join(", ")}`
      : "create the entity with the entities tool first, or pass an existing path",
    `entity "${ref}" does not name exactly one entity`,
  );
}

const input = {
  action: z.enum(["add", "close"]).describe("add a task, or close one that is done"),
  title: z.string().max(200).optional().describe("add: what has to happen, as a verb phrase"),
  done: z
    .string()
    .max(300)
    .optional()
    .describe("add: the end state a third party could check, such as 'The visit is on the calendar'"),
  entity: z.string().max(200).optional().describe("add: the entity's path, slug or name"),
  section: z.enum(["now", "week", "next", "waiting"]).optional(),
  autonomy: z.enum(["auto", "draft", "owner"]).optional().describe("auto: an agent finishes it; draft: an agent stops before anything external; owner: only the owner"),
  due: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/)
    .refine((d) => {
      const t = new Date(`${d}T00:00:00Z`);
      return !Number.isNaN(t.getTime()) && t.toISOString().startsWith(d);
    }, "due must be a real calendar date")
    .optional()
    .describe("add: YYYY-MM-DD, a real date"),
  id: z.string().regex(/^t_[0-9a-f]{6}$/).optional().describe("close: the task id"),
  evidence: z.string().max(500).optional().describe("close: what shows the done line holds"),
};

export function registerTasksTool(server: McpServer, pool: Pool, contextOf: (extra: unknown) => CallContext) {
  server.registerTool(
    "tasks",
    {
      title: "Tasks",
      description:
        "Add a task or close one. A task holds work that waits on the owner or on time. " +
        "add needs title, done and entity. close needs id and evidence.",
      inputSchema: input,
      annotations: { destructiveHint: false, idempotentHint: false },
    },
    async (args, extra) => {
      const ctx = contextOf(extra);
      const started = Date.now();
      let outcome: CallToolResult;
      try {
        await requireStart(pool, ctx);
        outcome = ok(await withWrite(pool, ctx, "tasks", (db) => run(db, ctx, args)));
      } catch (err) {
        if (err instanceof Refusal) outcome = refused(err);
        else if (isCheckViolation(err)) outcome = refused(fromDatabase(err));
        else {
          // Anything else still comes back as a tool result the model can read,
          // and still gets its call row. The write's transaction rolled back.
          console.error("tasks failed", err instanceof Error ? err.message : err);
          outcome = {
            isError: true,
            content: [{ type: "text", text: "Failed. The store raised an unexpected error and nothing was written. Try once more, then report it." }],
          };
        }
      }
      // The call row is written after the work, in its own short transaction,
      // because a refused write rolls back and would take the row with it. It
      // holds the action and the outcome, never the text the caller sent.
      await withRole(pool, "hq_reader", ctx.grantId, (db) =>
        db.query(
          "insert into hq.calls (grant_id, tool, ok, ms, detail) values ($1, 'tasks', $2, $3, jsonb_build_object('action', $4::text))",
          [ctx.grantId, !outcome.isError, Date.now() - started, args.action],
        ),
      ).catch((e) => console.error("call row failed", e instanceof Error ? e.message : e));
      return outcome;
    },
  );
}

type Args = { [K in keyof typeof input]: z.infer<(typeof input)[K]> };

async function run(db: PoolClient, ctx: CallContext, a: Args) {
  if (a.action === "add") {
    const missing = (["title", "done", "entity"] as const).filter((k) => !a[k]?.trim());
    if (missing.length) {
      throw new Refusal(
        "a task needs a title, a done line a third party could check, and an entity",
        `pass ${missing.join(" and ")}`,
        `add is missing ${missing.join(", ")}`,
      );
    }
    const entity = await resolveEntity(db, a.entity!);
    const { rows } = await db.query(
      `insert into hq.tasks (space_id, entity_id, title, done_line, section, autonomy, due)
       values ($1, $2, $3, $4, coalesce($5, 'next'), coalesce($6, 'owner'), $7::date)
       returning id, title, done_line, section, autonomy, due`,
      [entity.spaceId, entity.id, a.title!.trim(), a.done!.trim(), a.section ?? null, a.autonomy ?? null, a.due ?? null],
    );
    return { added: rows[0], entity: entity.path };
  }

  // close
  if (!a.id || !a.evidence?.trim()) {
    throw new Refusal(
      "a task closes only with evidence that its done line holds",
      "pass id and evidence, such as a confirmation number, a commit or a message id",
      "close needs id and evidence",
    );
  }
  const { rows } = await db.query(
    `update hq.tasks
        set status = 'done', evidence = $2, closed_at = now(), updated_at = now()
      where id = $1 and status in ('open', 'parked')
      returning id, title, done_line, evidence`,
    [a.id, a.evidence.trim()],
  );
  if (rows.length === 0) {
    throw new Refusal(
      "only an open or parked task can close",
      "check the id with get_task; a done or dropped task stays closed",
      `${a.id} is not an open task this grant can write`,
    );
  }
  await db.query("insert into hq.task_comments (task_id, author, body) values ($1, $2, $3)", [
    a.id,
    ctx.author,
    `Closed. Evidence: ${a.evidence.trim()}`,
  ]);
  return { closed: rows[0] };
}

// A constraint in the schema is the last line of defence. Its refusal still
// names the rule, taken from the constraint, so the caller can fix the call.
function isCheckViolation(err: unknown): err is { code: string; constraint?: string; message: string } {
  return typeof err === "object" && err !== null && (err as { code?: string }).code === "23514";
}

function fromDatabase(err: { constraint?: string; message: string }): Refusal {
  return new Refusal(
    `the store's constraint ${err.constraint ?? "(unnamed)"} refused the row`,
    "read spec/write-rules.md for the rule, correct the field, and call again",
    err.message,
  );
}
