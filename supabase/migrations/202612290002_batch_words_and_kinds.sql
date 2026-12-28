-- Batch jobs, second part: own words for the messages to members, and four new kinds of job
-- (birthday wishes, a message to staff, a summary for managers, accounts without activity).
alter table public.batch_jobs drop constraint if exists batch_jobs_kind_check;
alter table public.batch_jobs add constraint batch_jobs_kind_check check (kind in ('loan_due', 'loan_late', 'saving_behind', 'member_message', 'staff_late', 'staff_work', 'savings_interest', 'backup_reminder', 'tidy', 'birthday', 'staff_message', 'day_summary', 'quiet_accounts'));

-- The standard words of a message and what the system can fill in. A kind without own words answers null.
create or replace function public.batch_words(p_kind text) returns jsonb language sql immutable set search_path = public as $$
  select case p_kind
    when 'loan_due' then jsonb_build_object('title', 'Loan payment on {date}', 'text', '{amount} for loan {loan} is due on {date}. You can pay in the app or at your branch.', 'fields', '["first_name", "name", "amount", "date", "loan", "branch"]'::jsonb)
    when 'loan_late' then jsonb_build_object('title', 'Your loan payment is late', 'text', 'Loan {loan} is {days} late. {amount} is due now. Please pay in the app or at your branch.', 'fields', '["first_name", "name", "amount", "days", "loan", "branch"]'::jsonb)
    when 'saving_behind' then jsonb_build_object('title', 'Your monthly saving', 'text', '{amount} of your monthly saving is still open. You can pay it in the app or at your branch.', 'fields', '["first_name", "name", "amount", "branch"]'::jsonb)
    when 'birthday' then jsonb_build_object('title', 'Happy birthday, {first_name}', 'text', 'We wish you a happy birthday and a good year. Thank you for saving with us.', 'fields', '["first_name", "name", "branch"]'::jsonb)
    when 'member_message' then jsonb_build_object('fields', '["first_name", "name", "branch"]'::jsonb)
    when 'staff_message' then jsonb_build_object('fields', '[]'::jsonb) end;
$$;
create or replace function public.batch_who(p_name text, p_kind text, p_branch text) returns jsonb language sql immutable set search_path = public as $$
  select jsonb_build_object('name', p_name, 'first_name', case when p_kind = 'individual' then split_part(btrim(p_name), ' ', 1) else p_name end, 'branch', coalesce(p_branch, ''));
$$;
create or replace function public.batch_fill(p_text text, p_values jsonb) returns text language plpgsql immutable set search_path = public as $$
declare k text; x text;
begin
  for k, x in select key, value from jsonb_each_text(p_values) loop p_text := replace(p_text, '{' || k || '}', coalesce(x, '')); end loop;
  return p_text;
end $$;
create or replace function public.batch_period(p_from date, p_to date) returns text language sql stable set search_path = public as $$
  select case when p_from = p_to then to_char(p_to, 'FMDD Mon YYYY') else to_char(p_from, 'FMDD Mon') || ' to ' || to_char(p_to, 'FMDD Mon YYYY') end;
$$;
create or replace function public.batch_summary(p_dep_n bigint, p_dep numeric, p_wd_n bigint, p_wd numeric, p_paid numeric, p_back numeric, p_new bigint, p_waits bigint) returns text language sql stable set search_path = public as $$
  select 'Deposits: ' || p_dep_n || ', ETB ' || to_char(p_dep, f) || '. Withdrawals: ' || p_wd_n || ', ETB ' || to_char(p_wd, f) || '. Loans paid out: ETB ' || to_char(p_paid, f) || '. Loan payments: ETB ' || to_char(p_back, f)
    || '. New members: ' || p_new || '. Transactions waiting for approval: ' || p_waits || '.' from (select 'FM999,999,999,990.00'::text as f) c;
$$;

-- Does the work of one job and says what was done: {n, text}.
create or replace function public.batch_do(j public.batch_jobs) returns jsonb language plpgsql security definer set search_path = public as $$
declare x record; n integer := 0; v_no_app integer := 0; v_days integer := (j.params->>'days')::integer; v_every integer := (j.params->>'every')::integer;
  t date := public.business_today(); v_id uuid; v_text text; v_month date; v_more integer; v_branches integer := 0;
  c_money constant text := 'FM999,999,999,990.00'; v jsonb; w jsonb := public.batch_words(j.kind) || (j.params - 'days' - 'every');
  v_from date; v_to date; v_all jsonb;
begin
  if j.kind = 'loan_due' then
    for x in select l.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch, coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as number, q.due_on, least(p.payment, l.outstanding_balance + public.loan_interest_due(l)) as amount
      from public.loans l join public.members m on m.id = l.member_id
      cross join lateral (select public.loan_months_due(l) + 1 as k) k
      cross join lateral (select (l.disbursed_on + make_interval(months => k.k))::date as due_on) q
      cross join lateral public.loan_plan(l, k.k) p
      where l.status = 'Active' and l.outstanding_balance > 0 and l.disbursed_on is not null and k.k <= l.term_months and q.due_on between t and t + v_days
        and (j.branch_id is null or l.branch_id = j.branch_id) and public.loan_missed(l, k.k) > 0 and (public.loan_late(l)->>'days')::integer = 0
        and not exists (select 1 from public.batch_told b where b.kind = j.kind and b.ref = l.id and b.mark = q.due_on::text)
    loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      v := public.batch_who(x.full_name, x.member_kind, x.branch) || jsonb_build_object('amount', 'ETB ' || to_char(x.amount, c_money), 'loan', x.number, 'date', to_char(x.due_on, 'FMDD Mon YYYY'));
      perform public.tell_member(x.user_id, 'loan', public.batch_fill(w->>'title', v), public.batch_fill(w->>'text', v), x.id);
      insert into public.batch_told values (j.kind, x.id, x.due_on::text, t) on conflict (kind, ref) do update set mark = excluded.mark, told_on = excluded.told_on;
      n := n + 1;
    end loop;
    v_text := n || case when n = 1 then ' member' else ' members' end || ' reminded of a loan payment';

  elsif j.kind = 'loan_late' then
    for x in select l.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch, coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as number, (q.late->>'days')::integer as days, (q.late->>'overdue')::numeric as overdue
      from public.loans l join public.members m on m.id = l.member_id cross join lateral (select public.loan_late(l) as late) q
      where l.status = 'Active' and (q.late->>'days')::integer >= v_days and (j.branch_id is null or l.branch_id = j.branch_id)
        and not exists (select 1 from public.batch_told b where b.kind = j.kind and b.ref = l.id and b.told_on > t - v_every)
    loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      v := public.batch_who(x.full_name, x.member_kind, x.branch) || jsonb_build_object('amount', 'ETB ' || to_char(x.overdue, c_money), 'loan', x.number, 'days', x.days || case when x.days = 1 then ' day' else ' days' end);
      perform public.tell_member(x.user_id, 'loan', public.batch_fill(w->>'title', v), public.batch_fill(w->>'text', v), x.id);
      insert into public.batch_told values (j.kind, x.id, 'late', t) on conflict (kind, ref) do update set mark = excluded.mark, told_on = excluded.told_on;
      n := n + 1;
    end loop;
    v_text := n || case when n = 1 then ' member' else ' members' end || ' reminded of a late loan';

  elsif j.kind = 'saving_behind' then
    for x in select m.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch, s.behind from public.saving_status(j.branch_id, null) s join public.members m on m.id = s.member_id
      where s.behind > 0 and not exists (select 1 from public.batch_told b where b.kind = j.kind and b.ref = m.id and b.told_on > t - v_every)
    loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      v := public.batch_who(x.full_name, x.member_kind, x.branch) || jsonb_build_object('amount', 'ETB ' || to_char(x.behind, c_money));
      perform public.tell_member(x.user_id, 'account', public.batch_fill(w->>'title', v), public.batch_fill(w->>'text', v), x.id);
      insert into public.batch_told values (j.kind, x.id, 'behind', t) on conflict (kind, ref) do update set mark = excluded.mark, told_on = excluded.told_on;
      n := n + 1;
    end loop;
    v_text := n || case when n = 1 then ' member' else ' members' end || ' reminded of the monthly saving';

  elsif j.kind = 'member_message' then
    for x in select m.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch from public.members m where m.kyc_status = 'verified' and (j.branch_id is null or m.branch_id = j.branch_id) loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      v := public.batch_who(x.full_name, x.member_kind, x.branch);
      perform public.tell_member(x.user_id, 'account', public.batch_fill(w->>'title', v), public.batch_fill(w->>'text', v), x.id); n := n + 1;
    end loop;
    v_text := 'Message sent to ' || n || case when n = 1 then ' member' else ' members' end;

  elsif j.kind = 'birthday' then
    -- Somebody born on 29 February is greeted on the 28th in a year without that day.
    for x in select m.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch from public.members m
      where m.kyc_status = 'verified' and m.kind = 'individual' and (j.branch_id is null or m.branch_id = j.branch_id) and m.date_of_birth is not null
        and (m.date_of_birth + make_interval(years => (extract(year from t) - extract(year from m.date_of_birth))::integer))::date = t
        and not exists (select 1 from public.batch_told b where b.kind = j.kind and b.ref = m.id and b.mark = to_char(t, 'YYYY'))
    loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      v := public.batch_who(x.full_name, x.member_kind, x.branch);
      perform public.tell_member(x.user_id, 'account', public.batch_fill(w->>'title', v), public.batch_fill(w->>'text', v), x.id);
      insert into public.batch_told values (j.kind, x.id, to_char(t, 'YYYY'), t) on conflict (kind, ref) do update set mark = excluded.mark, told_on = excluded.told_on;
      n := n + 1;
    end loop;
    v_text := 'Birthday wishes sent to ' || n || case when n = 1 then ' member' else ' members' end;

  elsif j.kind = 'staff_message' then
    select count(*)::integer into n from public.profiles where role <> 'customer' and account_status = 'active' and (j.branch_id is null or branch_id = j.branch_id);
    if n > 0 then
      insert into public.staff_notices(title, body, audience, target_id, urgent, sender_id, sender_name, branch_id)
        select w->>'title', w->>'text', case when j.branch_id is null then 'all' else 'branch' end, j.branch_id, false, p.id, p.full_name, p.branch_id from public.profiles p where p.id = coalesce(j.updated_by, j.created_by);
    end if;
    v_text := 'Message sent to ' || n || ' staff';

  elsif j.kind = 'day_summary' then
    -- A job in the morning adds up finished days. From 12:00 on it includes the day itself.
    v_to := case when j.run_time < '12:00' then t - 1 else t end; v_from := v_to - v_days + 1; v_all := '[]';
    for x in select b.id, b.name, q.* from public.branches b cross join lateral (
        select count(*) filter (where c.tx_type = 'deposit') as dep_n, coalesce(sum(c.amount) filter (where c.tx_type = 'deposit'), 0) as dep,
          count(*) filter (where c.tx_type = 'withdrawal') as wd_n, coalesce(sum(c.amount) filter (where c.tx_type = 'withdrawal'), 0) as wd,
          coalesce(sum(c.amount) filter (where c.tx_type = 'loan_disbursement'), 0) as paid, coalesce(sum(c.amount) filter (where c.tx_type in ('loan_repayment', 'loan_interest')), 0) as back,
          (select count(*) from public.members m where m.branch_id = b.id and (m.created_at at time zone 'Africa/Addis_Ababa')::date between v_from and v_to) as new_m,
          (select count(*) from public.transactions p where p.branch_id = b.id and p.status = 'Pending') as waits
        from public.counted_transactions c where c.branch_id = b.id and c.status = 'Completed'
          and c.created_at >= v_from::timestamp at time zone 'Africa/Addis_Ababa' and c.created_at < (v_to + 1)::timestamp at time zone 'Africa/Addis_Ababa') q
      where (j.branch_id is null or b.id = j.branch_id) and (q.dep_n + q.wd_n + q.paid + q.back + q.new_m + q.waits) > 0 order by b.name
    loop
      v_all := v_all || to_jsonb(x); v_branches := v_branches + 1;
      perform public.notify_users(array(select unnest(public.staff_who_can('branch.reports', x.id)) except select unnest(public.super_admins())), 'result',
        'Summary of ' || x.name || ', ' || public.batch_period(v_from, v_to), public.batch_summary(x.dep_n, x.dep, x.wd_n, x.wd, x.paid, x.back, x.new_m, x.waits), null);
    end loop;
    n := v_branches;
    if n > 0 then
      select sum((e->>'dep_n')::bigint)::bigint as dep_n, sum((e->>'dep')::numeric) as dep, sum((e->>'wd_n')::bigint)::bigint as wd_n, sum((e->>'wd')::numeric) as wd, sum((e->>'paid')::numeric) as paid, sum((e->>'back')::numeric) as back,
        sum((e->>'new_m')::bigint)::bigint as new_m, sum((e->>'waits')::bigint)::bigint as waits, min(e->>'name') as name into x from jsonb_array_elements(v_all) e;
      perform public.notify_users(public.super_admins(), 'result', 'Summary of ' || case when n = 1 then x.name else n || ' branches' end || ', ' || public.batch_period(v_from, v_to), public.batch_summary(x.dep_n, x.dep, x.wd_n, x.wd, x.paid, x.back, x.new_m, x.waits), null);
    end if;
    v_text := case when n = 0 then 'Nothing happened in that time' else 'Summary of ' || n || case when n = 1 then ' branch' else ' branches' end || ' sent, ' || public.batch_period(v_from, v_to) end;

  elsif j.kind = 'quiet_accounts' then
    -- Interest, dividends and fees come from the system, so they are not activity of the member.
    for x in select b.id, b.name, count(*)::integer as k, sum(a.balance) as total, (array_agg(a.account_number order by q.last_on))[1:5] as numbers
      from public.accounts a join public.branches b on b.id = a.branch_id
      cross join lateral (select coalesce(max(c.created_at), a.created_at) as last_on from public.transactions c where c.account_id = a.id and c.status = 'Completed' and c.tx_type not in ('savings_interest', 'dividend', 'fee', 'reversal')) q
      where a.status = 'Verified' and q.last_on < now() - make_interval(days => v_days) and (j.branch_id is null or a.branch_id = j.branch_id) group by b.id, b.name order by b.name
    loop
      perform public.notify_users(public.staff_who_can('branch.approve', x.id), 'waiting_account', 'Quiet accounts in ' || x.name,
        x.k || case when x.k = 1 then ' account has' else ' accounts have' end || ' had no activity for ' || v_days || ' days or more, ETB ' || to_char(x.total, c_money) || ' in all. ' || case when x.k > 5 then 'The longest: ' else '' end || array_to_string(x.numbers, ', ') || '.', null);
      n := n + x.k; v_branches := v_branches + 1;
    end loop;
    v_text := case when n = 0 then 'No account is that quiet' else n || case when n = 1 then ' quiet account' else ' quiet accounts' end || ' reported to the staff of ' || v_branches || case when v_branches = 1 then ' branch' else ' branches' end end;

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

-- Checks the form and gives the job back as a row, not saved yet.
create or replace function public.batch_read(p jsonb) returns public.batch_jobs language plpgsql stable security definer set search_path = public as $$
declare j public.batch_jobs%rowtype; v_days integer; v_every integer; v_low integer := 1; v_high integer; v_title text := btrim(coalesce(p->>'title', '')); v_body text := btrim(coalesce(p->>'text', '')); v_word text; w jsonb;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin sets up batch jobs' using errcode = '42501'; end if;
  j.name := btrim(coalesce(p->>'name', '')); j.kind := p->>'kind'; j.pattern := p->>'pattern'; j.params := '{}';
  if length(j.name) not between 3 and 80 then raise exception 'Give the job a name of 3 to 80 characters' using errcode = '22023'; end if;
  if j.kind is null or j.kind not in ('loan_due', 'loan_late', 'saving_behind', 'member_message', 'staff_late', 'staff_work', 'savings_interest', 'backup_reminder', 'tidy', 'birthday', 'staff_message', 'day_summary', 'quiet_accounts') then raise exception 'Choose what the job does' using errcode = '22023'; end if;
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
  if j.kind in ('loan_due', 'loan_late', 'staff_late', 'staff_work', 'backup_reminder', 'tidy', 'day_summary', 'quiet_accounts') then
    v_high := case j.kind when 'loan_due' then 14 when 'day_summary' then 31 when 'tidy' then 3650 when 'quiet_accounts' then 3650 else 365 end;
    v_low := case j.kind when 'tidy' then 90 when 'quiet_accounts' then 30 else 1 end;
    if v_days is null or v_days not between v_low and v_high then raise exception 'The number of days must be between % and %', v_low, v_high using errcode = '22023'; end if;
    j.params := j.params || jsonb_build_object('days', v_days);
  end if;
  if j.kind in ('loan_late', 'saving_behind') then
    if v_every is null or v_every not between 1 and 90 then raise exception 'The days between two reminders must be between 1 and 90' using errcode = '22023'; end if;
    j.params := j.params || jsonb_build_object('every', v_every);
  end if;
  if j.kind = 'member_message' and j.pattern = 'daily' then raise exception 'A message to all members cannot go out every day' using errcode = '22023'; end if;
  if j.kind = 'birthday' and j.pattern <> 'daily' then raise exception 'Birthday wishes need a job that runs every day' using errcode = '22023'; end if;
  w := public.batch_words(j.kind);
  if w is not null then
    -- Left empty or left as it was: the standard words, also when those get better later.
    if w ? 'title' and v_title in ('', w->>'title') and v_body in ('', w->>'text') then return j; end if;
    if length(v_title) not between 3 and 80 or length(v_body) not between 5 and 500 then raise exception 'Write a title of 3 to 80 characters and a message of 5 to 500 characters' using errcode = '22023'; end if;
    for v_word in select m[1] from regexp_matches(v_title || ' ' || v_body, '\{([^{}]*)\}', 'g') m loop
      if not (w->'fields') ? v_word then raise exception 'The system cannot fill in {%} here. Use only the words offered under the message', v_word using errcode = '22023'; end if;
    end loop;
    if regexp_replace(v_title || v_body, '\{[^{}]*\}', '', 'g') ~ '[{}]' then raise exception 'A { or } is missing in the message' using errcode = '22023'; end if;
    j.params := j.params || jsonb_build_object('title', v_title, 'text', v_body);
  end if;
  return j;
end $$;

create or replace function public.batch_page() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_staff();
  if not (public.is_super_admin() or public.has_permission('audit.read_only') or public.has_permission('branch.reports')) then raise exception 'Your access does not include batch jobs' using errcode = '42501'; end if;
  return jsonb_build_object('can_edit', public.is_super_admin(), 'today', public.business_today(),
    'words', (select jsonb_object_agg(k, public.batch_words(k)) from unnest(array['loan_due', 'loan_late', 'saving_behind', 'member_message', 'birthday', 'staff_message']) k),
    'clock', (select jsonb_build_object('last', last_tick, 'source', source, 'on', coalesce(source = 'clock' and last_tick > now() - interval '1 hour', false)) from public.batch_clock),
    'jobs', coalesce((select jsonb_agg(jsonb_build_object('id', j.id, 'name', j.name, 'kind', j.kind, 'params', j.params, 'branch_id', j.branch_id, 'branch', b.name, 'pattern', j.pattern, 'time', to_char(j.run_time, 'HH24:MI'),
        'week_day', j.week_day, 'month_day', j.month_day, 'start', j.start_date, 'end', j.end_date, 'status', j.status, 'next', j.next_run_at, 'by', p.full_name,
        'last', (select jsonb_build_object('at', r.started_at, 'status', r.status, 'text', r.summary) from public.batch_runs r where r.job_id = j.id order by r.started_at desc limit 1)) order by (j.status = 'Active') desc, j.next_run_at nulls last, j.name)
      from public.batch_jobs j left join public.branches b on b.id = j.branch_id left join public.profiles p on p.id = j.created_by where j.status <> 'Removed'), '[]'),
    'runs', coalesce((select jsonb_agg(to_jsonb(q) order by q.at desc) from (select r.started_at as at, j.name, r.status, r.summary as text, p.full_name as by
      from public.batch_runs r join public.batch_jobs j on j.id = r.job_id left join public.profiles p on p.id = r.run_by order by r.started_at desc limit 50) q), '[]'));
end $$;

revoke all on function public.batch_words(text), public.batch_who(text, text, text), public.batch_fill(text, jsonb), public.batch_period(date, date), public.batch_summary(bigint, numeric, bigint, numeric, numeric, numeric, bigint, bigint),
  public.batch_do(public.batch_jobs), public.batch_read(jsonb), public.batch_page() from public, anon, authenticated;
grant execute on function public.batch_page() to authenticated;
