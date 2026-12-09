-- A heartbeat the keepalive workflow writes to.
--
-- Free-tier projects pause after seven days without "sufficient activity".
-- The workflow used to read `households` with the anon key every two days and
-- got a 200 each time, yet on 2026-12-09 Supabase still warned that this
-- project would be paused. A read that RLS answers with zero rows evidently
-- does not count, so the workflow now writes a row instead.
--
-- The function also proves the workflow reaches this project: it exists only
-- here, so a SUPABASE_URL pointing anywhere else gets a 404, not a 200.
--
-- anon may call it. The worst a caller can do is move one timestamp.

create table public.keepalive (
  id boolean primary key default true check (id),
  pinged_at timestamptz not null default now(),
  ping_count bigint not null default 0
);

alter table public.keepalive enable row level security;
-- No policies and no grants: the table is reached only through the function
-- below. Supabase's default privileges grant anon and authenticated full
-- access to new tables, so take that back rather than lean on RLS alone.
revoke all on table public.keepalive from anon, authenticated;

insert into public.keepalive default values;

create function public.keepalive_ping()
returns timestamptz
language sql
security definer
set search_path = ''
as $$
  update public.keepalive
     set pinged_at = now(),
         ping_count = ping_count + 1
   where id
  returning pinged_at;
$$;

revoke all on function public.keepalive_ping() from public, authenticated;
grant execute on function public.keepalive_ping() to anon;
