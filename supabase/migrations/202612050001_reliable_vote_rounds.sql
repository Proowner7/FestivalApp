-- Attempts remain immutable history; rounds preserve the ballots of each revote.
alter table submissions drop constraint submissions_game_challenge_id_user_id_key;
alter table submissions drop constraint submissions_status_check;
alter table submissions add constraint submissions_status_check
  check (status in ('SUBMITTED', 'APPROVED', 'REJECTED', 'DEADLOCKED', 'CANCELLED'));
alter table submissions add column current_round integer not null default 1 check (current_round > 0);
alter table player_challenge_states add column latest_submission_id uuid
  references submissions(id) on delete restrict;
update player_challenge_states pcs set latest_submission_id = s.id
from submissions s where s.game_id = pcs.game_id
  and s.game_challenge_id = pcs.game_challenge_id and s.user_id = pcs.user_id;

create unique index submissions_one_open_attempt
  on submissions (game_challenge_id, user_id)
  where status in ('SUBMITTED', 'DEADLOCKED');
create unique index submissions_one_approved_attempt
  on submissions (game_challenge_id, user_id) where status = 'APPROVED';

create table submission_vote_rounds (
  submission_id uuid not null references submissions(id) on delete restrict,
  round integer not null check (round > 0),
  status text not null check (status in ('OPEN', 'APPROVED', 'REJECTED', 'DEADLOCKED', 'CANCELLED')),
  opened_at timestamptz not null default now(),
  closed_at timestamptz,
  primary key (submission_id, round)
);

insert into submission_vote_rounds (submission_id, round, status, opened_at, closed_at)
select id, 1, case status when 'SUBMITTED' then 'OPEN' else status end, submitted_at, resolved_at
from submissions;

alter table votes add column round integer not null default 1;
alter table votes drop constraint votes_submission_id_voter_id_key;
alter table votes add constraint votes_submission_round_voter_key unique (submission_id, round, voter_id);
alter table votes add constraint votes_submission_round_fk
  foreign key (submission_id, round) references submission_vote_rounds(submission_id, round);

-- Surface previously stuck split ballots without changing their history or scores.
with counts as (
  select s.id,
    count(v.id) filter (where v.approve) as approvals,
    count(v.id) filter (where not v.approve) as rejections,
    count(gp.user_id) filter (where v.id is null) as remaining
  from submissions s
  join games g on g.id = s.game_id and g.verification_mode = 'VOTE'
  left join game_players gp on gp.game_id = s.game_id
    and gp.left_at is null and gp.user_id <> s.user_id
  left join votes v on v.submission_id = s.id and v.round = 1 and v.voter_id = gp.user_id
  where s.status = 'SUBMITTED'
  group by s.id
), deadlocked as (
  update submissions s set status = 'DEADLOCKED', resolved_at = now()
  from counts c where s.id = c.id and c.approvals < 2 and c.rejections < 2
    and c.approvals + c.remaining < 2 and c.rejections + c.remaining < 2
  returning s.id
)
insert into verification_events (submission_id, event_type, from_status, to_status, metadata)
select id, 'DEADLOCKED', 'SUBMITTED', 'DEADLOCKED', jsonb_build_object('round', 1, 'migration', true)
from deadlocked;
update submission_vote_rounds r set status = 'DEADLOCKED', closed_at = s.resolved_at
from submissions s where s.id = r.submission_id and s.status = 'DEADLOCKED' and r.round = 1;

alter table submission_vote_rounds enable row level security;
create policy vote_round_member_read on submission_vote_rounds for select using (
  exists (select 1 from submissions s where s.id = submission_id and is_game_member(s.game_id))
);

-- State transitions and ballots must only be made through the checked RPCs.
drop policy submission_owner_insert on submissions;
drop policy vote_self_insert on votes;
drop policy player_state_member on player_challenge_states;
create policy player_state_member_read on player_challenge_states for select
  using (is_game_member(game_id));
drop policy game_player_self_insert on game_players;
alter view game_leaderboard set (security_invoker = true);

-- Prevent direct game starts or edits to balances, including via table grants.
revoke update on games from public, anon, authenticated;
grant update (name, duration_seconds, location_enabled, custom_challenges_enabled, updated_at)
  on games to authenticated;
revoke update on profiles from public, anon, authenticated;
grant update (username, display_name, privacy_default, onboarded, updated_at)
  on profiles to authenticated;

-- Photo metadata must not grant access to another user's storage objects.
drop policy photo_owner_insert on photos;
drop policy photo_owner_update on photos;
create function photo_is_unsubmitted(p_photo_id uuid)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from photos p where p.id = p_photo_id and p.owner_id = auth.uid())
    and not exists (select 1 from submissions s where s.photo_id = p_photo_id);
$$;
revoke execute on function photo_is_unsubmitted(uuid) from public, anon;
grant execute on function photo_is_unsubmitted(uuid) to authenticated;
create policy photo_owner_insert on photos for insert with check (
  owner_id = auth.uid() and split_part(storage_path, '/', 1) = auth.uid()::text
  and (visibility <> 'GAME' or is_game_member(game_id))
);
create policy photo_owner_update on photos for update using (
  owner_id = auth.uid() and photo_is_unsubmitted(id)
) with check (
  owner_id = auth.uid() and split_part(storage_path, '/', 1) = auth.uid()::text
  and (visibility <> 'GAME' or is_game_member(game_id))
  and photo_is_unsubmitted(id)
);
create function photo_storage_is_unreferenced(p_path text)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select auth.uid() is not null and split_part(p_path, '/', 1) = auth.uid()::text
    and not exists (select 1 from photos p where p.storage_path = p_path);
$$;
revoke execute on function photo_storage_is_unreferenced(text) from public, anon;
grant execute on function photo_storage_is_unreferenced(text) to authenticated;
create policy "photo storage owner delete unreferenced"
on storage.objects for delete using (
  bucket_id = 'plurr-photos' and (storage.foldername(name))[1] = auth.uid()::text
  and photo_storage_is_unreferenced(name)
);

-- A cleanup racing a submission must not remove the just-committed object.
create function protect_referenced_photo_object()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if old.bucket_id = 'plurr-photos' then
    perform pg_advisory_xact_lock(hashtextextended('plurr-photos/' || old.name, 0));
    if exists (select 1 from photos where storage_path = old.name) then
      raise exception 'Photo object is referenced';
    end if;
  end if;
  return old;
end;
$$;
revoke execute on function protect_referenced_photo_object() from public, anon, authenticated;
create trigger protect_referenced_photo_object before delete on storage.objects
  for each row execute function protect_referenced_photo_object();

create function protect_photo_reference()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('plurr-photos/' || new.storage_path, 0));
  if not exists (select 1 from storage.objects where bucket_id = 'plurr-photos' and name = new.storage_path) then
    raise exception 'Photo object does not exist';
  end if;
  return new;
end;
$$;
revoke execute on function protect_photo_reference() from public, anon, authenticated;
create trigger protect_photo_reference before insert or update of storage_path on photos
  for each row execute function protect_photo_reference();

create function game_member_display_names(p_game_id uuid)
returns table (user_id uuid, display_name text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null or not is_game_member(p_game_id) then
    raise exception 'Only game members can view player names';
  end if;
  return query
    select gp.user_id, p.display_name from game_players gp
    join profiles p on p.id = gp.user_id
    where gp.game_id = p_game_id and gp.left_at is null;
end;
$$;

create or replace function create_game(
  p_name text,
  p_type game_type default 'FREE',
  p_verification_mode verification_mode default 'VOTE',
  p_duration_seconds integer default 7200,
  p_custom_challenges_enabled boolean default false
) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_game_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  perform pg_advisory_xact_lock(hashtextextended('active-game/' || auth.uid()::text, 0));
  if exists (
    select 1 from game_players gp join games g on g.id = gp.game_id
    where gp.user_id = auth.uid() and gp.left_at is null and g.status in ('LOBBY', 'ACTIVE')
  ) then raise exception 'User already has an active game'; end if;
  if p_verification_mode in ('AI', 'HYBRID') then
    raise exception 'Verification mode not implemented';
  end if;
  insert into games (name, type, status, host_id, verification_mode, duration_seconds,
                     invite_code, custom_challenges_enabled)
    values (p_name, p_type, 'LOBBY', auth.uid(), p_verification_mode, p_duration_seconds,
            upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6)), p_custom_challenges_enabled)
    returning id into v_game_id;
  insert into game_players (game_id, user_id, role, ready)
    values (v_game_id, auth.uid(), 'HOST', true);
  insert into game_invitations (game_id, code, created_by)
    values (v_game_id, (select invite_code from games where id = v_game_id), auth.uid());
  insert into game_challenges (game_id, challenge_id, title, description, difficulty,
                               points, coins, ai_verifiable, position)
    select v_game_id, c.id, c.title, c.description, c.difficulty,
           c.points, c.coins, c.ai_verifiable, cpi.position
    from challenge_pack_items cpi join challenges c on c.id = cpi.challenge_id
      join challenge_packs p on p.id = cpi.pack_id
    where p.published order by cpi.position nulls last limit 20;
  return v_game_id;
end;
$$;

-- Serializing on the game row also makes join/start/finish and ballot eligibility atomic.
create or replace function join_game(p_invite_code text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_game_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  perform pg_advisory_xact_lock(hashtextextended('active-game/' || auth.uid()::text, 0));
  select id into v_game_id from games
    where invite_code = upper(p_invite_code) and status = 'LOBBY' for update;
  if v_game_id is null then raise exception 'Lobby not found'; end if;
  if exists (
    select 1 from game_players gp join games g on g.id = gp.game_id
    where gp.user_id = auth.uid() and gp.left_at is null
      and g.status in ('LOBBY', 'ACTIVE') and gp.game_id <> v_game_id
  ) then raise exception 'User already has an active game'; end if;
  if (select count(*) from game_players where game_id = v_game_id and left_at is null) >= 8
     and not exists (select 1 from game_players where game_id = v_game_id
                     and user_id = auth.uid() and left_at is null) then
    raise exception 'Game lobby is full';
  end if;
  insert into game_players (game_id, user_id, role) values (v_game_id, auth.uid(), 'PLAYER')
  on conflict (game_id, user_id) do update set left_at = null;
  return v_game_id;
end;
$$;

create or replace function start_game(p_game_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_game games%rowtype; v_count integer;
begin
  select * into v_game from games where id = p_game_id for update;
  if auth.uid() is null or v_game.id is null or v_game.host_id <> auth.uid()
     or v_game.status <> 'LOBBY' or not is_game_member(p_game_id) then
    raise exception 'Only the host can start this lobby';
  end if;
  select count(*) into v_count from game_players where game_id = p_game_id and left_at is null;
  if v_game.verification_mode = 'VOTE' and v_count < 3 then
    raise exception 'Vote games require at least three players';
  elsif v_count < 2 then
    raise exception 'At least two players are required';
  end if;
  update games set status = 'ACTIVE', started_at = now(), updated_at = now() where id = p_game_id;
  insert into player_challenge_states (game_id, game_challenge_id, user_id, status)
  select p_game_id, gc.id, gp.user_id, 'AVAILABLE'
  from game_challenges gc join game_players gp on gp.game_id = gc.game_id
  where gc.game_id = p_game_id and gp.left_at is null
  on conflict (game_id, game_challenge_id, user_id) do nothing;
end;
$$;

create or replace function accept_challenge(p_game_challenge_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_game_id uuid;
begin
  select g.id into v_game_id from games g join game_challenges gc on gc.game_id = g.id
    where gc.id = p_game_challenge_id and g.status = 'ACTIVE' for update of g;
  if v_game_id is null or auth.uid() is null or not is_game_member(v_game_id) then
    raise exception 'Challenge unavailable';
  end if;
  update player_challenge_states set status = 'ACTIVE', updated_at = now()
    where game_id = v_game_id and game_challenge_id = p_game_challenge_id
      and user_id = auth.uid() and status = 'AVAILABLE';
  if not found then raise exception 'Challenge is not available'; end if;
end;
$$;

create or replace function submit_live_photo(p_game_challenge_id uuid, p_storage_path text, p_captured_at timestamptz)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_game games%rowtype; v_photo_id uuid; v_submission_id uuid;
begin
  select g.* into v_game from games g join game_challenges gc on gc.game_id = g.id
    where gc.id = p_game_challenge_id for update of g;
  if auth.uid() is null or v_game.id is null or v_game.status <> 'ACTIVE'
     or not is_game_member(v_game.id) then raise exception 'Challenge unavailable'; end if;
  if v_game.verification_mode not in ('NONE', 'VOTE') then raise exception 'Verification mode not implemented'; end if;
  if p_storage_path is not null then
    perform pg_advisory_xact_lock(hashtextextended('plurr-photos/' || p_storage_path, 0));
  end if;
  if p_storage_path is null or split_part(p_storage_path, '/', 1) <> auth.uid()::text
     or p_captured_at is null
     or not exists (select 1 from storage.objects where bucket_id = 'plurr-photos' and name = p_storage_path)
     or exists (select 1 from photos where storage_path = p_storage_path) then
    raise exception 'Photo must be an unused uploaded object owned by the submitter';
  end if;
  perform 1 from player_challenge_states where game_id = v_game.id
    and game_challenge_id = p_game_challenge_id and user_id = auth.uid()
    and status = 'ACTIVE' for update;
  if not found then raise exception 'Challenge is not active'; end if;
  insert into photos (owner_id, game_id, storage_path, visibility, captured_at)
    values (auth.uid(), v_game.id, p_storage_path, 'GAME', p_captured_at) returning id into v_photo_id;
  insert into submissions (game_id, game_challenge_id, user_id, photo_id)
    values (v_game.id, p_game_challenge_id, auth.uid(), v_photo_id) returning id into v_submission_id;
  insert into submission_vote_rounds (submission_id, round, status) values (v_submission_id, 1, 'OPEN');
  update player_challenge_states set status = 'SUBMITTED', latest_submission_id = v_submission_id, updated_at = now()
    where game_id = v_game.id and game_challenge_id = p_game_challenge_id and user_id = auth.uid();
  insert into verification_events (submission_id, event_type, to_status, actor_id, metadata)
    values (v_submission_id, 'SUBMITTED', 'SUBMITTED', auth.uid(), jsonb_build_object('round', 1));
  if v_game.verification_mode = 'NONE' then perform approve_submission(v_submission_id); end if;
  return v_submission_id;
end;
$$;

-- Internal only. The caller has already locked the game; the row lock makes
-- repeated approval harmless and all ledger and balance updates atomic.
create or replace function approve_submission(p_submission_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_submission submissions%rowtype; v_challenge game_challenges%rowtype;
begin
  select * into v_submission from submissions where id = p_submission_id for update;
  if v_submission.id is null or v_submission.status <> 'SUBMITTED' then return; end if;
  select * into strict v_challenge from game_challenges
    where id = v_submission.game_challenge_id and game_id = v_submission.game_id;
  if v_challenge.points < 0 or v_challenge.coins < 0 then raise exception 'Invalid challenge reward'; end if;
  update submissions set status = 'APPROVED', resolved_at = now() where id = p_submission_id;
  update submission_vote_rounds set status = 'APPROVED', closed_at = now()
    where submission_id = p_submission_id and round = v_submission.current_round;
  update player_challenge_states set status = 'APPROVED', updated_at = now()
    where game_id = v_submission.game_id and game_challenge_id = v_submission.game_challenge_id
      and user_id = v_submission.user_id and status = 'SUBMITTED';
  if not found then raise exception 'Submission state is not open'; end if;
  if v_challenge.points > 0 then
    insert into score_events (game_id, user_id, submission_id, points, reason)
    values (v_submission.game_id, v_submission.user_id, p_submission_id, v_challenge.points, 'CHALLENGE_APPROVED');
  end if;
  insert into coin_transactions (user_id, game_id, submission_id, amount, reason)
    values (v_submission.user_id, v_submission.game_id, p_submission_id, v_challenge.coins, 'CHALLENGE_APPROVED');
  update game_players set score = score + v_challenge.points, coins = coins + v_challenge.coins
    where game_id = v_submission.game_id and user_id = v_submission.user_id;
  update profiles set coins = coins + v_challenge.coins where id = v_submission.user_id;
  insert into verification_events (submission_id, event_type, from_status, to_status, metadata)
    values (p_submission_id, 'APPROVED', 'SUBMITTED', 'APPROVED', jsonb_build_object('round', v_submission.current_round));
end;
$$;

create or replace function cast_vote(p_submission_id uuid, p_approve boolean)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_game games%rowtype; v_submission submissions%rowtype;
  v_approve integer; v_reject integer; v_remaining integer; v_result text;
begin
  select g.* into v_game from games g join submissions s on s.game_id = g.id
    where s.id = p_submission_id for update of g;
  select * into v_submission from submissions where id = p_submission_id for update;
  if auth.uid() is null or p_approve is null or v_game.id is null or v_game.status <> 'ACTIVE'
     or v_game.verification_mode <> 'VOTE' or v_submission.status <> 'SUBMITTED' then
    raise exception 'Submission is not open for voting';
  end if;
  if v_submission.user_id = auth.uid() or not is_game_member(v_game.id) then
    raise exception 'Only other active game members can vote';
  end if;
  insert into votes (submission_id, game_id, voter_id, approve, round)
    values (p_submission_id, v_game.id, auth.uid(), p_approve, v_submission.current_round);
  select count(*) filter (where v.approve), count(*) filter (where not v.approve)
    into v_approve, v_reject from votes v
    join game_players gp on gp.game_id = v_game.id and gp.user_id = v.voter_id and gp.left_at is null
    where v.submission_id = p_submission_id and v.round = v_submission.current_round
      and v.voter_id <> v_submission.user_id;
  select count(*) into v_remaining from game_players gp
    where gp.game_id = v_game.id and gp.left_at is null and gp.user_id <> v_submission.user_id
      and not exists (select 1 from votes v where v.submission_id = p_submission_id
                      and v.round = v_submission.current_round and v.voter_id = gp.user_id);
  if v_approve >= 2 then
    perform approve_submission(p_submission_id);
    return;
  elsif v_reject >= 2 then v_result := 'REJECTED';
  elsif v_approve + v_remaining < 2 and v_reject + v_remaining < 2 then v_result := 'DEADLOCKED';
  else return;
  end if;
  update submissions set status = v_result, resolved_at = now() where id = p_submission_id;
  update submission_vote_rounds set status = v_result, closed_at = now()
    where submission_id = p_submission_id and round = v_submission.current_round;
  if v_result = 'REJECTED' then
    update player_challenge_states set status = 'REJECTED', updated_at = now()
      where game_id = v_game.id and game_challenge_id = v_submission.game_challenge_id and user_id = v_submission.user_id;
  end if;
  insert into verification_events (submission_id, event_type, from_status, to_status, actor_id, metadata)
    values (p_submission_id, v_result, 'SUBMITTED', v_result, auth.uid(),
            jsonb_build_object('round', v_submission.current_round));
end;
$$;

create function revote_submission(p_submission_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_game games%rowtype; v_submission submissions%rowtype;
begin
  select g.* into v_game from games g join submissions s on s.game_id = g.id
    where s.id = p_submission_id for update of g;
  select * into v_submission from submissions where id = p_submission_id for update;
  if auth.uid() is null or v_game.id is null or v_game.status <> 'ACTIVE'
     or v_game.verification_mode <> 'VOTE' or v_submission.user_id <> auth.uid()
     or not is_game_member(v_game.id) or v_submission.status not in ('REJECTED', 'DEADLOCKED') then
    raise exception 'Only the submitter can revote a rejected or deadlocked submission';
  end if;
  if not exists (select 1 from player_challenge_states where game_id = v_game.id
    and game_challenge_id = v_submission.game_challenge_id and user_id = auth.uid()
    and latest_submission_id = p_submission_id
    and status = case when v_submission.status = 'REJECTED' then 'REJECTED'::challenge_status else 'SUBMITTED'::challenge_status end)
    then raise exception 'Challenge is no longer eligible for revote'; end if;
  update submissions set status = 'SUBMITTED', current_round = current_round + 1, resolved_at = null
    where id = p_submission_id;
  insert into submission_vote_rounds (submission_id, round, status)
    values (p_submission_id, v_submission.current_round + 1, 'OPEN');
  update player_challenge_states set status = 'SUBMITTED', updated_at = now()
    where game_id = v_game.id and game_challenge_id = v_submission.game_challenge_id and user_id = auth.uid();
  insert into verification_events (submission_id, event_type, from_status, to_status, actor_id, metadata)
    values (p_submission_id, 'REVOTE', v_submission.status, 'SUBMITTED', auth.uid(),
            jsonb_build_object('round', v_submission.current_round + 1));
end;
$$;

create function retry_challenge(p_game_challenge_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_game_id uuid; v_state challenge_status; v_submission_id uuid;
begin
  select g.id into v_game_id from games g join game_challenges gc on gc.game_id = g.id
    where gc.id = p_game_challenge_id and g.status = 'ACTIVE' for update of g;
  if auth.uid() is null or v_game_id is null or not is_game_member(v_game_id) then
    raise exception 'Challenge unavailable';
  end if;
  select status into v_state from player_challenge_states where game_id = v_game_id
    and game_challenge_id = p_game_challenge_id and user_id = auth.uid() for update;
  if v_state = 'SUBMITTED' then
    update submissions set status = 'CANCELLED', resolved_at = now()
      where game_id = v_game_id and game_challenge_id = p_game_challenge_id
        and user_id = auth.uid() and status = 'DEADLOCKED'
      returning id into v_submission_id;
    if v_submission_id is null then raise exception 'Only deadlocked submissions can be retried'; end if;
    insert into verification_events (submission_id, event_type, from_status, to_status, actor_id)
      values (v_submission_id, 'CANCELLED', 'DEADLOCKED', 'CANCELLED', auth.uid());
  elsif v_state is distinct from 'REJECTED' then
    raise exception 'Only rejected or deadlocked challenges can be retried';
  end if;
  if v_submission_id is null then
    select latest_submission_id into v_submission_id from player_challenge_states
      where game_id = v_game_id and game_challenge_id = p_game_challenge_id and user_id = auth.uid();
  end if;
  update player_challenge_states set status = 'ACTIVE', updated_at = now()
    where game_id = v_game_id and game_challenge_id = p_game_challenge_id and user_id = auth.uid();
  if v_submission_id is not null then
    insert into verification_events (submission_id, event_type, from_status, to_status, actor_id)
      values (v_submission_id, 'RETRY', v_state::text, 'ACTIVE', auth.uid());
  end if;
end;
$$;

create function cancel_challenge(p_game_challenge_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_game_id uuid; v_state challenge_status; v_submission submissions%rowtype;
begin
  select g.id into v_game_id from games g join game_challenges gc on gc.game_id = g.id
    where gc.id = p_game_challenge_id and g.status = 'ACTIVE' for update of g;
  if auth.uid() is null or v_game_id is null or not is_game_member(v_game_id) then
    raise exception 'Challenge unavailable';
  end if;
  select status into v_state from player_challenge_states where game_id = v_game_id
    and game_challenge_id = p_game_challenge_id and user_id = auth.uid() for update;
  if v_state is null or v_state not in ('AVAILABLE', 'ACTIVE', 'SUBMITTED', 'REJECTED') then
    raise exception 'Challenge cannot be cancelled';
  end if;
  select * into v_submission from submissions where game_id = v_game_id
    and game_challenge_id = p_game_challenge_id and user_id = auth.uid()
    and status in ('SUBMITTED', 'DEADLOCKED') for update;
  if v_submission.id is not null then
    update submissions set status = 'CANCELLED', resolved_at = now() where id = v_submission.id;
    update submission_vote_rounds set status = 'CANCELLED', closed_at = now()
      where submission_id = v_submission.id and round = v_submission.current_round and status = 'OPEN';
    insert into verification_events (submission_id, event_type, from_status, to_status, actor_id, metadata)
      values (v_submission.id, 'CANCELLED', v_submission.status, 'CANCELLED', auth.uid(),
              jsonb_build_object('round', v_submission.current_round));
  elsif v_state in ('REJECTED', 'ACTIVE') then
    select s.* into v_submission from submissions s
      join player_challenge_states pcs on pcs.latest_submission_id = s.id
      where pcs.game_id = v_game_id and pcs.game_challenge_id = p_game_challenge_id
        and pcs.user_id = auth.uid();
    if v_submission.id is not null then
      insert into verification_events (submission_id, event_type, from_status, to_status, actor_id)
        values (v_submission.id, 'CHALLENGE_CANCELLED', v_state::text, 'CANCELLED', auth.uid());
    end if;
  end if;
  update player_challenge_states set status = 'CANCELLED', updated_at = now()
    where game_id = v_game_id and game_challenge_id = p_game_challenge_id and user_id = auth.uid();
end;
$$;

create or replace function finish_game(p_game_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update games set status = 'FINISHED', finished_at = now(), updated_at = now()
    where id = p_game_id and host_id = auth.uid() and status = 'ACTIVE';
  if not found then raise exception 'Only the host can finish this game'; end if;
end;
$$;

revoke execute on function game_member_display_names(uuid), retry_challenge(uuid),
  cancel_challenge(uuid), revote_submission(uuid) from public, anon;
grant execute on function game_member_display_names(uuid), retry_challenge(uuid),
  cancel_challenge(uuid), revote_submission(uuid) to authenticated;
revoke execute on function approve_submission(uuid) from public, anon, authenticated;
revoke execute on function start_game(uuid), join_game(text), accept_challenge(uuid),
  submit_live_photo(uuid, text, timestamptz), cast_vote(uuid, boolean), finish_game(uuid)
  from public, anon;
revoke execute on function create_game(text, game_type, verification_mode, integer, boolean)
  from public, anon;
