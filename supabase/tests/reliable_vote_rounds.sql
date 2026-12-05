-- Run against an isolated database after applying both migrations.
-- All fixtures and changes are rolled back.
begin;

create function pg_temp.assert_true(ok boolean, message text) returns void language plpgsql as $$
begin
  if ok is distinct from true then raise exception 'Assertion failed: %', message; end if;
end;
$$;
create function pg_temp.expect_error(command text, expected text) returns void language plpgsql as $$
declare actual text;
begin
  begin execute command;
  exception when others then actual := sqlerrm; end;
  if actual is null or position(lower(expected) in lower(actual)) = 0 then
    raise exception 'Expected error containing %, got % for %', expected, actual, command;
  end if;
end;
$$;

insert into auth.users (id, email, raw_user_meta_data) values
 ('00000000-0000-0000-0000-000000000001', 'one@example.test', '{}'),
 ('00000000-0000-0000-0000-000000000002', 'two@example.test', '{}'),
 ('00000000-0000-0000-0000-000000000003', 'three@example.test', '{}'),
 ('00000000-0000-0000-0000-000000000004', 'four@example.test', '{}'),
 ('00000000-0000-0000-0000-000000000005', 'five@example.test', '{}');
insert into games (id, name, status, host_id, verification_mode, invite_code)
values ('10000000-0000-0000-0000-000000000001', 'test', 'LOBBY',
        '00000000-0000-0000-0000-000000000001', 'VOTE', 'TEST01'),
       ('10000000-0000-0000-0000-000000000002', 'none', 'LOBBY',
        '00000000-0000-0000-0000-000000000001', 'NONE', 'TEST02');
insert into game_players (game_id, user_id, role) values
 ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'HOST'),
 ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'PLAYER'),
 ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001', 'HOST'),
 ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000002', 'PLAYER');
insert into game_challenges (id, game_id, title, description, difficulty, points, coins, ai_verifiable) values
 ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'one', 'one', 'EASY', 10, 5, false),
 ('20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001', 'two', 'two', 'EASY', 0, 0, false),
 ('20000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000001', 'three', 'three', 'EASY', 1, 1, false),
 ('20000000-0000-0000-0000-000000000004', '10000000-0000-0000-0000-000000000001', 'four', 'four', 'EASY', 0, 0, false),
 ('20000000-0000-0000-0000-000000000005', '10000000-0000-0000-0000-000000000001', 'five', 'five', 'EASY', 1, 1, false),
 ('20000000-0000-0000-0000-000000000006', '10000000-0000-0000-0000-000000000001', 'six', 'six', 'EASY', 1, 1, false);
insert into storage.objects (bucket_id, name) values
 ('plurr-photos', '00000000-0000-0000-0000-000000000001/one.jpg'),
 ('plurr-photos', '00000000-0000-0000-0000-000000000001/two.jpg'),
 ('plurr-photos', '00000000-0000-0000-0000-000000000001/three.jpg'),
 ('plurr-photos', '00000000-0000-0000-0000-000000000001/four.jpg'),
 ('plurr-photos', '00000000-0000-0000-0000-000000000001/five.jpg'),
 ('plurr-photos', '00000000-0000-0000-0000-000000000001/six.jpg'),
 ('plurr-photos', '00000000-0000-0000-0000-000000000001/seven.jpg'),
 ('plurr-photos', '00000000-0000-0000-0000-000000000001/foreign-reference.jpg'),
 ('plurr-photos', '00000000-0000-0000-0000-000000000001/unused.jpg');
-- A legacy row can reference this path while being invisible to the object owner.
insert into photos(owner_id, storage_path, captured_at, visibility) values
 ('00000000-0000-0000-0000-000000000004',
  '00000000-0000-0000-0000-000000000001/foreign-reference.jpg', now(), 'PRIVATE');

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000005', true);
select create_game('created');
select pg_temp.expect_error($q$select create_game('another')$q$, 'already has an active game');
select pg_temp.expect_error($q$select join_game('TEST01')$q$, 'already has an active game');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
select pg_temp.expect_error($q$select start_game('10000000-0000-0000-0000-000000000001')$q$, 'three players');
select start_game('10000000-0000-0000-0000-000000000002');
select pg_temp.expect_error($q$update games set status = 'ACTIVE'$q$, 'permission denied');
select pg_temp.expect_error($q$insert into game_players(game_id,user_id) values ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000004')$q$, 'row-level security');
reset role;
insert into game_players (game_id, user_id) values
 ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000003');
set local role authenticated;
select start_game('10000000-0000-0000-0000-000000000001');
select pg_temp.assert_true((select count(*) = 3 from game_member_display_names('10000000-0000-0000-0000-000000000001')), 'member names');
select accept_challenge('20000000-0000-0000-0000-000000000001');
select submit_live_photo('20000000-0000-0000-0000-000000000001',
  '00000000-0000-0000-0000-000000000001/one.jpg', now()) as sub1 \gset
select pg_temp.expect_error(format('select cast_vote(%L,true)', :'sub1'), 'other active');
select pg_temp.expect_error(format('select approve_submission(%L)', :'sub1'), 'permission denied');
select pg_temp.expect_error(format('insert into votes(submission_id,game_id,voter_id,approve) values (%L,%L,%L,true)', :'sub1', '10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001'), 'row-level security');
update player_challenge_states set status='APPROVED';
select pg_temp.assert_true((select status = 'SUBMITTED' from player_challenge_states
  where game_challenge_id = '20000000-0000-0000-0000-000000000001'
    and user_id = '00000000-0000-0000-0000-000000000001'), 'direct state update blocked');
select pg_temp.expect_error($q$update profiles set coins = 100$q$, 'permission denied');

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000004', true);
select pg_temp.expect_error(format('select cast_vote(%L,true)', :'sub1'), 'other active');
select pg_temp.expect_error($q$select * from game_member_display_names('10000000-0000-0000-0000-000000000001')$q$, 'only game members');
select pg_temp.expect_error(format('select revote_submission(%L)', :'sub1'), 'only the submitter');
select pg_temp.expect_error($q$select retry_challenge('20000000-0000-0000-0000-000000000001')$q$, 'unavailable');

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select cast_vote(:'sub1', true);
select pg_temp.expect_error(format('select cast_vote(%L,false)', :'sub1'), 'duplicate key');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select cast_vote(:'sub1', false);
select pg_temp.assert_true((select status = 'DEADLOCKED' from submissions where id = :'sub1'), 'split votes deadlock');
select pg_temp.expect_error(format('select revote_submission(%L)', :'sub1'), 'only the submitter');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
select revote_submission(:'sub1');
select pg_temp.assert_true((select current_round = 2 and status = 'SUBMITTED' from submissions where id = :'sub1'), 'revote opens second round');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select cast_vote(:'sub1', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select cast_vote(:'sub1', false);
select pg_temp.assert_true((select status = 'REJECTED' from submissions where id = :'sub1'), 'two rejects');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
select revote_submission(:'sub1');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select cast_vote(:'sub1', true);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select cast_vote(:'sub1', true);
select pg_temp.expect_error(format('select cast_vote(%L,true)', :'sub1'), 'not open');
select pg_temp.assert_true((select score = 10 and coins = 5 from game_players where game_id = '10000000-0000-0000-0000-000000000001' and user_id = '00000000-0000-0000-0000-000000000001'), 'one reward');
select pg_temp.assert_true((select count(*) = 6 from votes where submission_id = :'sub1'), 'historical votes retained');
select pg_temp.assert_true((select count(*) = 3 from submission_vote_rounds where submission_id = :'sub1'), 'historical rounds retained');
select pg_temp.assert_true((select count(*) = 1 from score_events where submission_id = :'sub1'), 'one score event');

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
select accept_challenge('20000000-0000-0000-0000-000000000002');
select submit_live_photo('20000000-0000-0000-0000-000000000002',
  '00000000-0000-0000-0000-000000000001/two.jpg', now()) as sub2 \gset
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select cast_vote(:'sub2', true);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select cast_vote(:'sub2', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
select retry_challenge('20000000-0000-0000-0000-000000000002');
select pg_temp.assert_true((select status = 'CANCELLED' from submissions where id = :'sub2'), 'retry closes deadlocked attempt');
select submit_live_photo('20000000-0000-0000-0000-000000000002',
  '00000000-0000-0000-0000-000000000001/three.jpg', now()) as sub3 \gset
select pg_temp.assert_true(:'sub2' <> :'sub3', 'retry creates new attempt');
select cancel_challenge('20000000-0000-0000-0000-000000000002');
select pg_temp.assert_true((select status = 'CANCELLED' from submission_vote_rounds where submission_id = :'sub3'), 'cancel closes open round');
select pg_temp.expect_error($q$select retry_challenge('20000000-0000-0000-0000-000000000002')$q$, 'only rejected or deadlocked');
select pg_temp.expect_error(format('select revote_submission(%L)', :'sub3'), 'only the submitter');
select accept_challenge('20000000-0000-0000-0000-000000000004');
select submit_live_photo('20000000-0000-0000-0000-000000000004',
  '00000000-0000-0000-0000-000000000001/four.jpg', now()) as sub4 \gset
select pg_temp.assert_true((select latest_submission_id = :'sub4' from player_challenge_states
  where game_challenge_id = '20000000-0000-0000-0000-000000000004'
    and user_id = '00000000-0000-0000-0000-000000000001'), 'latest attempt tracked');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select cast_vote(:'sub4', true);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select cast_vote(:'sub4', true);
select pg_temp.assert_true((select status = 'APPROVED' from submissions where id = :'sub4'), 'zero reward approved');
select pg_temp.assert_true((select count(*) = 0 from score_events where submission_id = :'sub4'), 'zero points do not violate score constraint');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
select cancel_challenge('20000000-0000-0000-0000-000000000003');
select pg_temp.assert_true((select status = 'CANCELLED' from player_challenge_states
  where game_challenge_id = '20000000-0000-0000-0000-000000000003'
    and user_id = '00000000-0000-0000-0000-000000000001'), 'available challenge cancelled');
select pg_temp.expect_error($q$select retry_challenge('20000000-0000-0000-0000-000000000003')$q$, 'only rejected or deadlocked');
select pg_temp.expect_error($q$select accept_challenge('20000000-0000-0000-0000-000000000003')$q$, 'not available');
select accept_challenge('20000000-0000-0000-0000-000000000005');
select submit_live_photo('20000000-0000-0000-0000-000000000005',
  '00000000-0000-0000-0000-000000000001/five.jpg', now()) as sub5 \gset
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select cast_vote(:'sub5', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select cast_vote(:'sub5', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
select retry_challenge('20000000-0000-0000-0000-000000000005');
select submit_live_photo('20000000-0000-0000-0000-000000000005',
  '00000000-0000-0000-0000-000000000001/six.jpg', now()) as sub6 \gset
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select cast_vote(:'sub6', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select cast_vote(:'sub6', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
select pg_temp.expect_error(format('select revote_submission(%L)', :'sub5'), 'no longer eligible');
select revote_submission(:'sub6');
select accept_challenge('20000000-0000-0000-0000-000000000006');
select submit_live_photo('20000000-0000-0000-0000-000000000006',
  '00000000-0000-0000-0000-000000000001/seven.jpg', now()) as sub7 \gset
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select cast_vote(:'sub7', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select cast_vote(:'sub7', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
select cancel_challenge('20000000-0000-0000-0000-000000000006');
select pg_temp.expect_error(format('select revote_submission(%L)', :'sub7'), 'no longer eligible');
select pg_temp.expect_error($q$select retry_challenge('20000000-0000-0000-0000-000000000006')$q$, 'only rejected or deadlocked');
delete from storage.objects where name like '%/unused.jpg';
select pg_temp.assert_true(not exists (select 1 from storage.objects where name like '%/unused.jpg'), 'failed upload cleanup');
delete from storage.objects where name like '%/one.jpg';
delete from storage.objects where name like '%/foreign-reference.jpg';
reset role;
select pg_temp.assert_true(exists (select 1 from storage.objects where name like '%/one.jpg'), 'referenced object retained');
select pg_temp.assert_true(exists (select 1 from storage.objects where name like '%/foreign-reference.jpg'), 'invisible photo reference retained');
rollback;
