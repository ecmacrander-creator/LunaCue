-- SitStay invite-only leaderboard. Run in Supabase > SQL Editor. Safe to run again.
create table if not exists public.sitstay_groups ( code text primary key );
create table if not exists public.sitstay_board (
  id text primary key,                 -- the player's private backup code, never returned
  code text not null references public.sitstay_groups(code) on delete cascade,
  name text not null,
  total_ms bigint not null default 0,
  updated_at timestamptz not null default now()
);
-- No policies: the app can only go through the functions below.
alter table public.sitstay_groups enable row level security;
alter table public.sitstay_board enable row level security;

-- Make one random invite code. It lives only in the database, not in the public repo.
insert into public.sitstay_groups (code)
select upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8))
where not exists (select 1 from public.sitstay_groups);

create or replace function public.sitstay_join(p_id text, p_code text, p_name text, p_total bigint)
returns boolean language plpgsql security definer set search_path = public as $$
declare c text := upper(trim(p_code)); n text := left(trim(p_name), 16);
begin
  if p_id is null or length(p_id) < 20 or length(p_id) > 100 or coalesce(n, '') = '' then raise exception 'bad request'; end if;
  if not exists (select 1 from sitstay_groups where code = c) then return false; end if;
  if (select count(*) from sitstay_board where code = c and id <> p_id) >= 50 then raise exception 'group full'; end if;
  insert into sitstay_board (id, code, name, total_ms)
  values (p_id, c, n, least(greatest(coalesce(p_total, 0), 0), 315360000000))
  on conflict (id) do update set code = excluded.code, name = excluded.name, total_ms = excluded.total_ms, updated_at = now();
  return true;
end $$;

-- Update my total (if I have joined) and return my group's standings.
create or replace function public.sitstay_standings(p_id text, p_total bigint)
returns table (name text, total_ms bigint, me boolean)
language plpgsql security definer set search_path = public as $$
begin
  update sitstay_board b set total_ms = least(greatest(coalesce(p_total, 0), 0), 315360000000), updated_at = now() where b.id = p_id;
  return query
    select b.name, b.total_ms, b.id = p_id from sitstay_board b
    where b.code = (select m.code from sitstay_board m where m.id = p_id)
    order by b.total_ms desc, b.name;
end $$;

create or replace function public.sitstay_leave(p_id text)
returns void language sql security definer set search_path = public as $$
  delete from sitstay_board where id = p_id;
$$;

revoke all on function public.sitstay_join(text, text, text, bigint) from public;
revoke all on function public.sitstay_standings(text, bigint) from public;
revoke all on function public.sitstay_leave(text) from public;
grant execute on function public.sitstay_join(text, text, text, bigint) to anon, authenticated;
grant execute on function public.sitstay_standings(text, bigint) to anon, authenticated;
grant execute on function public.sitstay_leave(text) to anon, authenticated;

-- Dogs on the leaderboard and at the dog park.
alter table public.sitstay_board add column if not exists dog jsonb;

create or replace function public.sitstay_park(p_id text, p_total bigint, p_dog jsonb)
returns table (name text, total_ms bigint, me boolean, dog jsonb)
language plpgsql security definer set search_path = public as $$
begin
  if length(p_dog::text) > 20000 then raise exception 'bad request'; end if;
  update sitstay_board b set total_ms = least(greatest(coalesce(p_total, 0), 0), 315360000000), dog = p_dog, updated_at = now() where b.id = p_id;
  return query
    select b.name, b.total_ms, b.id = p_id, b.dog from sitstay_board b
    where b.code = (select m.code from sitstay_board m where m.id = p_id)
    order by b.total_ms desc, b.name;
end $$;
revoke all on function public.sitstay_park(text, bigint, jsonb) from public;
grant execute on function public.sitstay_park(text, bigint, jsonb) to anon, authenticated;

-- Lets a member fetch their own group's code for the invite button.
create or replace function public.sitstay_mycode(p_id text) returns text
language sql stable security definer set search_path = public as $$
  select code from sitstay_board where id = p_id;
$$;
revoke all on function public.sitstay_mycode(text) from public;
grant execute on function public.sitstay_mycode(text) to anon, authenticated;

-- Your invite code:
select code from public.sitstay_groups;
