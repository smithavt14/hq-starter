# The op log and undo

Every write is attributed to a grant and recorded with the full before and after of each row it changed, and any write can be reversed. Agents write freely because of this. A store where a bad write costs a manual repair needs an approval step in front of every write; a store with undo needs one only in front of actions that leave the system, such as a send.

`examples/schema.sql` implements all of this in about 150 lines, and `examples/schema-check.sql` tests it.

## The write gate

A write transaction starts with `select hq.begin_write(<grant>, <tool>)`. The function runs as the table owner. It refuses a grant that is revoked, lacks the `write` scope or belongs to a disabled principal, and otherwise records the transaction id, the grant and the tool in `write_txs`. Only the table owner can read or change `write_txs`, so a write cannot claim to be another grant by setting a variable.

## The audit trigger

An `after insert or update or delete` trigger on every content table (`entities`, `facts`, `documents`, `tasks`, `task_comments`, `journal_entries`, and each optional record table) appends one row to `changes` per changed row.

| Column | Holds |
|---|---|
| `tx_id` | The transaction, so one tool call's changes group together |
| `grant_id`, `tool` | Who wrote, through which tool, read from `write_txs` |
| `table_name`, `row_id`, `op` | Which row and how |
| `before`, `after` | The whole row as JSON, before and after |

The trigger refuses any change in a transaction that did not pass `hq.begin_write`, so there is no write path that skips the log. Only the trigger writes to `changes`, and the trigger function cannot be attached by a connector role to a table of its own.

The journal's audit rows hold sealed bytes, never plaintext, since the trigger sees only what was stored.

## `undo_writes`

`undo_writes` reverses the caller's write transactions in a time window, newest first, whole transactions only. For each transaction it calls `hq.undo_tx`, which follows these rules.

- It refuses when the transaction was already undone.
- It locks every row the transaction touched, then refuses when a later transaction changed any of them, and names that transaction, so the caller undoes the later one first or leaves both. A later transaction that was itself undone, and the undo that reversed it, no longer block. The lock comes first so that a write still in flight on one of the rows commits and is seen.
- It refuses when the caller is neither the transaction's principal nor the owner.
- It refuses when the caller's grant could not make the reversing change itself today, such as a row in a space it can no longer write, or a journal entry on a grant without the `journal` scope.
- It reverses each change in reverse order, deleting an insert, putting back an update's columns and re-inserting a delete.
- It moves a document forward one version carrying the old body, so every version number stays unique and the version history stays complete.
- It runs inside its own write transaction, so the undo itself lands in `changes` and can be undone.

Only the owner undoes another principal's writes.

## The call log

`calls` has one row per tool call, ok or not, with the time it took. Together with `changes` it answers "what did the agents do today, through which tools, and what did it cost in time". `start` with `brief: true` can summarise the day's writes by grant and tool for the owner. A call row never holds argument text, because the log would otherwise become a second, unsealed copy of everything, the journal included.

## Rehearse it

Test undo against real data before trusting it. Copy the store to a scratch database, run a day's worth of real writes through the tools, undo them all, and compare every table with the copy taken before. Anything that differs is a bug in undo, and it is far cheaper to find on a copy.

## Optional hardening

- **Admission control.** Add a one-row table that every writer locks shared and a maintenance job (an import, a restore) locks exclusively, so the job waits for writes in flight and every new write refuses while it runs.
- **Row locks over advisory locks.** Take every lock as a row lock on a table in the `hq` schema, inside a function only the role that needs it may run. Advisory locks share one keyspace with every login on the server, so any role that can connect can take the same key and block a write.
- **A write checkpoint.** Keep a one-row counter that every write transaction updates, so checkpoints follow commit order. An export that reads checkpoint N in its snapshot then holds every write up to N, and a restore can say exactly what it restored to.
