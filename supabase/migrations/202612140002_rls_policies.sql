-- ============================================================================
-- Vertex-CBS Registration System — Migration 002 (Revised)
-- Granular Role-Based & Branch-Scoped Row Level Security (RLS)
-- Suspended/disabled accounts are blocked from all protected operations.
-- ============================================================================

alter table public.branches enable row level security;
alter table public.profiles enable row level security;
alter table public.role_permissions enable row level security;
alter table public.members enable row level security;
alter table public.kyc_documents enable row level security;

-- Authoritative helper functions (SECURITY DEFINER, active-status enforced)
create or replace function public.current_active_profile()
returns table (role text, branch_id uuid)
language sql
stable
security definer
set search_path = public
as $$
  select p.role, p.branch_id
  from public.profiles p
  where p.id = auth.uid()
    and p.account_status = 'active';
$$;

create or replace function public.has_permission(perm text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.current_active_profile() cp
    join public.role_permissions rp on rp.role = cp.role
    where rp.permission = perm
  );
$$;

create or replace function public.is_super_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.current_active_profile() where role = 'super_admin'
  );
$$;

-- 1. BRANCHES
create policy "branches_select_active_users"
  on public.branches for select
  to authenticated
  using (
    exists (select 1 from public.current_active_profile())
    and (is_active = true or public.is_super_admin())
  );

create policy "branches_admin_write"
  on public.branches for all
  to authenticated
  using (public.is_super_admin())
  with check (public.is_super_admin());

-- 2. ROLE PERMISSIONS (Read-only for active authenticated users)
create policy "role_permissions_select_active"
  on public.role_permissions for select
  to authenticated
  using (exists (select 1 from public.current_active_profile()));

-- 3. PROFILES
create policy "profiles_select_scoped"
  on public.profiles for select
  to authenticated
  using (
    id = auth.uid()
    or public.is_super_admin()
    or (
      exists (select 1 from public.current_active_profile() cp where cp.role = 'branch_manager' and cp.branch_id = profiles.branch_id)
    )
  );

-- Users can update only their own name/phone; protected columns enforced by trigger below
create policy "profiles_update_own_safe"
  on public.profiles for update
  to authenticated
  using (id = auth.uid() and account_status = 'active')
  with check (id = auth.uid());

-- Trigger: prevent non-super_admin from changing role, branch_id, or account_status (avoids RLS recursion)
create or replace function public.protect_profile_columns()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_super_admin() then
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

drop trigger if exists trg_protect_profile_columns on public.profiles;
create trigger trg_protect_profile_columns
  before update on public.profiles
  for each row execute function public.protect_profile_columns();

-- Trigger: every public Auth signup creates a 'customer' profile only
create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, role, full_name, phone, account_status)
  values (
    new.id,
    'customer',
    coalesce(nullif(trim(new.raw_user_meta_data->>'full_name'), ''), split_part(coalesce(new.email, 'Member'), '@', 1)),
    new.phone,
    'active'
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists trg_on_auth_user_created on auth.users;
create trigger trg_on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_auth_user();

-- Only super_admin can insert or manage staff profiles/roles/statuses
create policy "profiles_super_admin_manage"
  on public.profiles for all
  to authenticated
  using (public.is_super_admin())
  with check (public.is_super_admin());

-- 4. MEMBERS (Branch-scoped for Staff Officer & Branch Manager; Own for Customer)
create policy "members_select_scoped"
  on public.members for select
  to authenticated
  using (
    (user_id = auth.uid() and exists (select 1 from public.current_active_profile()))
    or public.is_super_admin()
    or (
      public.has_permission('members.view_branch')
      and branch_id = (select branch_id from public.current_active_profile())
    )
  );

create policy "members_insert_scoped"
  on public.members for insert
  to authenticated
  with check (
    (
      user_id = auth.uid()
      and kyc_status = 'pending'
      and verified_by is null
      and exists (select 1 from public.current_active_profile())
    )
    or (
      public.has_permission('members.create_branch')
      and branch_id = (select branch_id from public.current_active_profile())
      and kyc_status = 'pending'
    )
    or public.is_super_admin()
  );

create policy "members_update_scoped"
  on public.members for update
  to authenticated
  using (
    public.is_super_admin()
    or (
      public.has_permission('members.update_branch')
      and branch_id = (select branch_id from public.current_active_profile())
    )
  )
  with check (
    public.is_super_admin()
    or (
      public.has_permission('members.update_branch')
      and branch_id = (select branch_id from public.current_active_profile())
    )
  );

-- 5. KYC DOCUMENTS
create policy "kyc_docs_select_scoped"
  on public.kyc_documents for select
  to authenticated
  using (
    exists (
      select 1 from public.members m
      where m.id = member_id
        and (
          (m.user_id = auth.uid() and exists (select 1 from public.current_active_profile()))
          or public.is_super_admin()
          or (public.has_permission('members.view_branch') and m.branch_id = (select branch_id from public.current_active_profile()))
        )
    )
  );

create policy "kyc_docs_insert_scoped"
  on public.kyc_documents for insert
  to authenticated
  with check (
    exists (
      select 1 from public.members m
      where m.id = member_id
        and (
          (status = 'pending' and m.user_id = auth.uid() and exists (select 1 from public.current_active_profile()))
          or (public.has_permission('members.create_branch') and m.branch_id = (select branch_id from public.current_active_profile()))
          or public.is_super_admin()
        )
    )
  );

create policy "kyc_docs_update_scoped"
  on public.kyc_documents for update
  to authenticated
  using (
    public.is_super_admin()
    or exists (
      select 1 from public.members m
      where m.id = member_id
        and public.has_permission('kyc.verify_branch')
        and m.branch_id = (select branch_id from public.current_active_profile())
    )
  );

-- Restrict EXECUTE on SECURITY DEFINER functions
revoke all on function public.current_active_profile() from public, anon;
revoke all on function public.has_permission(text) from public, anon;
revoke all on function public.is_super_admin() from public, anon;
grant execute on function public.current_active_profile() to authenticated;
grant execute on function public.has_permission(text) to authenticated;
grant execute on function public.is_super_admin() to authenticated;

revoke all on function public.protect_profile_columns() from public, anon, authenticated;
revoke all on function public.handle_new_auth_user() from public, anon, authenticated;
