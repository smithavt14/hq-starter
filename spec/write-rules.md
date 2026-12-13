# Write rules

Every write passes these rules. Each one is enforced as low down as it will go, which means the schema first, then the connector, then a skill, and prose in the manual only for taste. A rule an agent has to remember fails the first time a session forgets it; a rule the store enforces holds in every client.

| Rule | Enforced by | Refusal says |
|---|---|---|
| Every write names a live grant with the `write` scope | `hq.begin_write`, the audit trigger | this grant cannot write |
| A write refuses a conversation that has not called `start` | Connector (the start gate) | call start first |
| A task has a title, a done line and an entity | Schema (`not null`, `check`), connector | add is missing done |
| A task closes only with evidence | Schema (`check`), connector | close needs evidence |
| Content is never deleted | Privileges (no `delete` grant on content) | status ends at done or dropped; facts are superseded |
| A fact changes by supersede | Schema (a trigger refuses any change to a fact's sentence, category, source or entity) | use notes action supersede |
| An entity reference resolves to exactly one entity | Connector | the five closest entities |
| One current page per topic, and only the undated file | Schema (partial unique index, `check`) | a current page for this topic exists |
| A document edit names the version it read | Connector, trigger | the page moved since you read it |
| Dates are the owner's dates | Connector | (no refusal; the connector supplies them) |
| External actions wait for the owner's yes | Connector (no send tool without a confirmation step), manual | (no tool exists to refuse) |

## Done lines

Every task carries a done line, an end state a third party could check. "The visit is on the calendar" passes; "work on the boiler" does not. The done line is the acceptance test for whoever finishes the task, human or agent, and closing a task means supplying evidence that the line holds. A task an agent creates always carries one. A capture the owner types by hand may start without one only if the interface asks for it before the task can move to `now`.

## Entities

A task, a fact and a person always belong to an entity. The connector resolves a loose reference in this order, and the first rule that gives exactly one entity wins.

1. A path that exists is kept as given.
2. A slug (the path's last part) or an exact title that one entity has links to it.
3. A phrase goes to search over entity summaries, and links only when one entity scores well ahead of the next and the full-text half matched every word of the phrase.
4. Anything else refuses with up to five of the closest entities.

A write may create the entity in the same call (`tasks` action `add` with a new entity's type, name and summary), which refuses when the slug already exists. A path is never guessed.

## Supersede, never delete

Facts are superseded. Tasks end at `done` or `dropped`. Entities move to `archives/`. Documents keep every version. The only path that removes a row is `undo_writes`, which reverses a write and is itself recorded. This keeps history answerable ("what did we think in October, and when did it change") and makes every mistake recoverable.

## Living pages

A strategy, a plan or a proposal that gets revised is one undated document (`vault/projects/portfolio-refresh/plan.md`) whose front matter says `status: current`, edited in place. A dated or versioned copy starts with `status: draft of <path>` or `status: replaced by <path>`, naming the current page.

- The schema holds one current page per topic. A topic is the path with any trailing date, `-vN` or `-draft` removed, so `plan.md` and `plan-2026-10-19.md` share one.
- Only the undated file may be current.
- A `draft of` or `replaced by` line must name a document that exists. The connector checks this inside the write transaction.
- A new dated copy of a topic whose page is current must say what it is. The connector refuses an unmarked one.
- An edit is checked only when it changes the status, so pages written before the rule keep taking edits.
- Search ranks the current page above its drafts and never drops a draft (search.md).

Without this rule, an agent asked for "the plan" finds three plans and picks the one with the best keyword overlap.

## Edits name the version

`documents` action `edit` takes `old` (text that occurs exactly once), `new`, and the `sha256` the agent read. When the page moved since that read, the edit refuses and the agent reads again. Two sessions editing one page therefore never overwrite each other silently.

## The start gate

Write tools refuse a conversation that has not called `start`. With the implicit start (tools.md) this almost never fires in practice, but it guarantees that every write comes from a session that has seen the manual's rules and today's date.

## External actions

Email, messages, posts, comments, purchases, payments and anything else other people see are drafted, and wait for the owner's yes in the conversation. The default connector has no send tool. A layer that adds one (mail, sequences) puts the confirmation in the mechanism. The send tool returns a preview first and acts only on a second call that carries the confirmation the owner gave, or it uses the client's form support (MCP elicitation) so the owner answers the form directly. A scheduled job never sends on its own unless the owner set up that exact send, with its text approved.

## Agents propose, the owner disposes (optional)

When an agent believes a task is done but cannot prove it, it proposes the close with evidence instead of closing. The owner accepts or rejects proposals in an interface the agent has no tool for. A proposal with evidence may auto-apply after a grace period because the op log makes review after the fact real; a proposal to drop never auto-applies, since dropping is subtractive.
