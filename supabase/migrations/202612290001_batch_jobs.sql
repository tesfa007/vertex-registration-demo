-- Batch jobs: a Super Admin sets up work that the system does by itself at a chosen time (Settings & Configuration, Batch Job).
-- A job reminds, prepares or tidies up. It never moves money: an interest list still needs its approval.

create table if not exists public.batch_jobs (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 3 and 80),
  kind text not null check (kind in ('loan_due', 'loan_late', 'saving_behind', 'member_message', 'staff_late', 'staff_work', 'savings_interest', 'backup_reminder', 'tidy')),
  params jsonb not null default '{}',
  branch_id uuid references public.branches(id),
  pattern text not null check (pattern in ('once', 'daily', 'weekly', 'monthly')),
  run_time time not null,
  week_day integer check (week_day between 1 and 7),
  month_day integer check (month_day between 1 and 31),
  start_date date not null,
  end_date date,
  status text not null default 'Active' check (status in ('Active', 'Paused', 'Finished', 'Removed')),
  next_run_at timestamptz,
  created_by uuid references public.profiles(id), created_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id), updated_at timestamptz not null default now()
);
create index if not exists idx_batch_jobs_due on public.batch_jobs(next_run_at) where status = 'Active';
create table if not exists public.batch_runs (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.batch_jobs(id),
  started_at timestamptz not null default now(), finished_at timestamptz,
  status text not null check (status in ('Done', 'Nothing to do', 'Failed')),
  done integer not null default 0, summary text not null default '',
  run_by uuid references public.profiles(id)
);
create index if not exists idx_batch_runs_job on public.batch_runs(job_id, started_at desc);
-- What a member was reminded of last, so nobody gets the same reminder twice.
create table if not exists public.batch_told (kind text not null, ref uuid not null, mark text not null, told_on date not null, primary key (kind, ref));
create table if not exists public.batch_clock (id boolean primary key default true check (id), last_tick timestamptz, source text);
insert into public.batch_clock(id) values (true) on conflict do nothing;
alter table public.batch_jobs enable row level security; alter table public.batch_runs enable row level security;
alter table public.batch_told enable row level security; alter table public.batch_clock enable row level security;
revoke all on public.batch_jobs, public.batch_runs, public.batch_told, public.batch_clock from public, anon, authenticated;
grant all on public.batch_jobs, public.batch_runs, public.batch_told, public.batch_clock to service_role;

-- The next time of a job after a moment, on the clock of Addis Ababa. A month without the chosen day uses its last day.
create or replace function public.batch_next(j public.batch_jobs, p_after timestamptz) returns timestamptz language plpgsql stable set search_path = public as $$
declare d date := greatest(j.start_date, (p_after at time zone 'Africa/Addis_Ababa')::date); v timestamptz;
begin
  for i in 0..62 loop
    exit when j.end_date is not null and d > j.end_date;
    exit when j.pattern = 'once' and d > j.start_date;
    if j.pattern in ('once', 'daily') or (j.pattern = 'weekly' and extract(isodow from d) = j.week_day)
       or (j.pattern = 'monthly' and extract(day from d) = least(j.month_day, extract(day from date_trunc('month', d) + interval '1 month - 1 day'))) then
      v := (d + j.run_time) at time zone 'Africa/Addis_Ababa';
      if v > p_after then return v; end if;
    end if;
    d := d + 1;
  end loop;
  return null;
end $$;

-- Preparing a list, for a person or for a job. The job works in the name of whoever set it up.
CREATE OR REPLACE FUNCTION public.prepare_posting_as(p_kind text, p_period date, p_rate numeric, p_by uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_id uuid; v_start date; v_end date; v_days integer; z timestamptz; a timestamptz;
begin
  if p_period is null then raise exception 'Choose the period' using errcode = '22023'; end if;
  if p_kind = 'savings_interest' then
    v_start := date_trunc('month', p_period)::date; v_end := (v_start + interval '1 month')::date;
    if v_end > public.business_today() then raise exception 'This month has not ended yet' using errcode = '22023'; end if;
    p_rate := null;
  elsif p_kind = 'dividend' then
    v_start := date_trunc('year', p_period)::date; v_end := (v_start + interval '1 year')::date;
    if v_start > public.business_today() then raise exception 'This year has not started yet' using errcode = '22023'; end if;
    if p_rate is null or p_rate <= 0 or p_rate > 100 then raise exception 'Enter a dividend between 0 and 100 percent' using errcode = '22023'; end if;
  else raise exception 'Unknown list' using errcode = '22023'; end if;
  if exists (select 1 from public.posting_runs where kind = p_kind and period = v_start and status <> 'Rejected') then
    raise exception 'This period is already prepared or paid' using errcode = '22023';
  end if;
  a := v_start::timestamp at time zone 'Africa/Addis_Ababa'; z := v_end::timestamp at time zone 'Africa/Addis_Ababa'; v_days := v_end - v_start;
  insert into public.posting_runs(kind, period, rate, prepared_by) values (p_kind, v_start, p_rate, p_by) returning id into v_id;

  if p_kind = 'savings_interest' then
    insert into public.posting_lines(run_id, account_id, base, amount)
    select v_id, q.id, round(q.days / v_days, 2), round(q.days * q.interest_rate / 100 / 365, 2) from (
      select x.id, x.interest_rate,
        greatest((x.balance - coalesce(m.later, 0)) * v_days - coalesce(m.missing, 0), 0) as days
      from public.accounts x join public.members mm on mm.id = x.member_id and mm.kyc_status = 'verified'
      left join lateral (select sum(s.v) filter (where s.created_at >= z) as later,
          sum(s.v * (s.day - v_start)) filter (where s.created_at < z) as missing
        from (select created_at, day, case side when 'Credit' then amount else -amount end as v from public.ledger_lines
          where account_id = x.id and class = 'Liability' and created_at >= a) s) m on true
      where x.status in ('Verified', 'Debit Suspension')) q
    where round(q.days * q.interest_rate / 100 / 365, 2) > 0;
  else
    insert into public.posting_lines(run_id, account_id, base, amount)
    select v_id, s.account_id, sum(s.total_amount), round(sum(s.total_amount) * p_rate / 100, 2)
    from public.shares s join public.accounts x on x.id = s.account_id and x.status in ('Verified', 'Debit Suspension')
    join public.members mm on mm.id = s.member_id and mm.kyc_status = 'verified'
    where s.status = 'Verified' and s.created_at < z group by s.account_id having round(sum(s.total_amount) * p_rate / 100, 2) > 0;
  end if;
  if not found then raise exception 'There is nothing to pay for this period' using errcode = '22023'; end if;
  update public.posting_runs set (members, total) = (select count(*), sum(amount) from public.posting_lines where run_id = v_id) where id = v_id;
  return v_id;
end; $function$;

create or replace function public.prepare_posting(p_kind text, p_period date, p_rate numeric default null) returns uuid language plpgsql security definer set search_path = public as $$
begin
  if not public.can_prepare_postings() then raise exception 'Your access does not include interest and dividends' using errcode = '42501'; end if;
  return public.prepare_posting_as(p_kind, p_period, p_rate, auth.uid());
end $$;

-- Does the work of one job and says what was done: {n, text}.
create or replace function public.batch_do(j public.batch_jobs) returns jsonb language plpgsql security definer set search_path = public as $$
declare x record; n integer := 0; v_no_app integer := 0; v_days integer := (j.params->>'days')::integer; v_every integer := (j.params->>'every')::integer;
  t date := public.business_today(); v_id uuid; v_text text; v_month date; v_more integer; v_branches integer := 0;
  c_money constant text := 'FM999,999,999,990.00';
begin
  if j.kind = 'loan_due' then
    for x in select l.id, m.user_id, coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as number, q.due_on, least(p.payment, l.outstanding_balance + public.loan_interest_due(l)) as amount
      from public.loans l join public.members m on m.id = l.member_id
      cross join lateral (select public.loan_months_due(l) + 1 as k) k
      cross join lateral (select (l.disbursed_on + make_interval(months => k.k))::date as due_on) q
      cross join lateral public.loan_plan(l, k.k) p
      where l.status = 'Active' and l.outstanding_balance > 0 and l.disbursed_on is not null and k.k <= l.term_months and q.due_on between t and t + v_days
        and (j.branch_id is null or l.branch_id = j.branch_id) and public.loan_missed(l, k.k) > 0 and (public.loan_late(l)->>'days')::integer = 0
        and not exists (select 1 from public.batch_told b where b.kind = j.kind and b.ref = l.id and b.mark = q.due_on::text)
    loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      perform public.tell_member(x.user_id, 'loan', 'Loan payment on ' || to_char(x.due_on, 'FMDD Mon YYYY'), 'ETB ' || to_char(x.amount, c_money) || ' for loan ' || x.number || ' is due on ' || to_char(x.due_on, 'FMDD Mon YYYY') || '. You can pay in the app or at your branch.', x.id);
      insert into public.batch_told values (j.kind, x.id, x.due_on::text, t) on conflict (kind, ref) do update set mark = excluded.mark, told_on = excluded.told_on;
      n := n + 1;
    end loop;
    v_text := n || case when n = 1 then ' member' else ' members' end || ' reminded of a loan payment';

  elsif j.kind = 'loan_late' then
    for x in select l.id, m.user_id, coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as number, (q.late->>'days')::integer as days, (q.late->>'overdue')::numeric as overdue
      from public.loans l join public.members m on m.id = l.member_id cross join lateral (select public.loan_late(l) as late) q
      where l.status = 'Active' and (q.late->>'days')::integer >= v_days and (j.branch_id is null or l.branch_id = j.branch_id)
        and not exists (select 1 from public.batch_told b where b.kind = j.kind and b.ref = l.id and b.told_on > t - v_every)
    loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      perform public.tell_member(x.user_id, 'loan', 'Your loan payment is late', 'Loan ' || x.number || ' is ' || x.days || case when x.days = 1 then ' day' else ' days' end || ' late. ETB ' || to_char(x.overdue, c_money) || ' is due now. Please pay in the app or at your branch.', x.id);
      insert into public.batch_told values (j.kind, x.id, 'late', t) on conflict (kind, ref) do update set mark = excluded.mark, told_on = excluded.told_on;
      n := n + 1;
    end loop;
    v_text := n || case when n = 1 then ' member' else ' members' end || ' reminded of a late loan';

  elsif j.kind = 'saving_behind' then
    for x in select m.id, m.user_id, s.behind from public.saving_status(j.branch_id, null) s join public.members m on m.id = s.member_id
      where s.behind > 0 and not exists (select 1 from public.batch_told b where b.kind = j.kind and b.ref = m.id and b.told_on > t - v_every)
    loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      perform public.tell_member(x.user_id, 'account', 'Your monthly saving', 'ETB ' || to_char(x.behind, c_money) || ' of your monthly saving is still open. You can pay it in the app or at your branch.', x.id);
      insert into public.batch_told values (j.kind, x.id, 'behind', t) on conflict (kind, ref) do update set mark = excluded.mark, told_on = excluded.told_on;
      n := n + 1;
    end loop;
    v_text := n || case when n = 1 then ' member' else ' members' end || ' reminded of the monthly saving';

  elsif j.kind = 'member_message' then
    for x in select m.id, m.user_id from public.members m where m.kyc_status = 'verified' and (j.branch_id is null or m.branch_id = j.branch_id) loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      perform public.tell_member(x.user_id, 'account', j.params->>'title', j.params->>'text', x.id); n := n + 1;
    end loop;
    v_text := 'Message sent to ' || n || case when n = 1 then ' member' else ' members' end;

  elsif j.kind = 'staff_late' then
    for x in select b.id, b.name, count(*)::integer as k, sum((q.late->>'overdue')::numeric) as overdue
      from public.loans l join public.branches b on b.id = l.branch_id cross join lateral (select public.loan_late(l) as late) q
      where l.status = 'Active' and (q.late->>'days')::integer >= v_days and (j.branch_id is null or l.branch_id = j.branch_id) group by b.id, b.name
    loop
      perform public.notify_users(public.staff_who_can('loans.process_branch', x.id), 'waiting_loan', 'Late loans in ' || x.name,
        x.k || case when x.k = 1 then ' loan is ' else ' loans are ' end || v_days || case when v_days = 1 then ' day' else ' days' end || ' or more late. ETB ' || to_char(x.overdue, c_money) || ' is due. Open Loan, Loan Performance.', null);
      n := n + x.k; v_branches := v_branches + 1;
    end loop;
    v_text := case when n = 0 then 'No loan is that late' else n || case when n = 1 then ' late loan' else ' late loans' end || ' reported to the staff of ' || v_branches || case when v_branches = 1 then ' branch' else ' branches' end end;

  elsif j.kind = 'staff_work' then
    for x in select b.id, b.name, sum(w.k)::integer as k, string_agg(w.k || ' ' || case when w.k = 1 then rtrim(w.what, 's') else w.what end, ', ' order by w.pos) as list
      from public.branches b cross join lateral (
        select 1 as pos, 'transactions' as what, count(*) as k from public.transactions where status = 'Pending' and branch_id = b.id and created_at < now() - make_interval(days => v_days)
        union all select 2, 'members', count(*) from public.members where kyc_status in ('pending', 'kyc_waiting') and branch_id = b.id and created_at < now() - make_interval(days => v_days)
        union all select 3, 'accounts', count(*) from public.accounts where status in ('New', 'Pending') and branch_id = b.id and created_at < now() - make_interval(days => v_days)
        union all select 4, 'shares', count(*) from public.shares where status = 'Pending' and branch_id = b.id and created_at < now() - make_interval(days => v_days)
        union all select 5, 'loans', count(*) from public.loans where status in ('Pending', 'Approved') and branch_id = b.id and created_at < now() - make_interval(days => v_days)) w
      where w.k > 0 and (j.branch_id is null or b.id = j.branch_id) group by b.id, b.name
    loop
      perform public.notify_users(public.staff_who_can('branch.approve', x.id), 'waiting_tx', 'Work is waiting in ' || x.name, 'Waiting for more than ' || v_days || case when v_days = 1 then ' day: ' else ' days: ' end || x.list || '.', null);
      n := n + x.k; v_branches := v_branches + 1;
    end loop;
    v_text := case when n = 0 then 'Nothing waits that long' else n || case when n = 1 then ' task' else ' tasks' end || ' reported to the staff of ' || v_branches || case when v_branches = 1 then ' branch' else ' branches' end end;

  elsif j.kind = 'savings_interest' then
    v_month := (date_trunc('month', t) - interval '1 month')::date;
    if exists (select 1 from public.posting_runs where kind = 'savings_interest' and period = v_month and status <> 'Rejected') then
      v_text := 'The list of ' || to_char(v_month, 'FMMonth YYYY') || ' was already prepared';
    else
      begin
        v_id := public.prepare_posting_as('savings_interest', v_month, null, coalesce(j.updated_by, j.created_by));
      exception when sqlstate '22023' then v_text := sqlerrm; end;
      if v_id is not null then
        select members, 'Interest of ' || to_char(v_month, 'FMMonth YYYY') || ' prepared for ' || members || case when members = 1 then ' account' else ' accounts' end || ', ETB ' || to_char(total, c_money) || '. It waits for approval' into n, v_text from public.posting_runs where id = v_id;
        perform public.notify_users(public.super_admins(), 'waiting_tx', 'Interest list to approve', v_text || '. Open Finance, Interest and Dividends.', v_id);
      end if;
    end if;

  elsif j.kind = 'backup_reminder' then
    select t - (max(at) at time zone 'Africa/Addis_Ababa')::date into v_more from public.audit_logs where entity = 'Backup';
    if v_more is null or v_more >= v_days then
      n := cardinality(public.super_admins());
      perform public.notify_users(public.super_admins(), 'result', 'Time for a backup', case when v_more is null then 'No backup has been downloaded yet.' else 'The last backup is ' || v_more || ' days old.' end || ' Open Admin, Backup.', null);
      v_text := 'Super Admins reminded';
    else v_text := 'The last backup is new enough'; end if;

  elsif j.kind = 'tidy' then
    delete from public.member_link_codes where expires_at < now(); get diagnostics v_more = row_count; n := n + v_more;
    delete from public.member_pin_codes where expires_at < now(); get diagnostics v_more = row_count; n := n + v_more;
    v_text := n || case when n = 1 then ' old code' else ' old codes' end;
    delete from public.notifications where read_at is not null and created_at < now() - make_interval(days => v_days); get diagnostics v_more = row_count; n := n + v_more;
    v_text := v_text || ' and ' || v_more || ' read notifications removed';
  end if;
  if v_no_app > 0 then v_text := v_text || '. ' || v_no_app || case when v_no_app = 1 then ' member does' else ' members do' end || ' not use the app and got nothing'; end if;
  return jsonb_build_object('n', n, 'text', v_text);
end $$;

-- Runs one job and keeps the result. A failure is kept too and stops nothing else.
create or replace function public.batch_execute(p_id uuid, p_by uuid) returns jsonb language plpgsql security definer set search_path = public as $$
declare j public.batch_jobs%rowtype; r jsonb; v_start timestamptz := clock_timestamp(); v_status text;
begin
  select * into j from public.batch_jobs where id = p_id for update;
  begin
    r := public.batch_do(j); v_status := case when (r->>'n')::integer > 0 then 'Done' else 'Nothing to do' end;
  exception when others then
    r := jsonb_build_object('n', 0, 'text', left(sqlerrm, 300)); v_status := 'Failed';
    perform public.notify_users(public.super_admins(), 'result', 'Batch job failed', j.name || ': ' || left(sqlerrm, 200), j.id);
  end;
  insert into public.batch_runs(job_id, started_at, finished_at, status, done, summary, run_by) values (j.id, v_start, clock_timestamp(), v_status, (r->>'n')::integer, r->>'text', p_by);
  return r || jsonb_build_object('status', v_status);
end $$;

-- Every job whose time has come. Missed times (the database slept) are done once, not one by one.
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
  return n;
end $$;

-- The portal calls this when staff work, in case the clock of the database is not there. It only runs what is due.
create or replace function public.batch_tick() returns integer language plpgsql security definer set search_path = public as $$
begin
  perform public.require_staff();
  if exists (select 1 from public.batch_clock where last_tick > now() - interval '20 minutes') then return 0; end if;
  return public.run_due_batch_jobs('portal');
end $$;

create or replace function public.batch_log(p_action text, j public.batch_jobs) returns void language sql security definer set search_path = public as $$
  insert into public.audit_logs(actor_id, actor_name, actor_role, action, entity, record_id, reference, branch_id, changes)
  select id, full_name, role, p_action, 'Batch job', j.id::text, j.name, branch_id, '{}' from public.profiles where id = auth.uid();
$$;

-- Checks the form and gives the job back as a row, not saved yet.
create or replace function public.batch_read(p jsonb) returns public.batch_jobs language plpgsql stable security definer set search_path = public as $$
declare j public.batch_jobs%rowtype; v_days integer; v_every integer; v_low integer := 1; v_high integer;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin sets up batch jobs' using errcode = '42501'; end if;
  j.name := btrim(coalesce(p->>'name', '')); j.kind := p->>'kind'; j.pattern := p->>'pattern'; j.params := '{}';
  if length(j.name) not between 3 and 80 then raise exception 'Give the job a name of 3 to 80 characters' using errcode = '22023'; end if;
  if j.kind is null or j.kind not in ('loan_due', 'loan_late', 'saving_behind', 'member_message', 'staff_late', 'staff_work', 'savings_interest', 'backup_reminder', 'tidy') then raise exception 'Choose what the job does' using errcode = '22023'; end if;
  if j.pattern is null or j.pattern not in ('once', 'daily', 'weekly', 'monthly') then raise exception 'Choose how often the job runs' using errcode = '22023'; end if;
  begin
    j.run_time := (p->>'time')::time; j.start_date := coalesce(nullif(p->>'start', '')::date, public.business_today()); j.end_date := nullif(p->>'end', '')::date;
    j.week_day := case when j.pattern = 'weekly' then (p->>'week_day')::integer end; j.month_day := case when j.pattern = 'monthly' then (p->>'month_day')::integer end;
    v_days := nullif(p->>'days', '')::integer; v_every := nullif(p->>'every', '')::integer; j.branch_id := nullif(p->>'branch', '')::uuid;
  exception when others then raise exception 'Check the time, the dates and the numbers' using errcode = '22023'; end;
  if j.run_time is null then raise exception 'Choose the time' using errcode = '22023'; end if;
  if j.pattern = 'weekly' and (j.week_day is null or j.week_day not between 1 and 7) then raise exception 'Choose the day of the week' using errcode = '22023'; end if;
  if j.pattern = 'monthly' and (j.month_day is null or j.month_day not between 1 and 31) then raise exception 'Choose the day of the month' using errcode = '22023'; end if;
  if j.pattern = 'once' then j.end_date := null; end if;
  if j.end_date < j.start_date then raise exception 'The last day is before the first day' using errcode = '22023'; end if;
  if j.branch_id is not null and not exists (select 1 from public.branches where id = j.branch_id) then raise exception 'Choose the branch' using errcode = '22023'; end if;
  if j.kind in ('savings_interest', 'backup_reminder', 'tidy') then j.branch_id := null; end if;
  if j.kind in ('loan_due', 'loan_late', 'staff_late', 'staff_work', 'backup_reminder', 'tidy') then
    v_high := case j.kind when 'loan_due' then 14 when 'tidy' then 3650 else 365 end; if j.kind = 'tidy' then v_low := 90; end if;
    if v_days is null or v_days not between v_low and v_high then raise exception 'The number of days must be between % and %', v_low, v_high using errcode = '22023'; end if;
    j.params := j.params || jsonb_build_object('days', v_days);
  end if;
  if j.kind in ('loan_late', 'saving_behind') then
    if v_every is null or v_every not between 1 and 90 then raise exception 'The days between two reminders must be between 1 and 90' using errcode = '22023'; end if;
    j.params := j.params || jsonb_build_object('every', v_every);
  end if;
  if j.kind = 'member_message' then
    if length(btrim(coalesce(p->>'title', ''))) not between 3 and 80 or length(btrim(coalesce(p->>'text', ''))) not between 5 and 500 then raise exception 'Write a title and a message of up to 500 characters' using errcode = '22023'; end if;
    if j.pattern = 'daily' then raise exception 'A message to all members cannot go out every day' using errcode = '22023'; end if;
    j.params := jsonb_build_object('title', btrim(p->>'title'), 'text', btrim(p->>'text'));
  end if;
  return j;
end $$;

create or replace function public.save_batch_job(p_id uuid, p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare j public.batch_jobs%rowtype := public.batch_read(p); o public.batch_jobs%rowtype;
begin
  j.next_run_at := public.batch_next(j, now());
  if j.next_run_at is null then raise exception 'The job would never run. Choose a later date or time' using errcode = '22023'; end if;
  if p_id is null then
    insert into public.batch_jobs(name, kind, params, branch_id, pattern, run_time, week_day, month_day, start_date, end_date, next_run_at, created_by, updated_by)
    values (j.name, j.kind, j.params, j.branch_id, j.pattern, j.run_time, j.week_day, j.month_day, j.start_date, j.end_date, j.next_run_at, auth.uid(), auth.uid()) returning * into o;
    perform public.batch_log('Batch job created', o);
  else
    update public.batch_jobs set name = j.name, kind = j.kind, params = j.params, branch_id = j.branch_id, pattern = j.pattern, run_time = j.run_time, week_day = j.week_day, month_day = j.month_day,
      start_date = j.start_date, end_date = j.end_date, next_run_at = case when status = 'Paused' then null else j.next_run_at end, status = case when status = 'Paused' then 'Paused' else 'Active' end, updated_by = auth.uid(), updated_at = now()
    where id = p_id and status <> 'Removed' returning * into o;
    if o.id is null then raise exception 'This job does not exist any more' using errcode = '22023'; end if;
    perform public.batch_log('Batch job changed', o);
  end if;
  return o.id;
end $$;

-- What the job would do now. Everything it does is taken back.
create or replace function public.preview_batch_job(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare j public.batch_jobs%rowtype := public.batch_read(p); r jsonb;
begin
  j.id := gen_random_uuid(); j.created_by := auth.uid();
  begin
    r := public.batch_do(j); raise exception 'preview' using errcode = 'VXPRE';
  exception when sqlstate 'VXPRE' then null; end;
  return r || jsonb_build_object('next', public.batch_next(j, now()));
end $$;

create or replace function public.set_batch_job(p_id uuid, p_status text) returns void language plpgsql security definer set search_path = public as $$
declare j public.batch_jobs%rowtype; v timestamptz;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin sets up batch jobs' using errcode = '42501'; end if;
  select * into j from public.batch_jobs where id = p_id and status <> 'Removed' for update;
  if not found then raise exception 'This job does not exist any more' using errcode = '22023'; end if;
  if p_status is null or p_status not in ('Active', 'Paused', 'Removed') then raise exception 'Unknown choice' using errcode = '22023'; end if;
  if p_status = 'Active' then v := public.batch_next(j, now()); if v is null then raise exception 'The last day of this job has passed. Edit the job first' using errcode = '22023'; end if; end if;
  update public.batch_jobs set status = p_status, next_run_at = v, updated_at = now() where id = p_id returning * into j;
  perform public.batch_log(case p_status when 'Active' then 'Batch job started' when 'Paused' then 'Batch job paused' else 'Batch job removed' end, j);
end $$;

create or replace function public.run_batch_job(p_id uuid) returns jsonb language plpgsql security definer set search_path = public as $$
declare j public.batch_jobs%rowtype;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin sets up batch jobs' using errcode = '42501'; end if;
  select * into j from public.batch_jobs where id = p_id and status <> 'Removed';
  if not found then raise exception 'This job does not exist any more' using errcode = '22023'; end if;
  perform public.batch_log('Batch job run by hand', j);
  return public.batch_execute(p_id, auth.uid());
end $$;

create or replace function public.batch_page() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_staff();
  if not (public.is_super_admin() or public.has_permission('audit.read_only') or public.has_permission('branch.reports')) then raise exception 'Your access does not include batch jobs' using errcode = '42501'; end if;
  return jsonb_build_object('can_edit', public.is_super_admin(), 'today', public.business_today(),
    'clock', (select jsonb_build_object('last', last_tick, 'source', source, 'on', coalesce(source = 'clock' and last_tick > now() - interval '1 hour', false)) from public.batch_clock),
    'jobs', coalesce((select jsonb_agg(jsonb_build_object('id', j.id, 'name', j.name, 'kind', j.kind, 'params', j.params, 'branch_id', j.branch_id, 'branch', b.name, 'pattern', j.pattern, 'time', to_char(j.run_time, 'HH24:MI'),
        'week_day', j.week_day, 'month_day', j.month_day, 'start', j.start_date, 'end', j.end_date, 'status', j.status, 'next', j.next_run_at, 'by', p.full_name,
        'last', (select jsonb_build_object('at', r.started_at, 'status', r.status, 'text', r.summary) from public.batch_runs r where r.job_id = j.id order by r.started_at desc limit 1)) order by (j.status = 'Active') desc, j.next_run_at nulls last, j.name)
      from public.batch_jobs j left join public.branches b on b.id = j.branch_id left join public.profiles p on p.id = j.created_by where j.status <> 'Removed'), '[]'),
    'runs', coalesce((select jsonb_agg(to_jsonb(q) order by q.at desc) from (select r.started_at as at, j.name, r.status, r.summary as text, p.full_name as by
      from public.batch_runs r join public.batch_jobs j on j.id = r.job_id left join public.profiles p on p.id = r.run_by order by r.started_at desc limit 50) q), '[]'));
end $$;

revoke all on function public.batch_next(public.batch_jobs, timestamptz), public.batch_do(public.batch_jobs), public.batch_execute(uuid, uuid), public.run_due_batch_jobs(text), public.batch_log(text, public.batch_jobs), public.batch_read(jsonb),
  public.prepare_posting_as(text, date, numeric, uuid), public.batch_tick(), public.save_batch_job(uuid, jsonb), public.preview_batch_job(jsonb), public.set_batch_job(uuid, text), public.run_batch_job(uuid), public.batch_page() from public, anon, authenticated;
grant execute on function public.batch_tick(), public.save_batch_job(uuid, jsonb), public.preview_batch_job(jsonb), public.set_batch_job(uuid, text), public.run_batch_job(uuid), public.batch_page() to authenticated;

-- The clock of the database looks every 10 minutes for work that is due. If it cannot be switched on here, the portal does it (batch_tick).
do $$
begin
  create extension if not exists pg_cron with schema pg_catalog;
  perform cron.schedule('vertex-batch-jobs', '*/10 * * * *', $c$select public.run_due_batch_jobs('clock')$c$);
  perform cron.schedule('vertex-clock-history', '15 0 * * *', $c$delete from cron.job_run_details where end_time < now() - interval '7 days'$c$);
exception when others then raise notice 'The database clock is not available: %', sqlerrm;
end $$;
