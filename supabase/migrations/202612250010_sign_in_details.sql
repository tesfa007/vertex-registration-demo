-- Sign-in log with the internet address, the place, the browser and what was done in that session.
-- The address, country and browser come from the request itself, not from the screen.
create or replace function public.request_header(p_name text)
returns text language plpgsql stable set search_path = public as $$
begin
  return nullif(btrim(nullif(current_setting('request.headers', true), '')::json->>p_name), '');
exception when others then
  return null;
end; $$;
create or replace function public.request_ip()
returns text language plpgsql stable set search_path = public as $$
begin
  return host(btrim(coalesce(public.request_header('cf-connecting-ip'), split_part(public.request_header('x-forwarded-for'), ',', 1)))::inet);
exception when others then
  return null;
end; $$;
create or replace function public.request_country()
returns text language sql stable set search_path = public as $$
  select case when c ~ '^[A-Z]{2}$' and c <> 'XX' then c end from (select upper(public.request_header('cf-ipcountry')) as c) q;
$$;
create or replace function public.request_device_hint()
returns text language sql stable set search_path = public as $$ select upper(left(public.request_device_hash(), 8)); $$;
grant execute on function public.request_header(text), public.request_ip(), public.request_country(), public.request_device_hint() to service_role;

-- Filled in by the database on every new line, so no function can forget them. Older lines stay empty.
alter table public.login_events add column if not exists ip text default public.request_ip();
alter table public.login_events add column if not exists agent text default left(public.request_header('user-agent'), 300);
alter table public.login_events add column if not exists place text default public.request_country();
alter table public.audit_logs add column if not exists device_hint text default public.request_device_hint();

drop function if exists public.start_staff_session(text, boolean);
create or replace function public.start_staff_session(p_label text default null, p_new_login boolean default false, p_place text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare p record; s record; g public.user_groups%rowtype; ss public.staff_settings%rowtype;
  v_hash text := public.request_device_hash(); v_hint text; v_auto boolean; v_perms text[]; v_decide jsonb; v_confirmed boolean;
begin
  select id, role, branch_id, full_name, account_status into p from public.profiles where id = auth.uid();
  if not found or p.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  v_confirmed := public.confirm_staff_email(p.id);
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
  if p_new_login or v_confirmed then
    insert into public.login_events(user_id, user_name, branch_id, event, detail, device_hint, label, place)
    values (p.id, p.full_name, p.branch_id, case when s.mode = 'blocked' then 'Blocked' else 'Signed in' end,
            coalesce(s.reason, case when v_confirmed then 'Email confirmed' end), v_hint, left(p_label, 120),
            coalesce(nullif(left(btrim(regexp_replace(p_place, '[[:cntrl:]<>]', '', 'g')), 80), ''), public.request_country()));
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
  return jsonb_build_object('mode', s.mode, 'email_check', public.staff_email_state(p.id) = 'needed', 'reason', s.reason, 'permissions', coalesce(to_jsonb(v_perms), '[]'::jsonb),
    'group', g.name, 'idle_minutes', g.idle_minutes, 'must_change_password', coalesce(ss.must_change_password, false),
    'device', v_hint, 'branch_id', p.branch_id, 'today', public.business_today(), 'decisions', coalesce(v_decide, '[]'::jsonb));
end; $$;
revoke execute on function public.start_staff_session(text, boolean, text) from public, anon;
grant execute on function public.start_staff_session(text, boolean, text) to authenticated;

-- One sign-in with its whole session. Runs with the rights of the reader, so the rules of the two logs decide what is shown.
create or replace function public.sign_in_detail(p_id bigint)
returns jsonb language plpgsql stable set search_path = public as $$
declare e public.login_events%rowtype; s public.login_events%rowtype; x public.login_events%rowtype; v_last timestamptz; v_until timestamptz; v_n integer; v_list jsonb;
begin
  select * into e from public.login_events where id = p_id;
  if not found then raise exception 'This sign-in was not found' using errcode = '22023'; end if;
  s := e;
  if e.event = 'Signed out' then
    select * into s from public.login_events where user_id = e.user_id and device_hint is not distinct from e.device_hint and id < e.id order by id desc limit 1;
    if not found or s.event <> 'Signed in' then s := null; end if;
  end if;
  if s.event = 'Signed in' then
    select * into x from public.login_events where user_id = s.user_id and device_hint is not distinct from s.device_hint and id > s.id order by id limit 1;
    v_until := coalesce(x.at, now());
    -- Lines written before the device was recorded count by time only.
    select count(*), max(at) into v_n, v_last from public.audit_logs where actor_id = s.user_id and at >= s.at and at <= v_until and (device_hint is null or device_hint = s.device_hint);
    select coalesce(jsonb_agg(q.j order by q.id desc), '[]') into v_list from (select id, jsonb_build_object('at', at, 'action', action, 'reference', reference) as j from public.audit_logs
      where actor_id = s.user_id and at >= s.at and at <= v_until and (device_hint is null or device_hint = s.device_hint) order by id desc limit 200) q;
  end if;
  return jsonb_build_object('event', to_jsonb(e), 'started', s.at, 'ip', coalesce(s.ip, e.ip), 'place', coalesce(s.place, e.place), 'agent', coalesce(s.agent, e.agent),
    'ended', case when x.event = 'Signed out' then x.at end, 'replaced', x.event is not null and x.event <> 'Signed out', 'last_action', v_last, 'count', coalesce(v_n, 0), 'actions', coalesce(v_list, '[]'),
    'person', (select jsonb_build_object('role', p.role, 'status', p.account_status, 'branch', b.name) from public.profiles p left join public.branches b on b.id = p.branch_id where p.id = e.user_id),
    'new_device', e.event <> 'Signed out' and e.device_hint is not null and not exists (select 1 from public.login_events o where o.user_id = e.user_id and o.device_hint = e.device_hint and o.id < e.id),
    'new_ip', e.event <> 'Signed out' and e.ip is not null and not exists (select 1 from public.login_events o where o.user_id = e.user_id and o.ip = e.ip and o.id < e.id)
      and exists (select 1 from public.login_events o where o.user_id = e.user_id and o.ip is not null and o.id < e.id),
    'recent', (select coalesce(jsonb_agg(to_jsonb(r) order by r.id desc), '[]') from (select id, at, event, label, device_hint, ip, place, detail from public.login_events where user_id = e.user_id and id <> e.id order by id desc limit 8) r));
end; $$;
revoke execute on function public.sign_in_detail(bigint) from public, anon;
grant execute on function public.sign_in_detail(bigint) to authenticated;
