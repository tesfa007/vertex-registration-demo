-- Share price and minimum, loan interest, savings interest, dividends and the time deposit lock.
-- The numbers are settings of the Super Admin. Loan interest is off until it is switched on.
-- Interest and dividends are prepared by one person as a list and paid after a Super Admin approves it.
-- Idempotent: safe to re-run.

/* ---------- settings ---------- */
alter table public.org_settings
  add column if not exists share_price numeric(12,2) not null default 500 check (share_price > 0),
  add column if not exists min_shares integer not null default 10 check (min_shares >= 1),
  add column if not exists loan_interest boolean not null default false,
  add column if not exists time_deposit_months integer not null default 12 check (time_deposit_months between 0 and 120),
  add column if not exists savings_rates jsonb not null default '{"Compulsory Saving": 8.5, "Voluntary Saving": 8.5, "Regular Saving": 8.5, "Kids Saving": 8.5, "Time Deposit": 8.5}';
-- Shares bought before keep the price that was paid for them.
alter table public.shares alter column unit_price set default 500;
alter table public.accounts add column if not exists matures_on date;
grant select (matures_on) on public.accounts to authenticated;
alter table public.loans add column if not exists disbursed_on date,
  add column if not exists interest_from date,
  add column if not exists interest_owed numeric(14,2) not null default 0 check (interest_owed >= 0);
update public.loans l set disbursed_on = (select (min(t.created_at) at time zone 'Africa/Addis_Ababa')::date from public.transactions t
    where t.account_id = l.account_id and t.tx_type = 'loan_disbursement' and t.amount = l.principal and t.created_at >= l.created_at)
  where l.disbursed_on is null and l.status in ('Active', 'Closed');

alter table public.transactions drop constraint if exists transactions_tx_type_check;
alter table public.transactions add constraint transactions_tx_type_check check (tx_type in
  ('deposit', 'withdrawal', 'transfer', 'share_purchase', 'fee', 'loan_disbursement', 'loan_repayment', 'reversal', 'loan_interest', 'savings_interest', 'dividend'));

insert into public.permission_catalog (permission, module, label, sort) values
  ('finance.post_interest', 'Payments', 'Prepare savings interest and dividends for approval', 25)
on conflict (permission) do update set module = excluded.module, label = excluded.label, sort = excluded.sort;
insert into public.role_permissions (role, permission) values ('finance_officer', 'finance.post_interest') on conflict do nothing;

/* ---------- loan interest: reducing balance, counted per day, only on what is still owed ---------- */
create or replace function public.loan_interest_due(l public.loans)
returns numeric language sql stable security definer set search_path = public as $$
  select l.interest_owed + case when l.status = 'Active' and l.interest_from is not null and (select loan_interest from public.org_settings where id)
    then round(l.outstanding_balance * l.interest_rate / 100 * greatest(public.business_today() - l.interest_from, 0) / 365, 2) else 0 end;
$$;
-- Writes the interest up to today on the loan and locks it. Call before the amount owed changes.
create or replace function public.accrue_loan(p_loan uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform 1 from public.loans where id = p_loan for update;
  update public.loans l set interest_owed = public.loan_interest_due(l), interest_from = public.business_today() where id = p_loan;
end; $$;

create or replace function public.start_loan_interest()
returns trigger language plpgsql set search_path = public as $$
begin
  new.disbursed_on := public.business_today(); new.interest_from := public.business_today();
  return new;
end; $$;
drop trigger if exists trg_start_loan_interest on public.loans;
create trigger trg_start_loan_interest before update of status on public.loans
  for each row when (old.status = 'Approved' and new.status = 'Active') execute function public.start_loan_interest();

create or replace function public.save_money_rules(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare o public.org_settings%rowtype; k text; v numeric; v_rates jsonb := '{}'; v_on boolean;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  select * into o from public.org_settings where id for update;
  foreach k in array array['Compulsory Saving', 'Voluntary Saving', 'Regular Saving', 'Kids Saving', 'Time Deposit'] loop
    v := nullif(p->'savings_rates'->>k, '')::numeric(5,2);
    if v is null or v < 0 or v > 30 then raise exception 'The yearly rate for % must be between 0 and 30', k using errcode = '22023'; end if;
    v_rates := v_rates || jsonb_build_object(k, v);
  end loop;
  if coalesce((p->>'share_price')::numeric, 0) <= 0 then raise exception 'Enter the share price' using errcode = '22023'; end if;
  if coalesce((p->>'min_shares')::integer, 0) < 1 then raise exception 'The smallest number of shares is 1' using errcode = '22023'; end if;
  if coalesce((p->>'time_deposit_months')::integer, -1) not between 0 and 120 then raise exception 'Months must be between 0 and 120' using errcode = '22023'; end if;
  v_on := coalesce((p->>'loan_interest')::boolean, false);
  -- Switched off: keep what is owed until today. Switched on: count from today, never for the past.
  if o.loan_interest and not v_on then
    update public.loans l set interest_owed = public.loan_interest_due(l), interest_from = null where status = 'Active';
  elsif v_on and not o.loan_interest then
    update public.loans set interest_from = public.business_today() where status = 'Active';
  end if;
  update public.org_settings set share_price = (p->>'share_price')::numeric, min_shares = (p->>'min_shares')::integer, loan_interest = v_on,
    time_deposit_months = (p->>'time_deposit_months')::integer, savings_rates = v_rates, updated_by = auth.uid(), updated_at = now() where id;
  if v_rates is distinct from o.savings_rates then
    update public.accounts set interest_rate = (v_rates->>category)::numeric where interest_rate is distinct from (v_rates->>category)::numeric;
  end if;
end; $$;

-- A repayment pays the interest first, the rest lowers the loan.
create or replace function public.repay_loan(p_idempotency_key text, p_loan_id uuid, p_amount numeric)
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare l public.loans%rowtype; a public.accounts%rowtype; v_branch uuid; v_tx uuid; v_int numeric(14,2); v_main numeric(14,2); v_bal numeric(14,2);
begin
  if p_idempotency_key is null or btrim(p_idempotency_key) = '' or p_loan_id is null or p_amount is null or round(p_amount, 2) <= 0 then
    raise exception 'Invalid repayment request' using errcode = '22023';
  end if;
  p_amount := round(p_amount, 2);
  if not exists (select 1 from public.current_active_profile()) then raise exception 'Inactive or unauthorized user' using errcode = '42501'; end if;
  select id into v_tx from public.transactions where idempotency_key in (p_idempotency_key, p_idempotency_key || ':int') order by idempotency_key limit 1;
  if v_tx is not null then return v_tx; end if;
  select * into l from public.loans where id = p_loan_id for update;
  if not found or l.status <> 'Active' then raise exception 'Only Active loans can be repaid' using errcode = '22023'; end if;
  if not public.is_super_admin() then
    select branch_id into v_branch from public.current_active_profile();
    if not ((public.has_permission('loans.process_branch') or public.has_permission('finance.deposit')) and v_branch is not distinct from l.branch_id) then
      raise exception 'Not allowed to record repayments for this loan' using errcode = '42501';
    end if;
  end if;
  perform public.accrue_loan(l.id);
  select * into l from public.loans where id = p_loan_id;
  if p_amount > l.outstanding_balance + l.interest_owed then
    raise exception 'Amount exceeds outstanding balance (%)', l.outstanding_balance + l.interest_owed using errcode = '22023';
  end if;
  select * into a from public.accounts where id = l.account_id for update;
  if a.balance < p_amount then raise exception 'Insufficient balance in the loan account'; end if;
  v_int := least(p_amount, l.interest_owed); v_main := p_amount - v_int; v_bal := a.balance;
  update public.accounts set balance = a.balance - p_amount, updated_at = now() where id = a.id;
  update public.loans set outstanding_balance = l.outstanding_balance - v_main, interest_owed = l.interest_owed - v_int,
    status = case when l.outstanding_balance - v_main + l.interest_owed - v_int = 0 then 'Closed' else 'Active' end where id = l.id;
  if v_int > 0 then
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
    values (p_idempotency_key || ':int', encode(digest(l.id::text || '|' || v_int::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
      'LNI-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'loan_interest', v_int, v_bal, v_bal - v_int, 'Internal', auth.uid(), 'Completed') returning id into v_tx;
    v_bal := v_bal - v_int;
  end if;
  if v_main > 0 then
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
    values (p_idempotency_key, encode(digest(l.id::text || '|' || v_main::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
      'LNR-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'loan_repayment', v_main, v_bal, v_bal - v_main, 'Internal', auth.uid(), 'Completed') returning id into v_tx;
  end if;
  return v_tx;
end; $$;

-- Equal monthly payments, worked out from the loan itself; nothing is stored.
create or replace function public.loan_schedule(p_loan uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype; m numeric; v_pay numeric; v_left numeric; v_i numeric; v_p numeric; v_rows jsonb := '[]'; v_from date;
begin
  select * into l from public.loans where id = p_loan;
  if not found or not (public.is_super_admin() or (public.has_permission('members.view_branch') and l.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'Loan not found' using errcode = '42501';
  end if;
  m := case when (select loan_interest from public.org_settings where id) then l.interest_rate / 1200 else 0 end;
  v_from := coalesce(l.disbursed_on, public.business_today()); v_left := l.principal;
  v_pay := round(case when m = 0 then l.principal / l.term_months else l.principal * m / (1 - power(1 + m, -l.term_months)) end, 2);
  for n in 1..l.term_months loop
    v_i := round(v_left * m, 2);
    v_p := case when n = l.term_months then v_left else least(greatest(v_pay - v_i, 0), v_left) end;
    v_left := v_left - v_p;
    v_rows := v_rows || jsonb_build_array(jsonb_build_array(n, (v_from + make_interval(months => n))::date, v_p, v_i, v_p + v_i, v_left));
  end loop;
  return jsonb_build_object('rows', v_rows, 'payment', v_pay, 'rate', l.interest_rate, 'interest_on', m > 0, 'started', l.disbursed_on, 'status', l.status,
    'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l));
end; $$;

/* ---------- time deposits ---------- */
create or replace function public.prepare_new_account()
returns trigger language plpgsql security definer set search_path = public as $$
declare o record;
begin
  select savings_rates, time_deposit_months into o from public.org_settings where id;
  if tg_op = 'INSERT' then new.interest_rate := coalesce((o.savings_rates->>new.category)::numeric, new.interest_rate); end if;
  -- The time starts when the account is approved the first time.
  if new.category = 'Time Deposit' and new.status = 'Verified' and new.matures_on is null and o.time_deposit_months > 0
     and (tg_op = 'INSERT' or old.status in ('New', 'Pending')) then
    new.matures_on := (public.business_today() + make_interval(months => o.time_deposit_months))::date;
  end if;
  return new;
end; $$;
drop trigger if exists trg_prepare_new_account on public.accounts;
create trigger trg_prepare_new_account before insert or update of status on public.accounts for each row execute function public.prepare_new_account();

/* ---------- ledger ---------- */
create or replace view public.ledger_lines as
select t.id as tx_id, t.created_at, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, t.tx_ref, t.tx_type,
  t.branch_id, t.member_id, t.account_id, l.head, l.class, l.side, t.amount, k.kind
from public.transactions t
join public.accounts a on a.id = t.account_id
left join public.transactions o on o.id = t.reverses
cross join lateral (select coalesce(o.tx_type, t.tx_type) as kind,
  t.tx_type in ('deposit', 'loan_disbursement', 'savings_interest', 'dividend') or (t.tx_type in ('transfer', 'reversal') and t.balance_after > t.balance_before) as money_in) k
cross join lateral (values
  (case k.kind when 'deposit' then coalesce(t.payment_gateway, 'Cash') when 'withdrawal' then coalesce(t.payment_gateway, 'Cash')
     when 'transfer' then 'Transfers between accounts' when 'share_purchase' then 'Share capital' when 'fee' then 'Fee income'
     when 'loan_interest' then 'Loan interest income' when 'savings_interest' then 'Interest paid on savings' when 'dividend' then 'Dividends paid' else 'Loans to members' end,
   case k.kind when 'share_purchase' then 'Capital' when 'dividend' then 'Capital' when 'fee' then 'Income' when 'loan_interest' then 'Income'
     when 'savings_interest' then 'Expense' when 'transfer' then 'Transfers' else 'Asset' end,
   case when k.money_in then 'Debit' else 'Credit' end),
  ('Savings: ' || a.category, 'Liability', case when k.money_in then 'Credit' else 'Debit' end)
) as l(head, class, side)
where t.status = 'Completed';
revoke all on public.ledger_lines from public, anon, authenticated;

/* ---------- savings interest and dividends: one list, prepared by one person, approved by another ---------- */
create table if not exists public.posting_runs (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('savings_interest', 'dividend')),
  period date not null,
  rate numeric(5,2),
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  members integer not null default 0, total numeric(14,2) not null default 0, skipped integer not null default 0,
  prepared_by uuid references public.profiles(id) on delete set null, prepared_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null, reviewed_at timestamptz
);
create unique index if not exists idx_posting_runs_once on public.posting_runs(kind, period) where status <> 'Rejected';
create table if not exists public.posting_lines (
  run_id uuid not null references public.posting_runs(id) on delete cascade,
  account_id uuid not null references public.accounts(id) on delete restrict,
  base numeric(16,2) not null, amount numeric(14,2) not null check (amount > 0),
  primary key (run_id, account_id)
);
alter table public.posting_runs enable row level security;
alter table public.posting_lines enable row level security;
revoke all on public.posting_runs, public.posting_lines from anon, authenticated;
grant select, insert, update, delete on public.posting_runs, public.posting_lines to service_role;
drop trigger if exists trg_audit on public.posting_runs;
create trigger trg_audit after insert or update on public.posting_runs for each row execute function public.write_audit_log('Interest or dividend list');

create or replace function public.can_prepare_postings()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or public.has_permission('finance.post_interest');
$$;

-- Savings interest: the balance of every day of the month, at the yearly rate of the account.
-- Dividend: a percentage of the approved share capital, for one year.
create or replace function public.prepare_posting(p_kind text, p_period date, p_rate numeric default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_start date; v_end date; v_days integer; z timestamptz; a timestamptz;
begin
  if not public.can_prepare_postings() then raise exception 'Your access does not include interest and dividends' using errcode = '42501'; end if;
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
  insert into public.posting_runs(kind, period, rate, prepared_by) values (p_kind, v_start, p_rate, auth.uid()) returning id into v_id;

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
end; $$;

create or replace function public.review_posting(p_run uuid, p_approve boolean)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare r public.posting_runs%rowtype; l record; a public.accounts%rowtype; v_sum numeric(14,2) := 0; v_n integer := 0; v_skip integer := 0; v_key text;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can approve this list' using errcode = '42501'; end if;
  select * into r from public.posting_runs where id = p_run for update;
  if not found or r.status <> 'Pending' then raise exception 'This list is not waiting for approval' using errcode = '22023'; end if;
  if not coalesce(p_approve, false) then
    update public.posting_runs set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now() where id = r.id;
    return;
  end if;
  if r.prepared_by = auth.uid() then raise exception 'You prepared this list, so another person must approve it' using errcode = '42501'; end if;
  for l in select * from public.posting_lines where run_id = r.id order by account_id loop
    select * into a from public.accounts where id = l.account_id for update;
    -- An account that was suspended or closed after the list was made is left out and counted.
    if a.status not in ('Verified', 'Debit Suspension') or not exists (select 1 from public.members where id = a.member_id and kyc_status = 'verified') then
      v_skip := v_skip + 1; continue;
    end if;
    v_key := 'RUN:' || r.id || ':' || a.id;
    update public.accounts set balance = a.balance + l.amount, updated_at = now() where id = a.id;
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, checker_id, status, narration)
    values (v_key, encode(digest(v_key, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, case r.kind when 'dividend' then 'DIV-' else 'INT-' end || upper(substr(gen_random_uuid()::text, 1, 8)),
      r.kind, l.amount, a.balance, a.balance + l.amount, 'Internal', r.prepared_by, auth.uid(), 'Completed',
      case r.kind when 'dividend' then 'Dividend ' || to_char(r.period, 'YYYY') else 'Savings interest ' || to_char(r.period, 'MM/YYYY') end);
    if r.kind = 'dividend' then
      update public.shares set dividend_earned = dividend_earned + round(total_amount * r.rate / 100, 2)
      where account_id = a.id and status = 'Verified' and created_at < (r.period + interval '1 year')::timestamp at time zone 'Africa/Addis_Ababa';
    end if;
    v_sum := v_sum + l.amount; v_n := v_n + 1;
  end loop;
  update public.posting_runs set status = 'Completed', members = v_n, total = v_sum, skipped = v_skip, reviewed_by = auth.uid(), reviewed_at = now() where id = r.id;
end; $$;

create or replace function public.posting_overview()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.can_prepare_postings() then raise exception 'Your access does not include interest and dividends' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(q) order by q.prepared_at desc) from (select r.id, r.kind, r.period, r.rate, r.status, r.members, r.total, r.skipped, r.prepared_at,
    p.full_name as prepared_by, v.full_name as reviewed_by, public.is_super_admin() and r.status = 'Pending' as can_review, r.prepared_by is not distinct from auth.uid() as own
    from public.posting_runs r left join public.profiles p on p.id = r.prepared_by left join public.profiles v on v.id = r.reviewed_by order by r.prepared_at desc limit 60) q), '[]');
end; $$;

create or replace function public.posting_details(p_run uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.can_prepare_postings() then raise exception 'Your access does not include interest and dividends' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_array(q.full_name, q.account_number, q.base, q.amount) order by q.amount desc) from (select m.full_name, a.account_number, l.base, l.amount
    from public.posting_lines l join public.accounts a on a.id = l.account_id join public.members m on m.id = a.member_id where l.run_id = p_run order by l.amount desc limit 500) q), '[]');
end; $$;

revoke execute on function public.loan_interest_due(public.loans), public.accrue_loan(uuid), public.start_loan_interest(), public.prepare_new_account() from public, anon, authenticated;
revoke execute on function public.save_money_rules(jsonb), public.repay_loan(text, uuid, numeric), public.loan_schedule(uuid), public.can_prepare_postings(),
  public.prepare_posting(text, date, numeric), public.review_posting(uuid, boolean), public.posting_overview(), public.posting_details(uuid) from public, anon;
grant execute on function public.save_money_rules(jsonb), public.repay_loan(text, uuid, numeric), public.loan_schedule(uuid), public.can_prepare_postings(),
  public.prepare_posting(text, date, numeric), public.review_posting(uuid, boolean), public.posting_overview(), public.posting_details(uuid) to authenticated;

/* ---------- existing functions, with the new rules added ---------- */
create or replace function public.register_shares(
  p_account_id uuid, p_category text, p_shares_count integer)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare a public.accounts%rowtype; v_branch uuid; v_id uuid; v_price numeric; v_min integer; v_has integer;
begin
  if not exists (select 1 from public.current_active_profile()) then
    raise exception 'Inactive or unauthorized user' using errcode = '42501';
  end if;
  if p_shares_count is null or p_shares_count < 1 or p_shares_count > 100000 then
    raise exception 'Invalid number of shares' using errcode = '22023';
  end if;
  if p_category not in ('MEMBERS SHARE','REGULAR SHARE','MEMBERSHIP SHARE_NEW') then
    raise exception 'Invalid share category' using errcode = '22023';
  end if;
  select * into a from public.accounts where id = p_account_id;
  if not found then raise exception 'Account not found'; end if;
  if a.status <> 'Verified' then
    raise exception 'Account must be Verified (active) to buy shares' using errcode = '22023';
  end if;
  if not public.is_super_admin() then
    select branch_id into v_branch from public.current_active_profile();
    if not (public.has_permission('members.create_branch') or public.has_permission('members.create_all'))
       or v_branch is distinct from a.branch_id then
      raise exception 'Not allowed to register shares for this account' using errcode = '42501';
    end if;
  end if;
  select share_price, min_shares into v_price, v_min from public.org_settings where id;
  select coalesce(sum(shares_count), 0) into v_has from public.shares where member_id = a.member_id and status <> 'Rejected';
  if v_has + p_shares_count < v_min then
    raise exception 'A member needs at least % shares. This member would have %', v_min, v_has + p_shares_count using errcode = '22023';
  end if;
  insert into public.shares(member_id, account_id, branch_id, category, shares_count, unit_price, status, registered_by)
  values (a.member_id, a.id, a.branch_id, p_category, p_shares_count, v_price, 'Pending', auth.uid())
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'Pending', 'total_amount', p_shares_count * v_price);
end;
$$;

create or replace function public.enforce_money_safety()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  a record; v_kyc text;
  v_in boolean := new.tx_type in ('deposit', 'loan_disbursement', 'savings_interest', 'dividend') or (new.tx_type = 'transfer' and new.balance_after > new.balance_before);
begin
  -- Refusing a waiting entry must always work. Debts can be collected from a restricted account.
  -- A correction has its own checks in request_reversal and post_reversal.
  if new.status = 'Rejected' or new.tx_type in ('loan_repayment', 'loan_interest', 'reversal') then return new; end if;

  select status, balance, reserved_fund, branch_id, matures_on into a from public.accounts where id = new.account_id;
  select kyc_status into v_kyc from public.members where id = new.member_id;

  if v_kyc is distinct from 'verified' then
    raise exception 'The ID check of this member is not approved (%), so money cannot move', coalesce(v_kyc, 'none') using errcode = '42501';
  end if;

  if v_in and a.status not in ('Verified', 'Debit Suspension') then
    raise exception 'Account status (%) does not allow money in', a.status using errcode = '42501';
  elsif not v_in and a.status not in ('Verified', 'Credit Suspension') then
    raise exception 'Account status (%) does not allow money out', a.status using errcode = '42501';
  end if;

  -- A completed entry has already been taken from the balance; a waiting one has not.
  if not v_in and a.balance - (case when new.status = 'Pending' then new.amount else 0 end) < a.reserved_fund then
    raise exception 'ETB % of this account is reserved and cannot be used', a.reserved_fund using errcode = '22023';
  end if;

  if not v_in and a.matures_on > public.business_today() then
    raise exception 'This time deposit is locked until %', to_char(a.matures_on, 'DD Mon YYYY') using errcode = '42501';
  end if;

  -- The app has no transfer yet, so owning the account is not enough: staff permission is needed.
  if new.tx_type = 'transfer' and not v_in and auth.uid() is not null and not public.is_super_admin()
     and not (public.has_permission('finance.transfer')
       and a.branch_id is not distinct from (select branch_id from public.current_active_profile())) then
    raise exception 'Transfers are made by authorized staff only' using errcode = '42501';
  end if;
  return new;
end; $$;

create or replace function public.enforce_tx_rules()
returns trigger language plpgsql security definer set search_path = public as $$
declare r public.tx_rules%rowtype; s record; v_sum numeric; v_note text; v_label text;
  v_in boolean := new.tx_type = 'transfer' and new.balance_after > new.balance_before;
begin
  select deposit_approval_above, narration_customer, channels into s from public.org_settings where id;

  v_note := nullif(btrim(coalesce(new.narration, current_setting('vertex.narration', true), '')), '');
  v_label := case new.tx_type when 'share_purchase' then 'Share purchase' when 'loan_disbursement' then 'Loan disbursement'
    when 'loan_repayment' then 'Loan repayment' when 'loan_interest' then 'Loan interest' when 'savings_interest' then 'Savings interest' when 'transfer' then case when v_in then 'Transfer in' else 'Transfer out' end
    else initcap(new.tx_type) end;
  new.narration := left(coalesce(v_note, v_label), 200)
    || case when s.narration_customer then ' - ' || (select full_name from public.members where id = new.member_id) else '' end;

  if auth.uid() is null or new.tx_type not in ('deposit', 'withdrawal', 'transfer') then return new; end if;
  select * into r from public.tx_rules where code = new.tx_type;
  if not r.enabled then raise exception '%s are switched off', initcap(new.tx_type) using errcode = '42501'; end if;
  if new.tx_type <> 'transfer' and new.payment_gateway <> 'Internal' and new.payment_gateway <> all(s.channels) then
    raise exception 'The payment channel % is switched off', new.payment_gateway using errcode = '22023';
  end if;
  if new.amount < r.min_amount then raise exception 'The smallest % is ETB %', new.tx_type, r.min_amount using errcode = '22023'; end if;
  if new.amount > r.max_amount then raise exception 'The largest % is ETB %', new.tx_type, r.max_amount using errcode = '22023'; end if;
  if r.daily_limit is not null and not v_in then
    -- Wait for any other entry on this account, so two at the same moment cannot both pass.
    perform 1 from public.accounts where id = new.account_id for update;
    select coalesce(sum(amount), 0) into v_sum from public.counted_transactions
    where account_id = new.account_id and tx_type = new.tx_type and status <> 'Rejected'
      and not (tx_type = 'transfer' and balance_after > balance_before)
      and created_at >= public.business_today()::timestamp at time zone 'Africa/Addis_Ababa';
    if v_sum + new.amount > r.daily_limit then
      raise exception 'This account can still use ETB % today (daily % limit ETB %)', greatest(r.daily_limit - v_sum, 0), new.tx_type, r.daily_limit using errcode = '22023';
    end if;
  end if;
  if new.tx_type = 'deposit' and new.status = 'Completed' and new.amount > s.deposit_approval_above then
    raise exception 'Deposits above ETB % must be authorized by a second person', s.deposit_approval_above using errcode = '42501';
  end if;
  return new;
end; $$;

create or replace function public.enforce_second_person()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_member uuid;
begin
  if auth.uid() is null then return new; end if;
  if tg_table_name = 'accounts' then
    if old.opened_by = auth.uid() and old.status in ('New', 'Pending') and new.status = 'Verified' then
      raise exception 'You opened this account, so another person must approve it' using errcode = '42501';
    end if;
  elsif tg_table_name = 'shares' then
    if old.registered_by = auth.uid() and old.status = 'Pending' and new.status = 'Verified' then
      raise exception 'You registered these shares, so another person must approve them' using errcode = '42501';
    end if;
  elsif tg_table_name = 'loan_committee_votes' then
    if exists (select 1 from public.loans where id = new.loan_id and requested_by = auth.uid()) then
      raise exception 'You entered this loan application, so other committee members must vote on it' using errcode = '42501';
    end if;
  elsif new.tx_type in ('savings_interest', 'dividend') then
    return new;  -- the same rule for every member, approved as one list
  else
    v_member := new.member_id;
    if exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id = v_member)
       or exists (select 1 from public.members where id = v_member and user_id = auth.uid()) then
      raise exception 'This is your own member account, so another officer must enter the transaction' using errcode = '42501';
    end if;
  end if;
  return new;
end; $$;

create or replace function public.tell_people()
returns trigger language plpgsql security definer set search_path = public as $$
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
    v_amt := to_char(new.principal, 'FM999,999,999,990.00'); v_no := coalesce(new.loan_number, 'LN-' || upper(left(new.id::text, 8)));
    if tg_op = 'INSERT' and new.status = 'Pending' then
      perform public.notify_users((select coalesce(array_agg(user_id), '{}') from public.committee_members where is_active and branch_id = new.branch_id) || public.staff_who_can('-', new.branch_id),
        'waiting_loan', 'Loan request for the committee', v_name || ', ETB ' || v_amt || ' (' || v_no || ').', new.id);
    elsif tg_op = 'UPDATE' and v_old = 'Pending' and new.status in ('Approved', 'Rejected') then
      if new.status = 'Approved' then
        perform public.notify_users(public.staff_who_can('finance.disburse_loan', new.branch_id), 'waiting_loan', 'Loan ready to pay out', v_name || ', ETB ' || v_amt || ' (' || v_no || ').', new.id);
      end if;
      perform public.notify_users(array[new.requested_by], 'result', case new.status when 'Approved' then 'Loan approved' else 'Loan rejected' end, v_name || ', ETB ' || v_amt || ' (' || v_no || ').', new.id);
      perform public.notify_users(array[v_login], 'loan', case new.status when 'Approved' then 'Your loan was approved' else 'Your loan was not approved' end, 'Request ' || v_no || ' of ETB ' || v_amt || '.', new.id);
      perform public.queue_event_sms('loan.request.' || lower(new.status), new.member_id, new.branch_id, new.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', v_day));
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
        ('fee', null, 'Fee charged'), ('loan_interest', null, 'Loan interest paid'), ('savings_interest', null, 'Interest added to your savings'), ('dividend', null, 'Dividend paid to you'), ('reversal', null, 'Correction on your account')) x(k, e, t) where k = new.tx_type;
      if new.tx_type = 'transfer' then
        v_event := case when new.balance_after > new.balance_before then 'transaction.transfer.received' else 'transaction.transfer.sent' end;
        v_title := case when new.balance_after > new.balance_before then 'Transfer received' else 'Transfer sent' end;
      end if;
      perform public.notify_users(array[v_login], case when new.tx_type like 'loan%' then 'loan' else 'money' end, v_title, 'ETB ' || v_amt || ', account ' || v_acc || '. Ref ' || new.tx_ref || '.', new.id);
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
end; $$;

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
  if t.status <> 'Completed' then raise exception 'Only completed transactions can be reversed' using errcode = '22023'; end if;
  if t.tx_type in ('share_purchase', 'loan_disbursement', 'dividend') then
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

create or replace function public.post_reversal(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare r public.transactions%rowtype; t public.transactions%rowtype; s public.transactions%rowtype; a public.accounts%rowtype; b public.accounts%rowtype; v_out boolean; v_new numeric(14,2); v_loan uuid;
begin
  select * into r from public.transactions where id = p_id and tx_type = 'reversal' and status = 'Pending' for update;
  if not found then raise exception 'Pending transaction not found'; end if;
  select * into t from public.transactions where id = r.reverses;
  v_out := t.tx_type in ('deposit', 'transfer', 'savings_interest');
  if t.tx_type in ('loan_repayment', 'loan_interest') then
    v_loan := public.repaid_loan(t);
    if v_loan is null then raise exception 'The loan of this repayment was not found' using errcode = '22023'; end if;
    perform public.accrue_loan(v_loan);
  elsif t.tx_type = 'transfer' then
    select * into s from public.transactions where idempotency_key = regexp_replace(t.idempotency_key, ':cr$', ':dr') and request_hash = t.request_hash;
    if not found then raise exception 'The other side of this transfer was not found' using errcode = '22023'; end if;
  end if;
  perform 1 from public.accounts where id in (t.account_id, s.account_id) order by id for update;

  select * into a from public.accounts where id = t.account_id;
  perform public.reversal_possible(a, v_out, r.amount);
  v_new := a.balance + case when v_out then -r.amount else r.amount end;
  update public.accounts set balance = v_new, updated_at = now() where id = a.id;
  update public.transactions set status = 'Completed', checker_id = auth.uid(), balance_before = a.balance, balance_after = v_new where id = r.id;

  if t.tx_type = 'transfer' then
    select * into b from public.accounts where id = s.account_id;
    perform public.reversal_possible(b, false, r.amount);
    update public.accounts set balance = b.balance + r.amount, updated_at = now() where id = b.id;
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount,
      balance_before, balance_after, payment_gateway, maker_id, checker_id, status, reverses, narration)
    values (r.idempotency_key || ':dr', r.request_hash, s.account_id, s.member_id, s.branch_id, r.tx_ref || '-2', 'reversal', r.amount,
      b.balance, b.balance + r.amount, s.payment_gateway, r.maker_id, auth.uid(), 'Completed', s.id, 'Reversal of ' || s.tx_ref);
  elsif v_loan is not null then
    update public.loans set outstanding_balance = outstanding_balance + case when t.tx_type = 'loan_repayment' then r.amount else 0 end,
      interest_owed = interest_owed + case when t.tx_type = 'loan_interest' then r.amount else 0 end, status = 'Active' where id = v_loan;
  end if;
end; $$;

create or replace function public.my_account()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.profiles%rowtype; m public.members%rowtype;
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'This sign-in is not active. Please contact your branch' using errcode = '42501'; end if;
  select * into me from public.profiles where id = auth.uid();
  if me.role <> 'customer' then return jsonb_build_object('role', 'staff'); end if;
  select * into m from public.members where user_id = me.id;
  if not found then return jsonb_build_object('role', 'customer', 'name', me.full_name, 'member', null); end if;
  return jsonb_build_object('role', 'customer', 'name', m.full_name,
    'member', jsonb_build_object('number', m.member_number, 'phone', m.phone, 'kyc', m.kyc_status, 'since', m.created_at, 'city', m.city, 'subcity', m.subcity,
      'nominee', m.nominee_name, 'nominee_relationship', m.nominee_relationship, 'branch', (select name from public.branches where id = m.branch_id)),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category, 'balance', a.balance, 'reserved', a.reserved_fund,
        'rate', a.interest_rate, 'matures', a.matures_on, 'status', a.status) order by a.created_at) from public.accounts a where a.member_id = m.id), '[]'::jsonb),
    'shares', coalesce((select jsonb_agg(jsonb_build_object('count', s.shares_count, 'total', s.total_amount, 'status', s.status, 'at', s.created_at) order by s.created_at) from public.shares s where s.member_id = m.id), '[]'::jsonb),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'principal', l.principal, 'rate', l.interest_rate,
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'status', l.status, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
end; $$;

create or replace function public.run_report(p_id text, p_branch uuid default null, p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); v_to date := coalesce(p_to, public.business_today()); v_from date := coalesce(p_from, date_trunc('month', coalesce(p_to, public.business_today()))::date);
  a timestamptz; z timestamptz; c jsonb; r jsonb; tot jsonb; v_full boolean := public.is_super_admin() or public.has_permission('branch.reports') or public.has_permission('audit.read_only'); v_max constant integer := 1000;
begin
  if not v_full and not (p_id = 'cash_officer' and (public.has_permission('finance.deposit') or public.has_permission('finance.withdrawal'))) then
    raise exception 'Your access does not include reports' using errcode = '42501';
  end if;
  if v_from > v_to then raise exception 'The first date must be before the last date' using errcode = '22023'; end if;
  if p_id in ('trial', 'savings', 'top_savers', 'branches') and not public.balances_visible() then
    raise exception 'Balances are hidden for your access' using errcode = '42501';
  end if;
  a := v_from::timestamp at time zone 'Africa/Addis_Ababa'; z := (v_to + 1)::timestamp at time zone 'Africa/Addis_Ababa';

  if p_id = 'trial' then
    c := '[["Account","text"],["Group","text"],["Debit (ETB)","money"],["Credit (ETB)","money"]]';
    with q as (select head, class, sum(case side when 'Debit' then amount else -amount end) as net from public.ledger_lines
      where created_at < z and (b is null or branch_id = b) group by 1, 2)
    select jsonb_agg(jsonb_build_array(head, class, greatest(net, 0), greatest(-net, 0)) order by class, head), jsonb_build_array('Total', '', sum(greatest(net, 0)), sum(greatest(-net, 0)))
      into r, tot from q where net <> 0;
  elsif p_id = 'movement' then
    c := '[["Date","date"],["Account","text"],["Group","text"],["Debit (ETB)","money"],["Credit (ETB)","money"]]';
    with q as (select day, head, class, coalesce(sum(amount) filter (where side = 'Debit'), 0) as dr, coalesce(sum(amount) filter (where side = 'Credit'), 0) as cr
      from public.ledger_lines where created_at >= a and created_at < z and (b is null or branch_id = b) group by 1, 2, 3)
    select (select jsonb_agg(jsonb_build_array(day, head, class, dr, cr) order by day desc, class, head) from (select * from q order by day desc, class, head limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', coalesce(sum(dr), 0), coalesce(sum(cr), 0)) from q) into r, tot;
  elsif p_id = 'journal' then
    c := '[["Time","time"],["Reference","text"],["Account","text"],["Member","text"],["Branch","text"],["Debit (ETB)","money"],["Credit (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(created_at, tx_ref, head, full_name, name, dr, cr) order by created_at desc, tx_ref, dr desc nulls last) into r from (
      select l.created_at, l.tx_ref, l.head, m.full_name, br.name, case side when 'Debit' then amount end as dr, case side when 'Credit' then amount end as cr
      from public.ledger_lines l join public.members m on m.id = l.member_id join public.branches br on br.id = l.branch_id
      where l.created_at >= a and l.created_at < z and (b is null or l.branch_id = b) order by l.created_at desc, l.tx_ref limit v_max + 1) q;
  elsif p_id = 'cash_channel' then
    c := '[["Channel","text"],["Before (ETB)","money"],["Money in (ETB)","money"],["Money out (ETB)","money"],["Now (ETB)","money"]]';
    with q as (select head, coalesce(sum(case side when 'Debit' then amount else -amount end) filter (where created_at < a), 0) as o,
        coalesce(sum(amount) filter (where created_at >= a and side = 'Debit'), 0) as i, coalesce(sum(amount) filter (where created_at >= a and side = 'Credit'), 0) as w
      from public.ledger_lines where kind in ('deposit', 'withdrawal') and class = 'Asset' and created_at < z and (b is null or branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(head, o, i, w, o + i - w) order by head), jsonb_build_array('Total', sum(o), sum(i), sum(w), sum(o + i - w)) into r, tot from q;
  elsif p_id = 'cash_officer' then
    c := '[["Officer","text"],["Branch","text"],["Cash deposits","num"],["Cash in (ETB)","money"],["Cash withdrawals","num"],["Cash out (ETB)","money"],["Corrections (ETB)","money"],["Net cash (ETB)","money"]]';
    with q as (select coalesce(p.full_name, 'Not recorded') as who, br.name, count(*) filter (where tx_type = 'deposit') as dn, coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as d,
        count(*) filter (where tx_type = 'withdrawal') as wn, coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as w,
        coalesce(sum(case when t.balance_after > t.balance_before then amount else -amount end) filter (where tx_type = 'reversal'), 0) as v
      from public.transactions t left join public.profiles p on p.id = t.maker_id join public.branches br on br.id = t.branch_id
      where t.status = 'Completed' and t.payment_gateway = 'Cash' and t.tx_type in ('deposit', 'withdrawal', 'reversal') and t.created_at >= a and t.created_at < z
        and (b is null or t.branch_id = b) and (v_full or t.maker_id = auth.uid()) group by t.maker_id, 1, 2)
    select jsonb_agg(jsonb_build_array(who, name, dn, d, wn, w, v, d - w + v) order by who), jsonb_build_array('Total', '', sum(dn), sum(d), sum(wn), sum(w), sum(v), sum(d - w + v)) into r, tot from q;
  elsif p_id = 'income' then
    c := '[["Month","month"],["Income","text"],["Entries","num"],["Amount (ETB)","money"]]';
    with q as (select date_trunc('month', day)::date as mon, head, count(*) as n, sum(case side when 'Credit' then amount else -amount end) as amt from public.ledger_lines
      where class = 'Income' and created_at >= a and created_at < z and (b is null or branch_id = b) group by 1, 2)
    select jsonb_agg(jsonb_build_array(mon, head, n, amt) order by mon desc, head), jsonb_build_array('Total', '', sum(n), sum(amt)) into r, tot from q;
  elsif p_id = 'savings' then
    c := '[["Account category","text"],["Accounts","num"],["Active","num"],["Balance (ETB)","money"]]';
    with q as (select category, count(*) as n, count(*) filter (where status = 'Verified') as v, sum(balance) as bal from public.accounts where b is null or branch_id = b group by 1)
    select jsonb_agg(jsonb_build_array(category, n, v, bal) order by category), jsonb_build_array('Total', sum(n), sum(v), sum(bal)) into r, tot from q;
  elsif p_id = 'top_savers' then
    c := '[["Account","text"],["Member","text"],["Member number","text"],["Category","text"],["Status","text"],["Reserved (ETB)","money"],["Balance (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(account_number, full_name, member_number, category, status, reserved_fund, balance) order by balance desc) into r from (
      select x.account_number, m.full_name, m.member_number, x.category, x.status, x.reserved_fund, x.balance from public.accounts x join public.members m on m.id = x.member_id
      where b is null or x.branch_id = b order by x.balance desc limit v_max + 1) q;
  elsif p_id = 'branches' then
    c := '[["Branch","text"],["Members","num"],["Verified","num"],["Accounts","num"],["Savings (ETB)","money"],["Share capital (ETB)","money"],["Loans outstanding (ETB)","money"]]';
    with q as (select br.name, (select count(*) from public.members m where m.branch_id = br.id) as m, (select count(*) from public.members m where m.branch_id = br.id and m.kyc_status = 'verified') as v,
        x.n, x.s, (select coalesce(sum(total_amount), 0) from public.shares s where s.branch_id = br.id and s.status = 'Verified') as sh,
        (select coalesce(sum(outstanding_balance), 0) from public.loans l where l.branch_id = br.id and l.status = 'Active') as l
      from public.branches br cross join lateral (select count(*) as n, coalesce(sum(balance), 0) as s from public.accounts y where y.branch_id = br.id) x where b is null or br.id = b)
    select jsonb_agg(jsonb_build_array(name, m, v, n, s, sh, l) order by name), jsonb_build_array('Total', sum(m), sum(v), sum(n), sum(s), sum(sh), sum(l)) into r, tot from q;
  elsif p_id in ('loan_status', 'loan_product', 'loan_gender') then
    c := jsonb_build_array(jsonb_build_array(case p_id when 'loan_status' then 'Status' when 'loan_product' then 'Product' else 'Gender' end, 'text'),
      '["Loans","num"]'::jsonb, '["Requested (ETB)","money"]'::jsonb, '["Paid out (ETB)","money"]'::jsonb, '["Outstanding (ETB)","money"]'::jsonb);
    with q as (select case p_id when 'loan_status' then l.status when 'loan_product' then l.product_type else coalesce(m.gender, 'Not recorded') end as k, count(*) as n, sum(l.principal) as p,
        coalesce(sum(l.principal) filter (where l.status in ('Active', 'Closed')), 0) as d, coalesce(sum(l.outstanding_balance) filter (where l.status = 'Active'), 0) as o
      from public.loans l join public.members m on m.id = l.member_id where l.created_at < z and (b is null or l.branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(k, n, p, d, o) order by k), jsonb_build_array('Total', sum(n), sum(p), sum(d), sum(o)) into r, tot from q;
  elsif p_id in ('loans_active', 'loans_closed', 'loans_past_term') then
    c := '[["Loan","text"],["Member","text"],["Product","text"],["Applied","date"],["Term (months)","num"],["End of term","date"],["Amount (ETB)","money"],["Repaid (ETB)","money"],["Outstanding (ETB)","money"]]';
    with q as (select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, (l.created_at at time zone 'Africa/Addis_Ababa')::date as d, l.term_months as t,
        ((l.created_at at time zone 'Africa/Addis_Ababa')::date + make_interval(months => l.term_months))::date as e, l.principal as p, l.outstanding_balance as o
      from public.loans l join public.members m on m.id = l.member_id where (b is null or l.branch_id = b) and l.status = case p_id when 'loans_closed' then 'Closed' else 'Active' end)
    select (select jsonb_agg(jsonb_build_array(no, full_name, product_type, d, t, e, p, p - o, o) order by e) from (select * from q where p_id <> 'loans_past_term' or e < v_to order by e limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(p), 0), coalesce(sum(p - o), 0), coalesce(sum(o), 0)) from q where p_id <> 'loans_past_term' or e < v_to) into r, tot;
  elsif p_id = 'top_borrowers' then
    c := '[["Member","text"],["Member number","text"],["Active loans","num"],["Borrowed (ETB)","money"],["Outstanding (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(full_name, member_number, n, p, o) order by o desc) into r from (select m.full_name, m.member_number, count(*) as n, sum(principal) as p, sum(outstanding_balance) as o
      from public.loans l join public.members m on m.id = l.member_id where l.status = 'Active' and (b is null or l.branch_id = b) group by m.id order by 5 desc limit 50) q;
  elsif p_id in ('tx_deposit', 'tx_withdrawal', 'tx_transfer', 'tx_loan_disbursement', 'tx_loan_repayment', 'tx_share_purchase', 'tx_fee', 'tx_loan_interest', 'tx_savings_interest', 'tx_dividend', 'tx_reversal', 'tx_not_posted', 'large_cash') then
    c := '[["Time","time"],["Reference","text"],["Member","text"],["Account","text"],["Branch","text"],["Channel","text"],["Status","text"],["Amount (ETB)","money"]]';
    with q as (select t.created_at, t.tx_ref, m.full_name, x.account_number, br.name, t.payment_gateway,
        case when exists (select 1 from public.transactions v where v.reverses = t.id and v.status = 'Completed') then 'Reversed' else t.status end as status, t.amount
      from public.transactions t join public.members m on m.id = t.member_id join public.accounts x on x.id = t.account_id join public.branches br on br.id = t.branch_id
      where t.created_at >= a and t.created_at < z and (b is null or t.branch_id = b) and not (t.tx_type = 'transfer' and t.balance_after > t.balance_before)
        and case p_id when 'tx_not_posted' then t.status <> 'Completed' when 'large_cash' then t.status = 'Completed' and t.payment_gateway = 'Cash' and t.amount >= 100000
          else t.status = 'Completed' and t.tx_type = substr(p_id, 4) end)
    select (select jsonb_agg(jsonb_build_array(created_at, tx_ref, full_name, account_number, name, payment_gateway, status, amount) order by created_at desc) from (select * from q order by created_at desc limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', count(*) filter (where status <> 'Reversed'), coalesce(sum(amount) filter (where status <> 'Reversed'), 0)) from q) into r, tot;
  elsif p_id = 'many_cash' then
    c := '[["Date","date"],["Member","text"],["Member number","text"],["Cash deposits","num"],["Together (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(day, full_name, member_number, n, s) order by day desc, s desc) into r from (select (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, m.full_name, m.member_number, count(*) as n, sum(amount) as s
      from public.counted_transactions t join public.members m on m.id = t.member_id where t.status = 'Completed' and t.tx_type = 'deposit' and t.payment_gateway = 'Cash' and t.created_at >= a and t.created_at < z
        and (b is null or t.branch_id = b) group by 1, m.id having count(*) >= 3 order by 1 desc limit v_max + 1) q;
  elsif p_id = 'tx_member' then
    c := '[["Member","text"],["Member number","text"],["Deposits (ETB)","money"],["Withdrawals (ETB)","money"],["Loan repayments (ETB)","money"],["Entries","num"]]';
    select jsonb_agg(jsonb_build_array(full_name, member_number, d, w, l, n) order by d desc, full_name) into r from (select m.full_name, m.member_number, coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as d,
        coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as w, coalesce(sum(amount) filter (where tx_type = 'loan_repayment'), 0) as l, count(*) as n
      from public.counted_transactions t join public.members m on m.id = t.member_id where t.status = 'Completed' and t.tx_type <> 'reversal' and t.created_at >= a and t.created_at < z and (b is null or t.branch_id = b) group by m.id order by 3 desc limit v_max + 1) q;
  elsif p_id = 'tx_day' then
    c := '[["Date","date"],["Deposits","num"],["Deposited (ETB)","money"],["Average deposit (ETB)","money"],["Withdrawals","num"],["Withdrawn (ETB)","money"],["Average withdrawal (ETB)","money"]]';
    with q as (select (created_at at time zone 'Africa/Addis_Ababa')::date as day, count(*) filter (where tx_type = 'deposit') as dn, coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as d,
        count(*) filter (where tx_type = 'withdrawal') as wn, coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as w from public.counted_transactions
      where status = 'Completed' and tx_type in ('deposit', 'withdrawal') and created_at >= a and created_at < z and (b is null or branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(day, dn, d, round(d / nullif(dn, 0), 2), wn, w, round(w / nullif(wn, 0), 2)) order by day desc),
      jsonb_build_array('Total', sum(dn), sum(d), round(sum(d) / nullif(sum(dn), 0), 2), sum(wn), sum(w), round(sum(w) / nullif(sum(wn), 0), 2)) into r, tot from q;
  elsif p_id in ('member_gender', 'member_month', 'member_channel') then
    c := jsonb_build_array(case p_id when 'member_gender' then '["Gender","text"]'::jsonb when 'member_month' then '["Month","month"]'::jsonb else '["Registered through","text"]'::jsonb end,
      '["Members","num"]'::jsonb, '["Verified","num"]'::jsonb, '["Waiting for KYC","num"]'::jsonb, '["With mobile login","num"]'::jsonb);
    with q as (select case p_id when 'member_gender' then coalesce(gender, 'Not recorded') when 'member_month' then to_char(created_at at time zone 'Africa/Addis_Ababa', 'YYYY-MM') || '-01'
          else case channel when 'fayda' then 'Fayda ID' when 'phone' then 'Mobile app' else 'Branch, manual documents' end end as k,
        count(*) as n, count(*) filter (where kyc_status = 'verified') as v, count(*) filter (where kyc_status in ('pending', 'kyc_waiting')) as w, count(user_id) as u
      from public.members where b is null or branch_id = b group by 1)
    select jsonb_agg(jsonb_build_array(k, n, v, w, u) order by k desc), jsonb_build_array('Total', sum(n), sum(v), sum(w), sum(u)) into r, tot from q;
  elsif p_id = 'shareholders' then
    c := '[["Member","text"],["Member number","text"],["Shares","num"],["Share capital (ETB)","money"],["Dividend recorded (ETB)","money"]]';
    with q as (select m.full_name, m.member_number, sum(s.shares_count) as n, sum(s.total_amount) as t, sum(s.dividend_earned) as d
      from public.shares s join public.members m on m.id = s.member_id where s.status = 'Verified' and (b is null or s.branch_id = b) group by m.id)
    select (select jsonb_agg(jsonb_build_array(full_name, member_number, n, t, d) order by t desc) from (select * from q order by t desc limit v_max + 1) l),
      (select jsonb_build_array('Total', '', sum(n), sum(t), sum(d)) from q) into r, tot;
  elsif p_id = 'unchecked_accounts' then
    c := '[["Member","text"],["Member number","text"],["Branch","text"],["ID check","text"],["Account","text"],["Account status","text"],["Opened","time"]]';
    select jsonb_agg(jsonb_build_array(full_name, member_number, name, kyc, account_number, status, created_at) order by created_at) into r from (
      select m.full_name, m.member_number, br.name, case m.kyc_status when 'pending' then 'Waiting' when 'kyc_waiting' then 'Waiting' when 'rejected' then 'Rejected' else coalesce(m.kyc_status, 'None') end as kyc, x.account_number, x.status, x.created_at
      from public.accounts x join public.members m on m.id = x.member_id join public.branches br on br.id = x.branch_id
      where m.kyc_status is distinct from 'verified' and x.status <> 'Closed' and (b is null or x.branch_id = b) order by x.created_at limit v_max + 1) q;
  else
    raise exception 'Unknown report' using errcode = '22023';
  end if;
  r := coalesce(r, '[]');
  return jsonb_build_object('columns', c, 'rows', case when jsonb_array_length(r) > v_max then r - v_max else r end, 'total', case when jsonb_array_length(r) > 0 then tot end,
    'cut', jsonb_array_length(r) > v_max, 'from', v_from, 'to', v_to);
end; $$;
