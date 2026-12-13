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
  ('00000000-0000-0000-0000-0000000000a3', '00000000-0000-0000-0000-00000000000a', 'client-1', '{read,write}'),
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
  -- The same write as the table owner, which row-level security lets
  -- through, still meets the audit trigger.
  begin
    insert into hq.entities (space_id, path, type, title)
      select id, 'areas/garden', 'area', 'Garden' from hq.spaces where slug = 'personal';
    raise exception 'FAIL: the audit trigger let an unattributed write through';
  exception when insufficient_privilege then
    if sqlerrm not like '%outside hq.begin_write%' then raise; end if;
  end;
  -- A member cannot file a task in the shared space against a personal entity.
  begin
    set local role hq_writer;
    perform hq.begin_write('00000000-0000-0000-0000-0000000000b1', 'tasks');
    insert into hq.tasks (space_id, entity_id, title, done_line)
      values ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000e1',
              'Cross-space task', 'It should not exist');
    raise exception 'FAIL: a task was filed in another space than its entity';
  exception when foreign_key_violation then null;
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
  begin
    set local role hq_writer;
    perform hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'documents');
    update hq.documents set version = 99 where path = 'vault/areas/home/plan.md';
    raise exception 'FAIL: a document version jumped without a change';
  exception when check_violation then null;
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
  if edit_tx is null or due_tx is null or doc_tx is null then
    raise exception 'FAIL: the edits were not recorded in hq.changes';
  end if;

  -- The note edit is blocked by the later due-date edit, and the refusal names it.
  begin
    set local role hq_writer;
    perform hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'undo_writes');
    perform hq.undo_tx(edit_tx);
    raise exception 'FAIL: an undo went through under a later change';
  exception when raise_exception then
    if sqlerrm not like 'transaction ' || due_tx || ' changed%' then raise; end if;
  end;
  -- The document edit is not blocked: undo it, and it comes back as version 3.
  set local role hq_writer;
  perform hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'undo_writes');
  perform hq.undo_tx(doc_tx);
end $$;

-- Newest first: undo the due-date edit, then the note edit it was blocking.
begin;
set local role hq_writer;
select hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'undo_writes');
select hq.undo_tx((select tx_id from hq.changes where table_name = 'tasks' and after->>'due' = '2026-12-31'));
commit;
begin;
set local role hq_writer;
select hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'undo_writes');
select hq.undo_tx((select tx_id from hq.changes
                    where table_name = 'tasks' and tool = 'tasks' and after->>'note' = 'Call before Friday' and before->>'note' is null));
commit;

do $$
begin
  if (select body || ':' || version from hq.documents where path = 'vault/areas/home/plan.md') is distinct from 'v1:3' then
    raise exception 'FAIL: the undone document is not v1 at version 3';
  end if;
  if (select count(*) from hq.document_versions) <> 3 then
    raise exception 'FAIL: a document version was lost';
  end if;
  if (select count(*) from hq.changes where tool = 'undo_writes' and table_name = 'documents') <> 1 then
    raise exception 'FAIL: the undo was not itself audited';
  end if;
  if (select format('%s/%s/%s', section, coalesce(note, '-'), coalesce(due::text, '-')) from hq.tasks where id = 't_aaaaaa') is distinct from 'next/-/-' then
    raise exception 'FAIL: undoing two edits newest first did not restore the task';
  end if;
end $$;

-- 6. The journal: a grant without the journal scope cannot undo a journal
-- write, and an entry that was read can still have its creation undone.
begin;
set local role hq_writer;
select hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'write_journal');
insert into hq.journal_entries (id, entry_date, key_id, iv, sealed)
  values ('00000000-0000-0000-0000-0000000000f1', date '2026-12-01', 'k1', '\x00', '\x00ff');
commit;
begin;
set local role hq_reader;
select set_config('hq.grant_id', '00000000-0000-0000-0000-0000000000a1', true);
insert into hq.journal_reads (grant_id, entry_id) values ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000f1');
commit;
do $$
declare j bigint;
begin
  select tx_id into j from hq.changes where table_name = 'journal_entries';
  begin
    set local role hq_writer;
    perform hq.begin_write('00000000-0000-0000-0000-0000000000a3', 'undo_writes');
    perform hq.undo_tx(j);
    raise exception 'FAIL: a grant without the journal scope undid a journal write';
  exception when insufficient_privilege then null;
  end;
  set local role hq_writer;
  perform hq.begin_write('00000000-0000-0000-0000-0000000000a1', 'undo_writes');
  perform hq.undo_tx(j);
end $$;

-- 7. The export feed: the owner sees changed rows by id, a member sees none.
do $$
begin
  set local role hq_reader;
  perform set_config('hq.grant_id', '00000000-0000-0000-0000-0000000000a1', true);
  if not exists (select 1 from hq.changed_rows(0, hq.export_upto()) r where r.table_name = 'tasks' and r.row_id = 't_aaaaaa') then
    raise exception 'FAIL: the export feed missed a changed task';
  end if;
  perform set_config('hq.grant_id', '00000000-0000-0000-0000-0000000000b1', true);
  if exists (select 1 from hq.changed_rows(0, hq.export_upto())) then
    raise exception 'FAIL: a member read the export feed';
  end if;
end $$;

-- 8. A restored edit blocks again: note to A, then to B, undo B, undo that
-- undo (B is live again), and undoing A must refuse.
create function pg_temp.w(tool text, q text) returns void language plpgsql as $f$
begin
  set local role hq_writer;
  perform hq.begin_write('00000000-0000-0000-0000-0000000000a1', tool);
  execute q;
end $f$;
create function pg_temp.u(grant_id uuid, target bigint) returns void language plpgsql as $f$
begin
  set local role hq_writer;
  perform hq.begin_write(grant_id, 'undo_writes');
  perform hq.undo_tx(target);
end $f$;
begin; select pg_temp.w('tasks', $q$update hq.tasks set note = 'A' where id = 't_aaaaaa'$q$); commit;
begin; select pg_temp.w('tasks', $q$update hq.tasks set note = 'B' where id = 't_aaaaaa'$q$); commit;
begin; select pg_temp.u('00000000-0000-0000-0000-0000000000a1', (select tx_id from hq.changes where after->>'note' = 'B' and tool = 'tasks')); commit;
begin; select pg_temp.u('00000000-0000-0000-0000-0000000000a1', (select undone_by_tx from hq.undone
  where tx_id = (select tx_id from hq.changes where after->>'note' = 'B' and tool = 'tasks'))); commit;
do $$
begin
  if (select note from hq.tasks where id = 't_aaaaaa') is distinct from 'B' then
    raise exception 'FAIL: undoing an undo did not bring the edit back';
  end if;
  begin
    perform pg_temp.u('00000000-0000-0000-0000-0000000000a1', (select tx_id from hq.changes where after->>'note' = 'A' and tool = 'tasks'));
    raise exception 'FAIL: an undo went through under a restored later edit';
  exception when raise_exception then
    if sqlerrm not like 'transaction % changed tasks/t_aaaaaa later%' then raise; end if;
  end;
end $$;

-- 9. Facts are superseded, never edited in place.
begin;
select pg_temp.w('notes', $q$insert into hq.facts (id, space_id, entity_id, text, category, source)
  select 'f_00000001', space_id, id, 'The boiler is a 2019 combi.', 'context', 'memory/2026-12-01.md' from hq.entities where path = 'areas/home'$q$);
commit;
do $$
begin
  begin
    perform pg_temp.w('notes', $q$update hq.facts set text = 'The boiler is a 2015 combi.' where id = 'f_00000001'$q$);
    raise exception 'FAIL: a fact was edited in place';
  exception when check_violation then null;
  end;
end $$;

-- 10. Documents: an update that leaves body and status alone undoes at the
-- same version, and undoing a creation keeps the history for the way back.
begin; select pg_temp.w('documents', $q$update hq.documents set doc_date = date '2026-12-02' where path = 'vault/areas/home/plan.md'$q$); commit;
begin; select pg_temp.u('00000000-0000-0000-0000-0000000000a1', (select tx_id from hq.changes where after->>'doc_date' = '2026-12-02')); commit;
begin;
select pg_temp.w('documents', $q$insert into hq.documents (space_id, path, kind, body, status, sha256)
  select id, 'vault/areas/home/notes.md', 'vault', 'n1', 'current', 'a' from hq.spaces where slug = 'personal'$q$);
commit;
begin; select pg_temp.w('documents', $q$update hq.documents set body = 'n2', version = 2, sha256 = 'b' where path = 'vault/areas/home/notes.md'$q$); commit;
begin; select pg_temp.u('00000000-0000-0000-0000-0000000000a1', (select tx_id from hq.changes where after->>'body' = 'n2')); commit;
begin; select pg_temp.u('00000000-0000-0000-0000-0000000000a1', (select tx_id from hq.changes where after->>'body' = 'n1' and op = 'INSERT')); commit;
begin; select pg_temp.u('00000000-0000-0000-0000-0000000000a1', (select undone_by_tx from hq.undone
  where tx_id = (select tx_id from hq.changes where after->>'body' = 'n1' and op = 'INSERT'))); commit;
do $$
begin
  if (select version from hq.documents where path = 'vault/areas/home/plan.md') is distinct from 3 then
    raise exception 'FAIL: a metadata-only undo moved the document version';
  end if;
  if (select body || ':' || version from hq.documents where path = 'vault/areas/home/notes.md') is distinct from 'n1:3' then
    raise exception 'FAIL: the restored document is not n1 at version 3';
  end if;
  if (select count(*) from hq.document_versions v join hq.documents d on d.id = v.document_id
       where d.path = 'vault/areas/home/notes.md') <> 3 then
    raise exception 'FAIL: undoing a creation lost the version history';
  end if;
end $$;

-- 11. An undo cannot reach back into a space the caller has left. The member
-- moves a page from the shared space to a second one, loses the first, and
-- the undo of the move refuses.
insert into hq.spaces (id, slug, name) values ('00000000-0000-0000-0000-0000000000c2', 'second-project', 'Second project');
insert into hq.memberships (space_id, principal_id, role) values
  ('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000000b', 'writer');
create function pg_temp.m(tool text, q text) returns void language plpgsql as $f$
begin
  set local role hq_writer;
  perform hq.begin_write('00000000-0000-0000-0000-0000000000b1', tool);
  execute q;
end $f$;
begin;
select pg_temp.m('documents', $q$insert into hq.documents (space_id, path, kind, body, status, sha256)
  values ('00000000-0000-0000-0000-0000000000c1', 'vault/projects/shared/brief.md', 'vault', 's1', 'current', 's')$q$);
commit;
begin; select pg_temp.m('documents', $q$update hq.documents set space_id = '00000000-0000-0000-0000-0000000000c2' where path = 'vault/projects/shared/brief.md'$q$); commit;
delete from hq.memberships where space_id = '00000000-0000-0000-0000-0000000000c1';
do $$
begin
  begin
    perform pg_temp.u('00000000-0000-0000-0000-0000000000b1', (select tx_id from hq.changes
      where table_name = 'documents' and after->>'space_id' = '00000000-0000-0000-0000-0000000000c2'));
    raise exception 'FAIL: an undo moved a page back into a space the member left';
  exception when insufficient_privilege then null;
  end;
end $$;

\o
\echo 'schema-check: all expectations held'
