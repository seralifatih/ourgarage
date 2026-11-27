-- accept_household_invite: a retry by the same user is answered again.
--
-- Run against the linked project (see supabase-ops notes):
--   supabase db query --linked -f supabase/tests/accept_invite_retry_test.sql
--
-- One transaction, rolled back at the end, so it leaves no rows behind. Every
-- check raises on failure, which exits non-zero. Calls run as the
-- `authenticated` role with a specific user id, as the app's do.

begin;

-- ---------------------------------------------------------------------------
-- Fixture: Owen owns a household and has issued one invite
-- ---------------------------------------------------------------------------

insert into auth.users (id, email)
values
  ('0e000000-0000-0000-0000-000000000001', 'owen@example.com'),
  ('0e000000-0000-0000-0000-000000000002', 'jo@example.com'),
  ('0e000000-0000-0000-0000-000000000003', 'sam@example.com');

insert into public.profiles (id, display_name)
values
  ('0e000000-0000-0000-0000-000000000001', 'Owen'),
  ('0e000000-0000-0000-0000-000000000002', 'Jo'),
  ('0e000000-0000-0000-0000-000000000003', 'Sam');

insert into public.households (id, name, owner_id)
values ('0e000000-0000-0000-0000-0000000000a0', 'Owen household',
        '0e000000-0000-0000-0000-000000000001');

insert into public.household_invites
  (id, household_id, code, created_by, expires_at)
values
  ('0e000000-0000-0000-0000-0000000000b0',
   '0e000000-0000-0000-0000-0000000000a0', 'RETRY-TEST-1',
   '0e000000-0000-0000-0000-000000000001', now() + interval '7 days');

-- ---------------------------------------------------------------------------
-- Jo redeems it, then retries as if the first answer had been lost
-- ---------------------------------------------------------------------------

set local request.jwt.claims = '{"sub":"0e000000-0000-0000-0000-000000000002","role":"authenticated"}';
set local role authenticated;

do $$
declare
  joined uuid;
  again uuid;
begin
  joined := public.accept_household_invite('RETRY-TEST-1');
  if joined <> '0e000000-0000-0000-0000-0000000000a0' then
    raise exception 'First redemption returned %', joined;
  end if;

  again := public.accept_household_invite('RETRY-TEST-1');
  if again is distinct from joined then
    raise exception 'A retry by the same member returned % instead of %',
      again, joined;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- The retry still works after the code has expired (accepted wins over
-- expired, so a slow retry isn't told the code ran out)
-- ---------------------------------------------------------------------------

reset role;
update public.household_invites
set expires_at = now() - interval '1 day'
where id = '0e000000-0000-0000-0000-0000000000b0';

set local request.jwt.claims = '{"sub":"0e000000-0000-0000-0000-000000000002","role":"authenticated"}';
set local role authenticated;

do $$
begin
  if public.accept_household_invite('RETRY-TEST-1')
       is distinct from '0e000000-0000-0000-0000-0000000000a0'::uuid then
    raise exception 'A retry after expiry was refused';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Anyone else still finds the code spent
-- ---------------------------------------------------------------------------

reset role;
set local request.jwt.claims = '{"sub":"0e000000-0000-0000-0000-000000000003","role":"authenticated"}';
set local role authenticated;

do $$
begin
  begin
    perform public.accept_household_invite('RETRY-TEST-1');
    raise exception 'A second user redeemed a single-use invite';
  exception
    when unique_violation then null;
  end;
end;
$$;

-- ---------------------------------------------------------------------------
-- A redeemer who has since left can't use the old code to get back in
-- ---------------------------------------------------------------------------

reset role;
delete from public.household_members
where household_id = '0e000000-0000-0000-0000-0000000000a0'
  and user_id = '0e000000-0000-0000-0000-000000000002';

set local request.jwt.claims = '{"sub":"0e000000-0000-0000-0000-000000000002","role":"authenticated"}';
set local role authenticated;

do $$
begin
  begin
    perform public.accept_household_invite('RETRY-TEST-1');
    raise exception 'A former member rejoined on a spent invite';
  exception
    when unique_violation then null;
  end;
end;
$$;

reset role;
do $$
begin
  if exists (
    select 1 from public.household_members
    where household_id = '0e000000-0000-0000-0000-0000000000a0'
      and user_id = '0e000000-0000-0000-0000-000000000002'
  ) then
    raise exception 'The refused redemption still added a membership';
  end if;
end;
$$;

rollback;
