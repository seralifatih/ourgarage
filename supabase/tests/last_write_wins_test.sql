-- skip_stale_update: an older copy never overwrites a newer row.
--
-- Run against the linked project (see supabase-ops notes):
--   supabase db query --linked -f supabase/tests/last_write_wins_test.sql
--
-- One transaction, rolled back at the end, so it leaves no rows behind. Every
-- check raises on failure, which exits non-zero. Writes run as the
-- `authenticated` role and as upserts, the way the app's sync pushes.

begin;

-- ---------------------------------------------------------------------------
-- Fixture: Owen and Jo share a household with one car
-- ---------------------------------------------------------------------------

insert into auth.users (id, email)
values
  ('0f000000-0000-0000-0000-000000000001', 'owen-lww@example.com'),
  ('0f000000-0000-0000-0000-000000000002', 'jo-lww@example.com');

insert into public.profiles (id, display_name)
values
  ('0f000000-0000-0000-0000-000000000001', 'Owen'),
  ('0f000000-0000-0000-0000-000000000002', 'Jo');

insert into public.households (id, name, owner_id)
values ('0f000000-0000-0000-0000-0000000000a0', 'Owen household',
        '0f000000-0000-0000-0000-000000000001');

insert into public.household_members (household_id, user_id, role)
values ('0f000000-0000-0000-0000-0000000000a0',
        '0f000000-0000-0000-0000-000000000002', 'member');

insert into public.vehicles
  (id, household_id, created_by, nickname, odometer, odometer_unit, updated_at)
values
  ('0f000000-0000-0000-0000-0000000000c0',
   '0f000000-0000-0000-0000-0000000000a0',
   '0f000000-0000-0000-0000-000000000002', 'Civic', 1000, 'mi',
   '2026-06-01 12:00+00');

insert into public.service_records
  (id, vehicle_id, created_by, performed_at, type, notes, updated_at)
values
  ('0f000000-0000-0000-0000-0000000000d0',
   '0f000000-0000-0000-0000-0000000000c0',
   '0f000000-0000-0000-0000-000000000002', '2026-06-01', 'oilChange',
   'current', '2026-06-01 12:00+00');

insert into public.reminder_rules
  (id, vehicle_id, created_by, type, interval_months, updated_at)
values
  ('0f000000-0000-0000-0000-0000000000e0',
   '0f000000-0000-0000-0000-0000000000c0',
   '0f000000-0000-0000-0000-000000000002', 'oilChange', 6,
   '2026-06-01 12:00+00');

set local request.jwt.claims = '{"sub":"0f000000-0000-0000-0000-000000000001","role":"authenticated"}';
set local role authenticated;

-- ---------------------------------------------------------------------------
-- Older: skipped on all three tables, without an error
-- ---------------------------------------------------------------------------

do $$
begin
  insert into public.vehicles
    (id, household_id, nickname, odometer, odometer_unit, updated_at)
  values
    ('0f000000-0000-0000-0000-0000000000c0',
     '0f000000-0000-0000-0000-0000000000a0', 'Stale', 1, 'mi',
     '2026-06-01 11:59+00')
  on conflict (id) do update set
    nickname = excluded.nickname, odometer = excluded.odometer,
    updated_at = excluded.updated_at;

  insert into public.service_records
    (id, vehicle_id, performed_at, type, notes, updated_at)
  values
    ('0f000000-0000-0000-0000-0000000000d0',
     '0f000000-0000-0000-0000-0000000000c0', '2026-06-01', 'oilChange',
     'stale', '2026-06-01 11:59+00')
  on conflict (id) do update set
    notes = excluded.notes, updated_at = excluded.updated_at;

  insert into public.reminder_rules
    (id, vehicle_id, type, interval_months, updated_at)
  values
    ('0f000000-0000-0000-0000-0000000000e0',
     '0f000000-0000-0000-0000-0000000000c0', 'oilChange', 99,
     '2026-06-01 11:59+00')
  on conflict (id) do update set
    interval_months = excluded.interval_months,
    updated_at = excluded.updated_at;

  if not exists (select 1 from public.vehicles
                 where id = '0f000000-0000-0000-0000-0000000000c0'
                   and nickname = 'Civic' and odometer = 1000
                   and updated_at = '2026-06-01 12:00+00') then
    raise exception 'An older push overwrote the vehicle';
  end if;
  if not exists (select 1 from public.service_records
                 where id = '0f000000-0000-0000-0000-0000000000d0'
                   and notes = 'current') then
    raise exception 'An older push overwrote the service record';
  end if;
  if not exists (select 1 from public.reminder_rules
                 where id = '0f000000-0000-0000-0000-0000000000e0'
                   and interval_months = 6) then
    raise exception 'An older push overwrote the reminder rule';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Equal (a retry) and newer go through
-- ---------------------------------------------------------------------------

do $$
declare
  n integer;
begin
  update public.vehicles set odometer = 1001
  where id = '0f000000-0000-0000-0000-0000000000c0';
  get diagnostics n = row_count;
  if n <> 1 then
    raise exception 'An update with an equal updated_at was skipped';
  end if;

  insert into public.vehicles
    (id, household_id, nickname, odometer, odometer_unit, updated_at)
  values
    ('0f000000-0000-0000-0000-0000000000c0',
     '0f000000-0000-0000-0000-0000000000a0', 'Civic', 2000, 'mi',
     '2026-06-01 12:01+00')
  on conflict (id) do update set
    odometer = excluded.odometer, updated_at = excluded.updated_at;
  update public.service_records
  set notes = 'newer', updated_at = '2026-06-01 12:01+00'
  where id = '0f000000-0000-0000-0000-0000000000d0';
  update public.reminder_rules
  set interval_months = 12, updated_at = '2026-06-01 12:01+00'
  where id = '0f000000-0000-0000-0000-0000000000e0';

  if not exists (select 1 from public.vehicles
                 where id = '0f000000-0000-0000-0000-0000000000c0'
                   and odometer = 2000)
     or not exists (select 1 from public.service_records
                    where id = '0f000000-0000-0000-0000-0000000000d0'
                      and notes = 'newer')
     or not exists (select 1 from public.reminder_rules
                    where id = '0f000000-0000-0000-0000-0000000000e0'
                      and interval_months = 12) then
    raise exception 'A newer push was skipped';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- A tombstone wins when newer, and a stale edit does not undo it
-- ---------------------------------------------------------------------------

do $$
begin
  update public.service_records
  set deleted_at = '2026-06-01 12:02+00', updated_at = '2026-06-01 12:02+00'
  where id = '0f000000-0000-0000-0000-0000000000d0';

  update public.service_records
  set deleted_at = null, updated_at = '2026-06-01 12:01:30+00'
  where id = '0f000000-0000-0000-0000-0000000000d0';

  if not exists (select 1 from public.service_records
                 where id = '0f000000-0000-0000-0000-0000000000d0'
                   and deleted_at is not null) then
    raise exception 'A stale edit brought a deleted record back';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Deleting a member's profile still clears created_by
-- ---------------------------------------------------------------------------

reset role;
delete from public.profiles
where id = '0f000000-0000-0000-0000-000000000002';

do $$
begin
  if exists (select 1 from public.vehicles
             where id = '0f000000-0000-0000-0000-0000000000c0'
               and created_by is not null) then
    raise exception 'created_by still names a deleted profile';
  end if;
end;
$$;

rollback;
