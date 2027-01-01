-- New payment dates for a running loan, fixed deposit contracts, and fees on savings accounts.

alter table public.org_settings add column if not exists redate_rules jsonb not null default '{"on": true, "max_months": 24, "wait": 3, "times": 2, "gm_above": 50000, "hold": 3}'::jsonb;
alter table public.org_settings add column if not exists deposit_rules jsonb not null default '{"on": true, "terms": [[3, 8.5], [6, 9], [12, 10], [24, 11]], "min": 1000, "early_rate": 3}'::jsonb;
-- The payment plan that counts now. Empty for a loan that still has its first dates. The payout day itself never changes.
alter table public.loans add column if not exists plan_from date, add column if not exists plan_amount numeric(14,2), add column if not exists plan_parts integer not null default 0, add column if not exists plan_made date, add column if not exists plan_days integer not null default 0;

create table if not exists public.loan_redates (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'NPD-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  loan_id uuid not null references public.loans(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  months integer not null check (months between 1 and 480),
  first_on date not null,
  reason text not null check (length(btrim(reason)) between 10 and 500),
  paper text not null check (length(btrim(paper)) between 2 and 60),
  owed numeric(14,2) not null,
  days_late integer not null default 0,
  old_from date, old_amount numeric(14,2), old_parts integer, old_made date, old_days integer, old_term integer,
  made_on date,
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  requested_by uuid references public.profiles(id) on delete set null default auth.uid(),
  requested_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text
);
create unique index if not exists loan_redates_one_waiting on public.loan_redates(loan_id) where status = 'Pending';

create table if not exists public.term_deposits (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'FD-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  from_id uuid not null references public.accounts(id) on delete restrict,
  account_id uuid references public.accounts(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  months integer not null check (months between 1 and 120),
  rate numeric(5,2) not null check (rate >= 0 and rate <= 100),
  interest text not null check (interest in ('end', 'month')),
  at_end text not null check (at_end in ('pay', 'renew')),
  paper text not null check (length(btrim(paper)) between 2 and 60),
  starts_on date, ends_on date,
  interest_paid numeric(14,2) not null default 0,
  renewed_from uuid references public.term_deposits(id) on delete restrict,
  status text not null default 'Pending' check (status in ('Pending', 'Active', 'Ended', 'Rejected')),
  asked_by uuid references public.profiles(id) on delete set null default auth.uid(),
  asked_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  early_reason text, early_paper text, early_by uuid references public.profiles(id) on delete set null, early_at timestamptz,
  ended_how text, ended_on date, ended_by uuid references public.profiles(id) on delete set null
);
create unique index if not exists term_deposits_one_running on public.term_deposits(account_id) where status = 'Active';
create index if not exists term_deposits_member on public.term_deposits(member_id);

create table if not exists public.account_fees (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 3 and 60),
  kind text not null check (kind in ('month', 'withdrawal', 'transfer')),
  is_percent boolean not null default false,
  amount numeric(14,2) not null check (amount > 0),
  least numeric(14,2), most numeric(14,2),
  categories text[] not null,
  active boolean not null default true,
  updated_by uuid references public.profiles(id) on delete set null default auth.uid(),
  updated_at timestamptz not null default now(),
  check (not is_percent or (kind <> 'month' and amount <= 100))
);
create unique index if not exists account_fees_name on public.account_fees(lower(name));

create table if not exists public.fee_runs (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'CHG-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  branch_id uuid not null references public.branches(id) on delete restrict,
  -- Empty for one fee that staff charge by hand.
  period date,
  reason text,
  accounts integer not null default 0,
  total numeric(14,2) not null default 0,
  short integer not null default 0,
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  prepared_by uuid references public.profiles(id) on delete set null default auth.uid(),
  prepared_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text
);
create unique index if not exists fee_runs_one_month on public.fee_runs(branch_id, period) where status <> 'Rejected' and period is not null;

create table if not exists public.fee_lines (
  id uuid primary key default gen_random_uuid(),
  run_id uuid not null references public.fee_runs(id) on delete cascade,
  account_id uuid not null references public.accounts(id) on delete restrict,
  fee_id uuid references public.account_fees(id) on delete restrict,
  name text not null,
  times integer not null default 1,
  amount numeric(14,2) not null check (amount > 0),
  status text not null default 'Waiting' check (status in ('Waiting', 'Charged', 'Not enough money', 'Left out')),
  tx_id uuid references public.transactions(id) on delete restrict
);
create index if not exists fee_lines_run on public.fee_lines(run_id);
create index if not exists fee_lines_account on public.fee_lines(account_id);

do $$ declare x text[]; begin
  foreach x slice 1 in array array[['loan_redates', 'New payment dates'], ['term_deposits', 'Fixed deposit'], ['account_fees', 'Account fee'], ['fee_runs', 'Fee list'], ['fee_lines', '']] loop
    execute format('alter table public.%I enable row level security', x[1]);
    execute format('revoke all on public.%I from public, anon, authenticated', x[1]);
    execute format('grant select, insert, update, delete on public.%I to service_role', x[1]);
    execute format('drop trigger if exists trg_audit on public.%I', x[1]);
    if x[2] <> '' then execute format('create trigger trg_audit after insert or update on public.%I for each row execute function public.write_audit_log(%L)', x[1], x[2]); end if;
  end loop;
  if not exists (select 1 from public.account_fees) then
    insert into public.account_fees(name, kind, is_percent, amount, least, most, categories) values
      ('Monthly account fee', 'month', false, 5, null, null, array['Voluntary Saving', 'Regular Saving']),
      ('Withdrawal fee', 'withdrawal', true, 0.1, 2, 50, array['Voluntary Saving', 'Regular Saving']);
  end if;
end $$;

/* ---------- new payment dates ---------- */
-- The day the months of the payment plan are counted from.
create or replace function public.loan_start(l public.loans) returns date language sql immutable set search_path = public as $$ select coalesce(l.plan_from, l.disbursed_on); $$;

create or replace function public.loan_days_late(l public.loans, p_day date) returns integer language plpgsql stable security definer set search_path = public as $$
declare v_due integer; v_first integer; v_days integer := 0; r public.loan_redates%rowtype;
begin
  if l.disbursed_on is null then return 0; end if;
  -- A day before the new payment dates is judged by the dates of that time.
  if l.plan_made > p_day then
    select * into r from public.loan_redates where loan_id = l.id and status = 'Completed' and made_on > p_day order by made_on, reviewed_at limit 1;
    if r.id is not null then l.plan_from := r.old_from; l.plan_amount := r.old_amount; l.plan_parts := r.old_parts; l.plan_made := r.old_made; l.plan_days := r.old_days; l.term_months := r.old_term; end if;
  end if;
  select max(n) into v_due from generate_series(1, l.term_months) n where (public.loan_start(l) + make_interval(months => n))::date < p_day;
  if v_due is not null and public.loan_missed(l, v_due) > 0 then
    select min(n) into v_first from generate_series(1, v_due) n where public.loan_missed(l, n) > 0;
    v_days := p_day - (public.loan_start(l) + make_interval(months => v_first))::date;
  end if;
  -- New dates do not make a late loan good at once. It keeps its group until some payments came on time.
  if l.plan_days > 0 and (v_days > 0 or coalesce(v_due, 0) < (select (redate_rules->>'hold')::integer from public.org_settings where id)) then v_days := greatest(v_days, l.plan_days); end if;
  return v_days;
end $$;
create or replace function public.loan_months_due(l public.loans)
returns integer language sql stable set search_path = public as $$
  select case when l.disbursed_on is null then 0 else coalesce((select max(n) from generate_series(1, l.term_months) n
    where (public.loan_start(l) + make_interval(months => n))::date < public.business_today()), 0) end;
$$;
create or replace function public.loan_plan(l public.loans, n integer, out payment numeric, out left_over numeric)
language plpgsql stable security definer set search_path = public as $$
declare m numeric := case when (select loan_interest from public.org_settings where id) then l.interest_rate / 1200 else 0 end; x record; t integer; k integer; v_pay numeric;
begin
  payment := 0; left_over := 0;
  for x in select p.amount, p.month_no from public.loan_payouts p where p.loan_id = l.id and p.part_no > l.plan_parts
    union all select coalesce(l.plan_amount, l.paid_out, l.principal), 0 where l.plan_from is not null or not exists (select 1 from public.loan_payouts p where p.loan_id = l.id) loop
    t := l.term_months - x.month_no; k := n - x.month_no;
    v_pay := case when m = 0 then x.amount / t else x.amount * m / (1 - power(1 + m, -t)) end;
    if x.month_no < greatest(n, 1) then payment := payment + v_pay; end if;
    left_over := left_over + case when n >= l.term_months then 0 when k <= 0 then x.amount when m = 0 then greatest(x.amount - v_pay * k, 0)
      else greatest(x.amount * power(1 + m, k) - v_pay * (power(1 + m, k) - 1) / m, 0) end;
  end loop;
end; $$;
-- The loan as it would be with the new dates. Interest and penalty up to today stay owed.
create or replace function public.loan_redated(l public.loans, p_months integer, p_first date) returns public.loans language plpgsql stable security definer set search_path = public as $$
declare n public.loans%rowtype := l; t date := public.business_today();
begin
  n.interest_owed := public.loan_interest_due(l); n.penalty_owed := public.loan_penalty_due(l); n.interest_from := t; n.penalty_through := 0;
  n.plan_days := public.loan_days_late(l, t); n.plan_made := t; n.plan_amount := l.outstanding_balance;
  n.plan_parts := coalesce((select max(part_no) from public.loan_payouts where loan_id = l.id), 0);
  n.plan_from := (p_first - interval '1 month')::date; n.term_months := p_months;
  return n;
end $$;
-- The first payment on the new dates: the part of the loan, and all interest and penalty up to that day.
create or replace function public.loan_first_new(l public.loans) returns numeric language sql stable security definer set search_path = public as $$
  select round(public.loan_missed(l, 1) + public.loan_interest_due(l) + public.loan_penalty_due(l) + case when l.interest_from is not null and (select loan_interest from public.org_settings where id)
    then l.outstanding_balance * l.interest_rate / 100 * greatest((l.plan_from + interval '1 month')::date - greatest(public.business_today(), l.interest_from), 0) / 365 else 0 end, 2);
$$;
create or replace function public.redate_blocked(l public.loans, p_skip uuid default null) returns text language plpgsql stable security definer set search_path = public as $$
declare r jsonb := (select redate_rules from public.org_settings where id);
begin
  if not (r->>'on')::boolean then return 'New payment dates are switched off in Admin, Transactions'; end if;
  if l.status <> 'Active' or l.disbursed_on is null then return 'Only a running loan can get new payment dates'; end if;
  if l.outstanding_balance <= 0 then return 'Nothing of this loan is left to pay'; end if;
  if exists (select 1 from public.loan_redates where loan_id = l.id and status = 'Pending' and id is distinct from p_skip) then return 'New payment dates for this loan are already waiting for approval'; end if;
  if (select count(*) from public.loan_redates where loan_id = l.id and status = 'Completed') >= (r->>'times')::integer then return format('This loan already got new payment dates as often as allowed (%s)', r->>'times'); end if;
  if public.loan_to_come(l) > 0 then return 'A part of this loan is still to be paid out. Pay it out or end the payout first'; end if;
  if exists (select 1 from public.loan_topups where loan_id = l.id and status in ('Committee', 'Manager', 'Approved')) then return 'A top-up of this loan is on its way'; end if;
  if exists (select 1 from public.loan_write_offs where loan_id = l.id and status = 'Pending') then return 'A write-off of this loan is waiting for a decision'; end if;
  if exists (select 1 from public.loan_collections where loan_id = l.id and status = 'Waiting') or exists (select 1 from public.collateral_recoveries where loan_id = l.id and status in ('Waiting', 'Approved')) then return 'Savings or collateral are already being used for this loan'; end if;
  if exists (select 1 from public.member_exits where member_id = l.member_id and (status in ('Waiting', 'Approved', 'Paying') or (kind = 'died' and status = 'Done'))) then return 'This member is leaving Vertex'; end if;
  return null;
end $$;
create or replace function public.redate_problem(l public.loans, p_months integer, p_first date) returns text language plpgsql stable security definer set search_path = public as $$
declare r jsonb := (select redate_rules from public.org_settings where id); t date := public.business_today(); v_most integer := greatest(l.term_months - public.loan_months_due(l), 0) + (r->>'max_months')::integer;
begin
  if p_months is null or p_months < 1 or p_months > v_most then return format('Choose 1 to %s payments', v_most); end if;
  if p_first is null or p_first <= t then return 'The first payment day must be after today'; end if;
  if p_first > (t + make_interval(months => (r->>'wait')::integer))::date then return format('The first payment can be up to %s from now', to_char((t + make_interval(months => (r->>'wait')::integer))::date, 'DD Mon YYYY')); end if;
  if extract(day from p_first) > 28 then return 'Choose a day from 1 to 28, so that every month has it'; end if;
  return null;
end $$;
create or replace function public.may_review_redate(w public.loan_redates) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(w.branch_id = any(public.my_gm_branches()), false)
    or (w.owed <= (select (redate_rules->>'gm_above')::numeric from public.org_settings where id) and public.can_approve_write_off(w.branch_id));
$$;
-- What the new dates mean, before anything is sent.
create or replace function public.look_redate(p_loan uuid, p_months integer default null, p_first date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype; n public.loans%rowtype; r jsonb := (select redate_rules from public.org_settings where id); v_no text; v_bad text; v_out jsonb;
begin
  select * into l from public.loans where id = p_loan;
  if l.id is null or not public.can_work_on_loan(l.branch_id) then raise exception 'Not allowed to work on this loan' using errcode = '42501'; end if;
  v_no := public.redate_blocked(l);
  v_out := jsonb_build_object('id', l.id, 'number', public.loan_no(l), 'product', l.product_type, 'member', (select full_name from public.members where id = l.member_id), 'outstanding', l.outstanding_balance, 'interest', public.loan_interest_due(l), 'penalty', public.loan_penalty_due(l),
    'days', (public.loan_late(l)->>'days')::integer, 'term', l.term_months, 'left', greatest(l.term_months - public.loan_months_due(l), 0), 'most', greatest(l.term_months - public.loan_months_due(l), 0) + (r->>'max_months')::integer, 'rules', r, 'today', public.business_today(), 'no', v_no);
  if v_no is not null then return v_out; end if;
  v_out := v_out || jsonb_build_object('payment', round((select payment from public.loan_plan(l, l.term_months)), 2), 'ends', (public.loan_start(l) + make_interval(months => l.term_months))::date);
  if p_months is null and p_first is null then return v_out; end if;
  v_bad := public.redate_problem(l, p_months, p_first);
  if v_bad is not null then return v_out || jsonb_build_object('problem', v_bad); end if;
  n := public.loan_redated(l, p_months, p_first);
  return v_out || jsonb_build_object('new_payment', round((select payment from public.loan_plan(n, p_months)), 2), 'new_first', public.loan_first_new(n), 'new_ends', (n.plan_from + make_interval(months => p_months))::date);
end $$;
create or replace function public.request_redate(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; w public.loan_redates%rowtype; v_no text; v_first date; v_gm uuid; v_to uuid[];
begin
  select * into l from public.loans where id = nullif(p->>'loan', '')::uuid for update;
  if l.id is null or not public.can_work_on_loan(l.branch_id) then raise exception 'Not allowed to work on this loan' using errcode = '42501'; end if;
  if coalesce(p->>'months', '') !~ '^[0-9]{1,3}$' then raise exception 'Enter the number of payments' using errcode = '22023'; end if;
  begin v_first := nullif(p->>'first', '')::date; exception when others then raise exception 'Check the first payment day' using errcode = '22023'; end;
  v_no := coalesce(public.redate_blocked(l), public.redate_problem(l, (p->>'months')::integer, v_first));
  if v_no is not null then raise exception '%', v_no using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'reason', ''))) not between 10 and 500 then raise exception 'Write the reason, 10 to 500 characters' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'paper', ''))) not between 2 and 60 then raise exception 'Enter the number of the paper the member signed' using errcode = '22023'; end if;
  if coalesce(p->>'agreed', '') <> 'true' then raise exception 'The member and the guarantors must agree first' using errcode = '22023'; end if;
  insert into public.loan_redates(loan_id, member_id, branch_id, months, first_on, reason, paper, owed, days_late)
  values (l.id, l.member_id, l.branch_id, (p->>'months')::integer, v_first, btrim(p->>'reason'), btrim(p->>'paper'), l.outstanding_balance, (public.loan_late(l)->>'days')::integer) returning * into w;
  v_gm := public.general_manager_of(l.branch_id);
  v_to := case when w.owed > (select (redate_rules->>'gm_above')::numeric from public.org_settings where id) then case when v_gm is null then public.super_admins() else array[v_gm] end else public.staff_who_can('loans.write_off', l.branch_id) end;
  perform public.notify_users(array_remove(v_to, auth.uid()), 'waiting_loan', 'New payment dates to approve', (select full_name from public.members where id = l.member_id) || ', loan ' || public.loan_no(l) || ', ' || w.months || case when w.months = 1 then ' payment' else ' payments' end || ' from ' || to_char(w.first_on, 'FMDD Mon YYYY') || ' (' || w.number || '). Open Loan, Top-up and Waiving.', w.id);
  return jsonb_build_object('id', w.id, 'number', w.number);
end $$;
create or replace function public.decide_redate(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare w public.loan_redates%rowtype; l public.loans%rowtype; n public.loans%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_no text; v_first numeric;
begin
  select q.* into l from public.loans q join public.loan_redates x on x.loan_id = q.id where x.id = p_id for update of q;
  select * into w from public.loan_redates where id = p_id for update;
  if w.id is null or w.status <> 'Pending' then raise exception 'This request is not waiting for a decision' using errcode = '22023'; end if;
  if not public.may_review_redate(w) and (coalesce(p_yes, false) or w.requested_by is distinct from auth.uid() or not public.can_work_on_loan(w.branch_id)) then
    raise exception '%', case when w.owed > (select (redate_rules->>'gm_above')::numeric from public.org_settings where id) then 'The General Manager decides on a loan of this size' else 'The branch manager decides on this' end using errcode = '42501';
  end if;
  if length(v_note) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) < 5 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.loan_redates set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = w.id;
    if w.requested_by is distinct from auth.uid() then perform public.notify_users(array[w.requested_by], 'result', 'New payment dates refused', w.number || ': ' || v_note, w.id); end if;
    return jsonb_build_object('status', 'Rejected');
  end if;
  if w.requested_by = public.second_person() then raise exception 'You asked for this, so another person must approve it' using errcode = '42501'; end if;
  if public.own_loan(w.member_id) then raise exception 'This is your own loan, so another person must decide' using errcode = '42501'; end if;
  v_no := public.redate_blocked(l, w.id);
  if v_no is not null then raise exception '%', v_no using errcode = '22023'; end if;
  if w.first_on <= public.business_today() then raise exception 'The first payment day is over. Refuse the request and ask again with a later day' using errcode = '22023'; end if;
  n := public.loan_redated(l, w.months, w.first_on);
  update public.loan_redates set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note, owed = l.outstanding_balance, made_on = n.plan_made, days_late = (public.loan_late(l)->>'days')::integer,
    old_from = l.plan_from, old_amount = l.plan_amount, old_parts = l.plan_parts, old_made = l.plan_made, old_days = l.plan_days, old_term = l.term_months where id = w.id;
  update public.loans set interest_owed = n.interest_owed, penalty_owed = n.penalty_owed, interest_from = n.interest_from, penalty_through = 0, paid_late = coalesce(paid_late, false) or (public.loan_late(l)->>'days')::integer > 0,
    plan_from = n.plan_from, plan_amount = n.plan_amount, plan_parts = n.plan_parts, plan_made = n.plan_made, plan_days = n.plan_days, term_months = n.term_months where id = l.id;
  insert into public.loan_steps(loan_id, step, note) values (l.id, 'New payment dates', w.number || ', ' || w.months || case when w.months = 1 then ' payment' else ' payments' end || ' from ' || to_char(w.first_on, 'FMDD Mon YYYY'));
  delete from public.batch_told where kind in ('auto_repay', 'loan_late') and ref = l.id;
  select * into n from public.loans where id = l.id; v_first := public.loan_first_new(n);
  if w.requested_by is distinct from auth.uid() then perform public.notify_users(array[w.requested_by], 'result', 'New payment dates approved', w.number || ', loan ' || public.loan_no(l) || '.', w.id); end if;
  perform public.tell_member((select user_id from public.members where id = w.member_id), 'loan', 'New payment dates for your loan', 'Loan ' || public.loan_no(l) || ' now has ' || w.months || case when w.months = 1 then ' payment' else ' payments' end || '. The first one is ' || public.cost_money(v_first) || ' on ' || to_char(w.first_on, 'FMDD Mon YYYY')
    || case when w.months > 1 then ', then about ' || public.cost_money(round((select payment from public.loan_plan(n, w.months)), 2)) || ' every month' else '' end || '. Open the loan to see all dates.', l.id);
  return jsonb_build_object('status', 'Completed', 'first', v_first);
end $$;
create or replace function public.save_redate_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'on', '') not in ('true', 'false') then raise exception 'Choose yes or no' using errcode = '22023'; end if;
  if coalesce(p->>'max_months', '') !~ '^[0-9]{1,3}$' or (p->>'max_months')::integer > 120 then raise exception 'Up to 120 months can be added' using errcode = '22023'; end if;
  if coalesce(p->>'wait', '') !~ '^[0-9]{1,2}$' or (p->>'wait')::integer not between 1 and 12 then raise exception 'The first payment can wait 1 to 12 months' using errcode = '22023'; end if;
  if coalesce(p->>'times', '') !~ '^[0-9]{1,2}$' or (p->>'times')::integer not between 1 and 10 then raise exception 'A loan can get new dates 1 to 10 times' using errcode = '22023'; end if;
  if coalesce(p->>'hold', '') !~ '^[0-9]{1,2}$' or (p->>'hold')::integer > 12 then raise exception 'Choose 0 to 12 payments on time' using errcode = '22023'; end if;
  if coalesce(p->>'gm_above', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then raise exception 'Enter the amount for the General Manager' using errcode = '22023'; end if;
  update public.org_settings set redate_rules = jsonb_build_object('on', (p->>'on')::boolean, 'max_months', (p->>'max_months')::integer, 'wait', (p->>'wait')::integer, 'times', (p->>'times')::integer, 'gm_above', (p->>'gm_above')::numeric, 'hold', (p->>'hold')::integer), updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- fixed deposits ---------- */
-- Simple interest by days, from the first day of the contract up to p_day, never past the last day.
create or replace function public.deposit_interest(d public.term_deposits, p_day date) returns numeric language sql immutable set search_path = public as $$
  select case when d.starts_on is null then 0 else round(d.amount * d.rate / 100 * greatest(least(p_day, d.ends_on) - d.starts_on, 0) / 365, 2) end;
$$;
-- The last day up to which monthly interest can be paid now.
create or replace function public.deposit_through(d public.term_deposits) returns date language sql stable security definer set search_path = public as $$
  select case when d.ends_on <= public.business_today() then d.ends_on else (select max((d.starts_on + make_interval(months => k))::date) from generate_series(0, d.months) k where (d.starts_on + make_interval(months => k))::date <= public.business_today()) end;
$$;
-- What Finance has to do now.
create or replace function public.deposit_task(d public.term_deposits) returns text language sql stable security definer set search_path = public as $$
  select case when d.status <> 'Active' or d.early_at is not null then null when d.ends_on <= public.business_today() then d.at_end
    when d.interest = 'month' and public.deposit_interest(d, public.deposit_through(d)) - d.interest_paid > 0 then 'interest' end;
$$;
create or replace function public.deposit_early(d public.term_deposits) returns numeric language sql stable security definer set search_path = public as $$
  select round(d.amount * least(d.rate, (select (deposit_rules->>'early_rate')::numeric from public.org_settings where id)) / 100 * greatest(public.business_today() - d.starts_on, 0) / 365, 2);
$$;
create or replace function public.may_see_deposits(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.may_ask_wakeup(p_branch) or public.may_approve_wakeup(p_branch) or public.may_pay_loan(p_branch) or coalesce(p_branch = public.my_branch() and (public.has_permission('members.view_branch') or public.has_permission('audit.read_only')), false);
$$;
-- One booking of a contract. The balance is changed here too.
create or replace function public.deposit_entry(d public.term_deposits, p_account uuid, p_type text, p_in boolean, p_amount numeric, p_step text, p_text text) returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare a public.accounts%rowtype; v_id uuid; v_new numeric(14,2); v_old text := coalesce(current_setting('vertex.collect', true), '');
begin
  if p_amount <= 0 then return null; end if;
  select * into a from public.accounts where id = p_account for update;
  v_new := a.balance + case when p_in then p_amount else -p_amount end;
  if v_new < 0 then raise exception 'Account % has only %', a.account_number, public.cost_money(a.balance) using errcode = '22023'; end if;
  perform set_config('vertex.collect', d.id::text, true);
  update public.accounts set balance = v_new, updated_at = now() where id = a.id;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, checker_id, status, narration)
  values ('FD:' || d.id || ':' || p_step, encode(digest(d.id::text || '|' || split_part(p_step, ':', 1) || '|' || p_amount::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'DEP-' || upper(substr(gen_random_uuid()::text, 1, 8)),
    p_type, p_amount, a.balance, v_new, 'Internal', d.number, coalesce(case when p_step like 'open%' then d.asked_by when p_step like 'early%' then d.early_by end, auth.uid()), auth.uid(), 'Completed', p_text || ' (' || d.number || ')') returning id into v_id;
  perform set_config('vertex.collect', v_old, true);
  return v_id;
end $$;
create or replace function public.deposit_check(p jsonb) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r jsonb := (select deposit_rules from public.org_settings where id); a public.accounts%rowtype; m public.members%rowtype; v_amt numeric; v_rate numeric; v_free numeric; v_no text; t date := public.business_today(); v_end date; v_int numeric;
begin
  select * into a from public.accounts where account_number = btrim(coalesce(p->>'from', ''));
  if a.id is null or not public.may_ask_wakeup(a.branch_id) then return jsonb_build_object('problem', 'There is no such account in your branch'); end if;
  select * into m from public.members where id = a.member_id;
  v_free := greatest(a.balance - a.reserved_fund, 0);
  if coalesce(p->>'amount', '') ~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then v_amt := (p->>'amount')::numeric; end if;
  select (x->>1)::numeric into v_rate from jsonb_array_elements(r->'terms') x where x->>0 = p->>'months';
  v_no := case when not (r->>'on')::boolean then 'Fixed deposits are switched off in Admin, Transactions'
    when public.own_loan(m.id) then 'This is your own account, so another officer must do it'
    when m.kyc_status <> 'verified' or m.app_opened_at is not null then 'The ID check of this member is not finished'
    when m.left_at is not null or exists (select 1 from public.member_exits where member_id = m.id and (status in ('Waiting', 'Approved', 'Paying') or (kind = 'died' and status = 'Done'))) then 'This member is leaving Vertex'
    when a.category = 'Time Deposit' then 'Choose a savings account, not a time deposit'
    when a.joint_rule is not null then 'The money of a joint account cannot go into a fixed deposit'
    when a.status <> 'Verified' then 'This account is not open (' || lower(a.status) || ')'
    when v_rate is null then 'Choose how long the money stays'
    when v_amt is null then 'Enter the amount'
    when v_amt < (r->>'min')::numeric then 'The smallest fixed deposit is ' || public.cost_money((r->>'min')::numeric)
    when v_amt > v_free then 'Only ' || public.cost_money(v_free) || ' of this account is free' end;
  if v_rate is not null and v_amt is not null then v_end := (t + make_interval(months => (p->>'months')::integer))::date; v_int := round(v_amt * v_rate / 100 * (v_end - t) / 365, 2); end if;
  return jsonb_build_object('account_id', a.id, 'member', m.full_name || ', ' || a.category, 'free', v_free, 'rate', v_rate, 'ends', v_end, 'interest', v_int, 'problem', v_no);
end $$;
create or replace function public.look_deposit(p jsonb) returns jsonb language plpgsql stable security definer set search_path = public as $$
begin perform public.require_staff(); return public.deposit_check(p) - 'account_id'; end $$;
create or replace function public.ask_deposit(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare x jsonb; a public.accounts%rowtype; d public.term_deposits%rowtype;
begin
  perform public.require_staff();
  x := public.deposit_check(p);
  if x->>'problem' is not null then raise exception '%', x->>'problem' using errcode = '22023'; end if;
  if coalesce(p->>'interest', '') not in ('end', 'month') then raise exception 'Choose when the interest is paid' using errcode = '22023'; end if;
  if coalesce(p->>'at_end', '') not in ('pay', 'renew') then raise exception 'Choose what happens on the last day' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'paper', ''))) not between 2 and 60 then raise exception 'Enter the number of the paper the member signed' using errcode = '22023'; end if;
  select * into a from public.accounts where id = (x->>'account_id')::uuid for update;
  insert into public.term_deposits(member_id, branch_id, from_id, amount, months, rate, interest, at_end, paper)
  values (a.member_id, a.branch_id, a.id, (p->>'amount')::numeric, (p->>'months')::integer, (x->>'rate')::numeric, p->>'interest', p->>'at_end', btrim(p->>'paper')) returning * into d;
  perform public.notify_users(array_remove(public.staff_who_can('branch.approve', a.branch_id) || public.general_manager_of(a.branch_id), auth.uid()), 'waiting_tx', 'Fixed deposit to approve', (x->>'member') || ', ' || public.cost_money(d.amount) || ' for ' || d.months || case when d.months = 1 then ' month' else ' months' end || ' (' || d.number || '). Open Transactions, Fixed Deposits.', d.id);
  return jsonb_build_object('id', d.id, 'number', d.number);
end $$;
-- Ends the contract: interest first, then the money back to savings, then the account is closed.
create or replace function public.finish_deposit(d public.term_deposits, p_to uuid, p_interest numeric, p_step text, p_how text) returns numeric language plpgsql security definer set search_path = public as $$
declare a public.accounts%rowtype; c public.accounts%rowtype; v_back numeric(14,2);
begin
  perform 1 from public.accounts where id in (d.account_id, p_to) order by id for update;
  select * into c from public.accounts where id = p_to;
  if c.id is null or c.member_id <> d.member_id or c.category = 'Time Deposit' or c.status not in ('Verified', 'Debit Suspension') then raise exception 'Choose an open savings account of this member' using errcode = '22023'; end if;
  update public.accounts set matures_on = least(matures_on, public.business_today()) where id = d.account_id;
  if p_interest > 0 then perform public.deposit_entry(d, c.id, 'savings_interest', true, p_interest, p_step || ':interest', 'Interest of the fixed deposit'); end if;
  if p_interest < 0 then perform public.deposit_entry(d, d.account_id, 'fee', false, -p_interest, p_step || ':back', 'Monthly interest paid too much, taken back'); end if;
  select * into a from public.accounts where id = d.account_id; v_back := a.balance;
  perform public.deposit_entry(d, a.id, 'transfer', false, v_back, p_step || ':dr', 'Fixed deposit ended');
  perform public.deposit_entry(d, c.id, 'transfer', true, v_back, p_step || ':cr', 'Fixed deposit ended');
  update public.term_deposits set status = 'Ended', interest_paid = interest_paid + p_interest, ended_how = p_how, ended_on = public.business_today(), ended_by = auth.uid() where id = d.id;
  update public.accounts set status = 'Closed', updated_at = now() where id = a.id;
  return v_back + greatest(p_interest, 0);
end $$;
create or replace function public.review_deposit(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare d public.term_deposits%rowtype; x jsonb; a public.accounts%rowtype; v_id uuid; v_no text; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_early boolean; v_asker uuid; v_user uuid; v_sum numeric; v_type text; t date := public.business_today();
begin
  perform public.require_staff();
  select * into d from public.term_deposits where id = p_id for update;
  v_early := d.status = 'Active' and d.early_at is not null; v_asker := case when v_early then d.early_by else d.asked_by end;
  if d.id is null or not (d.status = 'Pending' or v_early) then raise exception 'This is not waiting for a decision' using errcode = '22023'; end if;
  if not public.may_approve_wakeup(d.branch_id) and (coalesce(p_yes, false) or v_asker is distinct from auth.uid()) then raise exception 'The branch manager or the General Manager decides on this' using errcode = '42501'; end if;
  select user_id into v_user from public.members where id = d.member_id;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    if v_early then update public.term_deposits set early_reason = null, early_paper = null, early_by = null, early_at = null, review_note = v_note where id = d.id;
    else update public.term_deposits set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = d.id; end if;
    if v_asker is distinct from auth.uid() then perform public.notify_users(array[v_asker], 'result', case when v_early then 'The fixed deposit goes on' else 'Fixed deposit refused' end, d.number || ': ' || v_note, d.id); end if;
    return jsonb_build_object('status', 'Rejected');
  end if;
  if v_asker = public.second_person() then raise exception 'You asked for this, so another person must approve it' using errcode = '42501'; end if;
  if public.own_loan(d.member_id) then raise exception 'This is your own account, so another person must decide' using errcode = '42501'; end if;
  if v_early then
    v_sum := public.finish_deposit(d, d.from_id, public.deposit_early(d) - d.interest_paid, 'early', 'Ended early');
    perform public.notify_users(array_remove(array[v_asker], auth.uid()), 'result', 'Fixed deposit ended', d.number || ', ' || public.cost_money(v_sum) || '.', d.id);
    perform public.tell_member(v_user, 'account', 'Your fixed deposit is ended', public.cost_money(v_sum) || ' is back in your savings account.', d.id);
    return jsonb_build_object('status', 'Ended', 'paid', v_sum);
  end if;
  select * into a from public.accounts where id = d.from_id for update;
  if not (select (deposit_rules->>'on')::boolean from public.org_settings where id) then raise exception 'Fixed deposits are switched off in Admin, Transactions' using errcode = '22023'; end if;
  if (select ho_verifies_accounts from public.org_settings where id) and not public.is_super_admin() then raise exception 'Head Office must give the final approval for accounts' using errcode = '42501'; end if;
  if a.joint_rule is not null then raise exception 'The money of a joint account cannot go into a fixed deposit' using errcode = '22023'; end if;
  if a.balance - a.reserved_fund < d.amount then raise exception 'Only % of account % is free now', public.cost_money(greatest(a.balance - a.reserved_fund, 0)), a.account_number using errcode = '22023'; end if;
  v_type := a.account_type; v_no := nextval('public.account_number_seq')::text;
  insert into public.accounts(member_id, branch_id, account_number, category, account_type, status, approved_by, opened_by) values (d.member_id, d.branch_id, v_no, 'Time Deposit', v_type, 'Verified', auth.uid(), d.asked_by) returning id into v_id;
  update public.term_deposits set status = 'Active', account_id = v_id, starts_on = t, ends_on = (t + make_interval(months => d.months))::date, reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = d.id returning * into d;
  -- The contract decides the rate and the last day, not the general rule for time deposits.
  update public.accounts set interest_rate = d.rate, matures_on = d.ends_on where id = v_id;
  perform public.deposit_entry(d, a.id, 'transfer', false, d.amount, 'open:dr', 'Into a fixed deposit');
  perform public.deposit_entry(d, v_id, 'transfer', true, d.amount, 'open:cr', 'Into a fixed deposit');
  perform public.notify_users(array_remove(array[d.asked_by], auth.uid()), 'result', 'Fixed deposit approved', d.number || ', account ' || v_no || '.', d.id);
  perform public.tell_member(v_user, 'account', 'Your fixed deposit has started', public.cost_money(d.amount) || ' stays until ' || to_char(d.ends_on, 'FMDD Mon YYYY') || ' at ' || trim_scale(d.rate) || '% a year. Account ' || v_no || '.', d.id);
  return jsonb_build_object('status', 'Active', 'account', v_no);
end $$;
create or replace function public.ask_early_end(p_id uuid, p_reason text, p_paper text) returns void language plpgsql security definer set search_path = public as $$
declare d public.term_deposits%rowtype;
begin
  perform public.require_staff();
  select * into d from public.term_deposits where id = p_id for update;
  if d.id is null or not public.may_ask_wakeup(d.branch_id) then raise exception 'Your access does not include this deposit' using errcode = '42501'; end if;
  if public.own_loan(d.member_id) then raise exception 'This is your own account, so another officer must do it' using errcode = '42501'; end if;
  if d.status <> 'Active' then raise exception 'This deposit is not running' using errcode = '22023'; end if;
  if d.early_at is not null then raise exception 'The early end is already waiting for approval' using errcode = '22023'; end if;
  if d.ends_on <= public.business_today() then raise exception 'The last day is reached. Finance can pay it out now' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_paper, ''))) not between 2 and 60 then raise exception 'Enter the number of the paper the member signed' using errcode = '22023'; end if;
  update public.term_deposits set early_reason = btrim(p_reason), early_paper = btrim(p_paper), early_by = auth.uid(), early_at = now() where id = d.id;
  perform public.notify_users(array_remove(public.staff_who_can('branch.approve', d.branch_id) || public.general_manager_of(d.branch_id), auth.uid()), 'waiting_tx', 'Fixed deposit to end early', (select full_name from public.members where id = d.member_id) || ', ' || public.cost_money(d.amount) || ' (' || d.number || '). Open Transactions, Fixed Deposits.', d.id);
end $$;
-- The member can change what happens on the last day while the contract runs.
create or replace function public.change_deposit(p_id uuid, p_at_end text, p_paper text) returns void language plpgsql security definer set search_path = public as $$
declare d public.term_deposits%rowtype;
begin
  perform public.require_staff();
  select * into d from public.term_deposits where id = p_id for update;
  if d.id is null or not public.may_ask_wakeup(d.branch_id) then raise exception 'Your access does not include this deposit' using errcode = '42501'; end if;
  if public.own_loan(d.member_id) then raise exception 'This is your own account, so another officer must do it' using errcode = '42501'; end if;
  if d.status <> 'Active' then raise exception 'This deposit is not running' using errcode = '22023'; end if;
  if coalesce(p_at_end, '') not in ('pay', 'renew') then raise exception 'Choose what happens on the last day' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_paper, ''))) not between 2 and 60 then raise exception 'Enter the number of the paper the member signed' using errcode = '22023'; end if;
  update public.term_deposits set at_end = p_at_end, paper = btrim(p_paper) where id = d.id;
end $$;
-- Finance: monthly interest, the money on the last day, or the start of a new term.
create or replace function public.pay_deposit(p_id uuid, p_do text, p_to text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare d public.term_deposits%rowtype; n public.term_deposits%rowtype; c public.accounts%rowtype; v_rate numeric; v_amt numeric(14,2); v_user uuid; v_through date;
begin
  perform public.require_staff();
  select * into d from public.term_deposits where id = p_id for update;
  if d.id is null or not public.may_pay_loan(d.branch_id) then raise exception 'Finance does this' using errcode = '42501'; end if;
  if public.own_loan(d.member_id) then raise exception 'This is your own account, so another officer must do it' using errcode = '42501'; end if;
  if d.status <> 'Active' then raise exception 'This deposit is not running' using errcode = '22023'; end if;
  if d.early_at is not null then raise exception 'The early end is waiting for a decision' using errcode = '22023'; end if;
  if coalesce(p_do, '') not in ('interest', 'pay', 'renew') then raise exception 'Choose what to do' using errcode = '22023'; end if;
  if p_do <> 'interest' and d.ends_on > public.business_today() then raise exception 'This deposit runs until %', to_char(d.ends_on, 'DD Mon YYYY') using errcode = '22023'; end if;
  -- The branch of the money may already be settled with the heirs.
  if exists (select 1 from public.members where id = d.member_id and left_at is not null) or exists (select 1 from public.member_exits where member_id = d.member_id and status in ('Waiting', 'Approved', 'Paying')) then raise exception 'This member is leaving Vertex. The money is paid there' using errcode = '22023'; end if;
  if nullif(btrim(coalesce(p_to, '')), '') is null then select * into c from public.accounts where id = d.from_id; else select * into c from public.accounts where account_number = btrim(p_to) and member_id = d.member_id; end if;
  if c.id is null or c.category = 'Time Deposit' or c.status not in ('Verified', 'Debit Suspension') then raise exception 'Choose an open savings account of this member' using errcode = '22023'; end if;
  select user_id into v_user from public.members where id = d.member_id;
  if p_do = 'pay' then
    v_amt := public.finish_deposit(d, c.id, public.deposit_interest(d, d.ends_on) - d.interest_paid, 'end', 'Paid on the last day');
    perform public.tell_member(v_user, 'account', 'Your fixed deposit is paid', public.cost_money(v_amt) || ' is in account ' || c.account_number || '.', d.id);
    return jsonb_build_object('paid', v_amt, 'account', c.account_number);
  end if;
  v_through := public.deposit_through(d); v_amt := public.deposit_interest(d, v_through) - d.interest_paid;
  if p_do = 'interest' then
    if d.interest <> 'month' then raise exception 'The interest of this deposit is paid on the last day' using errcode = '22023'; end if;
    if v_amt <= 0 then raise exception 'No interest is due now' using errcode = '22023'; end if;
  else
    select (x->>1)::numeric into v_rate from public.org_settings o cross join jsonb_array_elements(o.deposit_rules->'terms') x where o.id and (o.deposit_rules->>'on')::boolean and x->>0 = d.months::text;
    if v_rate is null then raise exception 'Deposits of % months are not offered any more. Pay it out', d.months using errcode = '22023'; end if;
  end if;
  if v_amt > 0 then
    perform public.deposit_entry(d, c.id, 'savings_interest', true, v_amt, 'interest-' || v_through || ':in', 'Interest of the fixed deposit');
    update public.term_deposits set interest_paid = interest_paid + v_amt where id = d.id;
  end if;
  if p_do = 'interest' then
    perform public.tell_member(v_user, 'account', 'Interest of your fixed deposit', public.cost_money(v_amt) || ' is in account ' || c.account_number || '.', d.id);
    return jsonb_build_object('paid', v_amt, 'account', c.account_number);
  end if;
  update public.term_deposits set status = 'Ended', ended_how = 'Started again', ended_on = public.business_today(), ended_by = auth.uid() where id = d.id;
  -- The new term begins on the last day of the old one, so the member loses no day.
  insert into public.term_deposits(member_id, branch_id, from_id, account_id, amount, months, rate, interest, at_end, paper, starts_on, ends_on, renewed_from, status, reviewed_by, reviewed_at)
  values (d.member_id, d.branch_id, d.from_id, d.account_id, (select balance from public.accounts where id = d.account_id), d.months, v_rate, d.interest, d.at_end, d.paper, d.ends_on, (d.ends_on + make_interval(months => d.months))::date, d.id, 'Active', auth.uid(), now()) returning * into n;
  update public.accounts set interest_rate = n.rate, matures_on = n.ends_on, updated_at = now() where id = n.account_id;
  perform public.tell_member(v_user, 'account', 'Your fixed deposit started again', public.cost_money(n.amount) || ' stays until ' || to_char(n.ends_on, 'FMDD Mon YYYY') || ' at ' || trim_scale(n.rate) || '% a year.' || case when v_amt > 0 then ' The interest, ' || public.cost_money(v_amt) || ', is in account ' || c.account_number || '.' else '' end, n.id);
  return jsonb_build_object('paid', v_amt, 'number', n.number, 'ends', n.ends_on);
end $$;
create or replace function public.deposit_list(p_branch uuid default null, p_member uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_in uuid[]; v_me uuid := public.second_person(); m public.members%rowtype; r jsonb := (select deposit_rules from public.org_settings where id);
begin
  perform public.require_staff();
  if p_member is not null then
    select * into m from public.members where id = p_member;
    if not public.may_see_member(m) then raise exception 'Your access does not include this member' using errcode = '42501'; end if;
    v_in := array[m.branch_id];
  else
    select coalesce(array_agg(id), '{}') into v_in from public.branches b where (p_branch is null or b.id = p_branch) and public.may_see_deposits(b.id);
    if cardinality(v_in) = 0 then raise exception 'Your access does not include fixed deposits' using errcode = '42501'; end if;
  end if;
  return jsonb_build_object('today', public.business_today(), 'rules', r, 'ask', (r->>'on')::boolean and case when p_member is null then public.may_ask_wakeup(public.my_branch()) else public.may_ask_wakeup(m.branch_id) and not public.own_loan(m.id) and m.left_at is null end,
    'rows', (select coalesce(jsonb_agg(to_jsonb(q) - 'pos' order by q.pos, q.ends nulls last, q.at desc), '[]') from (
      select d.id, d.number, d.status, case when d.status = 'Pending' or d.early_at is not null then 1 when public.deposit_task(d) is not null then 2 when d.status = 'Active' then 3 else 4 end as pos, d.member_id, f.full_name as member, f.member_number, f.phone, b.name as branch, a.account_number as from_no, c.account_number as account,
        d.amount, d.months, d.rate, d.interest, d.at_end, d.paper, d.starts_on as starts, d.ends_on as ends, d.interest_paid as paid, case when d.status = 'Active' then public.deposit_interest(d, public.business_today()) end as earned,
        case when d.starts_on is null then round(d.amount * d.rate / 100 * ((public.business_today() + make_interval(months => d.months))::date - public.business_today()) / 365, 2) else public.deposit_interest(d, d.ends_on) end as full_interest,
        public.deposit_task(d) as task, case when d.status = 'Active' then public.deposit_interest(d, public.deposit_through(d)) - d.interest_paid end as due, d.early_at is not null as early, d.early_reason, d.early_paper, case when d.status = 'Active' then public.deposit_early(d) end as early_interest,
        p.full_name as by, d.asked_at as at, v.full_name as reviewer, d.review_note as note, e.full_name as early_by, d.ended_how, d.ended_on, x.number as renewed_from,
        (d.status = 'Pending' or d.early_at is not null) and d.status in ('Pending', 'Active') and public.may_approve_wakeup(d.branch_id) and case when d.status = 'Pending' then d.asked_by else d.early_by end is distinct from v_me and not public.own_loan(d.member_id) as can,
        d.status in ('Pending', 'Active') and coalesce(case when d.status = 'Pending' then d.asked_by else d.early_by end = auth.uid(), false) as mine,
        d.status = 'Active' and d.early_at is null and public.may_pay_loan(d.branch_id) and not public.own_loan(d.member_id) as can_pay, d.status = 'Active' and d.early_at is null and public.may_ask_wakeup(d.branch_id) and not public.own_loan(d.member_id) as can_change,
        case when d.status = 'Active' then (select jsonb_agg(s.account_number order by s.id <> d.from_id, s.account_number) from public.accounts s where s.member_id = d.member_id and s.category <> 'Time Deposit' and s.status in ('Verified', 'Debit Suspension')) end as accounts
      from public.term_deposits d join public.accounts a on a.id = d.from_id left join public.accounts c on c.id = d.account_id join public.members f on f.id = d.member_id join public.branches b on b.id = d.branch_id
        left join public.profiles p on p.id = d.asked_by left join public.profiles v on v.id = d.reviewed_by left join public.profiles e on e.id = d.early_by left join public.term_deposits x on x.id = d.renewed_from
      where case when p_member is null then d.branch_id = any(v_in) else d.member_id = p_member end order by 4, d.asked_at desc limit 500) q));
end $$;
create or replace function public.save_deposit_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare x jsonb; v_seen text[] := '{}';
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'on', '') not in ('true', 'false') then raise exception 'Choose yes or no' using errcode = '22023'; end if;
  if jsonb_typeof(p->'terms') is distinct from 'array' or jsonb_array_length(p->'terms') not between 1 and 10 then raise exception 'Enter 1 to 10 terms' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p->'terms') loop
    if coalesce(x->>0, '') !~ '^[0-9]{1,3}$' or (x->>0)::integer not between 1 and 120 then raise exception 'A term is 1 to 120 months' using errcode = '22023'; end if;
    if coalesce(x->>1, '') !~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' then raise exception 'The interest is between 0 and 99.99%%' using errcode = '22023'; end if;
    if (x->>0)::integer::text = any(v_seen) then raise exception 'The term of % months is there twice', x->>0 using errcode = '22023'; end if;
    v_seen := v_seen || (x->>0)::integer::text;
  end loop;
  if coalesce(p->>'min', '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then raise exception 'Enter the smallest amount' using errcode = '22023'; end if;
  if coalesce(p->>'early_rate', '') !~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' then raise exception 'Enter the interest for an early end' using errcode = '22023'; end if;
  update public.org_settings set deposit_rules = jsonb_build_object('on', (p->>'on')::boolean, 'terms', (select jsonb_agg(jsonb_build_array((y->>0)::integer, (y->>1)::numeric) order by (y->>0)::integer) from jsonb_array_elements(p->'terms') y), 'min', (p->>'min')::numeric, 'early_rate', (p->>'early_rate')::numeric), updated_by = auth.uid(), updated_at = now() where id;
end $$;
-- Only the contract moves money in or out of its account. A member who leaves, and money taken for a late loan, go their own way.
create or replace function public.guard_deposit() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'Rejected' or new.tx_type not in ('deposit', 'withdrawal', 'transfer', 'share_purchase', 'loan_disbursement') or coalesce(current_setting('vertex.collect', true), '') <> '' or coalesce(current_setting('vertex.exit', true), '') = new.member_id::text then return new; end if;
  if exists (select 1 from public.term_deposits where account_id = new.account_id and status = 'Active') then raise exception 'This account is a fixed deposit. Use Transactions, Fixed Deposits' using errcode = '42501'; end if;
  return new;
end $$;
drop trigger if exists trg_deposit on public.transactions;
create trigger trg_deposit before insert on public.transactions for each row execute function public.guard_deposit();
create or replace function public.end_deposits() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'members' then
    update public.term_deposits set status = 'Ended', ended_how = 'The member left', ended_on = public.business_today(), ended_by = auth.uid() where member_id = new.id and status = 'Active';
    update public.term_deposits set status = 'Rejected', reviewed_at = now(), review_note = 'The member left' where member_id = new.id and status = 'Pending';
  else
    update public.term_deposits set status = 'Ended', ended_how = 'The account was closed', ended_on = public.business_today(), ended_by = auth.uid() where account_id = new.id and status = 'Active';
  end if;
  return null;
end $$;
drop trigger if exists trg_deposits_end on public.members;
create trigger trg_deposits_end after update of left_at on public.members for each row when (new.left_at is not null and old.left_at is null) execute function public.end_deposits();
drop trigger if exists trg_deposits_end on public.accounts;
create trigger trg_deposits_end after update of status on public.accounts for each row when (new.status = 'Closed' and old.status is distinct from 'Closed') execute function public.end_deposits();

/* ---------- fees on savings accounts ---------- */
create or replace function public.may_charge_fees(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = public.my_branch() and public.has_permission('finance.post_interest'), false);
$$;
create or replace function public.may_see_fees(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.may_charge_fees(p_branch) or public.may_approve_wakeup(p_branch) or coalesce(p_branch = public.my_branch() and public.has_permission('audit.read_only'), false);
$$;
create or replace function public.save_fee(p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_cats text[]; v_least numeric; v_most numeric; v_pct boolean := coalesce(p->>'is_percent', '') = 'true';
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change the fees' using errcode = '42501'; end if;
  if length(btrim(coalesce(p->>'name', ''))) not between 3 and 60 then raise exception 'Give the fee a name, 3 to 60 letters' using errcode = '22023'; end if;
  if coalesce(p->>'kind', '') not in ('month', 'withdrawal', 'transfer') then raise exception 'Choose when the fee is counted' using errcode = '22023'; end if;
  if v_pct and p->>'kind' = 'month' then raise exception 'A monthly fee is a fixed amount' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,7}(\.[0-9]{1,2})?$' or (p->>'amount')::numeric <= 0 or (v_pct and (p->>'amount')::numeric > 100) then raise exception 'Enter how much the fee is' using errcode = '22023'; end if;
  if coalesce(p->>'least', '') !~ '^([0-9]{1,7}(\.[0-9]{1,2})?)?$' or coalesce(p->>'most', '') !~ '^([0-9]{1,7}(\.[0-9]{1,2})?)?$' then raise exception 'Check the smallest and the largest amount' using errcode = '22023'; end if;
  if v_pct then v_least := nullif(p->>'least', '')::numeric; v_most := nullif(p->>'most', '')::numeric; end if;
  if v_most < coalesce(v_least, 0) or v_most = 0 then raise exception 'The largest amount is below the smallest' using errcode = '22023'; end if;
  select array_agg(distinct x) into v_cats from jsonb_array_elements_text(case when jsonb_typeof(p->'categories') = 'array' then p->'categories' else '[]' end) x;
  if v_cats is null or not v_cats <@ array['Compulsory Saving', 'Voluntary Saving', 'Regular Saving', 'Kids Saving'] then raise exception 'Choose the accounts that pay this fee' using errcode = '22023'; end if;
  if exists (select 1 from public.account_fees where lower(name) = lower(btrim(p->>'name')) and id is distinct from v_id) then raise exception 'There is already a fee with this name' using errcode = '22023'; end if;
  if v_id is null then
    insert into public.account_fees(name, kind, is_percent, amount, least, most, categories, active) values (btrim(p->>'name'), p->>'kind', v_pct, (p->>'amount')::numeric, v_least, v_most, v_cats, coalesce(p->>'active', 'true') = 'true') returning id into v_id;
  else
    update public.account_fees set name = btrim(p->>'name'), kind = p->>'kind', is_percent = v_pct, amount = (p->>'amount')::numeric, least = v_least, most = v_most, categories = v_cats, active = coalesce(p->>'active', 'true') = 'true', updated_by = auth.uid(), updated_at = now() where id = v_id;
    if not found then raise exception 'This fee was not found' using errcode = '22023'; end if;
  end if;
  return v_id;
end $$;
-- The list of one branch and one finished month. Nothing is taken before another person approves it.
create or replace function public.prepare_fees(p_branch uuid, p_month date) returns jsonb language plpgsql security definer set search_path = public as $$
declare v_from date := date_trunc('month', p_month)::date; v_to date; a timestamptz; z timestamptz; r public.fee_runs%rowtype;
begin
  perform public.require_staff();
  if p_branch is null or not public.may_charge_fees(p_branch) then raise exception 'Your access does not include the fees of this branch' using errcode = '42501'; end if;
  if v_from is null then raise exception 'Choose the month' using errcode = '22023'; end if;
  v_to := (v_from + interval '1 month')::date;
  if v_to > public.business_today() then raise exception 'This month has not ended yet' using errcode = '22023'; end if;
  if v_to < public.business_today() - 365 then raise exception 'This month is too long ago' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('fees:' || p_branch, 0));
  if exists (select 1 from public.fee_runs where branch_id = p_branch and period = v_from and status <> 'Rejected') then raise exception 'The list of this month is already made' using errcode = '22023'; end if;
  a := v_from::timestamp at time zone 'Africa/Addis_Ababa'; z := v_to::timestamp at time zone 'Africa/Addis_Ababa';
  insert into public.fee_runs(branch_id, period) values (p_branch, v_from) returning * into r;
  insert into public.fee_lines(run_id, account_id, fee_id, name, times, amount)
  select r.id, q.account_id, q.fee_id, q.name, q.times, q.amount from (
    select x.id as account_id, f.id as fee_id, f.name, case when f.kind = 'month' then 1 else t.n end as times, case when f.kind = 'month' then f.amount when f.is_percent then t.pct else f.amount * t.n end as amount
    from public.accounts x join public.members m on m.id = x.member_id and m.kyc_status = 'verified' and m.left_at is null
    join public.account_fees f on f.active and x.category = any(f.categories)
    cross join lateral (select count(*)::integer as n, sum(least(greatest(round(c.amount * f.amount / 100, 2), coalesce(f.least, 0)), coalesce(f.most, 'Infinity'::numeric))) as pct
      from public.counted_transactions c where f.kind <> 'month' and c.account_id = x.id and c.status = 'Completed' and c.tx_type = f.kind and c.created_at >= a and c.created_at < z
        and not (c.tx_type = 'transfer' and c.balance_after > c.balance_before)
        -- Money the system or Vertex moved is not a service to the member.
        and c.idempotency_key not like 'FD:%' and c.idempotency_key not like 'EXIT:%' and c.idempotency_key not like 'collect:%') t
    where x.branch_id = p_branch and x.status = 'Verified' and x.category <> 'Time Deposit' and x.created_at < a
      and not exists (select 1 from public.member_exits e where e.member_id = m.id and e.kind = 'died' and e.status in ('Waiting', 'Approved', 'Paying', 'Done'))) q
  where q.times > 0 and q.amount > 0;
  if not found then raise exception 'There is no fee to charge for this month' using errcode = '22023'; end if;
  update public.fee_runs set (accounts, total) = (select count(distinct account_id), sum(amount) from public.fee_lines where run_id = r.id) where id = r.id returning * into r;
  perform public.notify_users(array_remove(public.staff_who_can('branch.approve', p_branch) || public.general_manager_of(p_branch), auth.uid()), 'waiting_tx', 'Account fees to approve', to_char(v_from, 'FMMonth YYYY') || ', ' || r.accounts || case when r.accounts = 1 then ' account' else ' accounts' end || ', ' || public.cost_money(r.total) || ' (' || r.number || '). Open Finance, Account Fees.', r.id);
  return jsonb_build_object('id', r.id, 'number', r.number, 'accounts', r.accounts, 'total', r.total);
end $$;
-- One fee by hand, for example for a new passbook.
create or replace function public.ask_fee(p_account uuid, p_name text, p_amount numeric, p_reason text) returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.accounts%rowtype; r public.fee_runs%rowtype;
begin
  perform public.require_staff();
  select * into a from public.accounts where id = p_account;
  if a.id is null or not (public.may_ask_wakeup(a.branch_id) or public.may_charge_fees(a.branch_id)) then raise exception 'Your access does not include this account' using errcode = '42501'; end if;
  if public.own_loan(a.member_id) then raise exception 'This is your own account, so another officer must do it' using errcode = '42501'; end if;
  if a.status <> 'Verified' or a.category = 'Time Deposit' then raise exception 'Choose an open savings account' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_name, ''))) not between 3 and 60 then raise exception 'Write what the fee is for, 3 to 60 letters' using errcode = '22023'; end if;
  if p_amount is null or p_amount <= 0 or p_amount > 100000 or p_amount <> round(p_amount, 2) then raise exception 'Enter an amount up to ETB 100,000' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  if a.balance - a.reserved_fund < p_amount then raise exception 'Only % of this account is free', public.cost_money(greatest(a.balance - a.reserved_fund, 0)) using errcode = '22023'; end if;
  insert into public.fee_runs(branch_id, reason, accounts, total) values (a.branch_id, btrim(p_reason), 1, p_amount) returning * into r;
  insert into public.fee_lines(run_id, account_id, name, amount) values (r.id, a.id, btrim(p_name), p_amount);
  perform public.notify_users(array_remove(public.staff_who_can('branch.approve', a.branch_id) || public.general_manager_of(a.branch_id), auth.uid()), 'waiting_tx', 'Fee to approve', btrim(p_name) || ', account ' || a.account_number || ', ' || public.cost_money(p_amount) || ' (' || r.number || '). Open Finance, Account Fees.', r.id);
  return jsonb_build_object('id', r.id, 'number', r.number);
end $$;
create or replace function public.review_fees(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r public.fee_runs%rowtype; x record; a public.accounts%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_tx uuid; v_key text; v_sum numeric := 0; v_short integer; v_n integer;
begin
  perform public.require_staff();
  select * into r from public.fee_runs where id = p_id for update;
  if r.id is null or r.status <> 'Pending' then raise exception 'This is not waiting for a decision' using errcode = '22023'; end if;
  if not public.may_approve_wakeup(r.branch_id) and (coalesce(p_yes, false) or r.prepared_by is distinct from auth.uid()) then raise exception 'The branch manager or the General Manager decides on this' using errcode = '42501'; end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.fee_runs set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = r.id;
    if r.prepared_by is distinct from auth.uid() then perform public.notify_users(array[r.prepared_by], 'result', 'Account fees refused', r.number || ': ' || v_note, r.id); end if;
    return jsonb_build_object('status', 'Rejected');
  end if;
  if r.prepared_by = public.second_person() then raise exception 'You prepared this, so another person must approve it' using errcode = '42501'; end if;
  if r.period is null and exists (select 1 from public.fee_lines l join public.accounts q on q.id = l.account_id where l.run_id = r.id and public.own_loan(q.member_id)) then raise exception 'This is your own account, so another person must decide' using errcode = '42501'; end if;
  -- The same rule for every member, approved as one list, so the own account of the approver is no problem.
  perform set_config('vertex.fees', r.id::text, true);
  for x in select * from public.fee_lines where run_id = r.id order by account_id, name, id loop
    select * into a from public.accounts where id = x.account_id for update;
    if a.status <> 'Verified' or exists (select 1 from public.members where id = a.member_id and (kyc_status <> 'verified' or left_at is not null)) then update public.fee_lines set status = 'Left out' where id = x.id; continue; end if;
    if a.balance - a.reserved_fund < x.amount then update public.fee_lines set status = 'Not enough money' where id = x.id; continue; end if;
    v_key := 'FEES:' || r.id || ':' || x.id;
    update public.accounts set balance = a.balance - x.amount, updated_at = now() where id = a.id;
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, checker_id, status, narration)
    values (v_key, encode(digest(v_key, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'FEE-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'fee', x.amount, a.balance, a.balance - x.amount, 'Internal', r.number, r.prepared_by, auth.uid(), 'Completed',
      x.name || case when r.period is null then '' else ', ' || to_char(r.period, 'MM/YYYY') || case when x.times > 1 then ', ' || x.times || ' times' else '' end end) returning id into v_tx;
    update public.fee_lines set status = 'Charged', tx_id = v_tx where id = x.id; v_sum := v_sum + x.amount;
  end loop;
  perform set_config('vertex.fees', '', true);
  select count(*) filter (where status <> 'Charged'), count(distinct account_id) filter (where status = 'Charged') into v_short, v_n from public.fee_lines where run_id = r.id;
  if r.period is null and v_short > 0 then raise exception 'There is not enough free money in this account, or it is not open any more' using errcode = '22023'; end if;
  update public.fee_runs set status = 'Completed', total = v_sum, short = v_short, accounts = v_n, reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = r.id;
  if r.prepared_by is distinct from auth.uid() then perform public.notify_users(array[r.prepared_by], 'result', 'Account fees charged', r.number || ', ' || public.cost_money(v_sum) || '.', r.id); end if;
  return jsonb_build_object('status', 'Completed', 'total', v_sum, 'short', v_short);
end $$;
create or replace function public.fee_page(p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_in uuid[]; v_me uuid := public.second_person(); v_one uuid; t date := public.business_today();
begin
  perform public.require_staff();
  select coalesce(array_agg(id), '{}') into v_in from public.branches b where (p_branch is null or b.id = p_branch) and public.may_see_fees(b.id);
  if cardinality(v_in) = 0 then raise exception 'Your access does not include the account fees' using errcode = '42501'; end if;
  v_one := coalesce(p_branch, public.my_branch());
  return jsonb_build_object('today', t, 'super', public.is_super_admin(), 'branch', v_one, 'branches', (select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'make', public.may_charge_fees(id)) order by name) from public.branches where id = any(v_in) and is_active),
    'fees', (select coalesce(jsonb_agg(to_jsonb(f) - 'updated_by' order by not f.active, f.kind, f.name), '[]') from public.account_fees f),
    'runs', (select coalesce(jsonb_agg(to_jsonb(q) order by q.status <> 'Pending', q.at desc), '[]') from (
      select r.id, r.number, b.name as branch, r.period, r.reason, r.accounts, r.total, r.short, r.status, p.full_name as by, r.prepared_at as at, v.full_name as reviewer, r.reviewed_at, r.review_note as note,
        case when r.period is null then (select l.name || ', ' || a.account_number || ', ' || m.full_name from public.fee_lines l join public.accounts a on a.id = l.account_id join public.members m on m.id = a.member_id where l.run_id = r.id limit 1) end as what,
        r.status = 'Pending' and public.may_approve_wakeup(r.branch_id) and r.prepared_by is distinct from v_me as can, r.status = 'Pending' and coalesce(r.prepared_by = auth.uid(), false) as mine
      from public.fee_runs r join public.branches b on b.id = r.branch_id left join public.profiles p on p.id = r.prepared_by left join public.profiles v on v.id = r.reviewed_by where r.branch_id = any(v_in) order by r.status <> 'Pending', r.prepared_at desc limit 200) q));
end $$;
create or replace function public.fee_rows(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r public.fee_runs%rowtype;
begin
  perform public.require_staff();
  select * into r from public.fee_runs where id = p_id;
  if r.id is null or not public.may_see_fees(r.branch_id) then raise exception 'Your access does not include the account fees' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('account', a.account_number, 'category', a.category, 'member', m.full_name, 'name', l.name, 'times', l.times, 'amount', l.amount, 'status', l.status, 'ref', t.tx_ref) order by m.full_name, a.account_number, l.name), '[]')
    from public.fee_lines l join public.accounts a on a.id = l.account_id join public.members m on m.id = a.member_id left join public.transactions t on t.id = l.tx_id where l.run_id = r.id);
end $$;

/* ---------- existing parts that know about the new ones ---------- */
create or replace function public.loan_penalty_due(l public.loans)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare v numeric := l.penalty_owed; v_rate numeric; v_on boolean; v_miss numeric; v_day date;
begin
  if l.status <> 'Active' then return v; end if;
  select (loan_late->>'penalty')::numeric, loan_interest into v_rate, v_on from public.org_settings where id;
  if coalesce(v_rate, 0) = 0 then return v; end if;
  for n in coalesce(l.penalty_through, 0) + 1 .. public.loan_months_due(l) loop
    v_miss := public.loan_missed(l, n); v_day := (public.loan_start(l) + make_interval(months => n))::date;
    if v_miss > 0 then
      v := v + round((v_miss + l.interest_owed + case when v_on and l.interest_from is not null
        then l.outstanding_balance * l.interest_rate / 100 * greatest(v_day - l.interest_from, 0) / 365 else 0 end) * v_rate / 100, 2);
    end if;
  end loop;
  return v;
end; $$;
create or replace function public.loan_late(l public.loans)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_due integer; v_first integer;
begin
  if l.status <> 'Active' then return jsonb_build_object('days', 0, 'months', 0, 'overdue', 0); end if;
  v_due := public.loan_months_due(l);
  if public.loan_missed(l, v_due) = 0 or v_due = 0 then return jsonb_build_object('days', 0, 'months', 0, 'overdue', 0); end if;
  select min(n) into v_first from generate_series(1, v_due) n where public.loan_missed(l, n) > 0;
  return jsonb_build_object('days', public.business_today() - (public.loan_start(l) + make_interval(months => v_first))::date, 'months', v_due - v_first + 1,
    'overdue', public.loan_missed(l, v_due) + public.loan_interest_due(l) + public.loan_penalty_due(l));
end; $$;
create or replace function public.loan_due_today(l public.loans) returns numeric language plpgsql stable security definer set search_path = public as $$
declare n integer; v numeric;
begin
  if l.status <> 'Active' or l.disbursed_on is null then return 0; end if;
  select max(k) into n from generate_series(1, l.term_months) k where (public.loan_start(l) + make_interval(months => k))::date <= public.business_today();
  if n is null then return 0; end if;
  v := public.loan_missed(l, n);
  if v = 0 and not (n >= l.term_months and l.outstanding_balance = 0) then return 0; end if;
  return least(v + public.loan_interest_due(l) + public.loan_penalty_due(l), public.loan_all_owed(l));
end $$;
create or replace function public.topup_blocked(l public.loans) returns text language plpgsql stable security definer set search_path = public as $$
declare r jsonb := (select topup_rules from public.org_settings where id); v_paid numeric := coalesce(l.paid_out, l.principal);
begin
  if not (r->>'on')::boolean then return 'Top-ups are switched off in Admin, Transactions'; end if;
  if l.status <> 'Active' then return 'Only a running loan can get a top-up'; end if;
  if l.product_type = 'Instant Credit' then return 'Instant credit has no top-up. The member asks for a new one in the app'; end if;
  if exists (select 1 from public.loan_topups where loan_id = l.id and status in ('Committee', 'Manager', 'Approved')) then return 'A top-up of this loan is already on its way'; end if;
  if exists (select 1 from public.loan_redates where loan_id = l.id and status = 'Pending') then return 'New payment dates for this loan are waiting for approval'; end if;
  if public.loan_to_come(l) > 0 then return 'A part of this loan is still to be paid out. Pay it out or end the payout first'; end if;
  if (public.loan_late(l)->>'days')::integer > 0 then return 'The member is late with this loan'; end if;
  if exists (select 1 from public.loan_write_offs where loan_id = l.id and status = 'Pending') then return 'A write-off of this loan is waiting for a decision'; end if;
  if exists (select 1 from public.loans where member_id = l.member_id and status = 'Written off') then return 'Another loan of this member was written off and is not paid back'; end if;
  if exists (select 1 from public.member_exits where member_id = l.member_id and status in ('Waiting', 'Approved', 'Paying')) then return 'This member is leaving Vertex'; end if;
  if public.business_today() >= (public.loan_start(l) + make_interval(months => l.term_months))::date then return 'The term of this loan is over'; end if;
  if v_paid - l.outstanding_balance < v_paid * (r->>'min_paid')::numeric / 100 then
    return format('The member must first pay back %s%% of the loan. Paid back so far: %s%%', trim_scale((r->>'min_paid')::numeric), trim_scale(floor((v_paid - l.outstanding_balance) * 1000 / v_paid) / 10));
  end if;
  return null;
end $$;
CREATE OR REPLACE FUNCTION public.pay_loan_part(p_idempotency_key text, p_loan_id uuid, p_amount numeric, p_paid_before numeric, p_gateway text DEFAULT 'Internal'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare l public.loans%rowtype; a public.accounts%rowtype; t public.transactions%rowtype; v_tx uuid; v_before numeric(14,2); v_left numeric(14,2); v_amount numeric(14,2) := round(p_amount, 2);
  v_fee numeric(14,2); v_bal numeric(14,2); v_no integer; v_month integer := 0; f record;
begin
  if p_idempotency_key is null or btrim(p_idempotency_key) = '' then raise exception 'Idempotency key is required' using errcode = '22023'; end if;
  if not (public.super_stands_in() or public.has_permission('finance.disburse_loan')) then
    raise exception 'Only authorized Finance Officers can disburse loans' using errcode = '42501';
  end if;
  select * into l from public.loans where id = p_loan_id for update;
  if l.id is not null and public.is_super_admin() and not public.super_stands_in() then raise exception 'Finance pays out loans. A Super Admin can do it only while all rights are open' using errcode = '42501'; end if;
  if l.id is not null and not public.may_pay_loan(l.branch_id) then raise exception 'Cross-branch loan disbursement denied' using errcode = '42501'; end if;
  select * into t from public.transactions where idempotency_key = p_idempotency_key;
  if found then
    if t.tx_type <> 'loan_disbursement' or t.account_id is distinct from l.account_id or t.amount <> coalesce(v_amount, t.amount) then raise exception 'This payout number was already used for another payment' using errcode = '22023'; end if;
    return t.id;
  end if;
  if l.id is null or l.status not in ('Approved', 'Active') then raise exception 'Loan must be Approved by committee before disbursement' using errcode = '42501'; end if;
  if l.status = 'Approved' and l.gm_approved_at is null then raise exception 'The General Manager must approve this loan before it is paid out' using errcode = '42501'; end if;
  v_left := public.loan_to_come(l); v_before := case when l.status = 'Approved' then 0 else coalesce(l.paid_out, l.principal) end;
  if v_left <= 0 then raise exception '%', case when l.payout_ended_on is null then 'This loan is already paid out in full' else 'The payout of this loan was ended' end using errcode = '22023'; end if;
  if p_paid_before is null or p_paid_before <> v_before then raise exception 'A part of this loan was paid out in the meantime. Open the payout again' using errcode = '22023'; end if;
  v_amount := coalesce(v_amount, v_left);
  if v_amount <= 0 then raise exception 'Enter the amount to pay out' using errcode = '22023'; end if;
  if v_amount > v_left then raise exception 'Only ETB % of this loan is left to pay out', to_char(v_left, 'FM999,999,999,990.00') using errcode = '22023'; end if;

  if l.status = 'Active' then
    if (public.loan_late(l)->>'days')::integer > 0 then raise exception 'This member is late with the loan. The next part can be paid out after the late payment' using errcode = '22023'; end if;
    if exists (select 1 from public.loan_write_offs where loan_id = l.id and status = 'Pending') then raise exception 'A write-off of this loan is waiting for a decision' using errcode = '22023'; end if;
    if exists (select 1 from public.loans where member_id = l.member_id and status = 'Written off') then raise exception 'Another loan of this member was written off and is not paid back, so no further part can be paid out' using errcode = '22023'; end if;
    if public.business_today() >= (public.loan_start(l) + make_interval(months => l.term_months))::date then raise exception 'The term of this loan is over, so no further part can be paid out' using errcode = '22023'; end if;
    select min(n) into v_month from generate_series(0, l.term_months) n where (public.loan_start(l) + make_interval(months => n))::date >= public.business_today();
    v_month := least(v_month, l.term_months - 1);
    -- Interest up to today counts only the money paid out before.
    perform public.accrue_loan(l.id);
  end if;

  select * into a from public.accounts where id = l.account_id for update;
  update public.accounts set balance = a.balance + v_amount, updated_at = now() where id = a.id;
  if l.status = 'Approved' then
    update public.loans set status = 'Active', disbursement_gateway = p_gateway, paid_out = v_amount, outstanding_balance = v_amount where id = l.id;
  else
    update public.loans set paid_out = v_before + v_amount, outstanding_balance = outstanding_balance + v_amount where id = l.id;
  end if;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
  values (p_idempotency_key, encode(digest(l.id::text || '|' || v_amount::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'LN-' || upper(substr(gen_random_uuid()::text, 1, 8)),
    'loan_disbursement', v_amount, a.balance, a.balance + v_amount, p_gateway, auth.uid(), 'Completed') returning id into v_tx;
  select coalesce(max(part_no), 0) + 1 into v_no from public.loan_payouts where loan_id = l.id;
  insert into public.loan_payouts(loan_id, tx_id, part_no, amount, paid_on, month_no) values (l.id, v_tx, v_no, v_amount, public.business_today(), v_month);

  -- Charges marked for loan payout are taken once, from the first part. They are counted on the whole approved loan.
  v_bal := a.balance + v_amount;
  if l.status = 'Approved' then
    for f in select code, name, data from public.register_items where kind = 'charge' and status = 'Active' and data->>'at_payout' = 'Yes'
      union all (select 'COMMISSION', 'Loan commission', jsonb_build_object('type', 'Percentage', 'amount', data->'commission') from public.register_items
        where kind = 'loan_product' and name = l.product_type and data->>'commission_at_payout' = 'Yes' and data ? 'commission' order by status, code limit 1)
      order by 1 loop
      v_fee := case when f.data->>'type' = 'Percentage' then l.principal * (f.data->>'amount')::numeric / 100 else (f.data->>'amount')::numeric end;
      continue when v_fee <= 0;
      v_bal := v_bal - v_fee;
      if v_bal < a.balance then raise exception '%', case when v_amount < l.principal then 'The charges are higher than the first part. Pay out more now' else 'The charges are higher than the loan' end using errcode = '22023'; end if;
      update public.accounts set balance = v_bal, updated_at = now() where id = a.id;
      insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
      values (p_idempotency_key || ':' || f.code, encode(digest(l.id::text || '|' || f.code || '|' || v_fee::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'FEE-' || upper(substr(gen_random_uuid()::text, 1, 8)),
        'fee', v_fee, v_bal + v_fee, v_bal, 'Internal', auth.uid(), 'Completed', f.name);
    end loop;
  end if;
  return v_tx;
end; $function$;
create or replace function public.autopay_state(l public.loans) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('can', l.status = 'Active' and (o.auto_repay->>'on')::boolean, 'on', coalesce(p.active, false) and (o.auto_repay->>'on')::boolean, 'source', p.source, 'paper', p.paper, 'at', p.set_at, 'by', s.full_name,
    'keep', (o.auto_repay->>'keep')::numeric, 'part', (o.auto_repay->>'part')::boolean, 'account', a.account_number, 'due', public.loan_due_today(l),
    'next', (select min((public.loan_start(l) + make_interval(months => k))::date) from generate_series(1, l.term_months) k where (public.loan_start(l) + make_interval(months => k))::date > public.business_today()))
  from public.org_settings o join public.accounts a on a.id = l.account_id left join public.loan_autopay p on p.loan_id = l.id left join public.profiles s on s.id = p.set_by where o.id;
$$;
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
        select max(k)::text into v_mark from generate_series(1, l.term_months) k where (public.loan_start(l) + make_interval(months => k))::date <= public.business_today();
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
create or replace function public.payments_to_collect(p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_in uuid[]; l public.loans%rowtype; x record; t date := public.business_today(); v_late jsonb; v_due numeric; v_from integer; v_next date; v_amount numeric; v_rows jsonb := '[]';
begin
  perform public.require_staff();
  select coalesce(array_agg(id), '{}') into v_in from public.branches where public.may_collect(id) and (p_branch is null or id = p_branch);
  if cardinality(v_in) = 0 then raise exception 'Your access does not include the loan payments of this branch' using errcode = '42501'; end if;
  for l in select * from public.loans where status = 'Active' and outstanding_balance > 0 and disbursed_on is not null and branch_id = any(v_in) loop
    v_late := public.loan_late(l); v_due := public.loan_due_today(l); v_next := null; v_amount := null;
    select min(k) into v_from from generate_series(public.loan_months_due(l) + 1, l.term_months) k where public.loan_missed(l, k) > 0;
    if v_from is not null then
      v_next := (public.loan_start(l) + make_interval(months => v_from))::date;
      select round(case when l.plan_from is not null and v_from = 1 then public.loan_first_new(l) else least(p.payment, public.loan_missed(l, v_from) + greatest(public.loan_interest_due(l), case when l.interest_from is null then 0 else l.outstanding_balance * l.interest_rate / 1200 end), public.loan_all_owed(l) + l.outstanding_balance * l.interest_rate / 1200) end, 2) into v_amount from public.loan_plan(l, v_from) p;
    end if;
    select m.id, m.full_name, m.phone, m.member_number, b.name as branch, p.id as pid, p.full_name as officer into x from public.members m join public.branches b on b.id = l.branch_id left join public.profiles p on p.id = coalesce(l.officer_id, l.requested_by) and p.role <> 'customer' where m.id = l.member_id;
    v_rows := v_rows || jsonb_build_object('id', l.id, 'number', public.loan_no(l), 'product', l.product_type, 'member_id', x.id, 'member', x.full_name, 'member_no', x.member_number, 'phone', x.phone, 'branch', x.branch, 'branch_id', l.branch_id, 'officer_id', x.pid, 'officer', x.officer,
      'late', (v_late->>'days')::integer, 'due', v_due, 'next', v_next, 'amount', v_amount, 'owed', l.outstanding_balance, 'auto', public.autopay_on(l.id), 'give', public.may_give_loans(l.branch_id));
  end loop;
  return jsonb_build_object('today', t, 'me', auth.uid(), 'rows', v_rows,
    'staff', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'branch_id', p.branch_id) order by p.full_name), '[]') from public.profiles p where p.role not in ('customer', 'super_admin') and p.account_status = 'active' and p.branch_id = any(v_in) and public.may_give_loans(p.branch_id)));
end $$;
create or replace function public.batch_do(j public.batch_jobs) returns jsonb language plpgsql security definer set search_path = public as $$
declare x record; n integer := 0; v_no_app integer := 0; v_days integer := (j.params->>'days')::integer; v_every integer := (j.params->>'every')::integer;
  t date := public.business_today(); v_id uuid; v_text text; v_month date; v_more integer; v_branches integer := 0;
  c_money constant text := 'FM999,999,999,990.00'; v jsonb; w jsonb := public.batch_words(j.kind) || (j.params - 'days' - 'every');
  v_from date; v_to date; v_all jsonb;
begin
  if j.kind = 'loan_due' then
    for x in select l.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch, coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as number, q.due_on, case when l.plan_from is not null and k.k = 1 then public.loan_first_new(l) else least(p.payment, l.outstanding_balance + public.loan_interest_due(l)) end as amount
      from public.loans l join public.members m on m.id = l.member_id
      cross join lateral (select public.loan_months_due(l) + 1 as k) k
      cross join lateral (select (public.loan_start(l) + make_interval(months => k.k))::date as due_on) q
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

  elsif j.kind = 'standing_orders' then
    v := public.standing_run(j.branch_id); n := (v->>'n')::integer; v_text := v->>'text';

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
CREATE OR REPLACE FUNCTION public.my_account()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.profiles%rowtype; m public.members%rowtype;
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'This sign-in is not active. Please contact your branch' using errcode = '42501'; end if;
  select * into me from public.profiles where id = auth.uid();
  if me.role <> 'customer' then return jsonb_build_object('role', 'staff'); end if;
  select * into m from public.members where user_id = me.id;
  if not found then return jsonb_build_object('role', 'customer', 'name', me.full_name, 'member', null); end if;
  return jsonb_build_object('role', 'customer', 'name', m.full_name,
    'member', jsonb_build_object('number', m.member_number, 'phone', m.phone, 'kyc', m.kyc_status, 'id_waiting', m.app_opened_at is not null, 'id_sent', m.app_opened_at is not null and coalesce(cardinality(public.member_missing(m)), 0) = 0, 'since', m.created_at, 'city', m.city, 'subcity', m.subcity,
      'nominee', m.nominee_name, 'nominee_relationship', case when m.kind = 'individual' then m.nominee_relationship else m.institution->>'contact_role' end, 'kind', m.kind, 'gender', m.gender, 'dob', m.date_of_birth, 'occupation', m.occupation, 'nominee_phone', m.nominee_phone, 'fan', m.fan is not null,
      'application', case when m.kyc_status in ('pending', 'kyc_waiting') then jsonb_build_object('shares', m.application->'purchased', 'monthly', m.application->'monthly') end, 'branch', (select name from public.branches where id = m.branch_id)),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category, 'balance', a.balance, 'reserved', a.reserved_fund,
        'rate', a.interest_rate, 'matures', a.matures_on, 'status', a.status) order by a.created_at) from public.accounts a where a.member_id = m.id), '[]'::jsonb),
    'saving', (select jsonb_build_object('monthly', s.monthly, 'behind', s.behind, 'months', s.months_behind) from public.saving_status(null, m.id) s where s.monthly > 0 or s.behind > 0),
    'shares', coalesce((select jsonb_agg(jsonb_build_object('count', s.shares_count, 'total', s.total_amount, 'status', s.status, 'at', s.created_at) order by s.created_at) from public.shares s where s.member_id = m.id), '[]'::jsonb),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'purpose', l.purpose, 'paid_out', l.disbursed_on,
        'next_due', case when l.status = 'Active' and l.disbursed_on is not null and l.outstanding_balance > 0 then (public.loan_start(l) + make_interval(months => least(public.loan_months_due(l) + 1, l.term_months)))::date end, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 
        -- Of a loan paid out in parts, the app counts only the money the member already has.
        'principal', case when l.status in ('Active', 'Closed', 'Written off') then coalesce(l.paid_out, l.principal) else l.principal end, 'approved', l.principal, 'stage', case when l.status = 'Pending' and l.product_type = 'Instant Credit' then case when l.branch_approved_at is null then 'branch' when l.gm_needed and l.gm_approved_at is null then 'manager' else 'finance' end when l.status = 'Approved' then case when l.gm_approved_at is null then 'manager' else 'finance' end end, 'note', case when l.status = 'Rejected' then l.decision_note end, 'to_come', case when l.status = 'Active' then public.loan_to_come(l) else 0 end, 'rate', l.interest_rate,
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'overdue', case when l.status = 'Written off' then to_jsonb(l.outstanding_balance + l.interest_owed + l.penalty_owed) else public.loan_late(l)->'overdue' end,
        -- The member still owes a written-off loan, so the app shows it as an open, late loan.
        'status', case l.status when 'Written off' then 'Active' else l.status end, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'notices', coalesce((select jsonb_agg(n.j order by n.created_at desc) from (select x.created_at, jsonb_build_object('purpose', x.purpose, 'amount', x.amount, 'provider', x.provider, 'reference', x.reference,
        'status', x.status, 'reason', x.reason, 'at', x.created_at) j from public.payment_notices x where x.member_id = m.id order by x.created_at desc limit 20) n), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
end; $function$;
CREATE OR REPLACE FUNCTION public.loan_schedule(p_loan uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare l public.loans%rowtype; m numeric; v_pay numeric[] := '{}'; v_bal numeric[] := '{}'; v_on date[] := '{}'; v_k integer[] := '{}'; v_left numeric; v_i numeric; v_p numeric; v_isum numeric; v_psum numeric;
  v_rows jsonb := '[]'; v_from date; v_due date; v_prev date; x record;
begin
  select * into l from public.loans where id = p_loan;
  if not found or not (public.is_super_admin() or l.branch_id = any(public.my_gm_branches()) or public.may_pay_loan(l.branch_id) or public.app_serves(l.member_id) or (public.has_permission('members.view_branch') and l.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'Loan not found' using errcode = '42501';
  end if;
  m := case when (select loan_interest from public.org_settings where id) then l.interest_rate / 1200 else 0 end;
  v_from := coalesce(public.loan_start(l), public.business_today());
  -- After new payment dates the plan starts with what was still owed on that day.
  if l.plan_from is not null then v_bal := array[l.plan_amount]; v_on := array[l.plan_made]; v_k := array[0]; end if;
  for x in select p.amount, p.month_no, case when p.part_no = 1 then v_from else p.paid_on end as paid_on from public.loan_payouts p where p.loan_id = l.id and p.part_no > l.plan_parts order by p.part_no loop
    v_bal := v_bal || x.amount; v_on := v_on || x.paid_on; v_k := v_k || x.month_no;
  end loop;
  -- Not paid out yet: the plan of the whole approved amount.
  if cardinality(v_bal) = 0 then v_bal := array[coalesce(l.paid_out, l.principal)]; v_on := array[v_from]; v_k := array[0]; end if;
  for j in 1..cardinality(v_bal) loop
    v_pay := v_pay || round(case when m = 0 then v_bal[j] / (l.term_months - v_k[j]) else v_bal[j] * m / (1 - power(1 + m, -(l.term_months - v_k[j]))) end, 2);
  end loop;
  for n in 1..l.term_months loop
    v_due := (v_from + make_interval(months => n))::date; v_prev := (v_from + make_interval(months => n - 1))::date; v_isum := 0; v_psum := 0; v_left := 0;
    for j in 1..cardinality(v_bal) loop
      continue when v_on[j] > v_due;
      v_i := round(case when m = 0 or (v_on[j] <= v_prev and not (n = 1 and l.plan_from is not null)) then v_bal[j] * m else v_bal[j] * l.interest_rate / 100 * (v_due - v_on[j]) / 365 end, 2);
      v_p := case when n = l.term_months then v_bal[j] when n <= v_k[j] then 0 else least(greatest(v_pay[j] - case when n = 1 and l.plan_from is not null then round(v_bal[j] * m, 2) else v_i end, 0), v_bal[j]) end;
      v_bal[j] := v_bal[j] - v_p; v_isum := v_isum + v_i; v_psum := v_psum + v_p; v_left := v_left + v_bal[j];
    end loop;
    v_rows := v_rows || jsonb_build_array(jsonb_build_array(n, v_due, v_psum, v_isum, v_psum + v_isum, v_left));
  end loop;
  return jsonb_build_object('rows', v_rows, 'payment', (select sum(p) from unnest(v_pay) p), 'rate', l.interest_rate, 'interest_on', m > 0, 'started', l.disbursed_on, 'new_from', case when l.plan_from is not null then (l.plan_from + interval '1 month')::date end, 'new_made', l.plan_made, 'status', l.status,
    'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'late', public.loan_late(l),
    'approved', l.principal, 'paid_out', coalesce(l.paid_out, 0), 'to_come', public.loan_to_come(l), 'payout_ended_on', l.payout_ended_on,
    'parts', coalesce((select jsonb_agg(jsonb_build_object('no', p.part_no, 'on', p.paid_on, 'amount', p.amount, 'ref', t.tx_ref, 'by', q.full_name) order by p.part_no)
      from public.loan_payouts p left join public.transactions t on t.id = p.tx_id left join public.profiles q on q.id = p.paid_by where p.loan_id = l.id), '[]'));
end; $function$;
create or replace function public.end_topups() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status in ('Closed', 'Written off') then
    update public.loan_topups set status = case when status = 'Approved' then 'Ended' else 'Rejected' end, closed_at = now(), closed_by = auth.uid(), note = coalesce(note, 'The loan is finished') where loan_id = new.id and status in ('Committee', 'Manager', 'Approved');
    update public.loan_waivers set status = 'Rejected', reviewed_at = now(), review_note = 'The loan is finished' where loan_id = new.id and status = 'Pending' and new.status = 'Closed';
    update public.loan_redates set status = 'Rejected', reviewed_at = now(), review_note = 'The loan is finished' where loan_id = new.id and status = 'Pending';
  elsif new.payout_ended_on is not null and old.payout_ended_on is null then
    update public.loan_topups set status = 'Ended', closed_at = now(), closed_by = auth.uid(), note = coalesce(note, 'The payout was ended') where loan_id = new.id and status = 'Approved';
  end if;
  return null;
end $$;
create or replace function public.loan_change_state(p_loan uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype; o public.org_settings%rowtype;
begin
  select * into l from public.loans where id = p_loan;
  if l.id is null or not public.can_work_on_loan(l.branch_id) then raise exception 'Not allowed to work on this loan' using errcode = '42501'; end if;
  select * into o from public.org_settings where id;
  return jsonb_build_object('id', l.id, 'number', public.loan_no(l), 'product', l.product_type, 'member', (select full_name from public.members where id = l.member_id), 'paid_out', coalesce(l.paid_out, l.principal), 'outstanding', l.outstanding_balance, 'term', l.term_months,
    'interest', public.loan_interest_due(l), 'penalty', public.loan_penalty_due(l), 'days', (public.loan_late(l)->>'days')::integer, 'topup_no', public.topup_blocked(l), 'max_months', (o.topup_rules->>'max_months')::integer, 'fees', (o.topup_rules->>'fees')::boolean,
    'waive_no', case when not (o.waive_rules->>'on')::boolean then 'Forgiving interest and penalty is switched off in Admin, Transactions' when l.status not in ('Active', 'Written off') then 'This loan is not open'
      when exists (select 1 from public.loan_waivers where loan_id = l.id and status = 'Pending') then 'A request for this loan is already waiting' when public.loan_interest_due(l) + public.loan_penalty_due(l) <= 0 then 'The member owes no interest or penalty now' end,
    'redate_no', public.redate_blocked(l), 'gm_above', (o.waive_rules->>'gm_above')::numeric);
end $$;
create or replace function public.loan_changes() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; v_super boolean := public.is_super_admin(); v_mine uuid[] := public.my_gm_branches(); v_here boolean;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  v_here := public.has_permission('members.view_branch') or public.has_permission('loans.process_branch') or public.has_permission('loans.extend') or public.has_permission('loans.write_off') or public.has_permission('finance.disburse_loan') or public.has_permission('audit.read_only')
    or exists (select 1 from public.committee_members where user_id = auth.uid() and is_active);
  if not v_super and not v_here and cardinality(v_mine) = 0 then raise exception 'Your access does not include loans' using errcode = '42501'; end if;
  return jsonb_build_object('may_ask', v_super or public.has_permission('loans.process_branch') or public.has_permission('loans.extend'), 'quorum', coalesce((select required_quorum from public.approval_policies where policy_key = 'default_high_value'), 2),
    'topups', (select coalesce(jsonb_agg(x.j order by x.o, x.at desc), '[]') from (select case when t.status in ('Committee', 'Manager', 'Approved') then 0 else 1 end as o, t.requested_at as at, jsonb_build_object('id', t.id, 'number', t.number, 'loan_id', l.id, 'loan', public.loan_no(l), 'product', l.product_type, 'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'branch', b.name,
        'amount', t.amount, 'months', t.months, 'term', l.term_months, 'purpose', t.purpose, 'owed', t.owed, 'owed_now', l.outstanding_balance, 'paid', t.paid, 'rate', l.interest_rate, 'notes', t.policy_notes, 'status', t.status, 'by', p.full_name, 'at', t.requested_at, 'gm', g.full_name, 'gm_at', t.gm_at, 'closed_by', c.full_name, 'closed_at', t.closed_at, 'note', t.note,
        'votes', (select coalesce(jsonb_agg(jsonb_build_object('name', q.full_name, 'vote', v.vote, 'comment', v.comment) order by v.created_at), '[]') from public.loan_topup_votes v join public.profiles q on q.id = v.voter_id where v.topup_id = t.id),
        'can', case t.status when 'Committee' then public.may_vote_topup(t) when 'Manager' then public.may_manage_topup(t) when 'Approved' then public.may_pay_loan(t.branch_id) and coalesce(public.second_person() not in (t.requested_by, t.gm_by), true) else false end,
        'back', t.status in ('Committee', 'Manager') and coalesce(t.requested_by = auth.uid(), false)) as j
      from public.loan_topups t join public.loans l on l.id = t.loan_id join public.members m on m.id = t.member_id join public.branches b on b.id = t.branch_id left join public.profiles p on p.id = t.requested_by left join public.profiles g on g.id = t.gm_by left join public.profiles c on c.id = t.closed_by
      where v_super or t.branch_id = any(v_mine) or (v_here and t.branch_id = me.branch_id) or public.may_pay_loan(t.branch_id) order by 1, 2 desc limit 200) x),
    'redates', (select coalesce(jsonb_agg(x.j order by x.o, x.at desc), '[]') from (select case when w.status = 'Pending' then 0 else 1 end as o, w.requested_at as at, jsonb_build_object('id', w.id, 'number', w.number, 'loan_id', l.id, 'loan', public.loan_no(l), 'product', l.product_type, 'member', m.full_name, 'member_number', m.member_number, 'branch', b.name,
        'months', w.months, 'first', w.first_on, 'reason', w.reason, 'paper', w.paper, 'owed', w.owed, 'owed_now', l.outstanding_balance, 'late', w.days_late, 'status', w.status, 'by', p.full_name, 'at', w.requested_at, 'reviewer', r.full_name, 'reviewed_at', w.reviewed_at, 'note', w.review_note,
        'payment', case when w.status = 'Pending' and l.status = 'Active' then (select round(y.payment, 2) from public.loan_plan(public.loan_redated(l, w.months, w.first_on), w.months) y) end, 'old_payment', case when w.status = 'Pending' and l.status = 'Active' then (select round(y.payment, 2) from public.loan_plan(l, l.term_months) y) end, 'old_ends', case when w.status = 'Pending' then (public.loan_start(l) + make_interval(months => l.term_months))::date end, 'ends', (w.first_on + make_interval(months => w.months - 1))::date,
        'can', w.status = 'Pending' and public.may_review_redate(w), 'own', coalesce(w.requested_by = public.second_person(), false) or public.own_loan(w.member_id), 'back', w.status = 'Pending' and coalesce(w.requested_by = auth.uid(), false)) as j
      from public.loan_redates w join public.loans l on l.id = w.loan_id join public.members m on m.id = w.member_id join public.branches b on b.id = w.branch_id left join public.profiles p on p.id = w.requested_by left join public.profiles r on r.id = w.reviewed_by
      where v_super or w.branch_id = any(v_mine) or (v_here and w.branch_id = me.branch_id) order by 1, 2 desc limit 200) x),
    'waivers', (select coalesce(jsonb_agg(x.j order by x.o, x.at desc), '[]') from (select case when w.status = 'Pending' then 0 else 1 end as o, w.requested_at as at, jsonb_build_object('id', w.id, 'number', w.number, 'loan_id', l.id, 'loan', public.loan_no(l), 'product', l.product_type, 'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'branch', b.name,
        'interest', w.interest, 'penalty', w.penalty, 'interest_now', public.loan_interest_due(l), 'penalty_now', public.loan_penalty_due(l), 'owed_now', l.outstanding_balance, 'reason', w.reason, 'status', w.status, 'by', p.full_name, 'at', w.requested_at, 'reviewer', r.full_name, 'reviewed_at', w.reviewed_at, 'note', w.review_note,
        'can', w.status = 'Pending' and public.may_review_waiver(w), 'own', coalesce(w.requested_by = public.second_person(), false) or public.own_loan(w.member_id), 'back', w.status = 'Pending' and coalesce(w.requested_by = auth.uid(), false)) as j
      from public.loan_waivers w join public.loans l on l.id = w.loan_id join public.members m on m.id = w.member_id join public.branches b on b.id = w.branch_id left join public.profiles p on p.id = w.requested_by left join public.profiles r on r.id = w.reviewed_by
      where v_super or w.branch_id = any(v_mine) or (v_here and w.branch_id = me.branch_id) order by 1, 2 desc limit 200) x));
end $$;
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
    v_start := public.report_start('year', p_period);
    if v_start > public.business_today() then raise exception 'This year has not started yet' using errcode = '22023'; end if;
    if p_rate is null or p_rate <= 0 or p_rate > 100 then raise exception 'Enter a dividend between 0 and 100 percent' using errcode = '22023'; end if;
    -- Two people at the same moment wait for each other, so no month is paid twice.
    perform pg_advisory_xact_lock(hashtext('vertex.dividend'));
    select starts, ends into v_start, v_end from public.dividend_period(p_period);
    if v_start is null then raise exception 'This period is already prepared or paid' using errcode = '22023'; end if;
    if v_start > public.business_today() then raise exception 'This year has not started yet' using errcode = '22023'; end if;
  else raise exception 'Unknown list' using errcode = '22023'; end if;
  if exists (select 1 from public.posting_runs where kind = p_kind and period = v_start and status <> 'Rejected') then
    raise exception 'This period is already prepared or paid' using errcode = '22023';
  end if;
  a := v_start::timestamp at time zone 'Africa/Addis_Ababa'; z := v_end::timestamp at time zone 'Africa/Addis_Ababa'; v_days := v_end - v_start;
  insert into public.posting_runs(kind, period, period_end, rate, prepared_by) values (p_kind, v_start, v_end, p_rate, p_by) returning id into v_id;

  if p_kind = 'savings_interest' then
    insert into public.posting_lines(run_id, account_id, base, amount)
    select v_id, q.id, round(q.days / v_days, 2), round(q.days * q.interest_rate / 100 / 365, 2) from (
      select x.id, x.interest_rate,
        greatest((x.balance - coalesce(m.later, 0)) * v_days - coalesce(m.missing, 0), 0) as days
      from public.accounts x join public.members mm on mm.id = x.member_id and mm.kyc_status = 'verified' and mm.left_at is null
      left join lateral (select sum(s.v) filter (where s.created_at >= z) as later,
          sum(s.v * (s.day - v_start)) filter (where s.created_at < z) as missing
        from (select created_at, day, case side when 'Credit' then amount else -amount end as v from public.ledger_lines
          where account_id = x.id and class = 'Liability' and created_at >= a) s) m on true
      -- A fixed deposit has its own interest, by its contract.
      where x.status in ('Verified', 'Debit Suspension', 'Dormant') and not exists (select 1 from public.term_deposits td where td.account_id = x.id)) q
    where round(q.days * q.interest_rate / 100 / 365, 2) > 0;
  else
    insert into public.posting_lines(run_id, account_id, base, amount)
    select v_id, s.account_id, sum(s.total_amount), round(sum(s.total_amount) * p_rate / 100, 2)
    from public.shares s join public.accounts x on x.id = s.account_id and x.status in ('Verified', 'Debit Suspension', 'Dormant')
    join public.members mm on mm.id = s.member_id and mm.kyc_status = 'verified' and mm.left_at is null
    where s.status = 'Verified' and s.created_at < z group by s.account_id having round(sum(s.total_amount) * p_rate / 100, 2) > 0;
  end if;
  if not found then raise exception 'There is nothing to pay for this period' using errcode = '22023'; end if;
  update public.posting_runs set (members, total) = (select count(*), sum(amount) from public.posting_lines where run_id = v_id) where id = v_id;
  if p_kind = 'dividend' then perform public.assert_dividend_room(v_id); end if;
  return v_id;
end; $function$;
create or replace function public.exit_interest(a public.accounts) returns numeric language plpgsql stable security definer set search_path = public as $$
declare v_from date; v_to date := public.business_today(); v_start timestamptz; v_days numeric; d public.term_deposits%rowtype;
begin
  select * into d from public.term_deposits where account_id = a.id and status = 'Active';
  if d.id is not null then return greatest(public.deposit_interest(d, v_to) - d.interest_paid, 0); end if;
  if a.status <> 'Verified' or coalesce(a.interest_rate, 0) <= 0 then return 0; end if;
  select coalesce(max(coalesce(period_end, (period + interval '1 month')::date)) filter (where status = 'Completed'), min(period) filter (where status = 'Pending'), date_trunc('month', v_to)::date) into v_from from public.posting_runs where kind = 'savings_interest';
  if v_from >= v_to then return 0; end if;
  v_start := v_from::timestamp at time zone 'Africa/Addis_Ababa';
  select a.balance * (v_to - v_from) - coalesce(sum(case side when 'Credit' then amount else -amount end * (day - v_from)), 0) into v_days from public.ledger_lines where account_id = a.id and class = 'Liability' and created_at >= v_start;
  return greatest(round(v_days * a.interest_rate / 100 / 365, 2), 0);
end $$;
CREATE OR REPLACE FUNCTION public.enforce_second_person()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid;
begin
  if auth.uid() is null then return new; end if;
  if tg_table_name = 'accounts' then
    if old.opened_by = public.second_person() and old.status in ('New', 'Pending') and new.status = 'Verified' then
      raise exception 'You opened this account, so another person must approve it' using errcode = '42501';
    end if;
  elsif tg_table_name = 'shares' then
    if old.registered_by = public.second_person() and old.status = 'Pending' and new.status = 'Verified' then
      raise exception 'You registered these shares, so another person must approve them' using errcode = '42501';
    end if;
  elsif tg_table_name = 'loan_committee_votes' then
    if exists (select 1 from public.loans where id = new.loan_id and requested_by = public.second_person()) then
      raise exception 'You entered this loan application, so other committee members must vote on it' using errcode = '42501';
    end if;
  elsif new.tx_type in ('savings_interest', 'dividend') or (new.tx_type = 'fee' and coalesce(current_setting('vertex.fees', true), '') <> '') then
    return new;  -- the same rule for every member, approved as one list
  elsif public.app_serves(new.member_id) or (new.tx_type = 'transfer' and coalesce(current_setting('vertex.app_service', true), '') <> '') then
    return new;  -- the member acts in the app
  else
    -- A payment of the app that finish_direct_payment books right now. Nobody of the staff entered it.
    if new.maker_id is null and exists (select 1 from public.payment_notices n where n.direct and n.status = 'waiting' and n.member_id = new.member_id
         and (new.idempotency_key = 'notice:' || n.id or new.idempotency_key like 'notice:' || n.id || ':loan%')) then return new; end if;
    v_member := new.member_id;
    if exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = v_member)
       or exists (select 1 from public.members where id = v_member and user_id = public.second_person()) then
      raise exception 'This is your own member account, so another officer must enter the transaction' using errcode = '42501';
    end if;
  end if;
  return new;
end; $function$;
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
      perform public.notify_users(case when new.idempotency_key like 'instant:%' or new.idempotency_key like 'auto:%' or new.idempotency_key like 'FD:%' then '{}' else array[v_login] end, case when new.tx_type like 'loan%' then 'loan' else 'money' end, v_title, 'ETB ' || v_amt || ', account ' || v_acc || '. Ref ' || new.tx_ref || '.', new.id);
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
create or replace function public.request_reversal(p_tx uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare t public.transactions%rowtype; a public.accounts%rowtype; v_reason text := btrim(coalesce(p_reason, '')); v_id uuid; v_ref text; v_out boolean;
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  if length(v_reason) < 5 then raise exception 'Write the reason for the reversal' using errcode = '22023'; end if;
  if length(v_reason) > 150 then raise exception 'The reason can have up to 150 characters' using errcode = '22023'; end if;
  select * into t from public.transactions where id = p_tx for update;
  if not found then raise exception 'Transaction not found' using errcode = '22023'; end if;
  if not public.is_super_admin() and not (public.has_permission('finance.reverse')
      and t.branch_id = (select branch_id from public.current_active_profile())) then
    raise exception 'You do not have permission to reverse this transaction' using errcode = '42501';
  end if;
  if t.tx_type = 'reversal' then raise exception 'A reversal cannot be reversed. Enter the transaction again instead' using errcode = '22023'; end if;
  if t.idempotency_key like 'FD:%' then raise exception 'This belongs to a fixed deposit. End the deposit instead' using errcode = '22023'; end if;
  if t.status <> 'Completed' then raise exception 'Only completed transactions can be reversed' using errcode = '22023'; end if;
  if t.tx_type in ('share_purchase', 'share_refund', 'loan_disbursement', 'dividend') then
    raise exception 'Share purchases, loan payouts and dividends cannot be reversed here, because the shares or the loan would remain' using errcode = '22023';
  end if;
  if t.tx_type in ('loan_repayment', 'loan_interest') and public.repaid_loan(t) is null then raise exception 'The loan of this repayment was not found' using errcode = '22023'; end if;
  -- A transfer has two entries. The request is made on the receiving side, where the money must still be.
  if t.tx_type = 'transfer' and t.idempotency_key like '%:dr' then
    select * into t from public.transactions where idempotency_key = regexp_replace(t.idempotency_key, ':dr$', ':cr') and request_hash = t.request_hash for update;
    if not found then raise exception 'The other side of this transfer was not found' using errcode = '22023'; end if;
  end if;
  if exists (select 1 from public.transactions where reverses = t.id and status = 'Pending') then raise exception 'A reversal of this transaction is already waiting for approval' using errcode = '22023'; end if;
  if exists (select 1 from public.transactions where reverses = t.id and status = 'Completed') then raise exception 'This transaction is already reversed' using errcode = '22023'; end if;

  select * into a from public.accounts where id = t.account_id;
  v_out := t.tx_type in ('deposit', 'transfer', 'savings_interest');
  perform public.reversal_possible(a, v_out, t.amount);
  v_ref := 'REV-' || upper(substr(gen_random_uuid()::text, 1, 8));
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount,
    balance_before, balance_after, payment_gateway, maker_id, status, reverses, narration)
  values ('REV:' || gen_random_uuid(), encode(digest(t.id::text || '|reversal', 'sha256'), 'hex'), t.account_id, t.member_id, t.branch_id, v_ref, 'reversal', t.amount,
    a.balance, a.balance, t.payment_gateway, auth.uid(), 'Pending', t.id, 'Reversal of ' || t.tx_ref || ': ' || v_reason)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'tx_ref', v_ref, 'status', 'Pending');
end; $$;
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
    'exits', (select count(*) from public.member_exits e where e.status in ('Waiting', 'Approved', 'Paying') and public.exit_step(e) is not null),
    'costs', (select count(*) from public.branch_costs c where (c.status = 'Pending' or (c.status = 'Completed' and c.cancel_at is not null)) and public.may_review_cost(c.branch_id, c.amount)),
    'provisions', (select count(*) from public.loan_provisions p where p.status = 'Pending' and public.may_review_provision(p.branch_id)),
    'equipment', (select count(*) from public.equipment_losses e where e.status = 'Pending' and public.may_review_provision(e.branch_id)),
    'wakeups', (select count(*) from public.account_wakeups w where w.status = 'Pending' and w.asked_by is distinct from public.second_person() and public.may_approve_wakeup(w.branch_id) and not public.own_loan(w.member_id)),
    'holds', (select count(*) from public.account_holds h where (h.status = 'Pending' or (h.status = 'Active' and h.end_asked_at is not null)) and public.may_approve_wakeup(h.branch_id) and case when h.status = 'Pending' then h.asked_by else h.end_asked_by end is distinct from public.second_person() and not public.own_loan(h.member_id)),
    'reps', (select count(*) from public.member_representatives r where r.status = 'Pending' and public.may_approve_wakeup(r.branch_id) and r.asked_by is distinct from public.second_person() and not public.own_loan(r.member_id)),
    'standing', (select count(*) from public.standing_orders o where o.status = 'Pending' and public.may_approve_wakeup(o.branch_id) and o.asked_by is distinct from public.second_person() and not public.own_loan(o.member_id)),
    'joint', (select count(*) from public.joint_requests j where j.status = 'Pending' and public.may_approve_wakeup(j.branch_id) and j.asked_by is distinct from public.second_person() and not public.own_loan(j.member_id)),
    'openings', (select count(*) from public.opening_files f where f.status = 'Pending' and public.may_approve_opening(f.branch_id) and f.prepared_by is distinct from public.second_person()),
    'redates', (select count(*) from public.loan_redates w where w.status = 'Pending' and w.requested_by is distinct from public.second_person() and public.may_review_redate(w) and not public.own_loan(w.member_id)),
    'deposits', (select count(*) from public.term_deposits d where d.status in ('Pending', 'Active') and not public.own_loan(d.member_id) and (((d.status = 'Pending' or d.early_at is not null) and public.may_approve_wakeup(d.branch_id) and case when d.status = 'Pending' then d.asked_by else d.early_by end is distinct from public.second_person())
      or (public.deposit_task(d) is not null and public.may_pay_loan(d.branch_id)))),
    'fees', (select count(*) from public.fee_runs r where r.status = 'Pending' and r.prepared_by is distinct from public.second_person() and public.may_approve_wakeup(r.branch_id)),
    'budgets', (select count(*) from public.year_budgets y where y.status = 'Pending' and public.may_approve_budget(y.branch_id) and y.prepared_by is distinct from public.second_person()),
    'aml', (select count(*) from public.aml_cases c where c.status in ('New', 'Suspicious', 'To report') and public.may_aml(c.branch_id) and not public.is_own_member(c.member_id) and not (c.status = 'Suspicious' and coalesce(c.flagged_by = public.second_person(), false))),
    'entries', (select count(*) from public.ledger_entries e where e.status = 'Pending' and e.prepared_by is distinct from public.second_person() and public.may_review_cost(e.branch_id, e.amount)),
    'banks', (select count(*) from public.bank_statements s where s.status = 'Waiting' and public.may_approve_bank(s.branch_id) and coalesce(public.second_person() not in (s.sent_by, s.created_by), true)),
    'topups', (select count(*) from public.loan_topups t where (t.status = 'Committee' and public.may_vote_topup(t)) or (t.status = 'Manager' and public.may_manage_topup(t))
      or (t.status = 'Approved' and public.may_pay_loan(t.branch_id) and coalesce(public.second_person() not in (t.requested_by, t.gm_by), true))),
    'waivers', (select count(*) from public.loan_waivers w where w.status = 'Pending' and w.requested_by is distinct from public.second_person() and public.may_review_waiver(w) and not public.own_loan(w.member_id)),
    'tills', (select count(*) from public.till_moves m where m.status = 'Pending' and m.asked_by is distinct from public.second_person() and public.may_review_move(m))
      + (select count(*) from public.till_sessions s where s.status = 'Counted' and public.may_keep_vault(s.branch_id) and not coalesce(public.second_person() in (s.officer_id, s.counted_by), false)),
    'reserves', case when public.is_super_admin() then (select count(*) from public.year_reserves where status = 'Pending') else 0 end,
    'postings', case when public.is_super_admin() then (select count(*) from public.posting_runs where status = 'Pending') else 0 end,
    'recoveries', (select count(*) from public.collateral_recoveries c where (c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)) or (c.status = 'Approved' and public.may_pay_loan(c.branch_id))),
    'collaterals', (select count(*) from public.collateral_checks c join public.register_items i on i.id = c.item_id where c.status = 'Waiting' and i.status = 'Active' and public.may_approve_collateral(i.branch_id, coalesce((i.data->>'estimated')::numeric, 0)) and ((public.collateral_state(i))->>'can_review')::boolean and ((public.collateral_state(i))->>'ready')::boolean),
    'guarantees', (select count(*) from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.status = 'Offered' and l.status = 'Pending' and public.may_enter_guarantee(g.branch_id)),
    'loans_manager', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is null and (branch_id = any(v_mine) or public.super_stands_in())),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is not null and public.may_pay_loan(branch_id)),
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when branch_approved_at is null then public.super_stands_in() or public.decides_for_branch(branch_id)
      when gm_needed and gm_approved_at is null then branch_id = any(v_mine) or public.super_stands_in() else public.may_pay_loan(branch_id) end));
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return case when cardinality(v_mine) > 0 or public.has_permission('finance.disburse_loan') or public.has_permission('branch.approve') or public.has_permission('cash.vault') or public.has_permission('finance.deposit') or public.has_permission('finance.withdrawal') or public.has_permission('exit.decide') or public.has_permission('exit.check_savings') or public.has_permission('exit.check_loans') or public.has_permission('exit.check_money') then v_steps else v_reports end; end if;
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

do $$ declare f text; begin
  foreach f in array array['loan_start(public.loans)', 'loan_redated(public.loans, integer, date)', 'loan_first_new(public.loans)', 'redate_blocked(public.loans, uuid)', 'redate_problem(public.loans, integer, date)', 'may_review_redate(public.loan_redates)', 'look_redate(uuid, integer, date)', 'request_redate(jsonb)', 'decide_redate(uuid, boolean, text)', 'save_redate_rules(jsonb)', 'deposit_interest(public.term_deposits, date)', 'deposit_through(public.term_deposits)', 'deposit_task(public.term_deposits)', 'deposit_early(public.term_deposits)', 'may_see_deposits(uuid)', 'deposit_entry(public.term_deposits, uuid, text, boolean, numeric, text, text)', 'deposit_check(jsonb)', 'look_deposit(jsonb)', 'ask_deposit(jsonb)', 'finish_deposit(public.term_deposits, uuid, numeric, text, text)', 'review_deposit(uuid, boolean, text)', 'ask_early_end(uuid, text, text)', 'change_deposit(uuid, text, text)', 'pay_deposit(uuid, text, text)', 'deposit_list(uuid, uuid)', 'save_deposit_rules(jsonb)', 'guard_deposit()', 'end_deposits()', 'may_charge_fees(uuid)', 'may_see_fees(uuid)', 'save_fee(jsonb)', 'prepare_fees(uuid, date)', 'ask_fee(uuid, text, numeric, text)', 'review_fees(uuid, boolean, text)', 'fee_page(uuid)', 'fee_rows(uuid)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon, authenticated'; execute 'grant execute on function public.' || f || ' to service_role';
  end loop;
  foreach f in array array['look_redate(uuid, integer, date)', 'request_redate(jsonb)', 'decide_redate(uuid, boolean, text)', 'save_redate_rules(jsonb)', 'look_deposit(jsonb)', 'ask_deposit(jsonb)', 'review_deposit(uuid, boolean, text)', 'ask_early_end(uuid, text, text)', 'change_deposit(uuid, text, text)', 'pay_deposit(uuid, text, text)', 'deposit_list(uuid, uuid)', 'save_deposit_rules(jsonb)', 'save_fee(jsonb)', 'prepare_fees(uuid, date)', 'ask_fee(uuid, text, numeric, text)', 'review_fees(uuid, boolean, text)', 'fee_page(uuid)', 'fee_rows(uuid)'] loop
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;
notify pgrst, 'reload schema';
