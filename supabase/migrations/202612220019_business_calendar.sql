-- Business calendar: holidays and closures. A rule has no effect until a second person verifies it
-- (a Super Admin may verify their own). Days are counted in Ethiopian time.
-- Idempotent: safe to re-run.
create table if not exists public.calendar_rules (
  id uuid primary key default gen_random_uuid(),
  name text not null check (btrim(name) <> ''),
  pattern text not null check (pattern in ('once', 'weekly', 'yearly')),
  start_date date not null,
  end_date date not null,
  repeat_until date,
  event_type text not null default 'Public holiday'
    check (event_type in ('Public holiday', 'Weekly closure', 'Maintenance', 'Staff event', 'Other')),
  note text,
  branch_ids uuid[],            -- null means all branches
  operating_state text not null default 'closed' check (operating_state in ('open', 'closed', 'manager_decision')),
  access_mode text not null default 'normal' check (access_mode in ('normal', 'suspend', 'reports_only', 'custom')),
  allowed_permissions text[] not null default '{}',
  status text not null default 'Pending' check (status in ('Pending', 'Active', 'Inactive')),
  created_by uuid references public.profiles(id) on delete set null,
  verified_by uuid references public.profiles(id) on delete set null,
  updated_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_date >= start_date),
  check (pattern <> 'weekly' or end_date - start_date < 7),
  check (pattern <> 'yearly' or end_date - start_date < 60)
);
create table if not exists public.calendar_decisions (
  id uuid primary key default gen_random_uuid(),
  rule_id uuid not null references public.calendar_rules(id) on delete cascade,
  branch_id uuid not null,
  work_date date not null,
  decision text not null check (decision in ('open', 'closed')),
  note text,
  updated_by uuid,
  updated_at timestamptz not null default now(),
  unique (rule_id, branch_id, work_date)
);

alter table public.calendar_rules enable row level security;
alter table public.calendar_decisions enable row level security;
revoke all on public.calendar_rules, public.calendar_decisions from anon, authenticated;
grant select on public.calendar_rules, public.calendar_decisions to authenticated;
grant select, insert, update, delete on public.calendar_rules, public.calendar_decisions to service_role;
drop policy if exists calendar_rules_select on public.calendar_rules;
create policy calendar_rules_select on public.calendar_rules for select to authenticated
  using (exists (select 1 from public.current_active_profile() cp where cp.role <> 'customer'));
drop policy if exists calendar_decisions_select on public.calendar_decisions;
create policy calendar_decisions_select on public.calendar_decisions for select to authenticated
  using (public.is_super_admin() or branch_id = (select branch_id from public.current_active_profile()));

create or replace function public.business_today()
returns date language sql stable set search_path = public as $$
  select (now() at time zone 'Africa/Addis_Ababa')::date;
$$;

create or replace function public.calendar_rule_occurs(r public.calendar_rules, d date)
returns boolean language plpgsql immutable set search_path = public as $$
declare n integer; s date;
begin
  if d < r.start_date or (r.repeat_until is not null and d > r.repeat_until and r.pattern <> 'once') then return false; end if;
  if r.pattern = 'once' then return d <= r.end_date; end if;
  if r.pattern = 'weekly' then return (d - r.start_date) % 7 <= (r.end_date - r.start_date); end if;
  n := extract(year from d)::int - extract(year from r.start_date)::int;
  for i in greatest(n - 1, 0)..n loop
    s := (r.start_date + make_interval(years => i))::date;
    if d between s and s + (r.end_date - r.start_date) then return true; end if;
  end loop;
  return false;
end; $$;

-- The permission a person has from their group or roles, ignoring today's calendar.
create or replace function public.staff_base_permission(p_uid uuid, p_perm text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare v_group uuid; v_role text;
begin
  select role into v_role from public.profiles where id = p_uid and account_status = 'active';
  if v_role is null then return false; end if;
  if v_role <> 'super_admin' then
    select group_id into v_group from public.staff_settings where user_id = p_uid;
    if v_group is not null then
      return exists (select 1 from public.user_group_permissions gp join public.user_groups g on g.id = gp.group_id
                     where gp.group_id = v_group and gp.permission = p_perm and g.status = 'Active');
    end if;
  end if;
  return exists (select 1 from public.role_permissions where role = v_role and permission = p_perm)
      or exists (select 1 from public.employee_roles er join public.role_permissions rp on rp.role = er.role
                 where er.user_id = p_uid and rp.permission = p_perm);
end; $$;

create or replace function public.save_calendar_rule(p_id uuid, p_data jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := p_id; v_branches uuid[]; v_own uuid; v_perms text[];
begin
  if not (public.is_super_admin() or public.has_permission('calendar.manage')) then
    raise exception 'You do not have permission to manage the calendar' using errcode = '42501';
  end if;
  if jsonb_typeof(p_data->'branch_ids') = 'array' then
    select array_agg(x::uuid) into v_branches from jsonb_array_elements_text(p_data->'branch_ids') x;
    if v_branches is null then raise exception 'Select at least one branch' using errcode = '22023'; end if;
  end if;
  if not public.is_super_admin() then
    select branch_id into v_own from public.current_active_profile();
    if v_branches is distinct from array[v_own] then
      raise exception 'You can only create rules for your own branch' using errcode = '42501';
    end if;
    if p_id is not null and not exists (select 1 from public.calendar_rules where id = p_id and branch_ids = array[v_own]) then
      raise exception 'You can only edit rules of your own branch' using errcode = '42501';
    end if;
  end if;
  if jsonb_typeof(p_data->'allowed_permissions') = 'array' then
    select array_agg(x) into v_perms from jsonb_array_elements_text(p_data->'allowed_permissions') x;
  end if;
  if p_id is null then
    insert into public.calendar_rules(name, pattern, start_date, end_date, created_by)
    values (btrim(p_data->>'name'), p_data->>'pattern', (p_data->>'start_date')::date, (p_data->>'end_date')::date, auth.uid())
    returning id into v_id;
  end if;
  -- Any edit goes back to Pending, so a verified rule cannot be changed without a new check.
  update public.calendar_rules set
    name = btrim(p_data->>'name'), pattern = p_data->>'pattern',
    start_date = (p_data->>'start_date')::date, end_date = (p_data->>'end_date')::date,
    repeat_until = nullif(p_data->>'repeat_until', '')::date,
    event_type = coalesce(p_data->>'event_type', 'Public holiday'),
    note = nullif(btrim(coalesce(p_data->>'note', '')), ''), branch_ids = v_branches,
    operating_state = coalesce(p_data->>'operating_state', 'closed'),
    access_mode = coalesce(p_data->>'access_mode', 'normal'),
    allowed_permissions = coalesce(v_perms, '{}'),
    status = 'Pending', verified_by = null, created_by = auth.uid(), updated_by = auth.uid(), updated_at = now()
  where id = v_id;
  if not found then raise exception 'Calendar rule not found'; end if;
  return v_id;
end; $$;

create or replace function public.set_calendar_rule_status(p_id uuid, p_status text)
returns void language plpgsql security definer set search_path = public as $$
declare r public.calendar_rules%rowtype; v_own uuid;
begin
  if not (public.is_super_admin() or public.has_permission('calendar.verify')) then
    raise exception 'You do not have permission to verify calendar rules' using errcode = '42501';
  end if;
  if p_status not in ('Active', 'Inactive') then raise exception 'Invalid status' using errcode = '22023'; end if;
  select * into r from public.calendar_rules where id = p_id for update;
  if not found then raise exception 'Calendar rule not found'; end if;
  if not public.is_super_admin() then
    select branch_id into v_own from public.current_active_profile();
    if r.branch_ids is distinct from array[v_own] then
      raise exception 'Only a Super Admin can change rules for other branches' using errcode = '42501';
    end if;
    if p_status = 'Active' and r.created_by = auth.uid() then
      raise exception 'Another person must verify a rule you created' using errcode = '42501';
    end if;
  end if;
  update public.calendar_rules set status = p_status, updated_by = auth.uid(), updated_at = now(),
    verified_by = case when p_status = 'Active' then auth.uid() else verified_by end where id = p_id;
end; $$;

-- Works even while the calendar has suspended the branch, otherwise nobody could open it.
create or replace function public.decide_branch_opening(p_rule_id uuid, p_branch_id uuid, p_date date, p_decision text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare r public.calendar_rules%rowtype; v_branch uuid; v_role text;
begin
  select role, branch_id into v_role, v_branch from public.profiles where id = auth.uid() and account_status = 'active';
  if v_role is null or not (v_role = 'super_admin'
     or (public.staff_base_permission(auth.uid(), 'calendar.decide') and v_branch = p_branch_id)) then
    raise exception 'You cannot decide the opening of this branch' using errcode = '42501';
  end if;
  select * into r from public.calendar_rules where id = p_rule_id;
  if not found or r.status <> 'Active' or r.operating_state <> 'manager_decision'
     or not public.calendar_rule_occurs(r, p_date) or (r.branch_ids is not null and not (p_branch_id = any(r.branch_ids))) then
    raise exception 'This rule does not need a decision for that branch and date' using errcode = '22023';
  end if;
  if p_date < public.business_today() then raise exception 'Past dates cannot be changed' using errcode = '22023'; end if;
  insert into public.calendar_decisions(rule_id, branch_id, work_date, decision, note, updated_by)
  values (p_rule_id, p_branch_id, p_date, p_decision, p_note, auth.uid())
  on conflict (rule_id, branch_id, work_date) do update
    set decision = excluded.decision, note = excluded.note, updated_by = excluded.updated_by, updated_at = now();
end; $$;

revoke execute on function public.staff_base_permission(uuid, text) from public, anon, authenticated;
revoke execute on function public.save_calendar_rule(uuid, jsonb), public.set_calendar_rule_status(uuid, text),
  public.decide_branch_opening(uuid, uuid, date, text, text) from public, anon;
grant execute on function public.save_calendar_rule(uuid, jsonb), public.set_calendar_rule_status(uuid, text),
  public.decide_branch_opening(uuid, uuid, date, text, text) to authenticated;
