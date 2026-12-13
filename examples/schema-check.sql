-- EXAMPLE. A check for examples/schema.sql. Run it as a superuser against a
-- throwaway database, never production:
--
--   createdb hq_check && psql -v ON_ERROR_STOP=1 -d hq_check -f schema.sql \
--     && psql -v ON_ERROR_STOP=1 -d hq_check -f schema-check.sql; dropdb hq_check
--
-- Each block plays the connector: it switches into a tool role, names the
-- grant, and either writes through hq.begin_write or expects a refusal. The
-- script stops at the first failed expectation.

\set QUIET on
\o /dev/null

-- 0. Row-level security is on for every table in the hq schema.
do $$
begin
  if exists (select 1 from pg_tables where schemaname = 'hq' and not rowsecurity) then
    raise exception 'FAIL: a table in hq has row-level security off';
  end if;
end $$;

-- Fixtures, written as the database owner: an owner and a member, each with a
-- client grant, plus a second space the member belongs to.
insert into hq.principals (id, kind, name, email) values
  ('00000000-0000-0000-0000-00000000000a', 'owner', 'Owner', 'owner@example.test'),
  ('00000000-0000-0000-0000-00000000000b', 'member', 'Member', 'member@example.test');
insert into hq.oauth_clients (id, name, redirect_uris) values ('client-1', 'Example client', '{https://client.example.test/cb}');
insert into hq.grants (id, principal_id, client_id, scopes) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000000a', 'client-1', '{read,write,journal}'),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-00000000000a', 'client-1', '{read}'),
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-00000000000b', 'client-1', '{read,write}');
insert into hq.spaces (id, slug, name) values ('00000000-0000-0000-0000-0000000000c1', 'shared-project', 'Shared project');
insert into hq.memberships (space_id, principal_id, role) values
  ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000000b', 'writer');

-- 1. The owner writes an entity and a task in one transaction.
begin;
set local role hq_writer;
select hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'tasks');
insert into hq.entities (id, space_id, path, type, title)
  select '00000000-0000-0000-0000-0000000000e1', id, 'areas/home', 'area', 'Home' from hq.spaces where slug = 'personal';
insert into hq.tasks (id, space_id, entity_id, title, done_line)
  select 't_aaaaaa', space_id, id, 'Book the boiler service', 'The service visit is on the calendar'
    from hq.entities where path = 'areas/home';
commit;

-- 2. Refusals. Each must fail, and the message names the rule.
do $$
begin
  begin
    set local role hq_writer;
    perform hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'tasks');
    insert into hq.tasks (space_id, entity_id, title, done_line)
      select space_id, id, 'No finish line', '' from hq.entities where path = 'areas/home';
    raise exception 'FAIL: a task with an empty done line was accepted';
  exception when check_violation then null;
  end;
  begin
    set local role hq_writer;
    perform set_config('hq.grant_id', '00000000-0000-0000-0000-0000000000a1', true);
    insert into hq.entities (space_id, path, type, title)
      select id, 'areas/garden', 'area', 'Garden' from hq.spaces where slug = 'personal';
    raise exception 'FAIL: a write without hq.begin_write was accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    set local role hq_writer;
    perform hq.begin_write('00000000-0000-0000-0000-0000000000a2', 'tasks');
    raise exception 'FAIL: a read-only grant opened a write';
  exception when insufficient_privilege then null;
  end;
  begin
    set local role hq_writer;
    perform hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'tasks');
    delete from hq.tasks where id = 't_aaaaaa';
    raise exception 'FAIL: a task was deleted';
  exception when insufficient_privilege then null;
  end;
end $$;

-- 3. Living pages: one current page per topic, and only the undated file.
begin;
set local role hq_writer;
select hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'documents');
insert into hq.documents (space_id, path, kind, body, status, sha256)
  select id, 'vault/areas/home/plan.md', 'vault', 'v1', 'current', 'x' from hq.spaces where slug = 'personal';
commit;
do $$
begin
  begin
    set local role hq_writer;
    perform hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'documents');
    insert into hq.documents (space_id, path, kind, body, status, sha256)
      select id, 'vault/areas/home/plan-2026-12-01.md', 'vault', 'copy', 'current', 'y' from hq.spaces where slug = 'personal';
    raise exception 'FAIL: a dated copy was accepted as current';
  exception when check_violation or unique_violation then null;
  end;
end $$;

-- 4. Member isolation: the member sees the shared space and nothing personal,
-- and cannot read the journal.
begin;
set local role hq_reader;
select set_config('hq.grant_id', '00000000-0000-0000-0000-0000000000b1', true);
do $$
begin
  if (select count(*) from hq.tasks) <> 0 then raise exception 'FAIL: a member read a personal task'; end if;
  if (select count(*) from hq.spaces) <> 1 then raise exception 'FAIL: a member saw a space outside its memberships'; end if;
  if hq.can_read_journal() then raise exception 'FAIL: a member may read the journal'; end if;
end $$;
commit;

-- 5. Undo: an edit, undone, leaves the row as it was, and an undo blocked by
-- a later change refuses.
begin;
set local role hq_writer;
select hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'tasks');
update hq.tasks set section = 'now', note = 'Call before Friday' where id = 't_aaaaaa';
commit;

begin;
set local role hq_writer;
select hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'documents');
update hq.documents set body = 'v2', version = version + 1, sha256 = 'z' where path = 'vault/areas/home/plan.md';
commit;

begin;
set local role hq_writer;
select hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'tasks');
update hq.tasks set due = date '2026-12-31' where id = 't_aaaaaa';
commit;

do $$
declare edit_tx bigint; due_tx bigint; doc_tx bigint;
begin
  select tx_id into edit_tx from hq.changes where table_name = 'tasks' and after->>'note' = 'Call before Friday' and before->>'note' is null;
  select tx_id into due_tx from hq.changes where table_name = 'tasks' and after->>'due' = '2026-12-31';
  select tx_id into doc_tx from hq.changes where table_name = 'documents' and after->>'body' = 'v2';

  -- The note edit is blocked by the later due-date edit.
  begin
    set local role hq_writer;
    perform hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'undo_writes');
    perform hq.undo_tx(edit_tx);
    raise exception 'FAIL: an undo went through under a later change';
  exception when raise_exception then
    if sqlerrm like 'FAIL:%' then raise; end if;
  end;
  -- The document edit is not blocked: undo it, and it comes back as version 3.
  set local role hq_writer;
  perform hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'undo_writes');
  perform hq.undo_tx(doc_tx);
end $$;

do $$
begin
  if (select body || ':' || version from hq.documents where path = 'vault/areas/home/plan.md') <> 'v1:3' then
    raise exception 'FAIL: the undone document is not v1 at version 3';
  end if;
  if (select count(*) from hq.document_versions) <> 3 then
    raise exception 'FAIL: a document version was lost';
  end if;
  if (select count(*) from hq.changes where tool = 'undo_writes') <> 1 then
    raise exception 'FAIL: the undo was not itself audited';
  end if;
end $$;

\o
\echo 'schema-check: all expectations held'
