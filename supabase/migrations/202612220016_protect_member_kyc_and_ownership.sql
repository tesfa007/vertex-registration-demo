-- Members: record who registered each member, stop officers verifying KYC on their own
-- registrations, and stop staff changing which login owns a member record.
-- Super Admin is exempt from the "own registration" rule (same as review_share).
-- Idempotent: safe to re-run.
alter table public.members
  add column if not exists registered_by uuid references public.profiles(id) on delete set null;

create or replace function public.protect_member_columns()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_super boolean;
begin
  -- Server-side work (migrations, SQL editor, service_role) has no signed-in user.
  if auth.uid() is null then
    return new;
  end if;
  v_super := public.is_super_admin();

  if tg_op = 'INSERT' then
    new.registered_by := auth.uid();
    if not v_super and new.user_id is not null and new.user_id <> auth.uid() then
      raise exception 'A member record cannot be linked to another person''s login' using errcode = '42501';
    end if;
    return new;
  end if;

  if new.registered_by is distinct from old.registered_by then
    raise exception 'The registering officer cannot be changed' using errcode = '42501';
  end if;
  if not v_super and (new.user_id is distinct from old.user_id
                      or new.member_number is distinct from old.member_number) then
    raise exception 'Only a Super Admin can change the login or member number of a member' using errcode = '42501';
  end if;

  if new.kyc_status is distinct from old.kyc_status then
    if not v_super then
      if not public.has_permission('kyc.verify_branch') then
        raise exception 'You do not have permission to change KYC status' using errcode = '42501';
      end if;
      if old.registered_by = auth.uid() or old.user_id = auth.uid() then
        raise exception 'You registered this member, so another officer must verify the KYC' using errcode = '42501';
      end if;
    end if;
    -- The server records who decided and when; values sent by the browser are ignored.
    new.verified_by := auth.uid();
    new.verified_at := now();
  else
    new.verified_by := old.verified_by;
    new.verified_at := old.verified_at;
  end if;
  return new;
end;
$$;

revoke execute on function public.protect_member_columns() from public, anon, authenticated;

drop trigger if exists trg_protect_member_columns on public.members;
create trigger trg_protect_member_columns
  before insert or update on public.members
  for each row execute function public.protect_member_columns();
