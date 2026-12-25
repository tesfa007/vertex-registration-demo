-- Head office work: what branches owe each other, and closing the day, the month and the year.

alter table public.org_settings add column if not exists financial_year_month smallint not null default 1 check (financial_year_month between 1 and 12);

create table if not exists public.branch_settlements (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'SET-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  from_branch uuid not null references public.branches(id) on delete restrict,
  to_branch uuid not null references public.branches(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  method text not null check (method in ('Cash', 'Bank Transfer')),
  reference text not null check (length(reference) between 1 and 60),
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  prepared_by uuid references public.profiles(id) on delete set null,
  prepared_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text check (length(review_note) <= 300),
  check (from_branch <> to_branch)
);
create index if not exists idx_branch_settlements on public.branch_settlements(from_branch, to_branch);

create table if not exists public.period_closings (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('day', 'month', 'year')),
  starts_on date not null,
  branch_id uuid references public.branches(id) on delete restrict,
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected', 'Reopened')),
  figures jsonb not null,
  counted numeric(14,2),
  expected numeric(14,2),
  note text check (length(note) <= 300),
  prepared_by uuid references public.profiles(id) on delete set null,
  prepared_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text check (length(review_note) <= 300),
  check (kind <> 'day' or (branch_id is not null and counted is not null))
);
create unique index if not exists idx_period_closings_once on public.period_closings(kind, starts_on, coalesce(branch_id, '00000000-0000-0000-0000-000000000000')) where status in ('Pending', 'Completed');
alter table public.branch_settlements enable row level security;
alter table public.period_closings enable row level security;
revoke all on public.branch_settlements, public.period_closings from public, anon, authenticated;
grant select, insert, update, delete on public.branch_settlements, public.period_closings to service_role;
drop trigger if exists trg_audit on public.branch_settlements;
create trigger trg_audit after insert or update on public.branch_settlements for each row execute function public.write_audit_log('Payment between branches');
drop trigger if exists trg_audit on public.period_closings;
create trigger trg_audit after insert or update on public.period_closings for each row execute function public.write_audit_log('Closing');

create or replace view public.ledger_lines as
select t.id as tx_id, t.created_at, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, t.tx_ref, t.tx_type,
  t.branch_id, t.member_id, t.account_id, l.head, l.class, l.side, t.amount, k.kind
from public.transactions t
join public.accounts a on a.id = t.account_id
left join public.transactions o on o.id = t.reverses
cross join lateral (select coalesce(o.tx_type, t.tx_type) as kind,
  t.tx_type in ('deposit', 'loan_disbursement', 'savings_interest', 'dividend', 'share_refund') or (t.tx_type in ('transfer', 'reversal') and t.balance_after > t.balance_before) as money_in) k
cross join lateral (values
  (case k.kind when 'deposit' then coalesce(t.payment_gateway, 'Cash') when 'withdrawal' then coalesce(t.payment_gateway, 'Cash')
     when 'transfer' then 'Transfers between accounts' when 'share_purchase' then 'Share capital' when 'share_refund' then 'Share capital' when 'fee' then 'Fee income'
     when 'loan_interest' then 'Loan interest income' when 'savings_interest' then 'Interest paid on savings' when 'dividend' then 'Dividends paid' else 'Loans to members' end,
   case k.kind when 'share_purchase' then 'Capital' when 'share_refund' then 'Capital' when 'dividend' then 'Capital' when 'fee' then 'Income' when 'loan_interest' then 'Income'
     when 'savings_interest' then 'Expense' when 'transfer' then 'Transfers' else 'Asset' end,
   case when k.money_in then 'Debit' else 'Credit' end),
  ('Savings: ' || a.category, 'Liability', case when k.money_in then 'Credit' else 'Debit' end)
) as l(head, class, side)
where t.status = 'Completed'
union all
-- Shares given without payment: no account changes, but the capital moves to the other member (and branch).
select r.id, r.reviewed_at, (r.reviewed_at at time zone 'Africa/Addis_Ababa')::date, r.number, 'share_gift', x.branch_id, x.member_id, x.account_id, l.head, l.class, l.side, r.amount, 'share_gift'
from public.share_requests r
cross join lateral (values (r.branch_id, r.member_id, r.account_id, true), (r.to_branch_id, r.to_member_id, r.to_account_id, false)) as x(branch_id, member_id, account_id, gives)
cross join lateral (values ('Share capital', 'Capital', case when x.gives then 'Debit' else 'Credit' end), ('Transfers between accounts', 'Transfers', case when x.gives then 'Credit' else 'Debit' end)) as l(head, class, side)
where r.status = 'Completed' and r.kind = 'transfer' and not r.paid
union all
-- Money one branch paid to another to settle what it owes.
select s.id, s.reviewed_at, (s.reviewed_at at time zone 'Africa/Addis_Ababa')::date, s.number, 'settlement', x.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, s.amount, 'settlement'
from public.branch_settlements s
cross join lateral (values (s.from_branch, true), (s.to_branch, false)) as x(branch_id, pays)
cross join lateral (values (s.method, 'Asset', case when x.pays then 'Credit' else 'Debit' end), ('Transfers between accounts', 'Transfers', case when x.pays then 'Debit' else 'Credit' end)) as l(head, class, side)
where s.status = 'Completed';
revoke all on public.ledger_lines from public, anon, authenticated;

/* ---------- internal helpers ---------- */
create or replace function public.my_branch()
returns uuid language sql stable security definer set search_path = public as $$ select branch_id from public.current_active_profile(); $$;

create or replace function public.branch_cash(p_branch uuid, p_until date)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(case side when 'Debit' then amount else -amount end), 0) from public.ledger_lines
  where branch_id = p_branch and head = 'Cash' and class = 'Asset' and created_at < (p_until + 1)::timestamp at time zone 'Africa/Addis_Ababa';
$$;

-- What the first branch owes the second. Money sent from an account of one branch to an account of another is owed by the sender's branch.
create or replace function public.branch_debts()
returns table(from_branch uuid, to_branch uuid, amount numeric) language sql stable security definer set search_path = public as $$
  with moves as (
    select d.branch_id as f, c.branch_id as t, d.amount as a from public.counted_transactions d
      join public.transactions c on c.idempotency_key = regexp_replace(d.idempotency_key, ':dr$', ':cr') and c.id <> d.id and c.tx_type = 'transfer'
      where d.tx_type = 'transfer' and d.status = 'Completed' and d.idempotency_key like '%:dr' and c.branch_id <> d.branch_id
    union all select r.branch_id, r.to_branch_id, r.amount from public.share_requests r where r.status = 'Completed' and r.kind = 'transfer' and not r.paid and r.to_branch_id <> r.branch_id
    union all select s.to_branch, s.from_branch, s.amount from public.branch_settlements s where s.status = 'Completed'
  ), net as (select least(f, t) as x, greatest(f, t) as y, sum(case when f < t then a else -a end) as v from moves group by 1, 2)
  select case when v > 0 then x else y end, case when v > 0 then y else x end, abs(v) from net where v <> 0;
$$;

create or replace function public.assert_cash_open(p_branch uuid)
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if exists (select 1 from public.period_closings where kind = 'day' and branch_id = p_branch and starts_on = public.business_today() and status in ('Pending', 'Completed')) then
    raise exception 'The cash desk of this branch is closed for today' using errcode = '42501';
  end if;
end; $$;
create or replace function public.enforce_cash_open()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if coalesce(new.payment_gateway, 'Cash') = 'Cash' and new.tx_type in ('deposit', 'withdrawal', 'reversal') and new.status <> 'Rejected' then
    perform pg_advisory_xact_lock_shared(hashtextextended('cash:' || new.branch_id, 0));  -- closing the day waits for entries being made
    perform public.assert_cash_open(new.branch_id);
  end if;
  return new;
end; $$;
drop trigger if exists trg_cash_open on public.transactions;
create trigger trg_cash_open before insert or update of status on public.transactions for each row execute function public.enforce_cash_open();

/* ---------- payments between branches ---------- */
create or replace function public.branch_claims()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(null); v_super boolean := public.is_super_admin(); v_pay boolean := public.has_permission('finance.transfer') and public.has_permission('branch.reports'); v_ok boolean := public.has_permission('branch.approve');
begin
  if not v_super and not public.has_permission('branch.reports') and not public.has_permission('audit.read_only') then raise exception 'Your access does not include payments between branches' using errcode = '42501'; end if;
  return jsonb_build_object('debts', coalesce((select jsonb_agg(jsonb_build_object('from', d.from_branch, 'to', d.to_branch, 'from_name', f.name, 'to_name', t.name, 'amount', d.amount, 'waiting', w.a,
      'can_pay', d.amount > w.a and (v_super or (v_pay and d.from_branch = b))) order by d.amount desc)
    from public.branch_debts() d join public.branches f on f.id = d.from_branch join public.branches t on t.id = d.to_branch
    cross join lateral (select coalesce(sum(amount), 0) as a from public.branch_settlements s where s.from_branch = d.from_branch and s.to_branch = d.to_branch and s.status = 'Pending') w
    where b is null or b in (d.from_branch, d.to_branch)), '[]'),
    'payments', coalesce((select jsonb_agg(q.j order by q.w desc, q.at desc) from (select s.status = 'Pending' as w, s.prepared_at as at, jsonb_build_object('id', s.id, 'number', s.number, 'from_name', f.name, 'to_name', t.name, 'amount', s.amount,
        'method', s.method, 'reference', s.reference, 'status', s.status, 'by', p.full_name, 'at', s.prepared_at, 'reviewer', c.full_name, 'note', s.review_note, 'own', s.prepared_by is not distinct from auth.uid(),
        'can_review', v_super or (v_ok and s.to_branch = b)) as j
      from public.branch_settlements s join public.branches f on f.id = s.from_branch join public.branches t on t.id = s.to_branch
      left join public.profiles p on p.id = s.prepared_by left join public.profiles c on c.id = s.reviewed_by
      where b is null or b in (s.from_branch, s.to_branch) order by (s.status = 'Pending') desc, s.prepared_at desc limit 200) q), '[]'));
end; $$;

create or replace function public.record_settlement(p_from uuid, p_to uuid, p_amount numeric, p_method text, p_reference text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_owed numeric; v_wait numeric; v_id uuid; v_no text;
begin
  if not (public.is_super_admin() or (public.has_permission('finance.transfer') and public.has_permission('branch.reports') and p_from = public.my_branch())) then
    raise exception 'The finance officer of the paying branch records this payment' using errcode = '42501';
  end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Enter the amount' using errcode = '22023'; end if;
  if p_method is null or p_method not in ('Cash', 'Bank Transfer') then raise exception 'Choose cash or bank transfer' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reference, ''))) not between 1 and 60 then raise exception 'Enter the receipt or bank reference' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('settle:' || least(p_from, p_to) || greatest(p_from, p_to), 0));
  select amount into v_owed from public.branch_debts() d where d.from_branch = p_from and d.to_branch = p_to;
  select coalesce(sum(amount), 0) into v_wait from public.branch_settlements where from_branch = p_from and to_branch = p_to and status = 'Pending';
  if round(p_amount, 2) > coalesce(v_owed, 0) - v_wait then raise exception 'This branch still has to pay ETB %', greatest(coalesce(v_owed, 0) - v_wait, 0) using errcode = '22023'; end if;
  if p_method = 'Cash' then
    perform public.assert_cash_open(p_from);
    if public.branch_cash(p_from, public.business_today()) < p_amount then raise exception 'The branch has only ETB % in cash', greatest(public.branch_cash(p_from, public.business_today()), 0) using errcode = '22023'; end if;
  end if;
  insert into public.branch_settlements(from_branch, to_branch, amount, method, reference, prepared_by) values (p_from, p_to, round(p_amount, 2), p_method, btrim(p_reference), auth.uid()) returning id, number into v_id, v_no;
  perform public.notify_users(public.staff_who_can('branch.approve', p_to), 'waiting_tx', 'Payment from another branch to confirm', (select name from public.branches where id = p_from) || ', ETB ' || to_char(p_amount, 'FM999,999,999,990.00') || ' (' || v_no || '). Open Transaction, Branch Claims.', v_id);
  return v_id;
end; $$;

create or replace function public.review_settlement(p_id uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare s public.branch_settlements%rowtype; v_owed numeric;
begin
  select * into s from public.branch_settlements where id = p_id for update;
  if not found or s.status <> 'Pending' then raise exception 'This payment is not waiting' using errcode = '22023'; end if;
  if coalesce(p_approve, false) or s.prepared_by is distinct from auth.uid() or not exists (select 1 from public.current_active_profile()) then
    if not (public.is_super_admin() or (public.has_permission('branch.approve') and s.to_branch = public.my_branch())) then raise exception 'The manager of the receiving branch confirms this payment' using errcode = '42501'; end if;
  end if;
  if not coalesce(p_approve, false) then
    if length(btrim(coalesce(p_note, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.branch_settlements set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = btrim(p_note) where id = s.id;
    perform public.notify_users(array[s.prepared_by], 'result', 'Payment between branches refused', s.number || ': ' || btrim(p_note), s.id);
    return;
  end if;
  if s.prepared_by = auth.uid() then raise exception 'You recorded this payment, so another person must confirm it' using errcode = '42501'; end if;
  perform public.assert_within_approval_limit('tx', s.amount);
  perform pg_advisory_xact_lock(hashtextextended('settle:' || least(s.from_branch, s.to_branch) || greatest(s.from_branch, s.to_branch), 0));
  select amount into v_owed from public.branch_debts() d where d.from_branch = s.from_branch and d.to_branch = s.to_branch;
  if s.amount > coalesce(v_owed, 0) then raise exception 'The paying branch owes only ETB % now', coalesce(v_owed, 0) using errcode = '22023'; end if;
  if s.method = 'Cash' then
    perform public.assert_cash_open(s.from_branch); perform public.assert_cash_open(s.to_branch);
    if public.branch_cash(s.from_branch, public.business_today()) < s.amount then raise exception 'The paying branch does not have this cash any more' using errcode = '22023'; end if;
  end if;
  update public.branch_settlements set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = nullif(btrim(coalesce(p_note, '')), '') where id = s.id;
  perform public.notify_users(array[s.prepared_by], 'result', 'Payment between branches confirmed', s.number || ', ETB ' || to_char(s.amount, 'FM999,999,999,990.00') || '.', s.id);
end; $$;

/* ---------- closing ---------- */
create or replace function public.closing_end(p_kind text, p_start date)
returns date language sql immutable set search_path = public as $$
  select case p_kind when 'day' then p_start + 1 when 'month' then (p_start + interval '1 month')::date else (p_start + interval '1 year')::date end;
$$;
-- The trial balance at the end of the period and what moved in it.
create or replace function public.closing_figures(p_kind text, p_start date, p_branch uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  with z as (select p_start::timestamp at time zone 'Africa/Addis_Ababa' as a, public.closing_end(p_kind, p_start)::timestamp at time zone 'Africa/Addis_Ababa' as e),
  q as (select head, class, sum(case side when 'Debit' then amount else -amount end) as net, coalesce(sum(amount) filter (where side = 'Debit' and created_at >= z.a), 0) as dr, coalesce(sum(amount) filter (where side = 'Credit' and created_at >= z.a), 0) as cr
    from public.ledger_lines cross join z where created_at < z.e and (p_branch is null or branch_id = p_branch) group by 1, 2)
  select jsonb_build_object('rows', coalesce(jsonb_agg(jsonb_build_array(head, class, dr, cr, greatest(net, 0), greatest(-net, 0)) order by class, head), '[]'),
    'debit', coalesce(sum(greatest(net, 0)), 0), 'credit', coalesce(sum(greatest(-net, 0)), 0),
    'income', coalesce(sum(cr - dr) filter (where class = 'Income'), 0), 'expense', coalesce(sum(dr - cr) filter (where class = 'Expense'), 0)) from q where net <> 0 or dr <> 0 or cr <> 0;
$$;

-- Internal: why this period cannot be closed yet, or null.
create or replace function public.closing_blocked(p_kind text, p_start date, p_branch uuid)
returns text language plpgsql stable security definer set search_path = public as $$
declare v_end date := public.closing_end(p_kind, p_start); z timestamptz := v_end::timestamp at time zone 'Africa/Addis_Ababa'; a timestamptz := p_start::timestamp at time zone 'Africa/Addis_Ababa'; n integer; v text;
begin
  if p_kind = 'day' and p_start > public.business_today() then return 'This day has not come yet'; end if;
  if p_kind = 'day' and p_start < public.business_today() - 7 then return 'A day can be closed up to 7 days later'; end if;
  if p_kind <> 'day' and v_end > public.business_today() then return 'This ' || p_kind || ' has not ended yet'; end if;
  select count(*) into n from public.transactions where status = 'Pending' and created_at < z and (p_branch is null or branch_id = p_branch);
  if n > 0 then return n || ' transaction' || case n when 1 then ' of this period still waits' else 's of this period still wait' end || ' for a second person'; end if;
  select count(*) into n from public.branch_settlements where status = 'Pending' and prepared_at < z and (p_branch is null or p_branch in (from_branch, to_branch));
  if n > 0 then return 'A payment between branches still waits for confirmation'; end if;
  if p_kind = 'month' and p_branch is null then
    select string_agg(b.name, ', ' order by b.name) into v from public.branches b where exists (select 1 from public.ledger_lines l where l.branch_id = b.id and l.created_at >= a and l.created_at < z)
      and not exists (select 1 from public.period_closings c where c.kind = 'month' and c.starts_on = p_start and c.branch_id = b.id and c.status = 'Completed');
    if v is not null then return 'These branches have not closed the month: ' || v; end if;
  elsif p_kind = 'year' then
    select string_agg(to_char(m, 'Mon'), ', ' order by m) into v from generate_series(p_start::timestamp, p_start + interval '11 months', interval '1 month') m
      where exists (select 1 from public.ledger_lines l where (p_branch is null or l.branch_id = p_branch) and l.created_at >= m at time zone 'Africa/Addis_Ababa' and l.created_at < (m + interval '1 month') at time zone 'Africa/Addis_Ababa')
        and not exists (select 1 from public.period_closings c where c.kind = 'month' and c.starts_on = m::date and c.branch_id is not distinct from p_branch and c.status = 'Completed');
    if v is not null then return 'These months are not closed: ' || v; end if;
  end if;
  return null;
end; $$;

create or replace function public.prepare_closing(p_kind text, p_start date, p_branch uuid, p_counted numeric default null, p_note text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_super boolean := public.is_super_admin(); v_why text; v_cash numeric; f jsonb; v_id uuid; v_year date;
begin
  if p_branch is null then
    if not v_super then raise exception 'Head office closes the period for all branches' using errcode = '42501'; end if;
    if p_kind = 'day' then raise exception 'Choose the branch' using errcode = '22023'; end if;
  elsif not (v_super or (public.has_permission('branch.reports') and p_branch = public.my_branch())) then
    raise exception 'The finance officer of the branch prepares the closing' using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('day', 'month', 'year') or p_start is null then raise exception 'Choose the period' using errcode = '22023'; end if;
  if p_kind = 'month' then p_start := date_trunc('month', p_start)::date;
  elsif p_kind = 'year' then
    v_year := make_date(extract(year from p_start)::integer, (select financial_year_month from public.org_settings where id), 1);
    p_start := case when v_year > p_start then (v_year - interval '1 year')::date else v_year end;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('close:' || coalesce(p_branch::text, 'all'), 0));
  if exists (select 1 from public.period_closings where kind = p_kind and starts_on = p_start and branch_id is not distinct from p_branch and status in ('Pending', 'Completed')) then
    raise exception 'This period is already closed or waits for approval' using errcode = '22023';
  end if;
  if p_kind = 'day' then perform pg_advisory_xact_lock(hashtextextended('cash:' || p_branch, 0)); end if;
  v_why := public.closing_blocked(p_kind, p_start, p_branch);
  if v_why is not null then raise exception '%', v_why using errcode = '22023'; end if;
  if p_kind = 'day' then
    if p_counted is null or p_counted < 0 then raise exception 'Enter the cash you counted' using errcode = '22023'; end if;
    v_cash := public.branch_cash(p_branch, p_start);
    if round(p_counted, 2) <> v_cash and length(btrim(coalesce(p_note, ''))) < 5 then
      raise exception 'The system has ETB % in cash and you counted ETB %. Count again, or write what explains the difference', to_char(v_cash, 'FM999,999,999,990.00'), to_char(p_counted, 'FM999,999,999,990.00') using errcode = '22023';
    end if;
  end if;
  f := public.closing_figures(p_kind, p_start, p_branch);
  if (f->>'debit')::numeric <> (f->>'credit')::numeric then raise exception 'Debits and credits are not equal, so the period cannot be closed' using errcode = '22023'; end if;
  insert into public.period_closings(kind, starts_on, branch_id, figures, counted, expected, note, prepared_by)
  values (p_kind, p_start, p_branch, f, round(p_counted, 2), v_cash, nullif(btrim(coalesce(p_note, '')), ''), auth.uid()) returning id into v_id;
  perform public.notify_users(case when p_branch is null then array(select id from public.profiles where role = 'super_admin' and account_status = 'active') else public.staff_who_can('branch.approve', p_branch) end,
    'waiting_tx', 'Closing to approve', initcap(p_kind) || ' ' || to_char(p_start, case p_kind when 'month' then 'Mon YYYY' else 'DD Mon YYYY' end) || ', ' || coalesce((select name from public.branches where id = p_branch), 'all branches') || '. Open Finance, Closing.', v_id);
  return v_id;
end; $$;

create or replace function public.review_closing(p_id uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare c public.period_closings%rowtype; v_why text;
begin
  select * into c from public.period_closings where id = p_id for update;
  if not found or c.status <> 'Pending' then raise exception 'This closing is not waiting for approval' using errcode = '22023'; end if;
  if coalesce(p_approve, false) or c.prepared_by is distinct from auth.uid() or not exists (select 1 from public.current_active_profile()) then
    if not (public.is_super_admin() or (c.branch_id is not null and public.has_permission('branch.approve') and c.branch_id = public.my_branch())) then
      raise exception '%', case when c.branch_id is null then 'A Super Admin approves this closing' else 'The branch manager approves this closing' end using errcode = '42501';
    end if;
  end if;
  if not coalesce(p_approve, false) then
    if length(btrim(coalesce(p_note, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.period_closings set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = btrim(p_note) where id = c.id;
    perform public.notify_users(array[c.prepared_by], 'result', 'Closing refused', btrim(p_note), c.id);
    return;
  end if;
  if c.prepared_by = auth.uid() then raise exception 'You prepared this closing, so another person must approve it' using errcode = '42501'; end if;
  v_why := public.closing_blocked(c.kind, c.starts_on, c.branch_id);
  if v_why is not null then raise exception '%', v_why using errcode = '22023'; end if;
  -- For a day the cash count is what matters; transfers may still have been made after it.
  if c.kind = 'day' and public.branch_cash(c.branch_id, c.starts_on) = c.expected then
    update public.period_closings set figures = public.closing_figures(c.kind, c.starts_on, c.branch_id) where id = c.id;
  elsif public.closing_figures(c.kind, c.starts_on, c.branch_id) <> c.figures then raise exception 'The figures changed after this closing was prepared. Refuse it and prepare it again' using errcode = '22023'; end if;
  update public.period_closings set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = nullif(btrim(coalesce(p_note, '')), '') where id = c.id;
  perform public.notify_users(array[c.prepared_by], 'result', 'Closing approved', initcap(c.kind) || ' ' || to_char(c.starts_on, 'DD Mon YYYY') || '.', c.id);
end; $$;

create or replace function public.reopen_closing(p_id uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare c public.period_closings%rowtype;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can open a closed period again' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_note, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  select * into c from public.period_closings where id = p_id for update;
  if not found or c.status <> 'Completed' then raise exception 'This period is not closed' using errcode = '22023'; end if;
  if c.kind = 'month' and exists (select 1 from public.period_closings x where x.status in ('Pending', 'Completed')
      and ((x.kind = 'month' and x.branch_id is null and c.branch_id is not null and x.starts_on = c.starts_on)
        or (x.kind = 'year' and x.branch_id is not distinct from c.branch_id and x.starts_on <= c.starts_on and c.starts_on < x.starts_on + interval '1 year'))) then
    raise exception 'Open the later closing first: the month of all branches, or the year' using errcode = '22023';
  end if;
  update public.period_closings set status = 'Reopened', reviewed_by = auth.uid(), reviewed_at = now(), review_note = btrim(p_note) where id = c.id;
end; $$;

create or replace function public.set_financial_year(p_month integer)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change this' using errcode = '42501'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month' using errcode = '22023'; end if;
  if exists (select 1 from public.period_closings where kind = 'year' and status in ('Pending', 'Completed')) then raise exception 'A year is already closed or waits for approval. Open it again first' using errcode = '22023'; end if;
  update public.org_settings set financial_year_month = p_month, updated_by = auth.uid(), updated_at = now() where id;
end; $$;

create or replace function public.closing_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(null); v_super boolean := public.is_super_admin();
begin
  if not v_super and not public.has_permission('branch.reports') and not public.has_permission('audit.read_only') then raise exception 'Your access does not include closing' using errcode = '42501'; end if;
  if not public.balances_visible() then raise exception 'Balances are hidden for your access' using errcode = '42501'; end if;
  return jsonb_build_object('today', public.business_today(), 'year_month', (select financial_year_month from public.org_settings where id), 'branch', b, 'rows', coalesce((select jsonb_agg(q.j order by q.w desc, q.at desc) from (
    select c.status = 'Pending' as w, c.prepared_at as at, jsonb_build_object('id', c.id, 'kind', c.kind, 'starts', c.starts_on, 'branch', coalesce(br.name, 'All branches'), 'status', c.status, 'figures', c.figures,
      'counted', c.counted, 'expected', c.expected, 'note', c.note, 'by', p.full_name, 'at', c.prepared_at, 'reviewer', r.full_name, 'reviewed_at', c.reviewed_at, 'review_note', c.review_note,
      'own', c.prepared_by is not distinct from auth.uid(), 'can_review', v_super or (c.branch_id is not null and public.has_permission('branch.approve')), 'can_reopen', v_super) as j
    from public.period_closings c left join public.branches br on br.id = c.branch_id left join public.profiles p on p.id = c.prepared_by left join public.profiles r on r.id = c.reviewed_by
    where b is null or c.branch_id = b order by (c.status = 'Pending') desc, c.prepared_at desc limit 200) q), '[]'));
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
      from public.ledger_lines l left join public.members m on m.id = l.member_id join public.branches br on br.id = l.branch_id
      where l.created_at >= a and l.created_at < z and (b is null or l.branch_id = b) order by l.created_at desc, l.tx_ref limit v_max + 1) q;
  elsif p_id = 'cash_channel' then
    c := '[["Channel","text"],["Before (ETB)","money"],["Money in (ETB)","money"],["Money out (ETB)","money"],["Now (ETB)","money"]]';
    with q as (select head, coalesce(sum(case side when 'Debit' then amount else -amount end) filter (where created_at < a), 0) as o,
        coalesce(sum(amount) filter (where created_at >= a and side = 'Debit'), 0) as i, coalesce(sum(amount) filter (where created_at >= a and side = 'Credit'), 0) as w
      from public.ledger_lines where kind in ('deposit', 'withdrawal', 'settlement') and class = 'Asset' and created_at < z and (b is null or branch_id = b) group by 1)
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
  elsif p_id in ('tx_deposit', 'tx_withdrawal', 'tx_transfer', 'tx_loan_disbursement', 'tx_loan_repayment', 'tx_share_purchase', 'tx_share_refund', 'tx_fee', 'tx_loan_interest', 'tx_savings_interest', 'tx_dividend', 'tx_reversal', 'tx_not_posted', 'large_cash') then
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
      from public.shares s join public.members m on m.id = s.member_id where s.status = 'Verified' and (b is null or s.branch_id = b) group by m.id having sum(s.shares_count) <> 0)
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

revoke all on function public.my_branch(), public.branch_cash(uuid, date), public.branch_debts(), public.assert_cash_open(uuid), public.enforce_cash_open(), public.closing_end(text, date),
  public.closing_figures(text, date, uuid), public.closing_blocked(text, date, uuid) from public, anon, authenticated;
revoke all on function public.branch_claims(), public.record_settlement(uuid, uuid, numeric, text, text), public.review_settlement(uuid, boolean, text), public.prepare_closing(text, date, uuid, numeric, text),
  public.review_closing(uuid, boolean, text), public.reopen_closing(uuid, text), public.set_financial_year(integer), public.closing_list() from public, anon;
grant execute on function public.branch_claims(), public.record_settlement(uuid, uuid, numeric, text, text), public.review_settlement(uuid, boolean, text), public.prepare_closing(text, date, uuid, numeric, text),
  public.review_closing(uuid, boolean, text), public.reopen_closing(uuid, text), public.set_financial_year(integer), public.closing_list() to authenticated;
