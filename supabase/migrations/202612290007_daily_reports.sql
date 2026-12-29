-- Daily reports. Every day the system makes a report for each person who worked, from what that person entered and decided.
-- The person (maker) checks it, adds a note and submits it. The branch manager (checker) approves it, and it is registered.
-- The approved reports are added up to a week, a month, a quarter and a year, for a person, a department and a branch.

-- time: when the reports of the day are made. empty: also for staff who recorded nothing, on days the branch is open.
alter table public.org_settings add column if not exists daily_reports jsonb not null default '{"on": true, "time": "17:00", "empty": false}';

create table if not exists public.daily_reports (
  id uuid primary key default gen_random_uuid(),
  day date not null,
  user_id uuid references public.profiles(id) on delete set null,
  full_name text not null,
  -- The role on that day is the department.
  department text not null,
  branch_id uuid references public.branches(id) on delete set null,
  -- [{"k": key, "n": number, "a": amount}]. Fixed when the report is approved.
  figures jsonb not null default '[]',
  acts integer not null default 0,
  note text check (length(note) <= 1000),
  status text not null default 'Draft' check (status in ('Draft', 'Submitted', 'Approved', 'Returned')),
  made_at timestamptz not null default now(),
  submitted_at timestamptz,
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text check (length(review_note) <= 300)
);
create unique index if not exists daily_reports_once on public.daily_reports(user_id, day);
create index if not exists daily_reports_day on public.daily_reports(day, branch_id);
create index if not exists daily_reports_open on public.daily_reports(status) where status <> 'Approved';
create table if not exists public.daily_report_days (day date primary key, made_at timestamptz not null default now(), closed_at timestamptz);
alter table public.daily_reports enable row level security;
alter table public.daily_report_days enable row level security;
revoke all on public.daily_reports, public.daily_report_days from public, anon, authenticated;
grant all on public.daily_reports, public.daily_report_days to service_role;
drop trigger if exists trg_audit on public.daily_reports;
create trigger trg_audit after update of status on public.daily_reports for each row execute function public.write_audit_log('Daily report');

alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check check (kind in ('waiting_tx', 'waiting_member', 'waiting_account', 'waiting_loan', 'waiting_report', 'my_report', 'result', 'money', 'account', 'loan'));

-- What one person did on one day, one row per action. key says which line of the report it belongs to.
create or replace function public.daily_acts(p_user uuid, p_day date) returns table (at timestamptz, key text, entity text, action text, record_id text, item uuid, reference text)
language sql stable security definer set search_path = public as $$
  select q.* from (select l.at, case
      when l.entity = 'Transaction' then case when l.action like '% created' then 'tx' when l.action like '% to completed' then 'ok_tx' when l.action like '% to rejected' then 'no_tx' end
      when l.entity = 'Member' then case when l.action like '% created' then 'new_member' when l.action like '% to verified' then 'ok_member' when l.action like '% to rejected' then 'no_member' else 'other' end
      when l.entity = 'Account' then case when l.action like '% created' then 'new_account' when l.action like '% to verified' then 'ok_account' else 'other' end
      when l.entity = 'Share request' then case when l.action like '% created' then 'new_share' when l.action like '% to verified' then 'ok_share' end
      when l.entity = 'Loan' then case when l.action like '% created' then 'new_loan' when l.action like '% to rejected' then 'no_loan' when l.changes ? 'gm_approved_by' or l.changes ? 'branch_approved_by' then 'ok_loan' end
      when l.entity = 'Loan vote' then 'vote' when l.entity = 'Late loan step' then 'late_step' when l.entity = 'Ticket check' then 'ticket'
      when l.entity = 'Payment notice' then 'app_payment'
      when l.entity in ('KYC document', 'Loan payout', 'Daily report', 'Device') or (l.entity = 'User settings' and l.record_id = p_user::text) then null
      else 'other' end as key, l.entity, l.action, l.record_id,
      -- Only these ids are certain to be ids of a row; a setting has other ones.
      case when l.entity in ('Transaction', 'Loan') then l.record_id::uuid end as item, l.reference
    from public.audit_logs l where l.actor_id = p_user and l.at >= p_day::timestamp at time zone 'Africa/Addis_Ababa' and l.at < (p_day + 1)::timestamp at time zone 'Africa/Addis_Ababa') q
  where q.key is not null;
$$;

-- The lines of the report. Money counts only when the entry is completed. A transfer has two entries and counts once.
create or replace function public.daily_figures(p_user uuid, p_day date) returns jsonb language sql stable security definer set search_path = public as $$
  with a as (select * from public.daily_acts(p_user, p_day)),
  t as (select x.* from public.transactions x where x.id in (select item from a where key = 'tx') and not (x.tx_type = 'transfer' and x.balance_after > x.balance_before)),
  lines as (
    select 'tx_' || tx_type as k, count(*) as n, sum(amount) as a from t where status = 'Completed' group by 1
    union all select case when balance_after > balance_before then 'cash_in' else 'cash_out' end, count(*), sum(amount) from t
      where status = 'Completed' and payment_gateway = 'Cash' and tx_type in ('deposit', 'withdrawal', 'reversal') group by 1
    union all select case status when 'Pending' then 'tx_wait' else 'tx_refused' end, count(*), sum(amount) from t where status <> 'Completed' group by 1
    union all select q.key, count(*), sum(x.amount) from (select distinct key, item from a where key in ('ok_tx', 'no_tx')) q join public.transactions x on x.id = q.item
      where not (x.tx_type = 'transfer' and x.balance_after > x.balance_before) group by 1
    union all select q.key, count(*), sum(l.principal) from (select distinct key, item from a where key in ('new_loan', 'ok_loan', 'no_loan')) q join public.loans l on l.id = q.item group by 1
    union all select key, count(distinct (entity, record_id)), null from a where key not in ('tx', 'ok_tx', 'no_tx', 'new_loan', 'ok_loan', 'no_loan') group by 1)
  select coalesce(jsonb_agg(jsonb_build_object('k', k, 'n', n, 'a', a) order by k), '[]'::jsonb) from lines;
$$;

-- Everybody sees their own reports. A branch manager and an auditor see their branch, a General Manager their branches, a Super Admin all.
create or replace function public.sees_daily(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = any(public.my_gm_branches()), false)
    or coalesce(p_branch = public.my_branch() and (public.has_permission('branch.approve') or public.has_permission('audit.read_only')), false);
$$;
-- The branch manager approves. The report of a person who approves in the branch goes to the General Manager. Nobody approves their own.
create or replace function public.may_check_daily(r public.daily_reports) returns boolean language sql stable security definer set search_path = public as $$
  select r.user_id is distinct from public.second_person() and (public.is_super_admin() or (r.department <> 'super_admin' and (coalesce(r.branch_id = any(public.my_gm_branches()), false)
    or coalesce(r.branch_id = public.my_branch() and public.has_permission('branch.approve') and not public.staff_base_permission(r.user_id, 'branch.approve'), false))));
$$;
create or replace function public.daily_checkers(r public.daily_reports) returns uuid[] language plpgsql stable security definer set search_path = public as $$
declare v uuid[] := '{}';
begin
  if r.department <> 'super_admin' then
    if not coalesce(public.staff_base_permission(r.user_id, 'branch.approve'), false) then v := array(select unnest(public.staff_who_can('branch.approve', r.branch_id)) except select unnest(public.super_admins())); end if;
    if cardinality(array_remove(v, r.user_id)) = 0 then v := array[public.general_manager_of(r.branch_id)]; end if;
  end if;
  v := array_remove(array_remove(v, r.user_id), null);
  return case when cardinality(v) > 0 then v else array_remove(public.super_admins(), r.user_id) end;
end $$;

-- Like notify_users, but the clock of the portal can run while the person who gets the message is signed in.
create or replace function public.daily_tell(p_users uuid[], p_kind text, p_title text, p_body text, p_ref uuid) returns void language sql security definer set search_path = public as $$
  insert into public.notifications(user_id, kind, title, body, ref_id) select p.id, p_kind, p_title, p_body, p_ref from public.profiles p left join public.notification_settings s on s.user_id = p.id
  where p.id = any(p_users) and p.account_status = 'active' and p.role <> 'customer' and not (p_kind = any(coalesce(s.muted, '{}')));
$$;
create or replace function public.daily_date(p_day date) returns text language sql immutable set search_path = public as $$ select to_char(p_day, 'FMDD Mon YYYY') $$;
create or replace function public.report_start(p_kind text, p_day date) returns date language plpgsql stable security definer set search_path = public as $$
declare v_since integer := (extract(month from p_day)::integer - (select financial_year_month from public.org_settings where id) + 12) % 12;
begin
  -- Quarters and years follow the financial year. A week starts on Monday.
  return case p_kind when 'day' then p_day when 'week' then date_trunc('week', p_day)::date when 'month' then date_trunc('month', p_day)::date
    when 'quarter' then (date_trunc('month', p_day) - make_interval(months => v_since % 3))::date when 'year' then (date_trunc('month', p_day) - make_interval(months => v_since))::date end;
end $$;
create or replace function public.report_end(p_kind text, p_start date) returns date language sql immutable set search_path = public as $$
  select (p_start + case p_kind when 'day' then interval '1 day' when 'week' then interval '7 days' when 'month' then interval '1 month' when 'quarter' then interval '3 months' else interval '1 year' end)::date - 1;
$$;
create or replace function public.branch_works_on(p_branch uuid, p_day date) returns boolean language sql stable security definer set search_path = public as $$
  select not exists (select 1 from public.calendar_rules c where c.status = 'Active' and c.operating_state <> 'open' and c.start_date <= p_day and (c.branch_ids is null or p_branch = any(c.branch_ids)) and public.calendar_rule_occurs(c, p_day)
    and not (c.operating_state = 'manager_decision' and exists (select 1 from public.calendar_decisions d where d.rule_id = c.id and d.branch_id = p_branch and d.work_date = p_day and d.decision = 'open')));
$$;

create or replace function public.make_daily_report(p_user uuid, p_day date) returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  insert into public.daily_reports(day, user_id, full_name, department, branch_id, figures, acts)
    select p_day, p.id, coalesce(p.full_name, 'Staff member'), p.role, case when p.role <> 'super_admin' then p.branch_id end, public.daily_figures(p.id, p_day), (select count(*) from public.daily_acts(p.id, p_day)) from public.profiles p where p.id = p_user and p.role <> 'customer'
    on conflict (user_id, day) do nothing returning id into v_id;
  return v_id;
end $$;

-- The reports of one day. It runs at the set time, and once more after midnight for work done later that day.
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
  return n;
end $$;

-- When a week, month, quarter or year ends, the managers hear how many of its daily reports are approved.
create or replace function public.daily_periods_end(p_day date) returns void language plpgsql security definer set search_path = public as $$
declare v_kinds text[]; v_names text; v_body text; b record;
begin
  select array_agg(k order by o), string_agg(case k when 'week' then 'weekly' when 'month' then 'monthly' when 'quarter' then 'quarterly' else 'yearly' end, ', ' order by o) into v_kinds, v_names
    from unnest(array['week', 'month', 'quarter', 'year']) with ordinality q(k, o) where public.report_end(k, public.report_start(k, p_day)) = p_day;
  if v_kinds is null then return; end if;
  for b in select br.id, br.name, false as every from public.branches br union all select null, 'all branches', true loop
    select string_agg('The ' || q.k || ' to ' || public.daily_date(p_day) || ': ' || q.ok || ' of ' || q.n || ' daily reports are approved.', ' ' order by q.o) into v_body
      from (select k.k, k.o, count(*) as n, count(*) filter (where d.status = 'Approved') as ok from unnest(v_kinds) with ordinality k(k, o)
        join public.daily_reports d on d.day between public.report_start(k.k, p_day) and p_day and (b.every or d.branch_id = b.id) group by 1, 2) q;
    continue when v_body is null;
    perform public.daily_tell(case when b.every then public.super_admins() else array(select unnest(public.staff_who_can('branch.approve', b.id) || public.general_manager_of(b.id)) except select unnest(public.super_admins())) end, 'result',
      upper(left(v_names, 1)) || substr(v_names, 2) || ' report of ' || b.name || ' is ready', v_body || ' Open Reports, Daily Reports.', null);
  end loop;
end $$;

-- Called by the clock. It makes what is due and catches up after a pause of up to 7 days.
create or replace function public.make_daily_reports() returns integer language plpgsql security definer set search_path = public as $$
declare s jsonb := (select daily_reports from public.org_settings where id); t date := public.business_today(); v_last date; d date; n integer := 0;
begin
  if not (s->>'on')::boolean then return 0; end if;
  insert into public.daily_report_days(day, closed_at) select t - 1, now() where not exists (select 1 from public.daily_report_days);
  v_last := case when (now() at time zone 'Africa/Addis_Ababa')::time >= (s->>'time')::time then t else t - 1 end;
  for d in select g::date from generate_series(greatest((select max(day) from public.daily_report_days) + 1, t - 7), v_last, interval '1 day') g loop
    n := n + public.daily_reports_of(d); insert into public.daily_report_days(day) values (d) on conflict do nothing;
  end loop;
  for d in select day from public.daily_report_days where closed_at is null and day < t order by day loop
    n := n + public.daily_reports_of(d); perform public.daily_periods_end(d); update public.daily_report_days set closed_at = now() where day = d;
  end loop;
  return n;
end $$;

/* ---------- what the staff page calls ---------- */

create or replace function public.daily_row(r public.daily_reports) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', r.id, 'day', r.day, 'name', r.full_name, 'department', r.department, 'branch', coalesce((select name from public.branches where id = r.branch_id), 'Head office'), 'status', r.status, 'note', r.note,
    'submitted_at', r.submitted_at, 'reviewed_at', r.reviewed_at, 'review_note', r.review_note, 'reviewer', (select full_name from public.profiles where id = r.reviewed_by), 'mine', r.user_id is not distinct from auth.uid());
$$;

create or replace function public.daily_reports_page() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_super boolean := public.is_super_admin(); t date := public.business_today();
begin
  perform public.require_staff();
  return jsonb_build_object('today', t, 'settings', (select daily_reports from public.org_settings where id), 'super', v_super,
    'has_today', exists (select 1 from public.daily_reports where user_id = auth.uid() and day = t),
    'mine', coalesce((select jsonb_agg(public.daily_row(r) order by r.day desc) from public.daily_reports r where r.user_id = auth.uid() and (r.status in ('Draft', 'Returned') or r.day > t - 14)), '[]'::jsonb),
    'waiting', coalesce((select jsonb_agg(public.daily_row(r) order by r.day, r.submitted_at) from public.daily_reports r where r.status = 'Submitted' and public.may_check_daily(r)), '[]'::jsonb),
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name) from public.branches b where public.sees_daily(b.id)), '[]'::jsonb));
end $$;

create or replace function public.daily_report(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r public.daily_reports%rowtype; f jsonb;
begin
  perform public.require_staff();
  select * into r from public.daily_reports where id = p_id;
  if not found or not (r.user_id is not distinct from auth.uid() or public.sees_daily(r.branch_id)) then raise exception 'You cannot open this report' using errcode = '42501'; end if;
  -- Until it is approved the report shows the work as it is now.
  f := case when r.status = 'Approved' or r.user_id is null then r.figures else public.daily_figures(r.user_id, r.day) end;
  return public.daily_row(r) || jsonb_build_object('figures', f, 'seen', md5(f::text), 'can_submit', r.user_id = auth.uid() and r.status in ('Draft', 'Returned'), 'can_check', r.status = 'Submitted' and public.may_check_daily(r),
    'entries', coalesce((select jsonb_agg(q.j order by q.at desc) from (select a.at, jsonb_build_object('at', a.at, 'key', a.key, 'action', a.action, 'reference', a.reference, 'type', x.tx_type, 'amount', x.amount, 'status', x.status, 'member', m.full_name) as j
      from public.daily_acts(r.user_id, r.day) a left join public.transactions x on a.entity = 'Transaction' and x.id = a.item left join public.members m on m.id = x.member_id order by a.at desc limit 200) q), '[]'::jsonb));
end $$;

create or replace function public.make_my_daily_report() returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform public.require_staff();
  if not (select (daily_reports->>'on')::boolean from public.org_settings where id) then raise exception 'Daily reports are switched off' using errcode = '22023'; end if;
  select id into v_id from public.daily_reports where user_id = auth.uid() and day = public.business_today();
  if v_id is null then v_id := public.make_daily_report(auth.uid(), public.business_today()); end if;
  return v_id;
end $$;

create or replace function public.submit_daily_report(p_id uuid, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare r public.daily_reports%rowtype;
begin
  perform public.require_staff();
  select * into r from public.daily_reports where id = p_id for update;
  if not found or r.user_id is distinct from auth.uid() then raise exception 'You can only submit your own report' using errcode = '42501'; end if;
  if r.status not in ('Draft', 'Returned') then raise exception 'This report is already submitted' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_note, ''))) > 1000 then raise exception 'The note can have up to 1000 characters' using errcode = '22023'; end if;
  update public.daily_reports set status = 'Submitted', submitted_at = now(), note = nullif(btrim(coalesce(p_note, '')), ''), figures = public.daily_figures(r.user_id, r.day),
    acts = (select count(*) from public.daily_acts(r.user_id, r.day)) where id = r.id returning * into r;
  perform public.notify_users(public.daily_checkers(r), 'waiting_report', 'Daily report to approve', r.full_name || ', ' || public.daily_date(r.day) || '. Open Reports, Daily Reports.', r.id);
end $$;

-- p_seen is the mark of the figures on the screen of the checker, so nobody approves figures they have not seen.
create or replace function public.decide_daily_report(p_id uuid, p_yes boolean, p_note text default null, p_seen text default null) returns void language plpgsql security definer set search_path = public as $$
declare r public.daily_reports%rowtype; f jsonb; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  perform public.require_staff();
  select * into r from public.daily_reports where id = p_id for update;
  if not found or r.status <> 'Submitted' then raise exception 'This report is not waiting for approval' using errcode = '22023'; end if;
  if not public.may_check_daily(r) then
    raise exception '%', case when r.user_id = auth.uid() then 'This is your own report, so another person must approve it' else 'The branch manager approves this report. The report of the branch manager goes to the General Manager' end using errcode = '42501';
  end if;
  if p_yes is null then raise exception 'Choose a decision' using errcode = '22023'; end if;
  if length(v_note) > 300 or (not p_yes and length(coalesce(v_note, '')) < 5) then raise exception 'Write what must be corrected, 5 to 300 characters' using errcode = '22023'; end if;
  if p_yes then
    f := case when r.user_id is null then r.figures else public.daily_figures(r.user_id, r.day) end;
    if p_seen is distinct from md5(f::text) then raise exception 'The figures changed since you opened this report. Close it and open it again' using errcode = '22023'; end if;
    update public.daily_reports set status = 'Approved', figures = f, acts = greatest(r.acts, (select count(*) from public.daily_acts(r.user_id, r.day))), reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = r.id;
  else
    update public.daily_reports set status = 'Returned', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = r.id;
  end if;
  perform public.notify_users(array[r.user_id], case when p_yes then 'result' else 'my_report' end, 'Your daily report of ' || public.daily_date(r.day) || case when p_yes then ' is approved' else ' came back' end,
    case when p_yes then 'It is registered.' || coalesce(' ' || v_note, '') else v_note || ' Correct it and submit it again.' end, r.id);
end $$;

-- The registered reports of a day, week, month, quarter or year. Only approved daily reports are added up; the others are counted.
create or replace function public.report_book(p_kind text, p_day date, p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_from date; v_to date; v_part text;
begin
  perform public.require_staff();
  if p_kind is null or p_kind not in ('day', 'week', 'month', 'quarter', 'year') or p_day is null then raise exception 'Choose the period' using errcode = '22023'; end if;
  v_from := public.report_start(p_kind, p_day); v_to := public.report_end(p_kind, v_from);
  v_part := case p_kind when 'week' then 'day' when 'month' then 'week' when 'quarter' then 'month' when 'year' then 'quarter' end;
  return (with seen as materialized (select b.id from public.branches b where public.sees_daily(b.id)),
    r as materialized (select d.* from public.daily_reports d where d.day between v_from and v_to and (p_branch is null or d.branch_id = p_branch)
      and (d.user_id = auth.uid() or d.branch_id in (select id from seen) or public.is_super_admin())),
    sums as (select r.user_id, r.full_name, r.department, r.branch_id, x.k, sum(x.n) as n, sum(x.a) as a from r, jsonb_to_recordset(r.figures) x(k text, n numeric, a numeric) where r.status = 'Approved' group by 1, 2, 3, 4, 5),
    people as (select user_id, full_name, department, branch_id, count(*) as n, count(*) filter (where status = 'Approved') as ok, count(*) filter (where status = 'Submitted') as wait, (array_agg(id))[1] as id, (array_agg(status))[1] as status from r group by 1, 2, 3, 4)
    select jsonb_build_object('kind', p_kind, 'from', v_from, 'to', v_to,
      'people', coalesce((select jsonb_agg(jsonb_build_object('name', p.full_name, 'department', p.department, 'branch', coalesce(b.name, 'Head office'), 'reports', p.n, 'approved', p.ok, 'waiting', p.wait,
          'id', case when p_kind = 'day' then p.id end, 'status', case when p_kind = 'day' then p.status end,
          'lines', coalesce((select jsonb_agg(jsonb_build_object('k', s.k, 'n', s.n, 'a', s.a)) from sums s where s.user_id is not distinct from p.user_id and s.full_name = p.full_name and s.department = p.department and s.branch_id is not distinct from p.branch_id), '[]'::jsonb))
        order by b.name nulls first, p.department, p.full_name) from people p left join public.branches b on b.id = p.branch_id), '[]'::jsonb),
      'parts', case when v_part is null then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('kind', v_part, 'from', greatest(q.s, v_from), 'to', least(public.report_end(v_part, q.s), v_to), 'reports', q.n, 'approved', q.ok, 'lines', q.lines) order by q.s)
        from (select z.s, count(*) as n, count(*) filter (where z.status = 'Approved') as ok,
            coalesce((select jsonb_agg(jsonb_build_object('k', y.k, 'n', y.n, 'a', y.a)) from (select x.k, sum(x.n) as n, sum(x.a) as a from r r2, jsonb_to_recordset(r2.figures) x(k text, n numeric, a numeric)
              where r2.status = 'Approved' and public.report_start(v_part, r2.day) = z.s group by 1) y), '[]'::jsonb) as lines
          from (select r.*, public.report_start(v_part, r.day) as s from r) z group by z.s) q), '[]'::jsonb) end));
end $$;

create or replace function public.save_daily_reports(p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare v_on boolean := coalesce((p->>'on')::boolean, false);
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Choose the time of the day' using errcode = '22023'; end if;
  -- Switched on again: start with today, not with the days in between.
  if v_on and not (select (daily_reports->>'on')::boolean from public.org_settings where id) then
    insert into public.daily_report_days(day, closed_at) values (public.business_today() - 1, now()) on conflict (day) do update set closed_at = now();
  end if;
  update public.org_settings set daily_reports = jsonb_build_object('on', v_on, 'time', p->>'time', 'empty', coalesce((p->>'empty')::boolean, false)), updated_by = auth.uid(), updated_at = now() where id;
end $$;

-- The numbers in the menu: my own reports to submit, and reports I can approve.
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
    'reports_mine', (select count(*) from public.daily_reports where user_id = auth.uid() and status in ('Draft', 'Returned')),
    'reports_check', (select count(*) from public.daily_reports r where r.status = 'Submitted' and public.may_check_daily(r)));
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

create or replace function public.run_due_batch_jobs(p_source text) returns integer language plpgsql security definer set search_path = public as $$
declare j public.batch_jobs%rowtype; n integer := 0; v timestamptz;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('batch-jobs', 0)) then return 0; end if;
  update public.batch_clock set last_tick = now(), source = p_source where id;
  for j in select * from public.batch_jobs where status = 'Active' and next_run_at <= now() order by next_run_at limit 20 loop
    perform public.batch_execute(j.id, null);
    v := public.batch_next(j, now());
    update public.batch_jobs set next_run_at = v, status = case when v is null then 'Finished' else 'Active' end where id = j.id;
    n := n + 1;
  end loop;
  -- The daily reports use the same clock. A problem there must not stop the jobs.
  begin perform public.make_daily_reports();
  exception when others then raise warning 'Daily reports: %', sqlerrm; end;
  return n;
end $$;

create or replace function public.save_notification_settings(p_muted text[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'Sign in first' using errcode = '42501'; end if;
  if not coalesce(p_muted, '{}') <@ array['waiting_tx', 'waiting_member', 'waiting_account', 'waiting_loan', 'waiting_report', 'my_report', 'result', 'money', 'account', 'loan'] then raise exception 'Unknown choice' using errcode = '22023'; end if;
  insert into public.notification_settings(user_id, muted) values (auth.uid(), coalesce(p_muted, '{}')) on conflict (user_id) do update set muted = excluded.muted, updated_at = now();
end; $$;

revoke all on function public.daily_acts(uuid, date), public.daily_figures(uuid, date), public.sees_daily(uuid), public.may_check_daily(public.daily_reports), public.daily_checkers(public.daily_reports),
  public.daily_tell(uuid[], text, text, text, uuid), public.daily_date(date), public.report_start(text, date), public.report_end(text, date), public.branch_works_on(uuid, date), public.make_daily_report(uuid, date),
  public.daily_reports_of(date), public.daily_periods_end(date), public.make_daily_reports(), public.daily_row(public.daily_reports) from public, anon, authenticated;
revoke all on function public.daily_reports_page(), public.daily_report(uuid), public.make_my_daily_report(), public.submit_daily_report(uuid, text), public.decide_daily_report(uuid, boolean, text, text),
  public.report_book(text, date, uuid), public.save_daily_reports(jsonb) from public, anon;
grant execute on function public.daily_reports_page(), public.daily_report(uuid), public.make_my_daily_report(), public.submit_daily_report(uuid, text), public.decide_daily_report(uuid, boolean, text, text),
  public.report_book(text, date, uuid), public.save_daily_reports(jsonb) to authenticated;
