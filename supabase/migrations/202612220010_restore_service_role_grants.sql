-- The manage-staff-account Edge Function connects as service_role, which had lost all
-- table privileges (only REFERENCES/TRIGGER/TRUNCATE remained). Restore Supabase's defaults.
grant usage on schema public to service_role;
grant select, insert, update, delete on all tables in schema public to service_role;
grant usage, select on all sequences in schema public to service_role;

-- Server-side (service_role) changes to role/branch/status must not be blocked by the
-- "only an active Super Admin" guard, because there is no auth.uid() in that context.
-- Browser users are still fully guarded.
create or replace function public.protect_profile_columns()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' and not public.is_super_admin() then
    if new.role is distinct from old.role
       or new.branch_id is distinct from old.branch_id
       or new.account_status is distinct from old.account_status then
      raise exception 'Only an active Super Admin can modify role, branch, or account status'
        using errcode = '42501';
    end if;
  end if;
  new.updated_at := now();
  return new;
end;
$$;
