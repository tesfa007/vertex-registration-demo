-- Device access, and one gate that every existing access rule goes through: group switched off,
-- working hours, device approval and today's calendar. Super Admin and customers are never blocked here.
-- The browser sends its device id inside the x-client-info header; only a hash of it is stored.
-- Idempotent: safe to re-run.
create table if not exists public.org_settings (
  id boolean primary key default true check (id),
  device_approval boolean not null default false,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);
insert into public.org_settings(id) values (true) on conflict do nothing;

create table if not exists public.staff_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  device_hash text not null,
  device_hint text not null,
  label text,
  status text not null default 'Pending' check (status in ('Pending', 'Approved', 'Blocked')),
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  updated_by uuid references public.profiles(id) on delete set null,
  unique (user_id, device_hash)
);
create table if not exists public.login_events (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  user_name text,
  branch_id uuid,
  event text not null check (event in ('Signed in', 'Signed out', 'Blocked')),
  detail text,
  device_hint text,
  label text,
  at timestamptz not null default now()
);
create index if not exists idx_login_events_at on public.login_events(at desc);
create index if not exists idx_login_events_user on public.login_events(user_id, at desc);

alter table public.org_settings enable row level security;
alter table public.staff_devices enable row level security;
alter table public.login_events enable row level security;
revoke all on public.org_settings, public.staff_devices, public.login_events from anon, authenticated;
grant select on public.org_settings, public.login_events to authenticated;
grant select (id, user_id, device_hint, label, status, first_seen, last_seen, updated_by) on public.staff_devices to authenticated;
grant select, insert, update, delete on public.org_settings, public.staff_devices to service_role;
grant select on public.login_events to service_role;

create or replace function public.request_device_hash()
returns text language plpgsql stable set search_path = public as $$
declare v text;
begin
  v := substring((nullif(current_setting('request.headers', true), '')::json->>'x-client-info')
       from 'device=([0-9a-fA-F-]{36})');
  return case when v is null then null else encode(sha256(convert_to(lower(v), 'UTF8')), 'hex') end;
exception when others then
  return null;
end; $$;

-- mode: normal, custom, reports_only or blocked. "allowed" is only used by custom.
create or replace function public.staff_access_state(p_uid uuid)
returns table (mode text, allowed text[], reason text)
language plpgsql stable security definer set search_path = public as $$
declare p record; g public.user_groups%rowtype; r public.calendar_rules%rowtype;
  v_hash text; v_need boolean; v_status text; v_now time; v_today date;
begin
  mode := 'normal'; allowed := null; reason := null;
  select role, branch_id, account_status into p from public.profiles where id = p_uid;
  if not found or p.account_status <> 'active' then
    mode := 'blocked'; reason := 'Your account is not active'; return next; return;
  end if;
  if p.role in ('super_admin', 'customer') then return next; return; end if;

  select ug.* into g from public.staff_settings s join public.user_groups ug on ug.id = s.group_id where s.user_id = p_uid;
  if g.id is not null then
    if g.status <> 'Active' then
      mode := 'blocked'; reason := 'Your user group is switched off'; return next; return;
    end if;
    if g.allowed_from is not null then
      v_now := (now() at time zone 'Africa/Addis_Ababa')::time;
      if not (case when g.allowed_from <= g.allowed_to then v_now >= g.allowed_from and v_now < g.allowed_to
                   else v_now >= g.allowed_from or v_now < g.allowed_to end) then
        mode := 'blocked';
        reason := format('Your group can work only from %s to %s', to_char(g.allowed_from, 'HH24:MI'), to_char(g.allowed_to, 'HH24:MI'));
        return next; return;
      end if;
    end if;
  end if;

  v_hash := public.request_device_hash();
  select d.status into v_status from public.staff_devices d where d.user_id = p_uid and d.device_hash = v_hash;
  select device_approval into v_need from public.org_settings;
  v_need := coalesce(v_need, false) or (g.id is not null and not g.multiple_devices);
  if v_status = 'Blocked' then
    mode := 'blocked'; reason := 'This device is blocked'; return next; return;
  elsif v_need and v_status is distinct from 'Approved' then
    mode := 'blocked'; reason := 'This device is waiting for approval by an administrator'; return next; return;
  end if;

  v_today := public.business_today();
  for r in select * from public.calendar_rules c
           where c.status = 'Active' and c.operating_state <> 'open' and c.access_mode <> 'normal'
             and c.start_date <= v_today and (c.branch_ids is null or p.branch_id = any(c.branch_ids)) loop
    continue when not public.calendar_rule_occurs(r, v_today);
    continue when r.operating_state = 'manager_decision' and exists (
      select 1 from public.calendar_decisions d where d.rule_id = r.id and d.branch_id = p.branch_id
        and d.work_date = v_today and d.decision = 'open');
    -- When rules overlap, the strictest one wins.
    if r.access_mode = 'suspend' then
      mode := 'blocked'; allowed := null; reason := 'Branch closed today: ' || r.name; return next; return;
    elsif r.access_mode = 'reports_only' then
      mode := 'reports_only'; reason := 'Reports only today: ' || r.name;
    elsif mode <> 'reports_only' then
      allowed := case when mode = 'custom' then array(select unnest(allowed) intersect select unnest(r.allowed_permissions))
                      else r.allowed_permissions end;
      mode := 'custom'; reason := 'Limited access today: ' || r.name;
    end if;
  end loop;
  return next;
end; $$;

create or replace function public.current_active_profile()
returns table (role text, branch_id uuid)
language sql stable security definer set search_path = public as $$
  select p.role, p.branch_id
  from public.profiles p
  where p.id = auth.uid()
    and p.account_status = 'active'
    and (p.role in ('super_admin', 'customer')
         or (select s.mode from public.staff_access_state(p.id) s) <> 'blocked');
$$;

create or replace function public.has_permission(perm text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare s record;
begin
  if not public.staff_base_permission(auth.uid(), perm) then return false; end if;
  select * into s from public.staff_access_state(auth.uid());
  return case s.mode
    when 'normal' then true
    when 'reports_only' then perm in ('members.view_branch', 'branch.reports', 'audit.read_only')
    when 'custom' then perm = any(s.allowed)
    else false end;
end; $$;

-- Approvals also check: the person may work right now, and is not approving something for themselves.
create or replace function public.enforce_approval_limit()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_member uuid; v_amount numeric; v_kind text := 'tx'; s record;
begin
  if tg_table_name = 'transactions' then
    if not (old.status = 'Pending' and new.status = 'Completed') then return new; end if;
    v_member := new.member_id; v_amount := new.amount;
  elsif tg_table_name = 'shares' then
    if not (old.status = 'Pending' and new.status = 'Verified') then return new; end if;
    v_member := old.member_id; v_amount := old.total_amount;
  else
    v_kind := 'loan';
    select member_id, principal into v_member, v_amount from public.loans where id = new.loan_id;
  end if;
  if auth.uid() is null then return new; end if;
  if v_kind = 'loan' then
    -- Committee membership is not a permission, so the calendar and device gate is checked here.
    select * into s from public.staff_access_state(auth.uid());
    if s.mode <> 'normal' then raise exception '%', s.reason using errcode = '42501'; end if;
  end if;
  if exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id = v_member)
     or exists (select 1 from public.members where id = v_member and user_id = auth.uid()) then
    raise exception 'You cannot approve something for your own member account' using errcode = '42501';
  end if;
  -- Read through jsonb: only the votes table has a "vote" column.
  if v_kind = 'tx' or to_jsonb(new)->>'vote' = 'approve' then
    perform public.assert_within_approval_limit(v_kind, v_amount);
  end if;
  return new;
end; $$;

drop policy if exists org_settings_select on public.org_settings;
create policy org_settings_select on public.org_settings for select to authenticated using (public.is_super_admin());
drop policy if exists staff_devices_select on public.staff_devices;
create policy staff_devices_select on public.staff_devices for select to authenticated
  using (user_id = auth.uid() or public.is_super_admin());
drop policy if exists login_events_select on public.login_events;
create policy login_events_select on public.login_events for select to authenticated
  using (user_id = auth.uid() or public.is_super_admin()
         or (public.has_permission('audit.read_only') and branch_id = (select branch_id from public.current_active_profile())));

-- Called by the portal after sign-in and on page load. Returns everything the screens need.
create or replace function public.start_staff_session(p_label text default null, p_new_login boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare p record; s record; g public.user_groups%rowtype; ss public.staff_settings%rowtype;
  v_hash text := public.request_device_hash(); v_hint text; v_auto boolean; v_perms text[]; v_decide jsonb;
begin
  select id, role, branch_id, full_name, account_status into p from public.profiles where id = auth.uid();
  if not found or p.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into ss from public.staff_settings where user_id = p.id;
  select * into g from public.user_groups where id = ss.group_id;
  v_hint := upper(left(v_hash, 8));
  if v_hash is not null and p.account_status = 'active' then
    perform 1 from public.profiles where id = p.id for update;  -- two tabs cannot both claim the first device
    v_auto := p.role = 'super_admin' or (not coalesce((select device_approval from public.org_settings), false)
      and (g.id is null or g.multiple_devices or not exists (
        select 1 from public.staff_devices where user_id = p.id and status = 'Approved' and device_hash <> v_hash)));
    insert into public.staff_devices(user_id, device_hash, device_hint, label, status)
    values (p.id, v_hash, v_hint, left(p_label, 120), case when v_auto then 'Approved' else 'Pending' end)
    on conflict (user_id, device_hash) do update set last_seen = now(), label = excluded.label;
  end if;
  select * into s from public.staff_access_state(p.id);
  if p_new_login then
    insert into public.login_events(user_id, user_name, branch_id, event, detail, device_hint, label)
    values (p.id, p.full_name, p.branch_id, case when s.mode = 'blocked' then 'Blocked' else 'Signed in' end,
            s.reason, v_hint, left(p_label, 120));
  end if;
  select array_agg(c.permission) into v_perms from public.permission_catalog c
    where p.role = 'super_admin' or public.has_permission(c.permission);
  if public.staff_base_permission(p.id, 'calendar.decide') then
    select jsonb_agg(jsonb_build_object('rule_id', r.id, 'name', r.name)) into v_decide from public.calendar_rules r
    where r.status = 'Active' and r.operating_state = 'manager_decision'
      and (r.branch_ids is null or p.branch_id = any(r.branch_ids)) and public.calendar_rule_occurs(r, public.business_today())
      and not exists (select 1 from public.calendar_decisions d where d.rule_id = r.id and d.branch_id = p.branch_id
                      and d.work_date = public.business_today() and d.decision = 'open');
  end if;
  return jsonb_build_object('mode', s.mode, 'reason', s.reason, 'permissions', coalesce(to_jsonb(v_perms), '[]'::jsonb),
    'group', g.name, 'idle_minutes', g.idle_minutes, 'must_change_password', coalesce(ss.must_change_password, false),
    'device', v_hint, 'branch_id', p.branch_id, 'today', public.business_today(), 'decisions', coalesce(v_decide, '[]'::jsonb));
end; $$;

create or replace function public.end_staff_session(p_label text default null)
returns void language sql security definer set search_path = public as $$
  insert into public.login_events(user_id, user_name, branch_id, event, device_hint, label)
  select id, full_name, branch_id, 'Signed out', upper(left(public.request_device_hash(), 8)), left(p_label, 120)
  from public.profiles where id = auth.uid() and role <> 'customer';
$$;

create or replace function public.admin_set_device_status(p_id uuid, p_status text)
returns void language plpgsql security definer set search_path = public as $$
declare d public.staff_devices%rowtype;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can manage devices' using errcode = '42501'; end if;
  if p_status not in ('Approved', 'Blocked') then raise exception 'Invalid status' using errcode = '22023'; end if;
  select * into d from public.staff_devices where id = p_id for update;
  if not found then raise exception 'Device not found'; end if;
  if p_status = 'Approved' and exists (select 1 from public.staff_settings s join public.user_groups g on g.id = s.group_id
      where s.user_id = d.user_id and not g.multiple_devices) then
    update public.staff_devices set status = 'Blocked', updated_by = auth.uid()
      where user_id = d.user_id and id <> p_id and status = 'Approved';
  end if;
  update public.staff_devices set status = p_status, updated_by = auth.uid() where id = p_id;
end; $$;

create or replace function public.admin_set_device_policy(p_required boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can manage devices' using errcode = '42501'; end if;
  update public.org_settings set device_approval = p_required, updated_by = auth.uid(), updated_at = now() where id;
end; $$;

revoke execute on function public.staff_access_state(uuid) from public, anon, authenticated;
revoke execute on function public.start_staff_session(text, boolean), public.end_staff_session(text),
  public.admin_set_device_status(uuid, text), public.admin_set_device_policy(boolean) from public, anon;
grant execute on function public.start_staff_session(text, boolean), public.end_staff_session(text),
  public.admin_set_device_status(uuid, text), public.admin_set_device_policy(boolean) to authenticated;
