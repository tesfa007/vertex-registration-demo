-- Automatic loan repayment. The member agrees in the app, or signs a paper at the branch. From the payment day on the system takes what is due
-- from the account of the loan, and tries again every day while something is still due. Without the agreement nothing is taken.
-- It runs as a batch job, so the time, the results and a pause are under Settings & Configuration, Batch Jobs. Idempotent: safe to re-run.

-- keep: this amount always stays in the account. part: take what is there when it is not enough for the whole payment.
alter table public.org_settings add column if not exists auto_repay jsonb not null default '{"on": true, "keep": 100, "part": true}';

create table if not exists public.loan_autopay (
  id uuid primary key default gen_random_uuid(),
  loan_id uuid not null unique references public.loans(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  active boolean not null default true,
  source text not null check (source in ('app', 'branch')),
  paper text check (length(paper) <= 60),
  set_by uuid references public.profiles(id) on delete set null,
  set_at timestamptz not null default now()
);
alter table public.loan_autopay enable row level security;
revoke all on public.loan_autopay from public, anon, authenticated;
grant all on public.loan_autopay to service_role;
drop trigger if exists trg_audit on public.loan_autopay;
create trigger trg_audit after insert or update on public.loan_autopay for each row execute function public.write_audit_log('Automatic loan repayment');

alter table public.batch_jobs drop constraint if exists batch_jobs_kind_check;
alter table public.batch_jobs add constraint batch_jobs_kind_check check (kind in ('loan_due', 'loan_late', 'saving_behind', 'member_message', 'staff_late', 'staff_work', 'savings_interest', 'backup_reminder', 'tidy', 'birthday', 'staff_message', 'day_summary', 'quiet_accounts', 'auto_repay'));

/* ---------- what is due ---------- */
-- What must be paid today to be on time, the payment of today included (loan_late counts from the day after).
create or replace function public.loan_due_today(l public.loans) returns numeric language plpgsql stable security definer set search_path = public as $$
declare n integer; v numeric;
begin
  if l.status <> 'Active' or l.disbursed_on is null then return 0; end if;
  select max(k) into n from generate_series(1, l.term_months) k where (l.disbursed_on + make_interval(months => k))::date <= public.business_today();
  if n is null then return 0; end if;
  v := public.loan_missed(l, n);
  if v = 0 and not (n >= l.term_months and l.outstanding_balance = 0) then return 0; end if;
  return least(v + public.loan_interest_due(l) + public.loan_penalty_due(l), public.loan_all_owed(l));
end $$;

create or replace function public.autopay_state(l public.loans) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('can', l.status = 'Active' and (o.auto_repay->>'on')::boolean, 'on', coalesce(p.active, false) and (o.auto_repay->>'on')::boolean, 'source', p.source, 'paper', p.paper, 'at', p.set_at, 'by', s.full_name,
    'keep', (o.auto_repay->>'keep')::numeric, 'part', (o.auto_repay->>'part')::boolean, 'account', a.account_number, 'due', public.loan_due_today(l),
    'next', (select min((l.disbursed_on + make_interval(months => k))::date) from generate_series(1, l.term_months) k where (l.disbursed_on + make_interval(months => k))::date > public.business_today()))
  from public.org_settings o join public.accounts a on a.id = l.account_id left join public.loan_autopay p on p.loan_id = l.id left join public.profiles s on s.id = p.set_by where o.id;
$$;

create or replace function public.autopay_on(p_loan uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.loan_autopay where loan_id = p_loan and active) and (select (auto_repay->>'on')::boolean from public.org_settings where id);
$$;

/* ---------- the agreement ---------- */
create or replace function public.keep_autopay(l public.loans, p_on boolean, p_source text, p_paper text) returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if p_on is null then raise exception 'Choose on or off' using errcode = '22023'; end if;
  if p_on and l.status <> 'Active' then raise exception 'This loan is not open' using errcode = '22023'; end if;
  if p_on and not (select (auto_repay->>'on')::boolean from public.org_settings where id) then raise exception 'Automatic repayment is not offered now' using errcode = '22023'; end if;
  insert into public.loan_autopay(loan_id, branch_id, active, source, paper, set_by) values (l.id, l.branch_id, p_on, p_source, p_paper, auth.uid())
  on conflict (loan_id) do update set active = excluded.active, source = excluded.source, paper = coalesce(excluded.paper, public.loan_autopay.paper), set_by = excluded.set_by, set_at = now();
  return public.autopay_state(l);
end $$;
create or replace function public.my_autopay(p_loan uuid, p_on boolean) returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype;
begin
  perform public.require_customer();
  select x.* into l from public.loans x join public.members m on m.id = x.member_id where x.id = p_loan and m.user_id = auth.uid() for update of x;
  if not found then raise exception 'Loan not found' using errcode = '42501'; end if;
  return public.keep_autopay(l, p_on, 'app', null);
end $$;
create or replace function public.staff_autopay(p_loan uuid, p_on boolean default null, p_paper text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; v jsonb; v_may boolean; v_user uuid; v_paper text := nullif(btrim(coalesce(p_paper, '')), ''); v_no text;
begin
  perform public.require_staff();
  select * into l from public.loans where id = p_loan;
  v_may := found and (public.can_work_on_loan(l.branch_id) or (public.has_permission('finance.deposit') and l.branch_id = public.my_branch()));
  -- Without a choice it only shows how it is, to everybody who may see the repayment schedule.
  if p_on is null then perform public.loan_schedule(p_loan); return public.autopay_state(l) || jsonb_build_object('may', v_may); end if;
  if not v_may then raise exception 'Not allowed to work on this loan' using errcode = '42501'; end if;
  select * into l from public.loans where id = p_loan for update;
  if p_on and (v_paper is null or length(v_paper) not between 2 and 60) then raise exception 'Write the number of the paper the member signed' using errcode = '22023'; end if;
  v := public.keep_autopay(l, p_on, 'branch', case when p_on then v_paper end);
  select user_id into v_user from public.members where id = l.member_id; v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8)));
  perform public.tell_member(v_user, 'loan', case when p_on then 'Automatic repayment is on' else 'Automatic repayment is off' end,
    case when p_on then 'The payments of loan ' || v_no || ' are taken from account ' || (v->>'account') || ' on the payment day. You can stop this in the app.' else 'Please pay loan ' || v_no || ' yourself, in the app or at your branch.' end, l.id);
  return v || jsonb_build_object('may', true);
end $$;

/* ---------- the work of the job ---------- */
create or replace function public.auto_repay(p_branch uuid) returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb := (select auto_repay from public.org_settings where id); x record; l public.loans%rowtype; a public.accounts%rowtype; m public.members%rowtype; v_due numeric; v_free numeric; v_pay numeric; v_left numeric; v_no text; v_mark text;
  n integer := 0; v_sum numeric := 0; v_short integer := 0; v_bad integer := 0;
begin
  if not (r->>'on')::boolean then return jsonb_build_object('n', 0, 'text', 'Automatic repayment is switched off in Admin, Transactions'); end if;
  for x in select p.loan_id from public.loan_autopay p join public.loans q on q.id = p.loan_id where p.active and q.status = 'Active' and (p_branch is null or q.branch_id = p_branch) order by q.disbursed_on, q.id loop
    begin
      -- Locked first and counted after that, so a payment at the same moment is never taken twice.
      select * into l from public.loans where id = x.loan_id for update;
      v_due := public.loan_due_today(l); continue when v_due <= 0 or not exists (select 1 from public.loan_autopay where loan_id = l.id and active);
      -- After a death the money is settled with the heirs.
      continue when exists (select 1 from public.member_exits e where e.member_id = l.member_id and e.kind = 'died' and e.status in ('Waiting', 'Approved', 'Paying', 'Done'));
      select * into a from public.accounts where id = l.account_id for update; select * into m from public.members where id = l.member_id;
      v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8)));
      v_free := greatest(0, least(public.collectable(l.id, a), a.balance - greatest(a.reserved_fund, (r->>'keep')::numeric)));
      v_pay := round(least(v_due, v_free), 2);
      if v_pay < v_due and (not (r->>'part')::boolean or v_pay < 1) then v_pay := 0; end if;
      if v_pay > 0 then
        perform public.post_loan_repayment('auto:' || gen_random_uuid(), l.id, v_pay, null);
        select * into l from public.loans where id = l.id; v_left := v_due - v_pay; n := n + 1; v_sum := v_sum + v_pay;
        perform public.tell_member(m.user_id, 'loan', 'Loan payment taken from your savings', public.cost_money(v_pay) || ' from account ' || a.account_number || ' paid loan ' || v_no || '.'
          || case when l.status = 'Closed' then ' The loan is repaid. Thank you.' when v_left > 0 then ' ' || public.cost_money(v_left) || ' is still due. We try again every day.' else ' ' || public.cost_money(public.loan_all_owed(l)) || ' of the loan is left.' end, l.id);
      end if;
      if v_pay < v_due then
        v_short := v_short + 1;
        -- Once for every payment day, not every day.
        select max(k)::text into v_mark from generate_series(1, l.term_months) k where (l.disbursed_on + make_interval(months => k))::date <= public.business_today();
        if v_pay = 0 and not exists (select 1 from public.batch_told where kind = 'auto_repay' and ref = l.id and mark = v_mark) then
          perform public.tell_member(m.user_id, 'loan', 'Not enough money for your loan payment', public.cost_money(v_due) || ' for loan ' || v_no || ' is due. Please add money to account ' || a.account_number || '. We try again every day.', l.id);
          insert into public.batch_told values ('auto_repay', l.id, v_mark, public.business_today()) on conflict (kind, ref) do update set mark = excluded.mark, told_on = excluded.told_on;
        end if;
      end if;
    exception when others then v_bad := v_bad + 1; raise warning 'Automatic repayment of loan %: %', x.loan_id, sqlerrm; end;
  end loop;
  return jsonb_build_object('n', n, 'text', case when n = 0 then 'No loan payment taken' else n || case when n = 1 then ' loan payment' else ' loan payments' end || ' taken, ' || public.cost_money(v_sum) end
    || case when v_short > 0 then '. ' || v_short || case when v_short = 1 then ' member' else ' members' end || ' had not enough money' else '' end || case when v_bad > 0 then '. ' || v_bad || ' could not be done' else '' end);
end $$;

create or replace function public.save_auto_repay(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'keep', '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then raise exception 'Enter the amount that stays in the account, 0 or more' using errcode = '22023'; end if;
  update public.org_settings set auto_repay = jsonb_build_object('on', coalesce((p->>'on')::boolean, true), 'keep', (p->>'keep')::numeric, 'part', coalesce((p->>'part')::boolean, true)), updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- existing functions, with the new job ---------- */
create or replace function public.batch_read(p jsonb) returns public.batch_jobs language plpgsql stable security definer set search_path = public as $$
declare j public.batch_jobs%rowtype; v_days integer; v_every integer; v_low integer := 1; v_high integer; v_title text := btrim(coalesce(p->>'title', '')); v_body text := btrim(coalesce(p->>'text', '')); v_word text; w jsonb;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin sets up batch jobs' using errcode = '42501'; end if;
  j.name := btrim(coalesce(p->>'name', '')); j.kind := p->>'kind'; j.pattern := p->>'pattern'; j.params := '{}';
  if length(j.name) not between 3 and 80 then raise exception 'Give the job a name of 3 to 80 characters' using errcode = '22023'; end if;
  if j.kind is null or j.kind not in ('loan_due', 'loan_late', 'saving_behind', 'member_message', 'staff_late', 'staff_work', 'savings_interest', 'backup_reminder', 'tidy', 'birthday', 'staff_message', 'day_summary', 'quiet_accounts', 'auto_repay') then raise exception 'Choose what the job does' using errcode = '22023'; end if;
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
  if j.kind = 'auto_repay' and j.pattern <> 'daily' then raise exception 'Automatic loan repayment needs a job that runs every day' using errcode = '22023'; end if;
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
      perform public.tell_member(x.user_id, 'loan', public.batch_fill(w->>'title', v), case when public.autopay_on(x.id) then replace(public.batch_fill(w->>'text', v), 'You can pay in the app or at your branch.', 'It is taken from your savings by itself. Please have enough money in the account.') else public.batch_fill(w->>'text', v) end, x.id);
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
    for x in select m.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch from public.members m where m.kyc_status = 'verified' and m.left_at is null and (j.branch_id is null or m.branch_id = j.branch_id) loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      v := public.batch_who(x.full_name, x.member_kind, x.branch);
      perform public.tell_member(x.user_id, 'account', public.batch_fill(w->>'title', v), public.batch_fill(w->>'text', v), x.id); n := n + 1;
    end loop;
    v_text := 'Message sent to ' || n || case when n = 1 then ' member' else ' members' end;

  elsif j.kind = 'birthday' then
    -- Somebody born on 29 February is greeted on the 28th in a year without that day.
    for x in select m.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch from public.members m
      where m.kyc_status = 'verified' and m.left_at is null and m.kind = 'individual' and not exists (select 1 from public.member_exits e where e.member_id = m.id and e.kind = 'died' and e.status in ('Waiting', 'Approved', 'Paying')) and (j.branch_id is null or m.branch_id = j.branch_id) and m.date_of_birth is not null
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

  elsif j.kind = 'auto_repay' then
    v := public.auto_repay(j.branch_id); n := (v->>'n')::integer; v_text := v->>'text';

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

create or replace function public.my_loan_plan(p_loan uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; v jsonb;
begin
  perform public.require_customer();
  select x.* into l from public.loans x join public.members m on m.id = x.member_id where x.id = p_loan and m.user_id = auth.uid();
  if not found then raise exception 'Loan not found' using errcode = '42501'; end if;
  perform set_config('vertex.app_service', l.member_id::text, true);
  v := public.loan_schedule(p_loan);
  perform set_config('vertex.app_service', '', true);
  return (v - 'parts') || jsonb_build_object('auto', public.autopay_state(l), 'penalty', (select (loan_late->>'penalty')::numeric from public.org_settings where id));
end; $$;

CREATE OR REPLACE FUNCTION public.tell_people()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_name text; v_login uuid; v_event text; v_title text; v_text text; v_acc text; v_day text := to_char(now() at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI'); v_amt text; v_old text; v_no text;
begin
  if tg_op = 'UPDATE' then v_old := case when tg_table_name = 'members' then to_jsonb(old)->>'kyc_status' else to_jsonb(old)->>'status' end; end if;
  if tg_table_name = 'members' then
    if tg_op = 'INSERT' and new.kyc_status in ('pending', 'kyc_waiting') then
      perform public.notify_users(public.staff_who_can('kyc.verify_branch', new.branch_id), 'waiting_member', 'New member to verify', new.full_name || ' waits for the ID check.', new.id);
    elsif tg_op = 'UPDATE' and new.kyc_status is distinct from v_old and new.kyc_status in ('verified', 'rejected') then
      perform public.notify_users(array[new.registered_by], 'result', case new.kyc_status when 'verified' then 'Member verified' else 'Member rejected' end, new.full_name || case new.kyc_status when 'verified' then ' passed the ID check.' else ' did not pass the ID check.' end, new.id);
      perform public.notify_users(array[new.user_id], 'account', case new.kyc_status when 'verified' then 'You are verified' else 'Your ID check was not accepted' end, case new.kyc_status when 'verified' then 'Your membership is active. Member number ' || coalesce(new.member_number, '') || '.' else 'Please contact your branch.' end, new.id);
      if new.kyc_status = 'verified' then perform public.queue_event_sms('member.registration.verified', new.id, new.branch_id, new.id, jsonb_build_object('date', v_day)); end if;
    end if;
    return null;
  end if;

  select full_name, user_id into v_name, v_login from public.members where id = new.member_id;
  if tg_table_name = 'accounts' then
    v_acc := '****' || right(new.account_number, 4);
    if tg_op = 'INSERT' and new.status in ('New', 'Pending') then
      perform public.notify_users(public.staff_who_can('branch.approve', new.branch_id), 'waiting_account', 'New account to approve', v_name || ', ' || new.category || '.', new.id);
    elsif new.status = 'Verified' and v_old in ('New', 'Pending') then
      perform public.notify_users(array[v_login], 'account', 'Your account is open', new.category || ' account ' || v_acc || ' is ready to use.', new.id);
      perform public.queue_event_sms('member.account.opened', new.member_id, new.branch_id, new.id, jsonb_build_object('account_number', v_acc, 'date', v_day));
    end if;
  elsif tg_table_name = 'shares' then
    v_amt := to_char(new.total_amount, 'FM999,999,999,990.00');
    if tg_op = 'INSERT' and new.status = 'Pending' then
      perform public.notify_users(public.staff_who_can('branch.approve', new.branch_id), 'waiting_account', 'Share request to approve', v_name || ', ETB ' || v_amt || '.', new.id);
    elsif tg_op = 'UPDATE' and v_old = 'Pending' and new.status in ('Verified', 'Rejected') then
      perform public.notify_users(array[new.registered_by], 'result', case new.status when 'Verified' then 'Share request approved' else 'Share request rejected' end, v_name || ', ETB ' || v_amt || '.', new.id);
    end if;
  elsif tg_table_name = 'loans' then
    if new.from_app and new.product_type = 'Instant Credit' then return null; end if;
    v_amt := to_char(new.principal, 'FM999,999,999,990.00'); v_no := coalesce(new.loan_number, 'LN-' || upper(left(new.id::text, 8)));
    if tg_op = 'INSERT' and new.status = 'Pending' then
      if new.from_app then perform public.tell_member(v_login, 'loan', 'Loan request received', 'Request ' || v_no || ' of ETB ' || v_amt || '. We are checking it and send you the answer here.', new.id); end if;
      perform public.notify_users((select coalesce(array_agg(user_id), '{}') from public.committee_members where is_active and branch_id = new.branch_id) || public.staff_who_can('-', new.branch_id),
        'waiting_loan', 'Loan request for the committee', v_name || ', ETB ' || v_amt || ' (' || v_no || ').', new.id);
    elsif tg_op = 'UPDATE' and v_old = 'Pending' and new.status in ('Approved', 'Rejected') then
      if new.status = 'Approved' then
        -- The answer for the member comes after the step of the General Manager.
        perform public.tell_general_manager(v_name || ', ETB ' || v_amt || ' (' || v_no || '). The credit committee approved it.', new.id);
        perform public.notify_users(array[new.requested_by], 'result', 'Loan approved by the committee', v_name || ', ETB ' || v_amt || ' (' || v_no || '). The General Manager decides now.', new.id);
        return null;
      end if;
      perform public.notify_users(array[new.requested_by], 'result', 'Loan rejected', v_name || ', ETB ' || v_amt || ' (' || v_no || ').', new.id);
      perform public.notify_users(array[v_login], 'loan', 'Your loan was not approved', 'Request ' || v_no || ' of ETB ' || v_amt || '.', new.id);
      perform public.queue_event_sms('loan.request.rejected', new.member_id, new.branch_id, new.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', v_day));
    end if;
  else -- transactions
    v_amt := to_char(new.amount, 'FM999,999,999,990.00');
    if new.status = 'Pending' and tg_op = 'INSERT' then
      perform public.notify_users(public.staff_who_can('branch.approve', new.branch_id), 'waiting_tx', initcap(replace(new.tx_type, '_', ' ')) || ' to authorize', v_name || ', ETB ' || v_amt || ' (' || new.tx_ref || ').', new.id);
    elsif tg_op = 'UPDATE' and v_old = 'Pending' and new.status in ('Completed', 'Rejected') then
      perform public.notify_users(array[new.maker_id], 'result', initcap(replace(new.tx_type, '_', ' ')) || case new.status when 'Completed' then ' approved' else ' rejected' end, v_name || ', ETB ' || v_amt || ' (' || new.tx_ref || ').', new.id);
    end if;
    if new.status = 'Completed' and (tg_op = 'INSERT' or v_old = 'Pending') then
      select '****' || right(account_number, 4) into v_acc from public.accounts where id = new.account_id;
      select e, t into v_event, v_title from (values ('deposit', 'transaction.deposit.completed', 'Deposit received'), ('withdrawal', 'transaction.withdrawal.completed', 'Withdrawal paid'),
        ('share_purchase', 'transaction.shares.purchased', 'Shares bought'), ('loan_disbursement', 'loan.payout.completed', 'Loan paid to your account'), ('loan_repayment', 'loan.repayment.completed', 'Loan repayment received'),
        ('fee', null, 'Fee charged'), ('loan_interest', null, 'Loan interest paid'), ('savings_interest', null, 'Interest added to your savings'), ('dividend', null, 'Dividend paid to you'), ('share_refund', null, 'Money for your shares'), ('reversal', null, 'Correction on your account')) x(k, e, t) where k = new.tx_type;
      if new.tx_type = 'transfer' then
        v_event := case when new.balance_after > new.balance_before then 'transaction.transfer.received' else 'transaction.transfer.sent' end;
        v_title := case when new.balance_after > new.balance_before then 'Transfer received' else 'Transfer sent' end;
      end if;
      perform public.notify_users(case when new.idempotency_key like 'instant:%' or new.idempotency_key like 'auto:%' then '{}' else array[v_login] end, case when new.tx_type like 'loan%' then 'loan' else 'money' end, v_title, 'ETB ' || v_amt || ', account ' || v_acc || '. Ref ' || new.tx_ref || '.', new.id);
      if v_event is not null then
        perform public.queue_event_sms(v_event, new.member_id, new.branch_id, new.id, jsonb_build_object('amount', v_amt, 'account_number', v_acc,
          'balance', to_char(new.balance_after, 'FM999,999,999,990.00'), 'reference', new.tx_ref, 'date', v_day));
      end if;
    end if;
  end if;
  return null;
exception when others then
  raise warning 'Notification not created for % %: %', tg_table_name, new.id, sqlerrm;
  return null;
end; $function$;

revoke all on function public.loan_due_today(public.loans), public.autopay_state(public.loans), public.autopay_on(uuid), public.keep_autopay(public.loans, boolean, text, text), public.auto_repay(uuid), public.my_autopay(uuid, boolean), public.staff_autopay(uuid, boolean, text), public.save_auto_repay(jsonb) from public, anon, authenticated;
grant execute on function public.my_autopay(uuid, boolean), public.staff_autopay(uuid, boolean, text), public.save_auto_repay(jsonb) to authenticated;

-- The job itself, once. A Super Admin can change its time, pause it or remove it.
do $$ declare j public.batch_jobs%rowtype; begin
  if not exists (select 1 from public.batch_jobs where kind = 'auto_repay') then
    j.name := 'Take loan payments from savings'; j.kind := 'auto_repay'; j.pattern := 'daily'; j.run_time := '07:00'; j.start_date := public.business_today();
    insert into public.batch_jobs(name, kind, pattern, run_time, start_date, next_run_at) values (j.name, j.kind, j.pattern, j.run_time, j.start_date, public.batch_next(j, now()));
  end if;
end $$;
