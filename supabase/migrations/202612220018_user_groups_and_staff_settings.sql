-- User groups: a named set of permissions and limits that a Super Admin can give to staff.
-- When a staff member is in a group, the group's permissions replace the ones from their role.
-- Idempotent: safe to re-run.
create table if not exists public.permission_catalog (
  permission text primary key,
  module text not null,
  label text not null,
  sort integer not null default 0
);
insert into public.permission_catalog (permission, module, label, sort) values
  ('members.view_branch',   'Registration', 'View members, accounts, shares, loans and transactions of the branch', 10),
  ('members.create_branch', 'Registration', 'Register members, open accounts and request shares', 11),
  ('members.update_branch', 'Registration', 'Edit member details', 12),
  ('kyc.verify_branch',     'Registration', 'Verify KYC (never for members they registered)', 13),
  ('finance.deposit',       'Payments', 'Record deposits', 20),
  ('finance.withdrawal',    'Payments', 'Request withdrawals', 21),
  ('finance.transfer',      'Payments', 'Transfer between accounts', 22),
  ('finance.fee',           'Payments', 'Charge fees', 23),
  ('branch.approve',        'Approvals', 'Authorize withdrawals, shares and account status', 30),
  ('loans.process_branch',  'Loan', 'Create loan applications and record repayments', 40),
  ('finance.disburse_loan', 'Loan', 'Disburse approved loans', 41),
  ('branch.reports',        'Reports', 'View branch reports', 50),
  ('audit.read_only',       'Auditing', 'View the audit log of the branch', 60),
  ('calendar.manage',       'Admin', 'Create and edit calendar rules', 70),
  ('calendar.verify',       'Admin', 'Verify and activate calendar rules made by someone else', 71),
  ('calendar.decide',       'Admin', 'Decide whether their branch opens on a holiday', 72),
  ('messages.send',         'Messages', 'Send staff notices and customer messages for the branch', 80)
on conflict (permission) do update set module = excluded.module, label = excluded.label, sort = excluded.sort;

insert into public.role_permissions (role, permission) values
  ('branch_manager', 'calendar.decide'),
  ('branch_manager', 'messages.send'),
  ('branch_manager', 'audit.read_only'),
  ('branch_admin', 'calendar.manage')
on conflict do nothing;

create table if not exists public.user_groups (
  id uuid primary key default gen_random_uuid(),
  name text not null unique check (btrim(name) <> ''),
  code text not null unique check (btrim(code) <> ''),
  description text,
  status text not null default 'Active' check (status in ('Active', 'Inactive')),
  multiple_devices boolean not null default true,
  multiple_users boolean not null default true,
  tx_approval_limit numeric(14,2) check (tx_approval_limit > 0),
  loan_approval_limit numeric(14,2) check (loan_approval_limit > 0),
  allowed_from time,
  allowed_to time,
  idle_minutes integer check (idle_minutes between 1 and 480),
  updated_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((allowed_from is null) = (allowed_to is null))
);

create table if not exists public.user_group_permissions (
  group_id uuid not null references public.user_groups(id) on delete cascade,
  permission text not null references public.permission_catalog(permission) on delete cascade,
  primary key (group_id, permission)
);

create table if not exists public.staff_settings (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  login text unique,
  group_id uuid references public.user_groups(id) on delete restrict,
  member_id uuid references public.members(id) on delete set null,
  must_change_password boolean not null default false,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);
create index if not exists idx_staff_settings_group on public.staff_settings(group_id);

alter table public.permission_catalog enable row level security;
alter table public.user_groups enable row level security;
alter table public.user_group_permissions enable row level security;
alter table public.staff_settings enable row level security;
revoke all on public.permission_catalog, public.user_groups, public.user_group_permissions, public.staff_settings from anon, authenticated;
grant select on public.permission_catalog, public.user_groups, public.user_group_permissions, public.staff_settings to authenticated;
grant select, insert, update, delete on public.permission_catalog, public.user_groups, public.user_group_permissions, public.staff_settings to service_role;

drop policy if exists permission_catalog_select on public.permission_catalog;
create policy permission_catalog_select on public.permission_catalog for select to authenticated using (true);
drop policy if exists user_groups_select on public.user_groups;
create policy user_groups_select on public.user_groups for select to authenticated
  using (public.is_super_admin() or public.has_permission('messages.send'));
drop policy if exists user_group_permissions_select on public.user_group_permissions;
create policy user_group_permissions_select on public.user_group_permissions for select to authenticated using (public.is_super_admin());
drop policy if exists staff_settings_select on public.staff_settings;
create policy staff_settings_select on public.staff_settings for select to authenticated
  using (user_id = auth.uid() or public.is_super_admin());

create or replace function public.admin_save_group(p_id uuid, p_data jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can manage user groups' using errcode = '42501'; end if;
  if coalesce(btrim(p_data->>'name'), '') = '' or coalesce(btrim(p_data->>'code'), '') = '' then
    raise exception 'Group name and code are required' using errcode = '22023';
  end if;
  if p_id is null then
    insert into public.user_groups(name, code) values (btrim(p_data->>'name'), btrim(p_data->>'code')) returning id into v_id;
  else
    v_id := p_id;
  end if;
  if (p_data->>'multiple_users')::boolean is false
     and (select count(*) from public.staff_settings where group_id = v_id) > 1 then
    raise exception 'This group already has more than one user' using errcode = '22023';
  end if;
  update public.user_groups set
    name = btrim(p_data->>'name'), code = btrim(p_data->>'code'),
    description = nullif(btrim(coalesce(p_data->>'description', '')), ''),
    multiple_devices = coalesce((p_data->>'multiple_devices')::boolean, true),
    multiple_users = coalesce((p_data->>'multiple_users')::boolean, true),
    tx_approval_limit = nullif(p_data->>'tx_approval_limit', '')::numeric,
    loan_approval_limit = nullif(p_data->>'loan_approval_limit', '')::numeric,
    allowed_from = nullif(p_data->>'allowed_from', '')::time,
    allowed_to = nullif(p_data->>'allowed_to', '')::time,
    idle_minutes = nullif(p_data->>'idle_minutes', '')::integer,
    updated_by = auth.uid(), updated_at = now()
  where id = v_id;
  if not found then raise exception 'Group not found'; end if;
  return v_id;
end; $$;

create or replace function public.admin_set_group_status(p_id uuid, p_status text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can manage user groups' using errcode = '42501'; end if;
  update public.user_groups set status = p_status, updated_by = auth.uid(), updated_at = now() where id = p_id;
  if not found then raise exception 'Group not found'; end if;
end; $$;

create or replace function public.admin_set_group_permissions(p_id uuid, p_permissions text[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can manage user groups' using errcode = '42501'; end if;
  if not exists (select 1 from public.user_groups where id = p_id) then raise exception 'Group not found'; end if;
  delete from public.user_group_permissions where group_id = p_id and not (permission = any(coalesce(p_permissions, '{}')));
  insert into public.user_group_permissions(group_id, permission)
    select p_id, x from unnest(coalesce(p_permissions, '{}')) x on conflict do nothing;
end; $$;

create or replace function public.admin_save_staff_settings(
  p_user_id uuid, p_login text, p_group_id uuid, p_member_id uuid, p_must_change boolean default null)
returns void language plpgsql security definer set search_path = public as $$
declare g public.user_groups%rowtype; v_role text;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can manage staff' using errcode = '42501'; end if;
  select role into v_role from public.profiles where id = p_user_id;
  if v_role is null or v_role in ('customer', 'super_admin') then
    raise exception 'Only staff accounts can be put in a group' using errcode = '22023';
  end if;
  if p_group_id is not null then
    select * into g from public.user_groups where id = p_group_id for update;
    if not found or g.status <> 'Active' then raise exception 'Choose an active user group' using errcode = '22023'; end if;
    if not g.multiple_users and exists (select 1 from public.staff_settings where group_id = p_group_id and user_id <> p_user_id) then
      raise exception 'Group % allows only one user', g.name using errcode = '22023';
    end if;
  end if;
  insert into public.staff_settings(user_id, login, group_id, member_id, must_change_password, updated_by)
  values (p_user_id, nullif(lower(btrim(coalesce(p_login, ''))), ''), p_group_id, p_member_id, coalesce(p_must_change, false), auth.uid())
  on conflict (user_id) do update set
    login = coalesce(excluded.login, staff_settings.login), group_id = excluded.group_id, member_id = excluded.member_id,
    must_change_password = coalesce(p_must_change, staff_settings.must_change_password),
    updated_by = auth.uid(), updated_at = now();
end; $$;

create or replace function public.password_changed()
returns void language sql security definer set search_path = public as $$
  update public.staff_settings set must_change_password = false, updated_by = auth.uid(), updated_at = now() where user_id = auth.uid();
$$;

-- Approval limit order: personal limit, then group limit, then the institution's threshold.
create or replace function public.assert_within_approval_limit(p_kind text, p_amount numeric)
returns void language plpgsql stable security definer set search_path = public as $$
declare v_limit numeric(14,2);
begin
  if auth.uid() is null or public.is_super_admin() then return; end if;
  select nullif(case when p_kind = 'loan' then loan_approval_limit else tx_approval_limit end, 0)
    into v_limit from public.employee_limits where user_id = auth.uid();
  if v_limit is null then
    select case when p_kind = 'loan' then g.loan_approval_limit else g.tx_approval_limit end into v_limit
    from public.staff_settings s join public.user_groups g on g.id = s.group_id where s.user_id = auth.uid();
  end if;
  if v_limit is null then
    select threshold_amount into v_limit from public.approval_policies where policy_key = 'default_high_value';
    v_limit := coalesce(v_limit, 50000);
  end if;
  if p_amount > v_limit then
    raise exception 'ETB % is above your approval limit of ETB %', p_amount, v_limit using errcode = '42501';
  end if;
end; $$;

revoke execute on function public.admin_save_group(uuid, jsonb), public.admin_set_group_status(uuid, text),
  public.admin_set_group_permissions(uuid, text[]), public.admin_save_staff_settings(uuid, text, uuid, uuid, boolean),
  public.password_changed() from public, anon;
grant execute on function public.admin_save_group(uuid, jsonb), public.admin_set_group_status(uuid, text),
  public.admin_set_group_permissions(uuid, text[]), public.admin_save_staff_settings(uuid, text, uuid, uuid, boolean),
  public.password_changed() to authenticated;
