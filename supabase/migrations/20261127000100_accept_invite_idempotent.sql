-- Makes redeeming an invite idempotent for the user who already redeemed it.
--
-- The client treats a request that never got an answer as "offline" and lets
-- the user try again. If the first request had in fact committed (the
-- response was lost, e.g. a timeout after the server finished), the retry
-- used to fail with "Invite already used" — telling someone who is already a
-- member that their code is spent. Now the same caller gets the household id
-- back, as if the first answer had arrived.
--
-- Only while they are still a member: someone who has since left (or was
-- removed) must not be able to walk back in on an old code. Anyone else still
-- gets "already used", so the code stays single-use.
--
-- Everything else is unchanged from 20260813000100_sharing_layer.sql.

create or replace function public.accept_household_invite(invite_code text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  invite public.household_invites;
  caller uuid := (select auth.uid());
begin
  if caller is null then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  -- Locked so two simultaneous redemptions of a single-use code cannot both
  -- see it as unaccepted.
  select * into invite
  from public.household_invites
  where code = invite_code
  for update;

  if not found then
    raise exception 'Invite not found' using errcode = 'P0002';
  end if;

  if invite.accepted_at is not null then
    -- A retry by the user who redeemed it, still a member: answer again.
    -- Checked before expiry, since the code may have expired since then.
    if invite.accepted_by = caller and exists (
      select 1
      from public.household_members m
      where m.household_id = invite.household_id
        and m.user_id = caller
    ) then
      return invite.household_id;
    end if;

    raise exception 'Invite already used' using errcode = '23505';
  end if;

  if invite.expires_at <= now() then
    raise exception 'Invite expired' using errcode = '22023';
  end if;

  insert into public.household_members (household_id, user_id, role)
  values (invite.household_id, caller, 'member')
  on conflict (household_id, user_id) do nothing;

  update public.household_invites
  set accepted_by = caller,
      accepted_at = now()
  where id = invite.id;

  return invite.household_id;
end;
$$;

-- create or replace keeps existing grants; restated so this file alone says
-- who may call it.
revoke execute on function public.accept_household_invite(text) from public, anon;
grant execute on function public.accept_household_invite(text) to authenticated;
