# Search

Recall is the reason a memory store exists, so search ships in the core. It blends two signals. Full-text search finds the words the agent typed, and vector search finds what they meant. Each one alone misses things. Full text misses "the boiler" when the page says "heating", and vectors rank a fact with the right mood above the page with the exact name.

## Full text

- Each searchable table has a generated `tsv` column and a GIN index. The example schema weights a document's path at A and its body at B, and an entity's title at A and its summary at B, so a hit on a name outranks a hit in passing.
- Postgres caps a `tsvector` near 1 MB, so the document column indexes the first 400,000 characters. `find` (optional) reads whole bodies for exact matches past that cut.
- Facts are searched by their sentence and, through a join or an extra weighted column, by their entity's title, so "Dana" finds facts about Dana that never name her.
- Queries go through `websearch_to_tsquery`, which accepts what people type.

## Vectors

- **The default model is gte-small (384 dimensions)**, which Supabase serves through a built-in AI inference API inside an Edge Function, with no third-party key and no per-call bill beyond the function invocation. Any embedding model works; change the column's dimension to match.
- The embedding function reads no data and refuses any call without a shared secret in a header.
- `embeddings` holds one row per fact and per document chunk, keyed by source, source version and chunk number, with an HNSW index on cosine distance.
- Chunk documents by heading and paragraph into pieces of a few hundred words, with the document's path and heading prefixed to each chunk, so a chunk from the middle of a page still says what page it is.

## Blending

The default mode runs both searches on the query as written, takes each one's top 50, and fuses them by reciprocal rank, where each hit scores `1 / (60 + rank)` in each list it appears in, summed.

- A query of three words or fewer weights full text double, since short queries are usually names.
- A longer question weights the vector side double, since long queries describe meaning.
- The score is divided by the best possible score, so the top hit is at most 1.
- When the embedding call fails, the default answers with full text alone and logs one line that names no query.
- `mode: text` or `mode: vector` returns one signal alone, for debugging and for callers that know what they want.

## Living pages in results

After fusing, the pool of 50 is arranged by document status before it is cut to the limit.

- A document whose folder and file name hold every word of the query comes first, with the current or unmarked page before a draft and a draft before a replaced copy.
- Among the other hits, a draft of a named page counts at half its score and a replaced copy at a quarter, and a page moves up to just before its own draft when both are in the pool.
- Every hit stays in the results whatever its status, and every document hit carries `updated` and `status`, so the agent can tell the live page from last month's copy.

## Keeping embeddings current

- **Embed on write.** After a write tool answers, the connector embeds the facts and documents that call changed, in a step that runs after the response is sent (the host's "after response" or background hook), under its own time budget well inside the function's limit. A write never waits for embeddings.
- **Sweep the rest.** A scheduled job finds rows whose embeddings are missing or older than their source version and embeds them under a time budget. It catches documents too large for one step and any step that failed. It also deletes embeddings whose source is gone.
- **Claim before embedding.** Each pass claims the paths it works on with a row lock (`for update skip locked` on a claims table), so the write step and the sweep never embed the same text twice or wait on each other.
- **Check the embedder before reading.** Send the embedding function one short text before reading any document body, so a pass reads nothing while the function is refusing calls (a quota, a restricted project).

## Speed

Search and `start` should answer in under a second at the 95th percentile, measured from a client over the network with 50 calls each. The usual cause of a slow search is row-level security evaluated once per row of a large scan. Two fixes, both in the example schema or easy to add:

1. Policies read the grant through functions called inside `(select ...)`, which Postgres evaluates once per statement.
2. A ranking function that runs as its owner (`security definer`) returns only ids and scores from the indexes, and the tool then loads those rows under row-level security. The function filters candidates to the caller's spaces (`space_id = any (hq.readable_spaces())`, computed once) before it takes the top 50, so a member's best shared hit is never crowded out by private hits it cannot see. The load applies the policies again, and the GIN and HNSW indexes do the heavy work without a policy check per candidate.

## Exact match (optional)

`search` ranks candidates and caps at 50. `find` proves that a string appears and lists every match, with a total and paging (tools.md). An agent uses `find` before saying the store has no record of something, and to list every mention of a name before renaming it.
