create extension if not exists pgcrypto;

create type game_status as enum ('DRAFT', 'LOBBY', 'ACTIVE', 'FINISHED', 'CANCELLED', 'ARCHIVED');
create type game_type as enum ('FREE', 'FESTIVAL', 'OFFICIAL');
create type verification_mode as enum ('NONE', 'VOTE', 'AI', 'HYBRID');
create type challenge_status as enum ('AVAILABLE', 'ACTIVE', 'SUBMITTED', 'APPROVED', 'REJECTED', 'CANCELLED');
create type photo_visibility as enum ('PRIVATE', 'GAME', 'FRIENDS', 'PUBLIC');

create table profiles (
  id uuid primary key references auth.users(id) on delete restrict,
  username text unique,
  display_name text not null,
  privacy_default photo_visibility not null default 'PRIVATE',
  coins integer not null default 0 check (coins >= 0),
  xp integer not null default 0 check (xp >= 0),
  level integer not null default 1 check (level >= 1),
  onboarded boolean not null default false,
  deleted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table user_settings (
  user_id uuid primary key references profiles(id) on delete cascade,
  language text not null default 'nl',
  push_enabled boolean not null default true,
  location_enabled boolean not null default false,
  updated_at timestamptz not null default now()
);

create table games (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  type game_type not null default 'FREE',
  status game_status not null default 'DRAFT',
  host_id uuid not null references profiles(id),
  verification_mode verification_mode not null default 'VOTE',
  duration_seconds integer check (duration_seconds > 0),
  invite_code text unique,
  location_enabled boolean not null default false,
  custom_challenges_enabled boolean not null default false,
  started_at timestamptz,
  finished_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table game_players (
  game_id uuid not null references games(id) on delete restrict,
  user_id uuid not null references profiles(id) on delete restrict,
  role text not null default 'PLAYER' check (role in ('HOST', 'PLAYER')),
  ready boolean not null default false,
  score integer not null default 0 check (score >= 0),
  coins integer not null default 0 check (coins >= 0),
  location_consent boolean not null default false,
  joined_at timestamptz not null default now(),
  left_at timestamptz,
  primary key (game_id, user_id)
);

create unique index one_host_per_game on game_players(game_id) where role = 'HOST';

create table game_invitations (
  id uuid primary key default gen_random_uuid(),
  game_id uuid not null references games(id) on delete restrict,
  code text not null unique,
  expires_at timestamptz,
  created_by uuid not null references profiles(id),
  created_at timestamptz not null default now()
);

create table challenge_packs (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  source text not null check (source in ('PLURR', 'FESTIVAL', 'OFFICIAL_EVENT', 'CUSTOM', 'SPONSORED')),
  published boolean not null default false,
  deleted_at timestamptz,
  created_at timestamptz not null default now()
);

create table challenges (
  id uuid primary key default gen_random_uuid(),
  source text not null check (source in ('PLURR', 'FESTIVAL', 'OFFICIAL_EVENT', 'CUSTOM', 'SPONSORED')),
  title text not null,
  description text not null,
  difficulty text not null check (difficulty in ('EASY', 'MEDIUM', 'HARD', 'EXTREME')),
  points integer not null check (points >= 0),
  coins integer not null check (coins >= 0),
  ai_verifiable boolean not null default false,
  published boolean not null default false,
  deleted_at timestamptz,
  created_at timestamptz not null default now()
);

create table challenge_pack_items (
  pack_id uuid not null references challenge_packs(id) on delete restrict,
  challenge_id uuid not null references challenges(id) on delete restrict,
  position integer,
  primary key (pack_id, challenge_id)
);

create table game_challenges (
  id uuid primary key default gen_random_uuid(),
  game_id uuid not null references games(id) on delete restrict,
  challenge_id uuid references challenges(id),
  title text not null,
  description text not null,
  difficulty text not null,
  points integer not null,
  coins integer not null,
  ai_verifiable boolean not null,
  position integer,
  created_at timestamptz not null default now()
);

create table player_challenge_states (
  game_id uuid not null,
  game_challenge_id uuid not null references game_challenges(id) on delete restrict,
  user_id uuid not null references profiles(id) on delete restrict,
  status challenge_status not null default 'AVAILABLE',
  updated_at timestamptz not null default now(),
  primary key (game_id, game_challenge_id, user_id),
  foreign key (game_id, user_id) references game_players(game_id, user_id)
);

create table photos (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references profiles(id) on delete restrict,
  game_id uuid references games(id) on delete restrict,
  storage_path text not null,
  visibility photo_visibility not null default 'PRIVATE',
  source text not null default 'LIVE_CAPTURE' check (source = 'LIVE_CAPTURE'),
  captured_at timestamptz not null,
  deleted_at timestamptz,
  created_at timestamptz not null default now()
);

create table submissions (
  id uuid primary key default gen_random_uuid(),
  game_id uuid not null references games(id) on delete restrict,
  game_challenge_id uuid not null references game_challenges(id) on delete restrict,
  user_id uuid not null references profiles(id) on delete restrict,
  photo_id uuid not null unique references photos(id) on delete restrict,
  status text not null default 'SUBMITTED' check (status in ('SUBMITTED', 'APPROVED', 'REJECTED')),
  submitted_at timestamptz not null default now(),
  resolved_at timestamptz,
  unique (game_challenge_id, user_id)
);

create table votes (
  id uuid primary key default gen_random_uuid(),
  submission_id uuid not null references submissions(id) on delete restrict,
  game_id uuid not null references games(id) on delete restrict,
  voter_id uuid not null references profiles(id) on delete restrict,
  approve boolean not null,
  created_at timestamptz not null default now(),
  unique (submission_id, voter_id)
);

create table verification_events (
  id uuid primary key default gen_random_uuid(),
  submission_id uuid not null references submissions(id) on delete restrict,
  event_type text not null,
  from_status text,
  to_status text,
  actor_id uuid references profiles(id),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table score_events (
  id uuid primary key default gen_random_uuid(),
  game_id uuid not null references games(id),
  user_id uuid not null references profiles(id),
  submission_id uuid unique references submissions(id),
  points integer not null check (points > 0),
  reason text not null,
  created_at timestamptz not null default now()
);

create table coin_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id),
  game_id uuid references games(id),
  submission_id uuid unique references submissions(id),
  amount integer not null,
  reason text not null,
  created_at timestamptz not null default now()
);

create table notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id) on delete cascade,
  game_id uuid references games(id),
  title text not null,
  body text not null,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

insert into challenge_packs (name, source, published)
values ('Plurr Festival Starter', 'PLURR', true)
on conflict do nothing;

insert into challenges (source, title, description, difficulty, points, coins, ai_verifiable, published)
values
  ('PLURR', 'Group selfie at the main stage', 'Get at least 3 people in frame.', 'EASY', 10, 5, false, true),
  ('PLURR', 'Funniest hat', 'Find someone with an outrageous hat.', 'MEDIUM', 15, 8, false, true),
  ('PLURR', 'Food truck feast', 'Snap your meal in front of a food truck.', 'EASY', 5, 3, true, true)
on conflict do nothing;

insert into challenge_pack_items (pack_id, challenge_id, position)
select p.id, c.id, row_number() over (order by c.created_at)
from challenge_packs p
cross join challenges c
where p.name = 'Plurr Festival Starter'
  and c.source = 'PLURR'
on conflict do nothing;

create or replace function is_game_member(p_game_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from game_players
    where game_id = p_game_id
      and user_id = auth.uid()
      and left_at is null
  );
$$;

create or replace function handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data->>'display_name', split_part(new.email, '@', 1)));
  insert into user_settings (user_id) values (new.id);
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function handle_new_user();

alter table profiles enable row level security;
alter table user_settings enable row level security;
alter table games enable row level security;
alter table game_players enable row level security;
alter table game_invitations enable row level security;
alter table challenge_packs enable row level security;
alter table challenges enable row level security;
alter table challenge_pack_items enable row level security;
alter table game_challenges enable row level security;
alter table player_challenge_states enable row level security;
alter table photos enable row level security;
alter table submissions enable row level security;
alter table votes enable row level security;
alter table verification_events enable row level security;
alter table score_events enable row level security;
alter table coin_transactions enable row level security;
alter table notifications enable row level security;

create policy profile_self_read on profiles for select using (id = auth.uid());
create policy profile_self_update on profiles for update using (id = auth.uid());
create policy settings_self on user_settings for all using (user_id = auth.uid());

create policy game_member_read on games for select using (is_game_member(id));
create policy game_host_update on games for update using (host_id = auth.uid());

create policy game_player_member_read on game_players for select using (is_game_member(game_id));
create policy game_player_self_insert on game_players for insert with check (user_id = auth.uid());

create policy invitation_member_read on game_invitations for select using (is_game_member(game_id) or created_by = auth.uid());
create policy published_pack_read on challenge_packs for select using (published);
create policy published_challenge_read on challenges for select using (published);
create policy published_pack_item_read on challenge_pack_items for select using (
  exists (select 1 from challenge_packs p where p.id = pack_id and p.published)
);

create policy game_challenge_member_read on game_challenges for select using (is_game_member(game_id));
create policy player_state_member on player_challenge_states for all using (
  is_game_member(game_id) and user_id = auth.uid()
);

create policy photo_owner_read on photos for select using (
  owner_id = auth.uid()
  or (visibility = 'GAME' and is_game_member(game_id))
);
create policy photo_owner_insert on photos for insert with check (owner_id = auth.uid());
create policy photo_owner_update on photos for update using (owner_id = auth.uid());

create policy submission_member_read on submissions for select using (is_game_member(game_id));
create policy submission_owner_insert on submissions for insert with check (user_id = auth.uid());
create policy vote_member_read on votes for select using (is_game_member(game_id));
create policy vote_self_insert on votes for insert with check (voter_id = auth.uid());
create policy verification_member_read on verification_events for select using (
  exists (select 1 from submissions s where s.id = submission_id and is_game_member(s.game_id))
);
create policy score_member_read on score_events for select using (is_game_member(game_id));
create policy coin_owner_read on coin_transactions for select using (user_id = auth.uid());
create policy notification_owner on notifications for all using (user_id = auth.uid());

insert into storage.buckets (id, name, public)
values ('plurr-photos', 'plurr-photos', false)
on conflict (id) do nothing;

create policy "photo storage owner or game member"
on storage.objects for select
using (
  bucket_id = 'plurr-photos'
  and (
    (storage.foldername(name))[1] = auth.uid()::text
    or exists (
      select 1 from photos p
      where p.storage_path = name
        and p.visibility = 'GAME'
        and is_game_member(p.game_id)
    )
  )
);

create policy "photo storage owner insert"
on storage.objects for insert
with check (
  bucket_id = 'plurr-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
);

create or replace function create_game(
  p_name text,
  p_type game_type default 'FREE',
  p_verification_mode verification_mode default 'VOTE',
  p_duration_seconds integer default 7200,
  p_custom_challenges_enabled boolean default false
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_game_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if exists (
    select 1 from game_players gp
    join games g on g.id = gp.game_id
    where gp.user_id = auth.uid()
      and gp.left_at is null
      and g.status in ('LOBBY', 'ACTIVE')
  ) then raise exception 'User already has an active game'; end if;

  if p_verification_mode in ('AI', 'HYBRID') then
    raise exception 'Verification mode not implemented';
  end if;

  insert into games (
    name, type, status, host_id, verification_mode, duration_seconds,
    invite_code, custom_challenges_enabled
  ) values (
    p_name, p_type, 'LOBBY', auth.uid(), p_verification_mode, p_duration_seconds,
    upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6)),
    p_custom_challenges_enabled
  ) returning id into v_game_id;

  insert into game_players (game_id, user_id, role, ready)
  values (v_game_id, auth.uid(), 'HOST', true);

  insert into game_invitations (game_id, code, created_by)
  values (v_game_id, (select invite_code from games where id = v_game_id), auth.uid());

  insert into game_challenges (
    game_id, challenge_id, title, description, difficulty, points, coins, ai_verifiable, position
  )
  select
    v_game_id, c.id, c.title, c.description, c.difficulty,
    c.points, c.coins, c.ai_verifiable, cpi.position
  from challenge_pack_items cpi
  join challenges c on c.id = cpi.challenge_id
  join challenge_packs p on p.id = cpi.pack_id
  where p.published
  order by cpi.position nulls last
  limit 20;

  return v_game_id;
end;
$$;

create or replace function join_game(p_invite_code text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_game_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;

  select id into v_game_id
  from games
  where invite_code = upper(p_invite_code)
    and status = 'LOBBY';

  if v_game_id is null then raise exception 'Lobby not found'; end if;

  if exists (
    select 1 from game_players gp
    join games g on g.id = gp.game_id
    where gp.user_id = auth.uid()
      and gp.left_at is null
      and g.status in ('LOBBY', 'ACTIVE')
      and gp.game_id <> v_game_id
  ) then raise exception 'User already has an active game'; end if;

  if (select count(*) from game_players where game_id = v_game_id and left_at is null) >= 8 then
    raise exception 'Game lobby is full';
  end if;

  insert into game_players (game_id, user_id, role)
  values (v_game_id, auth.uid(), 'PLAYER')
  on conflict (game_id, user_id) do update set left_at = null;

  return v_game_id;
end;
$$;

create or replace function start_game(p_game_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (
    select 1 from games
    where id = p_game_id and host_id = auth.uid() and status = 'LOBBY'
  ) then raise exception 'Only the host can start this lobby'; end if;

  if (select count(*) from game_players where game_id = p_game_id and left_at is null) < 2 then
    raise exception 'At least two players are required';
  end if;

  update games
  set status = 'ACTIVE', started_at = now(), updated_at = now()
  where id = p_game_id;

  insert into player_challenge_states (game_id, game_challenge_id, user_id, status)
  select p_game_id, gc.id, gp.user_id, 'AVAILABLE'
  from game_challenges gc
  cross join game_players gp
  where gc.game_id = p_game_id
    and gp.game_id = p_game_id
    and gp.left_at is null;
end;
$$;

create or replace function accept_challenge(p_game_challenge_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_game_id uuid;
begin
  select game_id into v_game_id
  from game_challenges
  where id = p_game_challenge_id;

  if not exists (
    select 1 from games g
    join game_players gp on gp.game_id = g.id
    where g.id = v_game_id and g.status = 'ACTIVE'
      and gp.user_id = auth.uid() and gp.left_at is null
  ) then raise exception 'Challenge unavailable'; end if;

  insert into player_challenge_states (game_id, game_challenge_id, user_id, status)
  values (v_game_id, p_game_challenge_id, auth.uid(), 'ACTIVE')
  on conflict (game_id, game_challenge_id, user_id)
  do update set status = 'ACTIVE', updated_at = now()
  where player_challenge_states.status = 'AVAILABLE';
end;
$$;

create or replace function submit_live_photo(
  p_game_challenge_id uuid,
  p_storage_path text,
  p_captured_at timestamptz
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_game_id uuid;
  v_photo_id uuid;
  v_submission_id uuid;
  v_state challenge_status;
  v_mode verification_mode;
begin
  select gc.game_id, g.verification_mode
  into v_game_id, v_mode
  from game_challenges gc
  join games g on g.id = gc.game_id
  where gc.id = p_game_challenge_id
    and g.status = 'ACTIVE';

  select status into v_state
  from player_challenge_states
  where game_id = v_game_id
    and game_challenge_id = p_game_challenge_id
    and user_id = auth.uid();

  if v_state is distinct from 'ACTIVE' then raise exception 'Challenge is not active'; end if;

  insert into photos (owner_id, game_id, storage_path, visibility, source, captured_at)
  values (auth.uid(), v_game_id, p_storage_path, 'GAME', 'LIVE_CAPTURE', p_captured_at)
  returning id into v_photo_id;

  insert into submissions (
    game_id, game_challenge_id, user_id, photo_id,
    status, submitted_at
  ) values (
    v_game_id, p_game_challenge_id, auth.uid(), v_photo_id,
    'SUBMITTED', now()
  ) returning id into v_submission_id;

  update player_challenge_states
  set status = 'SUBMITTED', updated_at = now()
  where game_id = v_game_id
    and game_challenge_id = p_game_challenge_id
    and user_id = auth.uid();

  insert into verification_events (submission_id, event_type, to_status, actor_id)
  values (v_submission_id, 'SUBMITTED', 'SUBMITTED', auth.uid());

  if v_mode = 'NONE' then
    perform approve_submission(v_submission_id);
  end if;

  return v_submission_id;
end;
$$;

create or replace function approve_submission(p_submission_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_submission submissions%rowtype;
  v_challenge game_challenges%rowtype;
begin
  select * into v_submission from submissions where id = p_submission_id for update;
  select * into v_challenge from game_challenges where id = v_submission.game_challenge_id;

  if v_submission.status <> 'SUBMITTED' then return; end if;

  update submissions
  set status = 'APPROVED', resolved_at = now()
  where id = p_submission_id;

  update player_challenge_states
  set status = 'APPROVED', updated_at = now()
  where game_id = v_submission.game_id
    and game_challenge_id = v_submission.game_challenge_id
    and user_id = v_submission.user_id;

  insert into score_events (game_id, user_id, submission_id, points, reason)
  values (v_submission.game_id, v_submission.user_id, p_submission_id, v_challenge.points, 'CHALLENGE_APPROVED')
  on conflict (submission_id) do nothing;

  insert into coin_transactions (user_id, game_id, submission_id, amount, reason)
  values (v_submission.user_id, v_submission.game_id, p_submission_id, v_challenge.coins, 'CHALLENGE_APPROVED')
  on conflict (submission_id) do nothing;

  update game_players
  set score = score + v_challenge.points,
      coins = coins + v_challenge.coins
  where game_id = v_submission.game_id and user_id = v_submission.user_id;

  update profiles
  set coins = coins + v_challenge.coins
  where id = v_submission.user_id;

  insert into verification_events (submission_id, event_type, from_status, to_status)
  values (p_submission_id, 'APPROVED', 'SUBMITTED', 'APPROVED');
end;
$$;

create or replace function cast_vote(p_submission_id uuid, p_approve boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_submission submissions%rowtype;
  v_approve_count integer;
  v_reject_count integer;
  v_member_count integer;
begin
  select * into v_submission
  from submissions
  where id = p_submission_id
    and status = 'SUBMITTED'
  for update;

  if v_submission.id is null then raise exception 'Submission is not open for voting'; end if;
  if v_submission.user_id = auth.uid() then raise exception 'Submitter cannot vote'; end if;
  if not is_game_member(v_submission.game_id) then raise exception 'Only game members can vote'; end if;

  insert into votes (submission_id, game_id, voter_id, approve)
  values (p_submission_id, v_submission.game_id, auth.uid(), p_approve);

  select count(*) filter (where approve), count(*) filter (where not approve)
  into v_approve_count, v_reject_count
  from votes
  where submission_id = p_submission_id;

  select count(*) into v_member_count
  from game_players
  where game_id = v_submission.game_id and left_at is null;

  if v_approve_count >= 2 then
    perform approve_submission(p_submission_id);
  elsif v_reject_count >= 2 then
    update submissions set status = 'REJECTED', resolved_at = now()
    where id = p_submission_id;
    update player_challenge_states
    set status = 'REJECTED', updated_at = now()
    where game_id = v_submission.game_id
      and game_challenge_id = v_submission.game_challenge_id
      and user_id = v_submission.user_id;
    insert into verification_events (submission_id, event_type, from_status, to_status, actor_id)
    values (p_submission_id, 'REJECTED', 'SUBMITTED', 'REJECTED', auth.uid());
  end if;
end;
$$;

create or replace function finish_game(p_game_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (
    select 1 from games
    where id = p_game_id and host_id = auth.uid() and status = 'ACTIVE'
  ) then raise exception 'Only the host can finish this game'; end if;

  update games
  set status = 'FINISHED', finished_at = now(), updated_at = now()
  where id = p_game_id;
end;
$$;

grant execute on function create_game(text, game_type, verification_mode, integer, boolean) to authenticated;
grant execute on function join_game(text) to authenticated;
grant execute on function start_game(uuid) to authenticated;
grant execute on function accept_challenge(uuid) to authenticated;
grant execute on function submit_live_photo(uuid, text, timestamptz) to authenticated;
grant execute on function cast_vote(uuid, boolean) to authenticated;
grant execute on function finish_game(uuid) to authenticated;
revoke execute on function approve_submission(uuid) from public, authenticated;

create or replace view game_leaderboard as
select
  gp.game_id,
  gp.user_id,
  gp.score,
  gp.coins,
  count(*) filter (
    where pcs.status = 'APPROVED' and gc.difficulty = 'EXTREME'
  )::integer as extreme_completed,
  count(*) filter (
    where pcs.status = 'APPROVED' and gc.difficulty = 'HARD'
  )::integer as hard_completed,
  count(*) filter (
    where pcs.status = 'APPROVED' and gc.difficulty = 'MEDIUM'
  )::integer as medium_completed,
  count(*) filter (
    where pcs.status = 'APPROVED' and gc.difficulty = 'EASY'
  )::integer as easy_completed
from game_players gp
left join player_challenge_states pcs
  on pcs.game_id = gp.game_id and pcs.user_id = gp.user_id
left join game_challenges gc
  on gc.id = pcs.game_challenge_id
group by gp.game_id, gp.user_id, gp.score, gp.coins;
