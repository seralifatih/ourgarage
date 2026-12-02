-- reminder_rules.distance_baseline survives pushes from app versions that
-- don't know the column.
--
-- Run against the linked project (see supabase-ops notes):
--   supabase db query --linked -f supabase/tests/distance_baseline_test.sql
--
-- One transaction, rolled back at the end, so it leaves no rows behind. Every
-- check raises on failure, which exits non-zero. Writes run as the
-- `authenticated` role and as upserts naming only the columns the pushing app
-- sends, which is what PostgREST turns a supabase-dart upsert into.

begin;

-- ---------------------------------------------------------------------------
-- Fixture: Owen and Jo share a household with one car and a distance rule
-- ---------------------------------------------------------------------------

insert into auth.users (id, email)
values
  ('0e000000-0000-0000-0000-000000000001', 'owen-baseline@example.com'),
  ('0e000000-0000-0000-0000-000000000002', 'jo-baseline@example.com');

insert into public.profiles (id, display_name)
values
  ('0e000000-0000-0000-0000-000000000001', 'Owen'),
  ('0e000000-0000-0000-0000-000000000002', 'Jo');

insert into public.households (id, name, owner_id)
values ('0e000000-0000-0000-0000-0000000000a0', 'Owen household',
        '0e000000-0000-0000-0000-000000000001');

insert into public.household_members (household_id, user_id, role)
values ('0e000000-0000-0000-0000-0000000000a0',
        '0e000000-0000-0000-0000-000000000002', 'member');

insert into public.vehicles
  (id, household_id, created_by, nickname, odometer, odometer_unit, updated_at)
values
  ('0e000000-0000-0000-0000-0000000000c0',
   '0e000000-0000-0000-0000-0000000000a0',
   '0e000000-0000-0000-0000-000000000001', 'Civic', 40000, 'km',
   '2026-12-01 12:00+00');

set local request.jwt.claims = '{"sub":"0e000000-0000-0000-0000-000000000001","role":"authenticated"}';
set local role authenticated;

-- A current app creates the rule, baseline included.
insert into public.reminder_rules
  (id, vehicle_id, type, interval_distance, distance_baseline, updated_at)
values
  ('0e000000-0000-0000-0000-0000000000e0',
   '0e000000-0000-0000-0000-0000000000c0', 'oilChange', 10000, 40000,
   '2026-12-01 12:00+00')
on conflict (id) do update set
  interval_distance = excluded.interval_distance,
  distance_baseline = excluded.distance_baseline,
  updated_at = excluded.updated_at;

-- ---------------------------------------------------------------------------
-- An older app edits the rule later, without the column
-- ---------------------------------------------------------------------------

do $$
begin
  insert into public.reminder_rules
    (id, vehicle_id, type, interval_distance, last_done_at,
     last_done_odometer, is_active, updated_at)
  values
    ('0e000000-0000-0000-0000-0000000000e0',
     '0e000000-0000-0000-0000-0000000000c0', 'oilChange', 15000, null,
     null, true, '2026-12-01 13:00+00')
  on conflict (id) do update set
    vehicle_id = excluded.vehicle_id,
    type = excluded.type,
    interval_distance = excluded.interval_distance,
    last_done_at = excluded.last_done_at,
    last_done_odometer = excluded.last_done_odometer,
    is_active = excluded.is_active,
    updated_at = excluded.updated_at;

  if not exists (select 1 from public.reminder_rules
                 where id = '0e000000-0000-0000-0000-0000000000e0'
                   and interval_distance = 15000
                   and distance_baseline = 40000) then
    raise exception
      'An upsert without distance_baseline cleared it or was skipped';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- An older app's stale copy is still skipped, baseline untouched
-- ---------------------------------------------------------------------------

do $$
begin
  insert into public.reminder_rules
    (id, vehicle_id, type, interval_distance, updated_at)
  values
    ('0e000000-0000-0000-0000-0000000000e0',
     '0e000000-0000-0000-0000-0000000000c0', 'oilChange', 5000,
     '2026-12-01 12:30+00')
  on conflict (id) do update set
    interval_distance = excluded.interval_distance,
    updated_at = excluded.updated_at;

  if not exists (select 1 from public.reminder_rules
                 where id = '0e000000-0000-0000-0000-0000000000e0'
                   and interval_distance = 15000
                   and distance_baseline = 40000) then
    raise exception 'A stale push from an older app went through';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- A rule an older app creates has no baseline, and a newer app can set it
-- ---------------------------------------------------------------------------

do $$
begin
  insert into public.reminder_rules
    (id, vehicle_id, type, interval_distance, updated_at)
  values
    ('0e000000-0000-0000-0000-0000000000e1',
     '0e000000-0000-0000-0000-0000000000c0', 'tireRotation', 8000,
     '2026-12-01 12:00+00')
  on conflict (id) do nothing;

  if exists (select 1 from public.reminder_rules
             where id = '0e000000-0000-0000-0000-0000000000e1'
               and distance_baseline is not null) then
    raise exception 'distance_baseline got a value nobody sent';
  end if;

  update public.reminder_rules
  set distance_baseline = 41000, updated_at = '2026-12-01 14:00+00'
  where id = '0e000000-0000-0000-0000-0000000000e1';

  if not exists (select 1 from public.reminder_rules
                 where id = '0e000000-0000-0000-0000-0000000000e1'
                   and distance_baseline = 41000) then
    raise exception 'A newer app could not set distance_baseline';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- The household upload re-run: one batch, nulls included, newer timestamps
-- ---------------------------------------------------------------------------

do $$
begin
  -- Rule e0 holds 40000 from above. A member rejoins and uploads their copy,
  -- which never got a baseline; the batch also carries a brand-new rule.
  insert into public.reminder_rules
    (id, vehicle_id, type, interval_distance, distance_baseline, updated_at)
  values
    ('0e000000-0000-0000-0000-0000000000e0',
     '0e000000-0000-0000-0000-0000000000c0', 'oilChange', 15000, null,
     '2026-12-01 15:00+00'),
    ('0e000000-0000-0000-0000-0000000000e2',
     '0e000000-0000-0000-0000-0000000000c0', 'brakeFluid', 20000, null,
     '2026-12-01 15:00+00')
  on conflict (id) do update set
    vehicle_id = excluded.vehicle_id,
    type = excluded.type,
    interval_distance = excluded.interval_distance,
    distance_baseline = excluded.distance_baseline,
    updated_at = excluded.updated_at;

  if not exists (select 1 from public.reminder_rules
                 where id = '0e000000-0000-0000-0000-0000000000e0'
                   and updated_at = '2026-12-01 15:00+00'
                   and distance_baseline = 40000) then
    raise exception 'A null in a batch upload wiped a stored baseline';
  end if;
  if not exists (select 1 from public.reminder_rules
                 where id = '0e000000-0000-0000-0000-0000000000e2'
                   and distance_baseline is null) then
    raise exception 'A new rule from the batch did not land as sent';
  end if;

  -- A real new value still replaces the old one.
  update public.reminder_rules
  set distance_baseline = 42000, updated_at = '2026-12-01 16:00+00'
  where id = '0e000000-0000-0000-0000-0000000000e0';

  if not exists (select 1 from public.reminder_rules
                 where id = '0e000000-0000-0000-0000-0000000000e0'
                   and distance_baseline = 42000) then
    raise exception 'A new baseline could not replace the old one';
  end if;

  -- An explicit null is ignored too.
  update public.reminder_rules
  set distance_baseline = null, updated_at = '2026-12-01 17:00+00'
  where id = '0e000000-0000-0000-0000-0000000000e0';

  if not exists (select 1 from public.reminder_rules
                 where id = '0e000000-0000-0000-0000-0000000000e0'
                   and updated_at = '2026-12-01 17:00+00'
                   and distance_baseline = 42000) then
    raise exception 'An explicit null cleared the baseline';
  end if;

  -- A stale update carrying a real new baseline is skipped whole.
  update public.reminder_rules
  set distance_baseline = 1, updated_at = '2026-12-01 16:30+00'
  where id = '0e000000-0000-0000-0000-0000000000e0';

  if not exists (select 1 from public.reminder_rules
                 where id = '0e000000-0000-0000-0000-0000000000e0'
                   and updated_at = '2026-12-01 17:00+00'
                   and distance_baseline = 42000) then
    raise exception 'A stale update changed the baseline';
  end if;
end;
$$;

rollback;
