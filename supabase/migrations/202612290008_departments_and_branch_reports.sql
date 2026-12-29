-- Departments, and the daily report of a branch or a department.
-- A Super Admin creates departments and chooses the leader and the staff. Every day the approved reports of the staff are added up
-- to one report for each branch and each department. Its leader sends it, and the General Manager or a Super Admin approves it.

create table if not exists public.departments (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 2 and 60),
  -- Null: staff of all branches.
  branch_id uuid references public.branches(id) on delete restrict,
  leader_id uuid references public.profiles(id) on delete set null,
  status text not null default 'Active' check (status in ('Active', 'Inactive')),
  updated_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists departments_name on public.departments(lower(btrim(name)), coalesce(branch_id, '00000000-0000-0000-0000-000000000000'));
-- A person is in one department, so nobody is counted twice.
create table if not exists public.department_staff (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  department_id uuid not null references public.departments(id) on delete cascade
);
create index if not exists department_staff_department on public.department_staff(department_id);
-- The department on that day. Later changes of the staff do not change old reports.
alter table public.daily_reports add column if not exists department_id uuid references public.departments(id) on delete set null;
create index if not exists daily_reports_department on public.daily_reports(department_id, day) where department_id is not null;

create table if not exists public.unit_reports (
  id uuid primary key default gen_random_uuid(),
  day date not null,
  kind text not null check (kind in ('branch', 'department')),
  department_id uuid references public.departments(id) on delete restrict,
  branch_id uuid references public.branches(id) on delete restrict,
  name text not null,
  figures jsonb not null default '[]',
  -- How many daily reports are in the figures, and how many there were.
  counted integer not null default 0,
  people integer not null default 0,
  note text check (length(note) <= 1000),
  status text not null default 'Draft' check (status in ('Draft', 'Submitted', 'Approved', 'Returned')),
  made_at timestamptz not null default now(),
  submitted_by uuid references public.profiles(id) on delete set null,
  submitted_at timestamptz,
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text check (length(review_note) <= 300),
  check (case kind when 'branch' then branch_id is not null and department_id is null else department_id is not null end)
);
create unique index if not exists unit_reports_once on public.unit_reports(day, kind, (coalesce(department_id, branch_id)));
create index if not exists unit_reports_open on public.unit_reports(status) where status <> 'Approved';

alter table public.departments enable row level security;
alter table public.department_staff enable row level security;
alter table public.unit_reports enable row level security;
revoke all on public.departments, public.department_staff, public.unit_reports from public, anon, authenticated;
grant all on public.departments, public.department_staff, public.unit_reports to service_role;
drop trigger if exists trg_audit on public.departments;
create trigger trg_audit after insert or update on public.departments for each row execute function public.write_audit_log('Department');
drop trigger if exists trg_audit on public.unit_reports;
create trigger trg_audit after update of status on public.unit_reports for each row execute function public.write_audit_log('Daily report');

-- A first list to start with. A Super Admin renames, adds and switches off. Without a leader a department sends no report.
do $$
begin
  if exists (select 1 from public.departments) then return; end if;
  insert into public.departments(name) values ('Finance'), ('Loans and Credit'), ('Customer Service'), ('Internal Audit'), ('Human Resources'), ('IT and Systems');
  insert into public.department_staff(user_id, department_id) select p.id, d.id from public.profiles p join public.departments d on d.name = case p.role
    when 'finance_officer' then 'Finance' when 'loan_officer' then 'Loans and Credit' when 'customer_service_officer' then 'Customer Service' when 'auditor' then 'Internal Audit' end on conflict do nothing;
end $$;

/* ---------- who leads, who checks ---------- */

create or replace function public.active_staff(p_user uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where id = p_user and account_status = 'active' and role not in ('customer', 'super_admin'));
$$;
create or replace function public.leads_department(p_department uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.departments d where d.id = p_department and d.status = 'Active' and d.leader_id = auth.uid());
$$;
create or replace function public.unit_leaders(u public.unit_reports) returns uuid[] language sql stable security definer set search_path = public as $$
  select case u.kind when 'department' then array(select leader_id from public.departments where id = u.department_id and status = 'Active' and public.active_staff(leader_id))
    else array(select unnest(public.staff_who_can('branch.approve', u.branch_id)) except select unnest(public.super_admins())) end;
$$;
-- The leader sends the report. A Super Admin can do it when there is no leader, or while the Super Admin works alone.
create or replace function public.may_send_unit(u public.unit_reports) returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() = any(public.unit_leaders(u)) or (public.is_super_admin() and (public.second_person() is null or cardinality(public.unit_leaders(u)) = 0));
$$;
create or replace function public.leads_all_branches() returns boolean language sql stable security definer set search_path = public as $$
  select public.active_general_manager() = auth.uid() and cardinality(public.my_gm_branches()) > 0;
$$;
-- The report of a branch goes to its General Manager. The report of a department goes to the manager of its branch, or for all branches to the General Manager.
create or replace function public.may_check_unit(u public.unit_reports) returns boolean language sql stable security definer set search_path = public as $$
  select u.submitted_by is distinct from public.second_person() and (public.is_super_admin() or coalesce(u.branch_id = any(public.my_gm_branches()), false) or coalesce(u.branch_id is null and public.leads_all_branches(), false)
    or coalesce(u.kind = 'department' and u.branch_id = public.my_branch() and public.has_permission('branch.approve'), false));
$$;
create or replace function public.sees_unit(u public.unit_reports) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(public.sees_daily(u.branch_id), false) or coalesce(u.branch_id is null and public.leads_all_branches(), false) or public.leads_department(u.department_id);
$$;
create or replace function public.unit_checkers(u public.unit_reports) returns uuid[] language plpgsql stable security definer set search_path = public as $$
declare v uuid[] := '{}'; v_gm uuid;
begin
  if u.kind = 'department' and u.branch_id is not null then
    v := array(select unnest(public.staff_who_can('branch.approve', u.branch_id)) except select unnest(public.super_admins() || u.submitted_by));
  end if;
  if cardinality(v) = 0 then v_gm := case when u.branch_id is null then public.active_general_manager() else public.general_manager_of(u.branch_id) end; v := array_remove(array_remove(array[v_gm], null), u.submitted_by); end if;
  return case when cardinality(v) > 0 then v else array_remove(public.super_admins(), u.submitted_by) end;
end $$;

-- The daily report of a person can also be checked by the leader of the department, but never their own.
create or replace function public.may_check_daily(r public.daily_reports) returns boolean language sql stable security definer set search_path = public as $$
  select r.user_id is distinct from public.second_person() and (public.is_super_admin() or (r.department <> 'super_admin' and (coalesce(r.branch_id = any(public.my_gm_branches()), false)
    or (r.user_id <> auth.uid() and public.leads_department(r.department_id) and not coalesce(public.staff_base_permission(r.user_id, 'branch.approve'), false))
    or coalesce(r.branch_id = public.my_branch() and public.has_permission('branch.approve') and not public.staff_base_permission(r.user_id, 'branch.approve'), false))));
$$;
create or replace function public.daily_checkers(r public.daily_reports) returns uuid[] language plpgsql stable security definer set search_path = public as $$
declare v uuid[] := '{}';
begin
  if r.department <> 'super_admin' then
    if not coalesce(public.staff_base_permission(r.user_id, 'branch.approve'), false) then
      v := array(select leader_id from public.departments where id = r.department_id and status = 'Active' and leader_id <> r.user_id and public.active_staff(leader_id));
      if cardinality(v) = 0 then v := array(select unnest(public.staff_who_can('branch.approve', r.branch_id)) except select unnest(public.super_admins())); end if;
    end if;
    if cardinality(array_remove(v, r.user_id)) = 0 then v := array[public.general_manager_of(r.branch_id)]; end if;
  end if;
  v := array_remove(array_remove(v, r.user_id), null);
  return case when cardinality(v) > 0 then v else array_remove(public.super_admins(), r.user_id) end;
end $$;

/* ---------- making the reports ---------- */

create or replace function public.department_of(p_user uuid) returns uuid language sql stable security definer set search_path = public as $$
  select s.department_id from public.department_staff s join public.departments d on d.id = s.department_id and d.status = 'Active' where s.user_id = p_user;
$$;
create or replace function public.unit_people(u public.unit_reports) returns setof public.daily_reports language sql stable security definer set search_path = public as $$
  select d.* from public.daily_reports d where d.day = u.day and case u.kind when 'branch' then d.branch_id = u.branch_id else d.department_id = u.department_id end;
$$;
-- Only approved daily reports are added up.
create or replace function public.unit_figures(u public.unit_reports) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('k', q.k, 'n', q.n, 'a', q.a) order by q.k), '[]'::jsonb) from (
    select x.k, sum(x.n) as n, sum(x.a) as a from public.unit_people(u) d, jsonb_to_recordset(d.figures) x(k text, n numeric, a numeric) where d.status = 'Approved' group by 1) q;
$$;

create or replace function public.make_daily_report(p_user uuid, p_day date) returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  insert into public.daily_reports(day, user_id, full_name, department, department_id, branch_id, figures, acts)
    select p_day, p.id, coalesce(p.full_name, 'Staff member'), p.role, case when p.role <> 'super_admin' then public.department_of(p.id) end, case when p.role <> 'super_admin' then p.branch_id end, public.daily_figures(p.id, p_day), (select count(*) from public.daily_acts(p.id, p_day)) from public.profiles p where p.id = p_user and p.role <> 'customer'
    on conflict (user_id, day) do nothing returning id into v_id;
  return v_id;
end $$;

-- One report for each branch and each department with a leader, when somebody there has a daily report.
create or replace function public.make_unit_reports(p_day date, p_leader uuid default null) returns integer language plpgsql security definer set search_path = public as $$
declare x record; u public.unit_reports%rowtype; v uuid[]; n integer := 0;
begin
  for x in select 'branch' as kind, null::uuid as department_id, b.id as branch_id, b.name from public.branches b where exists (select 1 from public.daily_reports d where d.day = p_day and d.branch_id = b.id)
    union all select 'department', d.id, d.branch_id, d.name from public.departments d where d.status = 'Active' and public.active_staff(d.leader_id) and exists (select 1 from public.daily_reports r where r.day = p_day and r.department_id = d.id) loop
    u := null; u.day := p_day; u.kind := x.kind; u.department_id := x.department_id; u.branch_id := x.branch_id; v := public.unit_leaders(u);
    continue when p_leader is not null and not (p_leader = any(v));
    insert into public.unit_reports(day, kind, department_id, branch_id, name) values (p_day, x.kind, x.department_id, x.branch_id, x.name) on conflict do nothing returning * into u;
    continue when not found; n := n + 1;
    if p_leader is null then
      perform public.daily_tell(case when cardinality(v) > 0 then v else public.super_admins() end, 'my_report', 'The daily report of ' || x.name || ', ' || public.daily_date(p_day),
        'First approve the reports of the staff. Then send the report of the ' || x.kind || '. Open Reports, Daily Reports.', u.id);
    end if;
  end loop;
  return n;
end $$;

-- A daily report that is approved late belongs in the report of the branch and the department too.
create or replace function public.units_follow(r public.daily_reports) returns void language plpgsql security definer set search_path = public as $$
declare u public.unit_reports%rowtype;
begin
  for u in select * from public.unit_reports x where x.day = r.day and x.status = 'Approved' and ((x.kind = 'branch' and x.branch_id = r.branch_id) or (x.kind = 'department' and x.department_id = r.department_id)) for update loop
    continue when public.unit_figures(u) = u.figures and u.counted = (select count(*) from public.unit_people(u) where status = 'Approved');
    update public.unit_reports set status = 'Returned', reviewed_by = null, reviewed_at = now(), review_note = left('The report of ' || r.full_name || ' was approved later. Check the new figures and send them again.', 300) where id = u.id;
    perform public.daily_tell(case when cardinality(public.unit_leaders(u)) > 0 then public.unit_leaders(u) else public.super_admins() end, 'my_report', 'Send the daily report of ' || u.name || ', ' || public.daily_date(u.day) || ' again',
      'The report of ' || r.full_name || ' was approved later. Open Reports, Daily Reports.', u.id);
  end loop;
end $$;

/* ---------- what the staff page calls ---------- */

create or replace function public.unit_row(u public.unit_reports) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', u.id, 'unit', u.kind, 'day', u.day, 'name', u.name, 'branch', case when u.kind = 'department' then coalesce((select name from public.branches where id = u.branch_id), 'All branches') end, 'status', u.status, 'note', u.note,
    'submitted_at', u.submitted_at, 'sender', (select full_name from public.profiles where id = u.submitted_by), 'reviewed_at', u.reviewed_at, 'review_note', u.review_note, 'reviewer', (select full_name from public.profiles where id = u.reviewed_by),
    'counted', case when u.status = 'Approved' then u.counted else (select count(*) from public.unit_people(u) where status = 'Approved') end, 'people', case when u.status = 'Approved' then u.people else (select count(*) from public.unit_people(u)) end);
$$;

create or replace function public.unit_report(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare u public.unit_reports%rowtype; f jsonb;
begin
  perform public.require_staff();
  select * into u from public.unit_reports where id = p_id;
  if not found or not (public.sees_unit(u) or public.may_send_unit(u) or public.may_check_unit(u)) then raise exception 'You cannot open this report' using errcode = '42501'; end if;
  f := case when u.status = 'Approved' then u.figures else public.unit_figures(u) end;
  return public.unit_row(u) || jsonb_build_object('figures', f, 'seen', md5(f::text), 'can_submit', u.status in ('Draft', 'Returned') and public.may_send_unit(u), 'can_check', u.status = 'Submitted' and public.may_check_unit(u),
    'staff', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'name', d.full_name, 'department', d.department, 'unit', (select name from public.departments where id = d.department_id), 'status', d.status, 'note', d.note, 'can_check', d.status = 'Submitted' and public.may_check_daily(d)) order by d.full_name) from public.unit_people(u) d), '[]'::jsonb));
end $$;

create or replace function public.make_my_unit_reports() returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  perform public.require_staff();
  if not (select (daily_reports->>'on')::boolean from public.org_settings where id) then raise exception 'Daily reports are switched off' using errcode = '22023'; end if;
  n := public.make_unit_reports(public.business_today(), auth.uid());
  if n = 0 and not exists (select 1 from public.unit_reports u where u.day = public.business_today() and auth.uid() = any(public.unit_leaders(u))) then raise exception 'Nobody there has a daily report of today yet' using errcode = '22023'; end if;
  return n;
end $$;

create or replace function public.submit_unit_report(p_id uuid, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare u public.unit_reports%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_ok integer; v_all integer; v_names text;
begin
  perform public.require_staff();
  select * into u from public.unit_reports where id = p_id for update;
  if not found or not public.may_send_unit(u) then raise exception 'Only the leader sends this report' using errcode = '42501'; end if;
  if u.status not in ('Draft', 'Returned') then raise exception 'This report is already sent' using errcode = '22023'; end if;
  if length(v_note) > 1000 then raise exception 'The note can have up to 1000 characters' using errcode = '22023'; end if;
  if exists (select 1 from public.unit_people(u) d where d.user_id = auth.uid() and d.status in ('Draft', 'Returned')) then raise exception 'Submit your own daily report first' using errcode = '22023'; end if;
  select count(*) filter (where status = 'Approved'), count(*), string_agg(full_name, ', ' order by full_name) filter (where status <> 'Approved' and user_id is distinct from auth.uid()) into v_ok, v_all, v_names from public.unit_people(u);
  if v_ok = 0 and not (v_names is null and v_all > 0) then raise exception 'No daily report of the staff is approved yet. Approve them first' using errcode = '22023'; end if;
  if v_names is not null and length(coalesce(v_note, '')) < 5 then raise exception 'These daily reports are not approved: %. Approve them first, or write in the note why they are missing', left(v_names, 200) using errcode = '22023'; end if;
  update public.unit_reports set status = 'Submitted', submitted_by = auth.uid(), submitted_at = now(), note = v_note, figures = public.unit_figures(u), counted = v_ok, people = v_all where id = u.id returning * into u;
  perform public.notify_users(public.unit_checkers(u), 'waiting_report', 'Daily report of ' || u.name || ' to approve', public.daily_date(u.day) || ', ' || v_ok || ' of ' || v_all || ' staff reports are in it. Open Reports, Daily Reports.', u.id);
end $$;

create or replace function public.decide_unit_report(p_id uuid, p_yes boolean, p_note text default null, p_seen text default null) returns void language plpgsql security definer set search_path = public as $$
declare u public.unit_reports%rowtype; f jsonb; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_own text;
begin
  perform public.require_staff();
  select * into u from public.unit_reports where id = p_id for update;
  if not found or u.status <> 'Submitted' then raise exception 'This report is not waiting for approval' using errcode = '22023'; end if;
  if not public.may_check_unit(u) then
    raise exception '%', case when u.submitted_by = auth.uid() then 'You sent this report, so another person must approve it' else 'The General Manager or a Super Admin approves this report' end using errcode = '42501';
  end if;
  if p_yes is null then raise exception 'Choose a decision' using errcode = '22023'; end if;
  if length(v_note) > 300 or (not p_yes and length(coalesce(v_note, '')) < 5) then raise exception 'Write what must be corrected, 5 to 300 characters' using errcode = '22023'; end if;
  if p_yes then
    -- The leader could not approve their own daily report. It must be in the figures before they are fixed.
    select full_name into v_own from public.unit_people(u) d where d.user_id = u.submitted_by and d.status = 'Submitted';
    if v_own is not null then raise exception 'First approve the daily report of %, so that it is in the figures', v_own using errcode = '22023'; end if;
    f := public.unit_figures(u);
    if p_seen is distinct from md5(f::text) then raise exception 'The figures changed since you opened this report. Close it and open it again' using errcode = '22023'; end if;
    update public.unit_reports set status = 'Approved', figures = f, counted = (select count(*) from public.unit_people(u) where status = 'Approved'), people = (select count(*) from public.unit_people(u)), reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = u.id;
  else
    update public.unit_reports set status = 'Returned', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = u.id;
  end if;
  perform public.notify_users(array[u.submitted_by], case when p_yes then 'result' else 'my_report' end, 'The daily report of ' || u.name || ', ' || public.daily_date(u.day) || case when p_yes then ' is approved' else ' came back' end,
    case when p_yes then 'It is registered.' || coalesce(' ' || v_note, '') else v_note || ' Correct it and send it again.' end, u.id);
end $$;

/* ---------- departments, for the Super Admin ---------- */

create or replace function public.department_page() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin sets up departments' using errcode = '42501'; end if;
  return jsonb_build_object('departments', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'branch_id', d.branch_id, 'leader_id', d.leader_id, 'status', d.status) order by d.status, d.name) from public.departments d), '[]'::jsonb),
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name) from public.branches where is_active), '[]'::jsonb),
    'staff', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'role', p.role, 'branch_id', p.branch_id, 'branch', b.name, 'department_id', s.department_id) order by p.full_name)
      from public.profiles p left join public.branches b on b.id = p.branch_id left join public.department_staff s on s.user_id = p.id where public.active_staff(p.id)), '[]'::jsonb));
end $$;

create or replace function public.save_department(p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_name text := btrim(coalesce(p->>'name', '')); v_branch uuid := nullif(p->>'branch_id', '')::uuid; v_leader uuid := nullif(p->>'leader_id', '')::uuid; v_status text := coalesce(p->>'status', 'Active');
  v_staff uuid[] := array(select jsonb_array_elements_text(coalesce(p->'staff', '[]'))::uuid); v_wrong text;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin sets up departments' using errcode = '42501'; end if;
  if length(v_name) not between 2 and 60 then raise exception 'Enter the name of the department, 2 to 60 letters' using errcode = '22023'; end if;
  if v_status not in ('Active', 'Inactive') then raise exception 'Unknown choice' using errcode = '22023'; end if;
  if exists (select 1 from public.departments where lower(btrim(name)) = lower(v_name) and branch_id is not distinct from v_branch and id is distinct from v_id) then raise exception 'There is already a department with this name' using errcode = '22023'; end if;
  if v_leader is not null and not public.active_staff(v_leader) then raise exception 'Choose an active staff member as leader' using errcode = '22023'; end if;
  if exists (select 1 from unnest(v_staff) s where not public.active_staff(s)) then raise exception 'Only active staff can be in a department' using errcode = '22023'; end if;
  if v_branch is not null then
    select string_agg(full_name, ', ' order by full_name) into v_wrong from public.profiles where id = any(v_staff || v_leader) and branch_id is distinct from v_branch;
    if v_wrong is not null then raise exception 'Not in this branch: %', left(v_wrong, 200) using errcode = '22023'; end if;
  end if;
  if v_id is null then insert into public.departments(name, branch_id, leader_id, status, updated_by) values (v_name, v_branch, v_leader, v_status, auth.uid()) returning id into v_id;
  else
    update public.departments set name = v_name, branch_id = v_branch, leader_id = v_leader, status = v_status, updated_by = auth.uid(), updated_at = now() where id = v_id;
    if not found then raise exception 'This department is not there any more' using errcode = '22023'; end if;
  end if;
  -- Staff who are locked now stay where they are; the form does not show them.
  delete from public.department_staff where department_id = v_id and user_id <> all(v_staff) and public.active_staff(user_id);
  insert into public.department_staff(user_id, department_id) select distinct s, v_id from unnest(v_staff) s on conflict (user_id) do update set department_id = excluded.department_id;
  -- A leader without a department works in this one.
  if v_leader is not null then insert into public.department_staff(user_id, department_id) values (v_leader, v_id) on conflict do nothing; end if;
  return v_id;
end $$;

/* ---------- newer versions of functions that were there ---------- */

create or replace function public.daily_reports_of(p_day date) returns integer language plpgsql security definer set search_path = public as $$
declare x record; r public.daily_reports%rowtype; v_id uuid; n integer := 0; v_empty boolean := (select (daily_reports->>'empty')::boolean from public.org_settings where id);
begin
  for x in select p.id, p.account_status from public.profiles p where p.role <> 'customer' and not exists (select 1 from public.daily_reports d where d.user_id = p.id and d.day = p_day)
      and (exists (select 1 from public.daily_acts(p.id, p_day)) or (v_empty and p.account_status = 'active' and p.role <> 'super_admin' and (p.created_at at time zone 'Africa/Addis_Ababa')::date <= p_day and public.branch_works_on(p.branch_id, p_day))) loop
    v_id := public.make_daily_report(x.id, p_day); continue when v_id is null; n := n + 1;
    if x.account_status = 'active' then
      perform public.daily_tell(array[x.id], 'my_report', 'Your daily report of ' || public.daily_date(p_day) || ' is ready', 'Check it, add a note if needed and submit it. Open Reports, Daily Reports.', v_id);
    else
      -- The person cannot sign in any more, so the report goes straight to the checker.
      update public.daily_reports set status = 'Submitted', submitted_at = now(), note = 'Submitted by the system, because the account of this person is not active.' where id = v_id returning * into r;
      perform public.daily_tell(public.daily_checkers(r), 'waiting_report', 'Daily report to approve', r.full_name || ', ' || public.daily_date(r.day) || '. Open Reports, Daily Reports.', r.id);
    end if;
  end loop;
  -- Work after the approval belongs in the report too.
  for r in select * from public.daily_reports d where d.day = p_day and d.status = 'Approved' and d.user_id is not null loop
    continue when (select count(*) from public.daily_acts(r.user_id, p_day)) <= r.acts;
    update public.daily_reports set status = 'Returned', review_note = 'More work was recorded after this report was approved. Check it and submit it again.', reviewed_by = null, reviewed_at = now() where id = r.id;
    perform public.daily_tell(array[r.user_id], 'my_report', 'Submit your daily report of ' || public.daily_date(p_day) || ' again', 'You did more work after it was approved. Open Reports, Daily Reports.', r.id);
  end loop;
  perform public.make_unit_reports(p_day);
  return n;
end $$;

create or replace function public.daily_row(r public.daily_reports) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', r.id, 'day', r.day, 'name', r.full_name, 'department', r.department, 'unit', (select name from public.departments where id = r.department_id), 'branch', coalesce((select name from public.branches where id = r.branch_id), 'Head office'), 'status', r.status, 'note', r.note,
    'submitted_at', r.submitted_at, 'reviewed_at', r.reviewed_at, 'review_note', r.review_note, 'reviewer', (select full_name from public.profiles where id = r.reviewed_by), 'mine', r.user_id is not distinct from auth.uid());
$$;

create or replace function public.daily_reports_page() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_super boolean := public.is_super_admin(); t date := public.business_today();
begin
  perform public.require_staff();
  return jsonb_build_object('today', t, 'settings', (select daily_reports from public.org_settings where id), 'super', v_super,
    'has_today', exists (select 1 from public.daily_reports where user_id = auth.uid() and day = t),
    'mine', coalesce((select jsonb_agg(public.daily_row(r) order by r.day desc) from public.daily_reports r where r.user_id = auth.uid() and (r.status in ('Draft', 'Returned') or r.day > t - 14)), '[]'::jsonb),
    'units', coalesce((select jsonb_agg(public.unit_row(u) order by u.day desc, u.kind, u.name) from public.unit_reports u where u.status in ('Draft', 'Returned')
      and (auth.uid() = any(public.unit_leaders(u)) or (v_super and cardinality(public.unit_leaders(u)) = 0))), '[]'::jsonb),
    'units_waiting', coalesce((select jsonb_agg(public.unit_row(u) order by u.day, u.name) from public.unit_reports u where u.status = 'Submitted' and public.may_check_unit(u)), '[]'::jsonb),
    'has_unit_today', exists (select 1 from public.unit_reports u where u.day = t and auth.uid() = any(public.unit_leaders(u))),
    'leads', (not v_super and public.my_branch() is not null and public.has_permission('branch.approve')) or exists (select 1 from public.departments d where d.status = 'Active' and d.leader_id = auth.uid()),
    'waiting', coalesce((select jsonb_agg(public.daily_row(r) order by r.day, r.submitted_at) from public.daily_reports r where r.status = 'Submitted' and public.may_check_daily(r)), '[]'::jsonb),
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name) from public.branches b where public.sees_daily(b.id)), '[]'::jsonb));
end $$;

create or replace function public.daily_report(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r public.daily_reports%rowtype; f jsonb;
begin
  perform public.require_staff();
  select * into r from public.daily_reports where id = p_id;
  if not found or not (r.user_id is not distinct from auth.uid() or public.sees_daily(r.branch_id) or public.leads_department(r.department_id)) then raise exception 'You cannot open this report' using errcode = '42501'; end if;
  -- Until it is approved the report shows the work as it is now.
  f := case when r.status = 'Approved' or r.user_id is null then r.figures else public.daily_figures(r.user_id, r.day) end;
  return public.daily_row(r) || jsonb_build_object('figures', f, 'seen', md5(f::text), 'can_submit', r.user_id = auth.uid() and r.status in ('Draft', 'Returned'), 'can_check', r.status = 'Submitted' and public.may_check_daily(r),
    'entries', coalesce((select jsonb_agg(q.j order by q.at desc) from (select a.at, jsonb_build_object('at', a.at, 'key', a.key, 'action', a.action, 'reference', a.reference, 'type', x.tx_type, 'amount', x.amount, 'status', x.status, 'member', m.full_name) as j
      from public.daily_acts(r.user_id, r.day) a left join public.transactions x on a.entity = 'Transaction' and x.id = a.item left join public.members m on m.id = x.member_id order by a.at desc limit 200) q), '[]'::jsonb));
end $$;

create or replace function public.submit_daily_report(p_id uuid, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare r public.daily_reports%rowtype;
begin
  perform public.require_staff();
  select * into r from public.daily_reports where id = p_id for update;
  if not found or r.user_id is distinct from auth.uid() then raise exception 'You can only submit your own report' using errcode = '42501'; end if;
  if r.status not in ('Draft', 'Returned') then raise exception 'This report is already submitted' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_note, ''))) > 1000 then raise exception 'The note can have up to 1000 characters' using errcode = '22023'; end if;
  update public.daily_reports set status = 'Submitted', submitted_at = now(), note = nullif(btrim(coalesce(p_note, '')), ''), figures = public.daily_figures(r.user_id, r.day), department_id = case when r.department <> 'super_admin' then public.department_of(r.user_id) end,
    acts = (select count(*) from public.daily_acts(r.user_id, r.day)) where id = r.id returning * into r;
  perform public.notify_users(public.daily_checkers(r), 'waiting_report', 'Daily report to approve', r.full_name || ', ' || public.daily_date(r.day) || '. Open Reports, Daily Reports.', r.id);
end $$;

create or replace function public.decide_daily_report(p_id uuid, p_yes boolean, p_note text default null, p_seen text default null) returns void language plpgsql security definer set search_path = public as $$
declare r public.daily_reports%rowtype; f jsonb; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  perform public.require_staff();
  select * into r from public.daily_reports where id = p_id for update;
  if not found or r.status <> 'Submitted' then raise exception 'This report is not waiting for approval' using errcode = '22023'; end if;
  if not public.may_check_daily(r) then
    raise exception '%', case when r.user_id = auth.uid() then 'This is your own report, so another person must approve it' else 'The branch manager approves this report, or the leader of the department. The report of the branch manager goes to the General Manager' end using errcode = '42501';
  end if;
  if p_yes is null then raise exception 'Choose a decision' using errcode = '22023'; end if;
  if length(v_note) > 300 or (not p_yes and length(coalesce(v_note, '')) < 5) then raise exception 'Write what must be corrected, 5 to 300 characters' using errcode = '22023'; end if;
  if p_yes then
    f := case when r.user_id is null then r.figures else public.daily_figures(r.user_id, r.day) end;
    if p_seen is distinct from md5(f::text) then raise exception 'The figures changed since you opened this report. Close it and open it again' using errcode = '22023'; end if;
    update public.daily_reports set status = 'Approved', figures = f, acts = greatest(r.acts, (select count(*) from public.daily_acts(r.user_id, r.day))), reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = r.id;
    perform public.units_follow(r);
  else
    update public.daily_reports set status = 'Returned', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = r.id;
  end if;
  perform public.notify_users(array[r.user_id], case when p_yes then 'result' else 'my_report' end, 'Your daily report of ' || public.daily_date(r.day) || case when p_yes then ' is approved' else ' came back' end,
    case when p_yes then 'It is registered.' || coalesce(' ' || v_note, '') else v_note || ' Correct it and submit it again.' end, r.id);
end $$;

create or replace function public.report_book(p_kind text, p_day date, p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_from date; v_to date; v_part text;
begin
  perform public.require_staff();
  if p_kind is null or p_kind not in ('day', 'week', 'month', 'quarter', 'year') or p_day is null then raise exception 'Choose the period' using errcode = '22023'; end if;
  v_from := public.report_start(p_kind, p_day); v_to := public.report_end(p_kind, v_from);
  v_part := case p_kind when 'week' then 'day' when 'month' then 'week' when 'quarter' then 'month' when 'year' then 'quarter' end;
  return (with seen as materialized (select b.id from public.branches b where public.sees_daily(b.id)),
    r as materialized (select d.* from public.daily_reports d where d.day between v_from and v_to and (p_branch is null or d.branch_id = p_branch)
      and (d.user_id = auth.uid() or d.branch_id in (select id from seen) or public.is_super_admin() or public.leads_department(d.department_id))),
    un as materialized (select u.* from public.unit_reports u where u.day between v_from and v_to and (p_branch is null or u.branch_id = p_branch) and public.sees_unit(u)),
    sums as (select r.user_id, r.full_name, r.department, r.department_id, r.branch_id, x.k, sum(x.n) as n, sum(x.a) as a from r, jsonb_to_recordset(r.figures) x(k text, n numeric, a numeric) where r.status = 'Approved' group by 1, 2, 3, 4, 5, 6),
    people as (select user_id, full_name, department, department_id, branch_id, count(*) as n, count(*) filter (where status = 'Approved') as ok, count(*) filter (where status = 'Submitted') as wait, (array_agg(id))[1] as id, (array_agg(status))[1] as status from r group by 1, 2, 3, 4, 5)
    select jsonb_build_object('kind', p_kind, 'from', v_from, 'to', v_to,
      'people', coalesce((select jsonb_agg(jsonb_build_object('name', p.full_name, 'department', p.department, 'unit', dp.name, 'branch', coalesce(b.name, 'Head office'), 'reports', p.n, 'approved', p.ok, 'waiting', p.wait,
          'id', case when p_kind = 'day' then p.id end, 'status', case when p_kind = 'day' then p.status end,
          'lines', coalesce((select jsonb_agg(jsonb_build_object('k', s.k, 'n', s.n, 'a', s.a)) from sums s where s.user_id is not distinct from p.user_id and s.full_name = p.full_name and s.department = p.department and s.department_id is not distinct from p.department_id and s.branch_id is not distinct from p.branch_id), '[]'::jsonb))
        order by b.name nulls first, dp.name nulls last, p.department, p.full_name) from people p left join public.branches b on b.id = p.branch_id left join public.departments dp on dp.id = p.department_id), '[]'::jsonb),
      -- The reports that leaders sent for a branch or a department. The newest name is shown.
      'units', coalesce((select jsonb_agg(jsonb_build_object('unit', q.kind, 'name', q.name, 'branch', q.branch, 'reports', q.n, 'approved', q.ok, 'waiting', q.wait, 'id', case when p_kind = 'day' then q.id end, 'status', case when p_kind = 'day' then q.status end,
          'lines', coalesce((select jsonb_agg(jsonb_build_object('k', y.k, 'n', y.n, 'a', y.a)) from (select x.k, sum(x.n) as n, sum(x.a) as a from un u2, jsonb_to_recordset(u2.figures) x(k text, n numeric, a numeric)
            where u2.status = 'Approved' and u2.kind = q.kind and coalesce(u2.department_id, u2.branch_id) = q.item group by 1) y), '[]'::jsonb)) order by q.kind, q.name)
        from (select u.kind, coalesce(u.department_id, u.branch_id) as item, (array_agg(u.name order by u.day desc))[1] as name, case when u.kind = 'department' then coalesce(max(b.name), 'All branches') end as branch, count(*) as n,
            count(*) filter (where u.status = 'Approved') as ok, count(*) filter (where u.status = 'Submitted') as wait, (array_agg(u.id))[1] as id, (array_agg(u.status))[1] as status from un u left join public.branches b on b.id = u.branch_id group by 1, 2) q), '[]'::jsonb),
      'parts', case when v_part is null then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('kind', v_part, 'from', greatest(q.s, v_from), 'to', least(public.report_end(v_part, q.s), v_to), 'reports', q.n, 'approved', q.ok, 'lines', q.lines) order by q.s)
        from (select z.s, count(*) as n, count(*) filter (where z.status = 'Approved') as ok,
            coalesce((select jsonb_agg(jsonb_build_object('k', y.k, 'n', y.n, 'a', y.a)) from (select x.k, sum(x.n) as n, sum(x.a) as a from r r2, jsonb_to_recordset(r2.figures) x(k text, n numeric, a numeric)
              where r2.status = 'Approved' and public.report_start(v_part, r2.day) = z.s group by 1) y), '[]'::jsonb) as lines
          from (select r.*, public.report_start(v_part, r.day) as s from r) z group by z.s) q), '[]'::jsonb) end));
end $$;

CREATE OR REPLACE FUNCTION public.work_waiting()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid; v_mine uuid[] := public.my_gm_branches(); v_steps jsonb; v_reports jsonb;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  v_reports := jsonb_build_object(
    'reports_mine', (select count(*) from public.daily_reports where user_id = auth.uid() and status in ('Draft', 'Returned'))
      + (select count(*) from public.unit_reports u where u.status in ('Draft', 'Returned') and (auth.uid() = any(public.unit_leaders(u)) or (public.is_super_admin() and cardinality(public.unit_leaders(u)) = 0))),
    'reports_check', (select count(*) from public.daily_reports r where r.status = 'Submitted' and public.may_check_daily(r))
      + (select count(*) from public.unit_reports u where u.status = 'Submitted' and public.may_check_unit(u)));
  v_steps := v_reports || jsonb_build_object(
    'collections', (select count(*) from public.loan_collections c where c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)),
    'guarantees', (select count(*) from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.status = 'Offered' and l.status = 'Pending' and public.may_enter_guarantee(g.branch_id)),
    'loans_manager', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is null and (branch_id = any(v_mine) or public.super_stands_in())),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is not null and public.may_pay_loan(branch_id)),
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when branch_approved_at is null then public.super_stands_in() or public.decides_for_branch(branch_id)
      when gm_needed and gm_approved_at is null then branch_id = any(v_mine) or public.super_stands_in() else public.may_pay_loan(branch_id) end));
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return case when cardinality(v_mine) > 0 then v_steps else v_reports end; end if;
  b := public.report_scope(null);
  return jsonb_build_object(
    'transactions', (select count(*) from public.transactions where status = 'Pending' and (b is null or branch_id = b)),
    'members', (select count(*) from public.members where (kyc_status in ('pending', 'kyc_waiting') or (kyc_status = 'verified' and app_opened_at is not null)) and (b is null or branch_id = b)),
    'accounts', (select count(*) from public.accounts where status in ('New', 'Pending') and (b is null or branch_id = b)),
    'shares', (select count(*) from public.shares where status = 'Pending' and (b is null or branch_id = b))
      + (select count(*) from public.share_requests where status = 'Pending' and pay_from <= public.business_today() and (b is null or branch_id = b)),
    'notices', (select count(*) from public.payment_notices where status = 'waiting' and (b is null or branch_id = b)),
    'transfers', (select count(*) from public.transfer_files where status = 'Pending' and (b is null or branch_id = b)),
    'loans_committee', (select count(*) from public.loans where status = 'Pending' and not (from_app and product_type = 'Instant Credit') and (b is null or branch_id = b)),
    'write_offs', (select count(*) from public.loan_write_offs where status = 'Pending' and (b is null or branch_id = b)),
    -- Not a task of today, so it is shown but does not light the menu.
    'loans_parts', (select count(*) from public.loans l where l.status = 'Active' and public.loan_to_come(l) > 0 and (b is null or l.branch_id = b))) || v_steps;
end; $function$;

revoke all on function public.active_staff(uuid), public.leads_department(uuid), public.unit_leaders(public.unit_reports), public.may_send_unit(public.unit_reports), public.leads_all_branches(), public.may_check_unit(public.unit_reports), public.sees_unit(public.unit_reports),
  public.unit_checkers(public.unit_reports), public.department_of(uuid), public.unit_people(public.unit_reports), public.unit_figures(public.unit_reports), public.make_unit_reports(date, uuid), public.units_follow(public.daily_reports), public.unit_row(public.unit_reports) from public, anon, authenticated;
revoke all on function public.unit_report(uuid), public.make_my_unit_reports(), public.submit_unit_report(uuid, text), public.decide_unit_report(uuid, boolean, text, text), public.department_page(), public.save_department(jsonb) from public, anon;
grant execute on function public.unit_report(uuid), public.make_my_unit_reports(), public.submit_unit_report(uuid, text), public.decide_unit_report(uuid, boolean, text, text), public.department_page(), public.save_department(jsonb) to authenticated;
