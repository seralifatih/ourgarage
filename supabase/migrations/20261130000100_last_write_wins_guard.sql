-- Last-write-wins, enforced where the writes meet.
--
-- The app resolves conflicts by `updated_at`: the later edit survives. It
-- applies that rule when it pulls, but a push is a plain upsert, so a device
-- holding an older copy could overwrite a newer edit:
--
--   * two members change the same row and the older change arrives last
--     (one of them was offline, or both synced at the same moment);
--   * someone leaves a household, rejoins, and uploads the copy of the garage
--     their phone kept in the meantime.
--
-- An update carrying an older `updated_at` than the stored row is now skipped.
-- Skipped, not rejected: the pushing device treats an error as "try again
-- later", and this row would never get through. It picks up the newer version
-- on its next pull instead.
--
-- Equal timestamps pass. Retrying an upload must stay harmless, and
-- server-side bookkeeping (`created_by` set to null when a profile is
-- deleted) leaves `updated_at` alone.
--
-- Not solved here: `updated_at` is the editing device's clock. A phone set to
-- the future wins until real time catches up, as it already did on pull.
--
-- Deletes are tombstones (`deleted_at` on an ordinary update), so they follow
-- the same rule. Hard deletes are untouched.

create function public.skip_stale_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.updated_at < old.updated_at then
    return null;
  end if;
  return new;
end;
$$;

-- Only ever called by the triggers below, which need no grant.
revoke execute on function public.skip_stale_update() from public, anon, authenticated;

create trigger vehicles_skip_stale_update
  before update on public.vehicles
  for each row execute function public.skip_stale_update();

create trigger service_records_skip_stale_update
  before update on public.service_records
  for each row execute function public.skip_stale_update();

create trigger reminder_rules_skip_stale_update
  before update on public.reminder_rules
  for each row execute function public.skip_stale_update();
