-- EXAMPLE. This is a starting schema for a cloud HQ, written for hq-starter v2.
-- It is not production code. Read spec/data-model.md, spec/access.md and
-- spec/audit-and-undo.md, then adapt it. It runs on Postgres 15 or newer with
-- the pgvector extension (Supabase ships both).
--
-- Apply it as migration 0001 from CI (spec/operations.md). It creates:
--   * three NOLOGIN roles the connector switches into (hq_reader, hq_writer, hq_auth)
--   * the core tables: who (principals, grants), content (entities, facts,
--     documents, tasks), the sealed journal, and the audit (calls, changes)
--   * row-level security on every table
--   * the write gate (hq.begin_write), the audit trigger and hq.undo_tx
--
-- The connector's own login role is created by a provisioning script with a
-- generated password, never in a migration:
--   create role hq_connector login password '<generated>' noinherit;
--   grant hq_reader, hq_writer, hq_auth to hq_connector;
-- Each tool call then runs one transaction that starts with
--   set local role hq_reader;  -- or hq_writer, or hq_auth
-- so the role and every setting end with the transaction. That works through
-- a transaction-mode pooler, where session settings do not survive.

create schema if not exists hq;
revoke all on schema hq from public;

create schema if not exists extensions;
create extension if not exists vector with schema extensions;

do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'hq_reader') then create role hq_reader nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'hq_writer') then create role hq_writer nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'hq_auth')   then create role hq_auth nologin; end if;
end $$;
grant usage on schema hq to hq_reader, hq_writer, hq_auth;
grant usage on schema extensions to hq_reader, hq_writer;

-- ================================================================ who

-- A space is the unit of sharing. A single-person HQ has one, `personal`.
create table hq.spaces (
  id          uuid primary key default gen_random_uuid(),
  slug        text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]*$'),
  name        text not null,
  created_at  timestamptz not null default now()
);
insert into hq.spaces (slug, name) values ('personal', 'Personal');

-- owner: the one person the HQ belongs to.
-- member: someone invited into one or more spaces (optional layer).
-- service: an unattended job, such as a backup export or a nightly routine.
create table hq.principals (
  id           uuid primary key default gen_random_uuid(),
  kind         text not null check (kind in ('owner', 'member', 'service')),
  name         text not null,
  email        text unique,
  created_at   timestamptz not null default now(),
  disabled_at  timestamptz
);
create unique index principals_one_owner on hq.principals (kind) where kind = 'owner';

-- Who may sign in. An address with no live invite is refused at sign-in.
create table hq.invites (
  email        text primary key check (email = lower(btrim(email))),
  kind         text not null check (kind in ('owner', 'member')),
  created_at   timestamptz not null default now(),
  disabled_at  timestamptz
);

create table hq.memberships (
  space_id      uuid not null references hq.spaces(id),
  principal_id  uuid not null references hq.principals(id),
  role          text not null check (role in ('reader', 'writer')),
  created_at    timestamptz not null default now(),
  primary key (space_id, principal_id)
);

-- OAuth clients that registered themselves (RFC 7591).
create table hq.oauth_clients (
  id             text primary key,
  name           text not null,
  redirect_uris  text[] not null,
  created_at     timestamptz not null default now()
);

-- One row per approved sign-in. Codes and tokens are stored as SHA-256
-- hashes only. refresh_prev_hash is the token the client presented last; it
-- works once more for a client that crashed before saving the new one.
create table hq.grants (
  id                  uuid primary key default gen_random_uuid(),
  principal_id        uuid not null references hq.principals(id),
  client_id           text not null references hq.oauth_clients(id),
  scopes              text[] not null
                        check (cardinality(scopes) > 0 and scopes <@ array['read', 'write', 'journal'])
                        check (not ('journal' = any(scopes)) or 'read' = any(scopes)),
  code_hash           text unique,
  code_challenge      text,
  code_expires_at     timestamptz,
  refresh_hash        text unique,
  refresh_prev_hash   text unique,
  refresh_expires_at  timestamptz,
  created_at          timestamptz not null default now(),
  last_used_at        timestamptz,
  revoked_at          timestamptz
);

-- Every refresh token a grant has moved past. Seeing one again means two
-- holders, so the connector revokes the grant.
create table hq.retired_refresh (
  hash        text primary key,
  grant_id    uuid not null references hq.grants(id),
  retired_at  timestamptz not null default now()
);

create table hq.access_tokens (
  hash        text primary key,
  grant_id    uuid not null references hq.grants(id),
  expires_at  timestamptz not null
);

-- Which conversations have called `start`. conversation_key is an HMAC of
-- the client's conversation or session id, never the id itself.
create table hq.session_starts (
  conversation_key  text primary key,
  grant_id          uuid not null references hq.grants(id),
  started_at        timestamptz not null default now()
);

-- ================================================================ content

-- An entity is a person, project, company, area or resource that facts and
-- tasks hang off. path is its PARA address, such as areas/people/dana-lee.
create table hq.entities (
  id          uuid primary key default gen_random_uuid(),
  space_id    uuid not null references hq.spaces(id),
  path        text not null unique
                check (path ~ '^(projects|areas|resources|archives)(/[a-z0-9][a-z0-9-]*)+$'),
  type        text not null check (type in ('person', 'project', 'company', 'area', 'resource')),
  title       text not null,
  summary     text not null default '',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  tsv         tsvector generated always as (
                setweight(to_tsvector('english', title), 'A') ||
                setweight(to_tsvector('english', summary), 'B')) stored,
  -- Tasks and facts reference (id, space_id), so a record always sits in the
  -- same space as its entity and a member never sees a task whose entity is hidden.
  unique (id, space_id)
);
create index entities_tsv on hq.entities using gin (tsv);

-- One sentence each. A fact that changes is superseded, never edited away or
-- deleted, so its history stays readable.
create table hq.facts (
  id             text primary key default ('f_' || substr(md5(gen_random_uuid()::text), 1, 8)),
  space_id       uuid not null references hq.spaces(id),
  entity_id      uuid not null,
  text           text not null check (length(btrim(text)) > 0),
  category       text not null check (category in
                   ('context', 'decision', 'status', 'milestone', 'lesson', 'preference', 'relationship', 'technical')),
  source         text not null check (length(btrim(source)) > 0),
  status         text not null default 'active' check (status in ('active', 'superseded')),
  superseded_by  text references hq.facts(id),
  created_at     timestamptz not null default now(),
  check ((status = 'superseded') = (superseded_by is not null)),
  foreign key (entity_id, space_id) references hq.entities (id, space_id),
  tsv            tsvector generated always as (to_tsvector('english', text)) stored
);
create index facts_entity on hq.facts (entity_id) where status = 'active';
create index facts_tsv on hq.facts using gin (tsv);

-- Prose: daily memory, vault pages, transcripts and the manual. body is the
-- current version; every version is kept in document_versions.
-- status comes from the page's front matter (status: current, draft of <path>,
-- replaced by <path>). topic is the path with any trailing date, -vN or
-- -draft removed, so strategy.md and strategy-2026-10-19.md share a topic.
create table hq.documents (
  id          uuid primary key default gen_random_uuid(),
  space_id    uuid not null references hq.spaces(id),
  path        text not null unique check (path ~ '^[A-Za-z0-9][A-Za-z0-9._/-]*\.md$' and path !~ '\.\.'),
  kind        text not null check (kind in ('memory', 'vault', 'transcript', 'manual')),
  doc_date    date,
  body        text not null,
  status      text check (status is null or status in ('current', 'draft')
                          or status ~ '^(draft of|replaced by) \S+\.md$'),
  topic       text generated always as (
                regexp_replace(path, '(-\d{4}-\d{2}-\d{2}|-v\d+|-draft)*\.md$', '')) stored,
  sha256      text not null,
  version     integer not null default 1,
  updated_at  timestamptz not null default now(),
  check (kind <> 'memory' or (doc_date is not null and path = 'memory/' || doc_date || '.md')),
  check (status is distinct from 'current' or path = topic || '.md'),
  -- Postgres caps a tsvector near 1 MB; the first 400,000 characters stay under it.
  tsv         tsvector generated always as (
                setweight(to_tsvector('english', path), 'A') ||
                setweight(to_tsvector('english', left(body, 400000)), 'B')) stored
);
-- One current page per topic.
create unique index documents_one_current on hq.documents (topic) where status = 'current';
create index documents_tsv on hq.documents using gin (tsv);
create index documents_date on hq.documents (doc_date) where kind = 'memory';

-- No foreign key to documents, so an undo that removes a document keeps its
-- history, and undoing that undo brings the page back with every version.
create table hq.document_versions (
  document_id  uuid not null,
  version      integer not null,
  body         text not null,
  sha256       text not null,
  created_at   timestamptz not null default now(),
  primary key (document_id, version)
);

-- Every change to a document's body adds a version, and the version number
-- only moves forward by one.
create function hq.document_version() returns trigger
  language plpgsql security definer set search_path = pg_catalog, hq as $$
begin
  if tg_op = 'UPDATE' then
    if new.body is not distinct from old.body and new.status is not distinct from old.status then
      if new.version <> old.version then
        raise exception 'document % stays at version % when its body and status are unchanged (rule: versions move forward by one)',
          old.path, old.version using errcode = 'check_violation';
      end if;
      return new;
    end if;
    if new.version <> old.version + 1 then
      raise exception 'document % is at version %, so the next version is % (rule: versions move forward by one)',
        old.path, old.version, old.version + 1 using errcode = 'check_violation';
    end if;
  end if;
  new.updated_at := now();
  return new;
end $$;
create trigger documents_version before insert or update on hq.documents
  for each row execute function hq.document_version();

create function hq.document_keep_version() returns trigger
  language plpgsql security definer set search_path = pg_catalog, hq as $$
begin
  insert into hq.document_versions (document_id, version, body, sha256)
  values (new.id, new.version, new.body, new.sha256)
  on conflict (document_id, version) do nothing;
  return null;
end $$;
create trigger documents_keep_version after insert or update on hq.documents
  for each row execute function hq.document_keep_version();

-- A fact's sentence, category, source, entity and space never change after it
-- is written. The only update is supersede (active to superseded). Turning a
-- superseded fact active again is left to hq.undo_tx, which runs as the owner.
create function hq.fact_guard() returns trigger
  language plpgsql set search_path = pg_catalog, hq as $$
begin
  if (new.text, new.category, new.source, new.entity_id, new.space_id)
     is distinct from (old.text, old.category, old.source, old.entity_id, old.space_id) then
    raise exception 'fact % cannot be edited in place (rule: a fact that changes is superseded, so its history stays)', old.id
      using errcode = 'check_violation';
  end if;
  if old.status = 'superseded' and new.status = 'active' and current_user in ('hq_writer', 'hq_reader') then
    raise exception 'fact % is superseded and stays so (rule: write a new fact instead)', old.id
      using errcode = 'check_violation';
  end if;
  return new;
end $$;
create trigger facts_guard before update on hq.facts
  for each row execute function hq.fact_guard();

-- Work that has to wait: something that needs the owner, or needs time.
-- done_line is the end state a third party could check. Status ends at done
-- or dropped; nothing is deleted.
create table hq.tasks (
  id          text primary key default ('t_' || substr(md5(gen_random_uuid()::text), 1, 6)),
  space_id    uuid not null references hq.spaces(id),
  entity_id   uuid not null,
  title       text not null check (length(btrim(title)) > 0),
  done_line   text not null check (length(btrim(done_line)) > 0),
  status      text not null default 'open' check (status in ('open', 'parked', 'done', 'dropped')),
  section     text not null default 'next' check (section in ('now', 'week', 'next', 'waiting')),
  autonomy    text not null default 'owner' check (autonomy in ('auto', 'draft', 'owner')),
  owed_to     text,
  due         date,
  tags        text[] not null default '{}',
  note        text,
  evidence    text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  closed_at   timestamptz,
  check ((status in ('done', 'dropped')) = (closed_at is not null)),
  check (status <> 'done' or length(btrim(coalesce(evidence, ''))) > 0),
  foreign key (entity_id, space_id) references hq.entities (id, space_id)
);
create index tasks_open on hq.tasks (section, due) where status = 'open';

create table hq.task_comments (
  id          bigint generated always as identity primary key,
  task_id     text not null references hq.tasks(id),
  author      text not null,
  body        text not null check (length(btrim(body)) > 0),
  created_at  timestamptz not null default now()
);

-- Embeddings for facts and document chunks. 384 dimensions fits gte-small.
create table hq.embeddings (
  id              bigint generated always as identity primary key,
  space_id        uuid not null references hq.spaces(id),
  source_kind     text not null check (source_kind in ('fact', 'document')),
  source_id       text not null,
  source_version  integer not null,
  chunk           integer not null default 0,
  content         text not null,
  embedding       extensions.vector(384) not null,
  unique (source_kind, source_id, source_version, chunk)
);
create index embeddings_hnsw on hq.embeddings using hnsw (embedding extensions.vector_cosine_ops);

-- ================================================================ the journal

-- Sealed with AES-256-GCM in the connector before it reaches Postgres, with
-- the entry date as associated data. The key lives only in the host's secret
-- store and in an offline copy. Search, find, exports and embeddings never
-- read this table.
create table hq.journal_entries (
  id          uuid primary key default gen_random_uuid(),
  entry_date  date not null unique,
  key_id      text not null,
  iv          bytea not null,
  sealed      bytea not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create table hq.journal_reads (
  id        bigint generated always as identity primary key,
  grant_id  uuid not null references hq.grants(id),
  -- No foreign key to journal_entries, so undoing an entry's creation keeps
  -- the record that someone read it.
  entry_id  uuid not null,
  at        timestamptz not null default now()
);

-- ================================================================ the audit

-- One row per tool call. detail never holds the arguments' text.
create table hq.calls (
  id        bigint generated always as identity primary key,
  at        timestamptz not null default now(),
  grant_id  uuid not null references hq.grants(id),
  tool      text not null,
  ok        boolean not null,
  ms        integer,
  detail    jsonb not null default '{}'
);

-- Each write transaction, recorded by hq.begin_write. No connector role can
-- read or change it, so a write cannot claim another grant.
create table hq.write_txs (
  tx_id     bigint primary key,
  grant_id  uuid not null references hq.grants(id),
  tool      text not null,
  at        timestamptz not null default now()
);

-- The op log. Append-only: every changed row's before and after.
create table hq.changes (
  id          bigint generated always as identity primary key,
  at          timestamptz not null default now(),
  tx_id       bigint not null,
  grant_id    uuid not null references hq.grants(id),
  tool        text not null,
  table_name  text not null,
  row_id      text not null,
  op          text not null check (op in ('INSERT', 'UPDATE', 'DELETE')),
  before      jsonb,
  after       jsonb
);
create index changes_tx on hq.changes (tx_id);
create index changes_row on hq.changes (table_name, row_id, id);

create table hq.undone (
  tx_id          bigint primary key,
  undone_by_tx   bigint not null,
  at             timestamptz not null default now()
);

-- ================================================================ context

-- Reads: the connector runs set_config('hq.grant_id', <grant>, true) inside
-- the transaction, after it has checked the access token.
create function hq.grant_id() returns uuid
  language sql stable as $$
    select nullif(current_setting('hq.grant_id', true), '')::uuid
  $$;

-- Writes: the grant recorded for this transaction by hq.begin_write.
create function hq.tx_grant() returns uuid
  language sql stable security definer set search_path = pg_catalog, hq as $$
    select grant_id from hq.write_txs where tx_id = txid_current_if_assigned()
  $$;

create function hq.ctx(g uuid) returns table (principal_id uuid, kind text, scopes text[])
  language sql stable security definer set search_path = pg_catalog, hq as $$
    select p.id, p.kind, gr.scopes
      from hq.grants gr join hq.principals p on p.id = gr.principal_id
     where gr.id = g and gr.revoked_at is null and p.disabled_at is null
  $$;

-- The spaces this transaction's grant may read or write. Policies call these
-- inside (select ...), so Postgres runs each once per statement instead of
-- once per row. Per-row calls made search several times slower.
create function hq.readable_spaces() returns uuid[]
  language sql stable security definer set search_path = pg_catalog, hq as $$
    select coalesce(array_agg(s.id), '{}')
      from hq.ctx(coalesce(hq.tx_grant(), hq.grant_id())) c
      join hq.spaces s
        on c.kind in ('owner', 'service')
        or exists (select 1 from hq.memberships m where m.space_id = s.id and m.principal_id = c.principal_id)
     where 'read' = any(c.scopes)
  $$;

create function hq.writable_spaces() returns uuid[]
  language sql stable security definer set search_path = pg_catalog, hq as $$
    select coalesce(array_agg(s.id), '{}')
      from hq.ctx(hq.tx_grant()) c
      join hq.spaces s
        on c.kind in ('owner', 'service')
        or exists (select 1 from hq.memberships m
                    where m.space_id = s.id and m.principal_id = c.principal_id and m.role = 'writer')
     where 'write' = any(c.scopes)
  $$;

create function hq.is_owner() returns boolean
  language sql stable security definer set search_path = pg_catalog, hq as $$
    select exists (select 1 from hq.ctx(coalesce(hq.tx_grant(), hq.grant_id())) c where c.kind = 'owner')
  $$;

-- Only the owner, on a grant that carries the journal scope. Never a member,
-- never a service.
create function hq.can_read_journal() returns boolean
  language sql stable security definer set search_path = pg_catalog, hq as $$
    select exists (
      select 1 from hq.ctx(coalesce(hq.tx_grant(), hq.grant_id())) c
       where c.kind = 'owner' and 'journal' = any(c.scopes))
  $$;

create function hq.can_write_journal() returns boolean
  language sql stable security definer set search_path = pg_catalog, hq as $$
    select exists (
      select 1 from hq.ctx(hq.tx_grant()) c
       where c.kind = 'owner' and 'journal' = any(c.scopes) and 'write' = any(c.scopes))
  $$;

-- The write gate. The connector calls it first in every write transaction.
-- It refuses a grant that is revoked, lacks the write scope, or belongs to a
-- disabled principal, and records the transaction for the audit trigger.
create function hq.begin_write(g uuid, tool text) returns void
  language plpgsql security definer set search_path = pg_catalog, hq as $$
begin
  if not exists (select 1 from hq.ctx(g) c where 'write' = any(c.scopes)) then
    raise exception 'this grant cannot write (rule: a write needs a live grant with the write scope)'
      using errcode = 'insufficient_privilege';
  end if;
  insert into hq.write_txs (tx_id, grant_id, tool) values (txid_current(), g, tool);
end $$;

-- The audit trigger. It runs as the table owner, writes the before and after
-- of every changed row, and refuses any change outside hq.begin_write.
create function hq.audit() returns trigger
  language plpgsql security definer set search_path = pg_catalog, hq as $$
declare
  w hq.write_txs;
begin
  select * into w from hq.write_txs where tx_id = txid_current_if_assigned();
  if not found then
    raise exception 'write outside hq.begin_write on % (rule: every write is attributed to a grant)', tg_table_name
      using errcode = 'insufficient_privilege';
  end if;
  insert into hq.changes (tx_id, grant_id, tool, table_name, row_id, op, before, after)
  values (w.tx_id, w.grant_id, w.tool, tg_table_name,
          case when tg_op = 'DELETE' then old.id::text else new.id::text end,
          tg_op,
          case when tg_op = 'INSERT' then null else to_jsonb(old) end,
          case when tg_op = 'DELETE' then null else to_jsonb(new) end);
  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array['entities', 'facts', 'documents', 'tasks', 'task_comments', 'journal_entries'] loop
    execute format('create trigger %I_audit after insert or update or delete on hq.%I
                    for each row execute function hq.audit()', t, t);
  end loop;
end $$;

-- ================================================================ undo

-- Whether a transaction's effect still stands. An undone transaction does not
-- stand. An undo stands when it reverses something that stands, so the chain
-- edit, undo, undo-of-the-undo leaves the edit standing: walk back through
-- the undos and count them, and an even count stands.
create function hq.tx_stands(t bigint) returns boolean
  language plpgsql stable security definer set search_path = pg_catalog, hq as $$
declare
  x     bigint := t;
  prev  bigint;
  d     integer := 0;
begin
  if exists (select 1 from hq.undone where tx_id = t) then
    return false;
  end if;
  loop
    select u.tx_id into prev from hq.undone u where u.undone_by_tx = x;
    exit when prev is null;
    x := prev;
    prev := null;
    d := d + 1;
  end loop;
  return d % 2 = 0;
end $$;

-- Reverses one write transaction, newest change first. It refuses when a later
-- transaction that still stands changed any of the same rows (undo that one
-- first), when the transaction was already undone, when the caller is neither
-- the grant's principal nor the owner, and when the caller's grant could not
-- make the reversing change itself today (a space it cannot write, or the
-- journal without the journal scope). The undo is itself a write. Call
-- hq.begin_write first, so the reversal lands in hq.changes like any other change.
create function hq.undo_tx(target bigint) returns integer
  language plpgsql security definer set search_path = pg_catalog, hq as $$
declare
  me       record;
  author   uuid;
  blocker  record;
  c        hq.changes;
  cols     text;
  sp       text;
  n        integer := 0;
begin
  select * into me from hq.ctx(hq.tx_grant());
  if me.principal_id is null then
    raise exception 'call hq.begin_write before hq.undo_tx (rule: an undo is an audited write)';
  end if;
  select p.id into author from hq.write_txs w
    join hq.grants g on g.id = w.grant_id join hq.principals p on p.id = g.principal_id
   where w.tx_id = target;
  if author is null then
    raise exception 'transaction % made no write', target;
  end if;
  if author <> me.principal_id and me.kind <> 'owner' then
    raise exception 'only the owner undoes another principal''s writes';
  end if;
  if exists (select 1 from hq.undone where tx_id = target) then
    raise exception 'transaction % was already undone', target;
  end if;

  -- The caller's grant must be able to make each reversing change itself.
  for c in select * from hq.changes where tx_id = target loop
    if c.table_name = 'journal_entries' then
      if not hq.can_write_journal() then
        raise exception 'undoing transaction % changes the journal, which this grant cannot write', target
          using errcode = 'insufficient_privilege';
      end if;
    else
      -- Both sides count: an undo of a move puts the row back where it was.
      for sp in
        select x from unnest(array[c.before ->> 'space_id', c.after ->> 'space_id']) x where x is not null
        union
        select t.space_id::text from hq.tasks t
         where c.table_name = 'task_comments' and t.id = coalesce(c.after, c.before) ->> 'task_id'
      loop
        if not (sp::uuid = any (hq.writable_spaces())) then
          raise exception 'undoing transaction % changes %/% in a space this grant cannot write', target, c.table_name, c.row_id
            using errcode = 'insufficient_privilege';
        end if;
      end loop;
    end if;
  end loop;

  -- Lock every row the transaction touched before looking for later changes,
  -- so a write still in flight on one of them commits first and is seen below.
  for c in select distinct on (table_name, row_id) * from hq.changes where tx_id = target loop
    execute format('select 1 from hq.%I where id::text = $1 for update', c.table_name) using c.row_id;
  end loop;

  -- A later transaction blocks the undo while its effect still stands
  -- (hq.tx_stands). An edit that was undone, together with its undo, leaves
  -- the row as the target transaction wrote it and does not block.
  select l.tx_id, l.table_name, l.row_id into blocker
    from hq.changes c0 join hq.changes l
      on l.table_name = c0.table_name and l.row_id = c0.row_id and l.id > c0.id and l.tx_id <> target
   where c0.tx_id = target
     and l.tx_id <> txid_current()
     and hq.tx_stands(l.tx_id)
   order by l.id limit 1;
  if found then
    raise exception 'transaction % changed %/% later; undo it first (rule: undo reverses whole transactions, newest first)',
      blocker.tx_id, blocker.table_name, blocker.row_id;
  end if;

  for c in select * from hq.changes where tx_id = target order by id desc loop
    -- The stored columns Postgres lets us set: generated columns are left out.
    select string_agg(quote_ident(a.attname), ', ' order by a.attnum) into cols
      from pg_attribute a
     where a.attrelid = format('hq.%I', c.table_name)::regclass
       and a.attnum > 0 and not a.attisdropped and a.attgenerated = '';
    if c.op = 'INSERT' then
      execute format('delete from hq.%I where id::text = $1', c.table_name) using c.row_id;
    elsif c.op = 'DELETE' then
      execute format('insert into hq.%I (%s) overriding system value select %s from jsonb_populate_record(null::hq.%I, $1)',
                     c.table_name, cols, cols, c.table_name) using c.before;
    else
      -- Put every stored column back from before, except the key. A document
      -- moves forward one version carrying the old body, so no version
      -- number is ever reused.
      select string_agg(format('%I = r.%I', a.attname, a.attname), ', ') into cols
        from pg_attribute a
       where a.attrelid = format('hq.%I', c.table_name)::regclass
         and a.attnum > 0 and not a.attisdropped and a.attgenerated = ''
         and a.attidentity = '' and a.attname not in ('id', 'version');
      execute format('update hq.%I t set %s %s from jsonb_populate_record(null::hq.%I, $1) r where t.id::text = $2',
                     c.table_name, cols,
                     case when c.table_name = 'documents'
                          then ', version = t.version + case when (r.body, r.status) is distinct from (t.body, t.status) then 1 else 0 end'
                          else '' end,
                     c.table_name)
        using c.before, c.row_id;
    end if;
    n := n + 1;
  end loop;
  insert into hq.undone (tx_id, undone_by_tx) values (target, txid_current());
  return n;
end $$;

-- The incremental export's feed. In one repeatable-read transaction the
-- export calls hq.export_upto() and hq.changed_rows(<the last run's upto>,
-- <this run's upto>), reads the rows, and stores this run's upto when its
-- commit lands. The window is by transaction id below the snapshot's xmin, so
-- a transaction still open when a run starts is picked up by a later run
-- instead of slipping behind the cursor. The export re-reads each row named,
-- writes the ones that exist and drops the ones an undo removed. Owner and
-- service grants only, ids and table names only, and the journal is left out.
create function hq.export_upto() returns bigint
  language sql stable as $$ select txid_snapshot_xmin(txid_current_snapshot()) $$;

create function hq.changed_rows(from_xmin bigint, upto bigint)
  returns table (tx_id bigint, table_name text, row_id text, op text)
  language sql stable security definer set search_path = pg_catalog, hq as $$
    select c.tx_id, c.table_name, c.row_id, c.op
      from hq.changes c
     where c.tx_id >= from_xmin and c.tx_id < least(upto, txid_snapshot_xmin(txid_current_snapshot()))
       and c.table_name <> 'journal_entries'
       and exists (select 1 from hq.ctx(hq.grant_id()) x where x.kind in ('owner', 'service') and 'read' = any(x.scopes))
     order by c.id
  $$;

-- ================================================================ privileges and policies

do $$
declare t text;
begin
  for t in select tablename from pg_tables where schemaname = 'hq' loop
    execute format('alter table hq.%I enable row level security', t);
  end loop;
end $$;

revoke all on all tables in schema hq from hq_reader, hq_writer, hq_auth;
revoke all on all functions in schema hq from public;

-- Content: readers and writers read the spaces they may read; writers add and
-- change rows in the spaces they may write. No role may delete content. Facts
-- are superseded, tasks end at done or dropped, and only hq.undo_tx removes a row.
do $$
declare t text;
begin
  foreach t in array array['entities', 'facts', 'documents', 'tasks', 'embeddings'] loop
    execute format('grant select on hq.%I to hq_reader, hq_writer', t);
    execute format('grant insert, update on hq.%I to hq_writer', t);
    execute format('create policy %I_read on hq.%I for select to hq_reader, hq_writer
                    using (space_id = any ((select hq.readable_spaces())::uuid[]))', t, t);
    execute format('create policy %I_insert on hq.%I for insert to hq_writer
                    with check (space_id = any ((select hq.writable_spaces())::uuid[]))', t, t);
    execute format('create policy %I_update on hq.%I for update to hq_writer
                    using (space_id = any ((select hq.writable_spaces())::uuid[]))
                    with check (space_id = any ((select hq.writable_spaces())::uuid[]))', t, t);
  end loop;
end $$;
-- Embeddings are derived data, so the embed step may replace them.
grant delete on hq.embeddings to hq_writer;
create policy embeddings_delete on hq.embeddings for delete to hq_writer
  using (space_id = any ((select hq.writable_spaces())::uuid[]));

grant select on hq.document_versions to hq_reader, hq_writer;
create policy document_versions_read on hq.document_versions for select to hq_reader, hq_writer
  using (exists (select 1 from hq.documents d where d.id = document_id));

grant select on hq.task_comments to hq_reader, hq_writer;
grant insert on hq.task_comments to hq_writer;
create policy task_comments_read on hq.task_comments for select to hq_reader, hq_writer
  using (exists (select 1 from hq.tasks t where t.id = task_id));
create policy task_comments_insert on hq.task_comments for insert to hq_writer
  with check (exists (select 1 from hq.tasks t
                       where t.id = task_id and t.space_id = any ((select hq.writable_spaces())::uuid[])));

grant select on hq.spaces to hq_reader, hq_writer;
create policy spaces_read on hq.spaces for select to hq_reader, hq_writer
  using (id = any ((select hq.readable_spaces())::uuid[]));

-- The journal.
grant select on hq.journal_entries to hq_reader, hq_writer;
grant insert, update on hq.journal_entries to hq_writer;
create policy journal_read on hq.journal_entries for select to hq_reader, hq_writer
  using ((select hq.can_read_journal()));
create policy journal_insert on hq.journal_entries for insert to hq_writer
  with check ((select hq.can_write_journal()));
create policy journal_update on hq.journal_entries for update to hq_writer
  using ((select hq.can_write_journal())) with check ((select hq.can_write_journal()));
grant insert on hq.journal_reads to hq_reader, hq_writer;
create policy journal_reads_insert on hq.journal_reads for insert to hq_reader, hq_writer
  with check (grant_id = coalesce(hq.tx_grant(), hq.grant_id()) and (select hq.can_read_journal()));

-- The audit. Any tool role inserts call rows for its own grant; only the
-- owner reads calls and changes.
grant insert on hq.calls to hq_reader, hq_writer;
create policy calls_insert on hq.calls for insert to hq_reader, hq_writer
  with check (grant_id = coalesce(hq.tx_grant(), hq.grant_id()));
grant select on hq.calls, hq.changes to hq_reader, hq_writer;
create policy calls_read on hq.calls for select to hq_reader, hq_writer using ((select hq.is_owner()));
create policy changes_read on hq.changes for select to hq_reader, hq_writer using ((select hq.is_owner()));

-- Sign-in tables belong to hq_auth alone.
grant select, insert, update on hq.principals, hq.invites, hq.oauth_clients, hq.grants,
  hq.retired_refresh, hq.access_tokens, hq.session_starts to hq_auth;
grant delete on hq.access_tokens, hq.oauth_clients to hq_auth;
do $$
declare t text;
begin
  foreach t in array array['principals', 'invites', 'oauth_clients', 'grants', 'retired_refresh', 'access_tokens', 'session_starts'] loop
    execute format('create policy %I_auth on hq.%I for all to hq_auth using (true) with check (true)', t, t);
  end loop;
end $$;
grant select on hq.memberships, hq.principals to hq_reader, hq_writer;
create policy memberships_read on hq.memberships for select to hq_reader, hq_writer
  using ((select hq.is_owner())
         or principal_id = (select c.principal_id from hq.ctx(coalesce(hq.tx_grant(), hq.grant_id())) c));
create policy principals_read on hq.principals for select to hq_reader, hq_writer
  using ((select hq.is_owner())
         or id = (select c.principal_id from hq.ctx(coalesce(hq.tx_grant(), hq.grant_id())) c));

grant execute on function hq.grant_id(), hq.tx_grant(), hq.readable_spaces(), hq.writable_spaces(),
  hq.is_owner(), hq.can_read_journal(), hq.can_write_journal() to hq_reader, hq_writer;
grant execute on function hq.ctx(uuid) to hq_reader, hq_writer, hq_auth;
grant execute on function hq.begin_write(uuid, text), hq.undo_tx(bigint) to hq_writer;
grant execute on function hq.export_upto(), hq.changed_rows(bigint, bigint) to hq_reader;
