-- Where a distance reminder counts from before it is first done.
--
-- A distance rule came due at `last_done_odometer + interval_distance`, so a
-- rule nobody had marked done yet had nothing to count from and never came
-- due. The app now stores the vehicle's odometer when the rule is created
-- (or first gets a distance interval) here; `last_done_odometer` takes over
-- once it is set.
--
-- Nullable with no default: rows written before this column, and pushes from
-- app versions that don't know about it, leave it null. Those older versions
-- upsert only the columns they send, so they never clear a value a newer
-- version stored.
--
-- Once set it is never cleared: null never means "no baseline any more",
-- only "this writer doesn't have one". A writer that does send null anyway
-- keeps the stored value. That covers the household upload, which sends
-- every rule in one batch and so must give every row the same keys, nulls
-- included; re-running it (leave and rejoin) must not wipe another member's
-- baseline. Changing it to a different number still works.
--
-- Checked in supabase/tests/distance_baseline_test.sql.

alter table public.reminder_rules
  add column distance_baseline integer;

create function public.keep_distance_baseline()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.distance_baseline := coalesce(new.distance_baseline, old.distance_baseline);
  return new;
end;
$$;

-- Only ever called by the trigger below, which needs no grant.
revoke execute on function public.keep_distance_baseline() from public, anon, authenticated;

-- Fires before reminder_rules_skip_stale_update (same-event triggers run in
-- name order). Either order is correct: a stale update is skipped whole.
create trigger reminder_rules_keep_distance_baseline
  before update on public.reminder_rules
  for each row execute function public.keep_distance_baseline();
