-- Disposable PostgreSQL database only: dblink sessions cannot see uncommitted fixtures.
-- Requires dblink and a local PostgreSQL connection for the current database.
create extension if not exists dblink;
insert into auth.users(id, email, raw_user_meta_data) values
 ('90000000-0000-0000-0000-000000000001', 'race-host1@example.test', '{}'),
 ('90000000-0000-0000-0000-000000000002', 'race-host2@example.test', '{}'),
 ('90000000-0000-0000-0000-000000000003', 'race-join@example.test', '{}'),
 ('90000000-0000-0000-0000-000000000004', 'race-create@example.test', '{}'),
 ('90000000-0000-0000-0000-000000000005', 'race-mixed@example.test', '{}');
insert into games(id, name, status, host_id, invite_code) values
 ('91000000-0000-0000-0000-000000000001', 'race 1', 'LOBBY', '90000000-0000-0000-0000-000000000001', 'RACE01'),
 ('91000000-0000-0000-0000-000000000002', 'race 2', 'LOBBY', '90000000-0000-0000-0000-000000000002', 'RACE02');
insert into game_players(game_id, user_id, role) values
 ('91000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000001', 'HOST'),
 ('91000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000002', 'HOST');

select dblink_connect('join1', 'dbname=' || current_database());
select dblink_connect('join2', 'dbname=' || current_database());
select dblink_connect('create1', 'dbname=' || current_database());
select dblink_connect('create2', 'dbname=' || current_database());
select dblink_connect('mixed1', 'dbname=' || current_database());
select dblink_connect('mixed2', 'dbname=' || current_database());
select dblink_exec(name, 'set role authenticated')
  from (values ('join1'), ('join2'), ('create1'), ('create2'), ('mixed1'), ('mixed2')) c(name);
select dblink_exec(name, $$set request.jwt.claim.sub = '90000000-0000-0000-0000-000000000003'$$)
  from (values ('join1'), ('join2')) c(name);
select dblink_exec(name, $$set request.jwt.claim.sub = '90000000-0000-0000-0000-000000000004'$$)
  from (values ('create1'), ('create2')) c(name);
select dblink_exec(name, $$set request.jwt.claim.sub = '90000000-0000-0000-0000-000000000005'$$)
  from (values ('mixed1'), ('mixed2')) c(name);
select dblink_send_query('join1', $$select join_game('RACE01')$$);
select dblink_send_query('join2', $$select join_game('RACE02')$$);
select dblink_send_query('create1', $$select create_game('race create 1')$$);
select dblink_send_query('create2', $$select create_game('race create 2')$$);
select dblink_send_query('mixed1', $$select join_game('RACE01')$$);
select dblink_send_query('mixed2', $$select create_game('race mixed')$$);
-- The loser is expected to raise "User already has an active game".
select * from dblink_get_result('join1', false) as r(id uuid);
select * from dblink_get_result('join2', false) as r(id uuid);
select * from dblink_get_result('create1', false) as r(id uuid);
select * from dblink_get_result('create2', false) as r(id uuid);
select * from dblink_get_result('mixed1', false) as r(id uuid);
select * from dblink_get_result('mixed2', false) as r(id uuid);
do $$
begin
  if (select count(*) from game_players gp join games g on g.id = gp.game_id
      where gp.user_id = '90000000-0000-0000-0000-000000000003'
        and gp.left_at is null and g.status in ('LOBBY', 'ACTIVE')) <> 1
    or (select count(*) from game_players gp join games g on g.id = gp.game_id
      where gp.user_id = '90000000-0000-0000-0000-000000000004'
        and gp.left_at is null and g.status in ('LOBBY', 'ACTIVE')) <> 1
    or (select count(*) from game_players gp join games g on g.id = gp.game_id
      where gp.user_id = '90000000-0000-0000-0000-000000000005'
        and gp.left_at is null and g.status in ('LOBBY', 'ACTIVE')) <> 1 then
    raise exception 'Concurrent game membership invariant failed';
  end if;
end;
$$;
select dblink_disconnect(name)
  from (values ('join1'), ('join2'), ('create1'), ('create2'), ('mixed1'), ('mixed2')) c(name);

-- Remove only the test fixtures, including challenges copied by create_game.
delete from game_challenges where game_id in (
  select id from games where host_id in ('90000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000005')
);
delete from game_invitations where game_id in (
  select id from games where host_id in ('90000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000005')
);
delete from game_players where game_id in (
  select id from games where host_id in ('90000000-0000-0000-0000-000000000001',
    '90000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000004',
    '90000000-0000-0000-0000-000000000005')
);
delete from games where host_id in ('90000000-0000-0000-0000-000000000001',
  '90000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000004',
  '90000000-0000-0000-0000-000000000005');
delete from user_settings where user_id in ('90000000-0000-0000-0000-000000000001',
  '90000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000003',
  '90000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000005');
delete from profiles where id in ('90000000-0000-0000-0000-000000000001',
  '90000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000003',
  '90000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000005');
delete from auth.users where id in ('90000000-0000-0000-0000-000000000001',
  '90000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000003',
  '90000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000005');
