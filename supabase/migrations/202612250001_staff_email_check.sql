-- New staff confirm their email address the first time they sign in. The gate of 202612220020 holds them until
-- they have signed in once with the code or link sent to that address. Off until a Super Admin turns it on.
-- Super Admins, customers and staff registered with a username only (they have no mailbox) are not asked.
-- Idempotent: safe to re-run.
alter table public.org_settings add column if not exists staff_email_check boolean not null default false;
alter table public.staff_settings add column if not exists email_confirmed_at timestamptz;

-- 'ok', 'needed', or 'changed' when the sign-in email is not the one the administrator registered.
-- Without 'changed', a stolen password would be enough: change the email first, then confirm the new one.
create or replace function public.staff_email_state(p_uid uuid)
returns text language plpgsql stable security definer set search_path = public as $$
declare v_role text; s public.staff_settings%rowtype; v_email text;
begin
  if not coalesce((select staff_email_check from public.org_settings), false) then return 'ok'; end if;
  select role into v_role from public.profiles where id = p_uid;
  if v_role in ('super_admin', 'customer') then return 'ok'; end if;
  select * into s from public.staff_settings where user_id = p_uid;
  if s.email_confirmed_at is not null then return 'ok'; end if;
  select lower(email) into v_email from auth.users where id = p_uid;
  if s.login like '%@%' and v_email is distinct from s.login then return 'changed'; end if;
  if v_email like '%@staff.vertex.local' then return 'ok'; end if;
  return 'needed';
end; $$;

-- True when this call confirmed the address. The signed session token says how the person signed in;
-- only methods that need the mailbox count, never a password.
create or replace function public.confirm_staff_email(p_uid uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare v_amr jsonb := auth.jwt()->'amr';
begin
  if p_uid is distinct from auth.uid() or public.staff_email_state(p_uid) <> 'needed'
     or jsonb_typeof(v_amr) is distinct from 'array' then return false; end if;
  if not exists (select 1 from jsonb_array_elements(v_amr) a where a->>'method' in ('otp', 'magiclink', 'invite', 'recovery')) then
    return false;
  end if;
  insert into public.staff_settings(user_id, email_confirmed_at, updated_by) values (p_uid, now(), p_uid)
  on conflict (user_id) do update set email_confirmed_at = now(), updated_by = excluded.updated_by, updated_at = now();
  return true;
end; $$;

-- Turning it on lets staff who already worked in the system carry on. Someone who was held at the gate
-- has only 'Blocked' events, so switching off and on again does not let them through.
create or replace function public.admin_set_email_policy(p_required boolean)
returns void language plpgsql security definer set search_path = public as $$
declare v_was boolean;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change this setting' using errcode = '42501'; end if;
  select staff_email_check into v_was from public.org_settings where id for update;
  if coalesce(p_required, false) and not v_was then
    insert into public.staff_settings(user_id, email_confirmed_at, updated_by)
    select p.id, now(), auth.uid() from public.profiles p
    where p.role not in ('customer', 'super_admin')
      and exists (select 1 from public.login_events e where e.user_id = p.id and e.event = 'Signed in')
    on conflict (user_id) do update set email_confirmed_at = coalesce(staff_settings.email_confirmed_at, excluded.email_confirmed_at);
  end if;
  update public.org_settings set staff_email_check = coalesce(p_required, false), updated_by = auth.uid(), updated_at = now() where id;
end; $$;

/* ---------- the gate and the session start of 202612220020, with the email check added ---------- */
create or replace function public.staff_access_state(p_uid uuid)
returns table (mode text, allowed text[], reason text)
language plpgsql stable security definer set search_path = public as $$
declare p record; g public.user_groups%rowtype; r public.calendar_rules%rowtype;
  v_hash text; v_need boolean; v_status text; v_now time; v_today date; v_email text;
begin
  mode := 'normal'; allowed := null; reason := null;
  select role, branch_id, account_status into p from public.profiles where id = p_uid;
  if not found or p.account_status <> 'active' then
    mode := 'blocked'; reason := 'Your account is not active'; return next; return;
  end if;
  if p.role in ('super_admin', 'customer') then return next; return; end if;

  v_email := public.staff_email_state(p_uid);
  if v_email = 'needed' then
    mode := 'blocked'; reason := 'Confirm your email address to finish signing in'; return next; return;
  elsif v_email = 'changed' then
    mode := 'blocked'; reason := 'Your sign-in email is not the one your administrator registered. Please contact your administrator'; return next; return;
  end if;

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

create or replace function public.start_staff_session(p_label text default null, p_new_login boolean default false)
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
    insert into public.login_events(user_id, user_name, branch_id, event, detail, device_hint, label)
    values (p.id, p.full_name, p.branch_id, case when s.mode = 'blocked' then 'Blocked' else 'Signed in' end,
            coalesce(s.reason, case when v_confirmed then 'Email confirmed' end), v_hint, left(p_label, 120));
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

revoke execute on function public.staff_email_state(uuid), public.confirm_staff_email(uuid), public.staff_access_state(uuid) from public, anon, authenticated;
revoke execute on function public.admin_set_email_policy(boolean), public.start_staff_session(text, boolean) from public, anon;
grant execute on function public.admin_set_email_policy(boolean), public.start_staff_session(text, boolean) to authenticated;
