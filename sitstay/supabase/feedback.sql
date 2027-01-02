-- SitStay feedback notes. The app can add notes but never read them back.
create table if not exists public.sitstay_feedback (
  id bigint generated always as identity primary key,
  player text not null,                 -- the sender's backup code, so one phone cannot flood the table
  name text,
  note text not null,
  created_at timestamptz not null default now()
);
alter table public.sitstay_feedback enable row level security;   -- no policies: only the function below writes

create or replace function public.sitstay_feedback_send(p_id text, p_name text, p_note text)
returns boolean language plpgsql security definer set search_path = public as $$
declare n text := left(trim(coalesce(p_note, '')), 1000);
begin
  if p_id is null or length(p_id) < 20 or length(p_id) > 100 or n = '' then raise exception 'bad request'; end if;
  if (select count(*) from sitstay_feedback where player = p_id and created_at > now() - interval '1 day') >= 20 then return false; end if;
  if (select count(*) from sitstay_feedback where created_at > now() - interval '1 day') >= 500 then return false; end if;
  insert into sitstay_feedback (player, name, note) values (p_id, left(trim(p_name), 40), n);
  return true;
end $$;
revoke all on function public.sitstay_feedback_send(text, text, text) from public;
grant execute on function public.sitstay_feedback_send(text, text, text) to anon, authenticated;

-- Push each new note to the owner's phone through the existing reminder sender.
-- Add the owner's phone by hand (copy its row from sitstay_pings). Redo this if reminders are turned off and on again.
create table if not exists public.sitstay_owner ( endpoint text primary key, p256dh text not null, auth text not null );
alter table public.sitstay_owner enable row level security;

create or replace function public.sitstay_feedback_notify() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into sitstay_pings (endpoint, kind, p256dh, auth, due_at, body, sent)
  select o.endpoint, 'feedback', o.p256dh, o.auth, now(), left('New feedback from ' || coalesce(new.name, 'someone') || ': ' || new.note, 200), false
  from sitstay_owner o
  on conflict (endpoint, kind) do update set due_at = excluded.due_at, body = excluded.body, sent = false;
  return new;
end $$;
revoke all on function public.sitstay_feedback_notify() from public;
create or replace trigger sitstay_feedback_notify after insert on public.sitstay_feedback
for each row execute function public.sitstay_feedback_notify();
