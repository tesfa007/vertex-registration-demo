-- Late loans by age, and the money Vertex sets aside for loans that may not be paid back.
-- Every open loan belongs to a group by the days it is late. Each group has a percent. Finance prepares the difference to what is already set aside,
-- the General Manager of the branch approves it, and only then it is a cost in the ledger, so the profit is not too high. No member account changes.
-- Idempotent: safe to re-run.

-- classes: name, from how many days late, percent to set aside. month: a branch cannot close a month before this is done.
alter table public.org_settings add column if not exists loan_provision jsonb not null
  default '{"on": true, "month": true, "classes": [["Normal", 0, 1], ["Watch", 30, 3], ["Substandard", 90, 20], ["Doubtful", 180, 50], ["Loss", 365, 100]]}';

do $$ begin
  -- Only the first time, so a right that was taken away stays away.
  if not exists (select 1 from public.permission_catalog where permission = 'finance.provision') then
    insert into public.permission_catalog (permission, module, label, sort) values ('finance.provision', 'Payments', 'Prepare the money set aside for bad loans', 27);
    insert into public.role_permissions (role, permission) values ('finance_officer', 'finance.provision') on conflict do nothing;
    insert into public.user_group_permissions (group_id, permission) select group_id, 'finance.provision' from public.user_group_permissions where permission = 'finance.post_interest' on conflict do nothing;
  end if;
end $$;

create table if not exists public.loan_provisions (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'BLN-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  branch_id uuid not null references public.branches(id) on delete restrict,
  as_of date not null,
  owed numeric(14,2) not null,
  needed numeric(14,2) not null check (needed >= 0),
  before numeric(14,2) not null,
  amount numeric(14,2) not null check (amount <> 0),
  classes jsonb not null,
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  prepared_by uuid references public.profiles(id) on delete set null,
  prepared_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text
);
create unique index if not exists loan_provisions_waiting on public.loan_provisions(branch_id) where status = 'Pending';
create index if not exists loan_provisions_branch on public.loan_provisions(branch_id, as_of);
alter table public.loan_provisions enable row level security;
revoke all on public.loan_provisions from public, anon, authenticated;
grant all on public.loan_provisions to service_role;
drop trigger if exists trg_audit on public.loan_provisions;
create trigger trg_audit after insert or update on public.loan_provisions for each row execute function public.write_audit_log('Money for bad loans');

/* ---------- the ledger ---------- */
create or replace view public.ledger_lines as
select t.id as tx_id, t.created_at, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, t.tx_ref, t.tx_type,
  t.branch_id, t.member_id, t.account_id, l.head, l.class, l.side, t.amount, k.kind
from public.transactions t
join public.accounts a on a.id = t.account_id
left join public.transactions o on o.id = t.reverses
cross join lateral (select case when coalesce(o.tx_ref, t.tx_ref) like 'LNW-%' then 'recovery' else coalesce(o.tx_type, t.tx_type) end as kind,
  t.tx_type in ('deposit', 'loan_disbursement', 'savings_interest', 'dividend', 'share_refund') or (t.tx_type in ('transfer', 'reversal') and t.balance_after > t.balance_before) as money_in) k
cross join lateral (values
  (case k.kind when 'deposit' then coalesce(t.payment_gateway, 'Cash') when 'withdrawal' then coalesce(t.payment_gateway, 'Cash')
     when 'transfer' then 'Transfers between accounts' when 'share_purchase' then 'Share capital' when 'share_refund' then 'Share capital' when 'fee' then 'Fee income'
     when 'loan_interest' then 'Loan interest income' when 'savings_interest' then 'Interest paid on savings' when 'dividend' then 'Dividends paid' when 'recovery' then 'Written-off loans recovered' else 'Loans to members' end,
   case k.kind when 'share_purchase' then 'Capital' when 'share_refund' then 'Capital' when 'dividend' then 'Capital' when 'fee' then 'Income' when 'loan_interest' then 'Income' when 'recovery' then 'Income'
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
where s.status = 'Completed'
union all
-- A loan that cannot be collected: what is still owed of the loan itself becomes a loss.
select w.id, w.reviewed_at, (w.reviewed_at at time zone 'Africa/Addis_Ababa')::date, w.number, 'write_off', w.branch_id, w.member_id, w.account_id, l.head, l.class, l.side, w.amount, 'write_off'
from public.loan_write_offs w cross join lateral (values ('Loan losses', 'Expense', 'Debit'), ('Loans to members', 'Asset', 'Credit')) as l(head, class, side)
where w.status = 'Completed' and w.amount > 0
union all
-- Running costs, on the day they were paid. A cancelled cost gets the opposite entry on the day it was cancelled.
select c.id, x.at, (x.at at time zone 'Africa/Addis_Ababa')::date, c.number, 'cost', c.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, c.amount, 'cost'
from public.branch_costs c
cross join lateral (values (case when c.paid_on = (c.reviewed_at at time zone 'Africa/Addis_Ababa')::date then c.reviewed_at else (c.paid_on + time '12:00') at time zone 'Africa/Addis_Ababa' end, true), (c.cancelled_at, false)) as x(at, pays)
cross join lateral (values (c.type_name, 'Expense', case when x.pays then 'Debit' else 'Credit' end), (c.method, 'Asset', case when x.pays then 'Credit' else 'Debit' end)) as l(head, class, side)
where c.status in ('Completed', 'Cancelled') and x.at is not null
union all
-- The part of the profit of a finished year that is kept as legal reserve.
select y.id, y.reviewed_at, (y.reviewed_at at time zone 'Africa/Addis_Ababa')::date, y.number, 'reserve', y.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, y.amount, 'reserve'
from public.year_reserves y cross join lateral (values ('Profit set aside', 'Capital', 'Debit'), ('Legal reserve', 'Capital', 'Credit')) as l(head, class, side)
where y.status = 'Completed'
union all
-- Money set aside for loans that may not be paid back. A smaller need gives a part back, with the opposite entry.
select p.id, x.at, (x.at at time zone 'Africa/Addis_Ababa')::date, p.number, 'provision', p.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, abs(p.amount)::numeric(14,2), 'provision'
from public.loan_provisions p
cross join lateral (select case when p.as_of = (p.reviewed_at at time zone 'Africa/Addis_Ababa')::date then p.reviewed_at else (p.as_of + time '12:00') at time zone 'Africa/Addis_Ababa' end as at) x
cross join lateral (values ('Cost of bad loans', 'Expense', case when p.amount > 0 then 'Debit' else 'Credit' end), ('Set aside for bad loans', 'Asset', case when p.amount > 0 then 'Credit' else 'Debit' end)) as l(head, class, side)
where p.status = 'Completed';

/* ---------- how late every loan was on a day ---------- */
-- The same rule as loan_late, for any day. The loan holds what was open on that day.
create or replace function public.loan_days_late(l public.loans, p_day date) returns integer language plpgsql stable security definer set search_path = public as $$
declare v_due integer; v_first integer;
begin
  if l.disbursed_on is null then return 0; end if;
  select max(n) into v_due from generate_series(1, l.term_months) n where (l.disbursed_on + make_interval(months => n))::date < p_day;
  if v_due is null or public.loan_missed(l, v_due) = 0 then return 0; end if;
  select min(n) into v_first from generate_series(1, v_due) n where public.loan_missed(l, n) > 0;
  return p_day - (l.disbursed_on + make_interval(months => v_first))::date;
end $$;

-- The open loans at the end of a day. For an earlier day, what was paid since then is added again and later payouts are left out.
create or replace function public.loans_on(p_day date, p_branches uuid[]) returns table(loan_id uuid, branch_id uuid, owed numeric, days integer) language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype; v_past boolean := p_day < public.business_today(); z timestamptz := (p_day + 1)::timestamp at time zone 'Africa/Addis_Ababa'; v_later numeric;
begin
  for l in select x.* from public.loans x where x.branch_id = any(p_branches) and (x.status = 'Active' or (v_past and x.status in ('Closed', 'Written off')))
      and (x.written_off_on is null or x.written_off_on > p_day) and coalesce(x.disbursed_on, (x.created_at at time zone 'Africa/Addis_Ababa')::date) <= p_day loop
    v_later := 0;
    if v_past then
      l.outstanding_balance := l.outstanding_balance + coalesce((select sum(case when t.tx_type = 'reversal' then -t.amount else t.amount end) from public.transactions t left join public.transactions o on o.id = t.reverses
        where t.account_id = l.account_id and t.status = 'Completed' and t.created_at >= z and coalesce(o.tx_type, t.tx_type) = 'loan_repayment' and public.repaid_loan(case when o.id is null then t else o end) = l.id), 0);
      select coalesce(sum(p.amount), 0) into v_later from public.loan_payouts p where p.loan_id = l.id and p.paid_on > p_day;
    end if;
    continue when l.outstanding_balance - v_later <= 0;
    loan_id := l.id; branch_id := l.branch_id; owed := l.outstanding_balance - v_later; days := public.loan_days_late(l, p_day);
    return next;
  end loop;
end $$;

create or replace function public.late_group(p_days integer) returns table(pos integer, name text, from_day integer, percent numeric) language sql stable security definer set search_path = public as $$
  select g.i::integer, g.v->>0, (g.v->>1)::integer, (g.v->>2)::numeric from public.org_settings o, jsonb_array_elements(o.loan_provision->'classes') with ordinality g(v, i)
  where o.id and (g.v->>1)::integer <= p_days order by (g.v->>1)::integer desc limit 1;
$$;

-- What is needed for a branch on a day: loans, owed, needed, and the same per group.
create or replace function public.provision_need(p_branch uuid, p_day date, out loans integer, out owed numeric, out needed numeric, out classes jsonb) language sql stable security definer set search_path = public as $$
  select coalesce(sum(q.n), 0)::integer, coalesce(sum(q.o), 0), coalesce(sum(q.need), 0), coalesce(jsonb_agg(jsonb_build_object('pos', q.pos, 'name', q.name, 'percent', q.percent, 'loans', q.n, 'owed', q.o, 'needed', q.need) order by q.pos), '[]')
  from (select g.pos, g.name, g.percent, count(*) as n, sum(x.owed) as o, sum(round(x.owed * g.percent / 100, 2)) as need from public.loans_on(p_day, array[p_branch]) x cross join lateral public.late_group(x.days) g group by 1, 2, 3) q;
$$;
create or replace function public.provision_booked(p_branch uuid) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(amount), 0) from public.loan_provisions where branch_id = p_branch and status = 'Completed';
$$;
-- True when money for this day can still be set aside and is not. A period that is already closed is never missing.
create or replace function public.provision_missing(p_branch uuid, p_day date) returns boolean language plpgsql stable security definer set search_path = public as $$
begin
  if not (select (loan_provision->>'on')::boolean from public.org_settings where id) or exists (select 1 from public.loan_provisions where branch_id = p_branch and status = 'Completed' and as_of >= p_day)
    or public.cost_day_blocked(p_branch, '', p_day) is not null then return false; end if;
  return (select n.needed from public.provision_need(p_branch, p_day) n) <> public.provision_booked(p_branch);
end $$;

/* ---------- who may do what ---------- */
create or replace function public.may_review_provision(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or p_branch = any(public.my_gm_branches());
$$;
-- Finance that prepares interest and dividends works for all branches, everybody else for the own branch.
create or replace function public.bad_loan_branches() returns uuid[] language plpgsql stable security definer set search_path = public as $$
declare v uuid[];
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  if public.can_prepare_postings() then return array(select id from public.branches); end if;
  v := public.my_gm_branches();
  if public.my_branch() is not null and (public.has_permission('finance.provision') or public.has_permission('branch.reports') or public.has_permission('audit.read_only') or public.has_permission('loans.write_off') or public.can_ask_write_off(public.my_branch())) then v := v || public.my_branch(); end if;
  if cardinality(v) = 0 then raise exception 'Your access does not include late loans' using errcode = '42501'; end if;
  return array(select distinct unnest(v));
end $$;

/* ---------- the page ---------- */
create or replace function public.loan_aging(p_branch uuid default null, p_day date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_all uuid[] := public.bad_loan_branches(); v_in uuid[]; v_day date := coalesce(p_day, public.business_today()); r jsonb := (select loan_provision from public.org_settings where id); v_make boolean := public.is_super_admin() or public.has_permission('finance.provision'); j jsonb;
begin
  if p_branch is not null and not p_branch = any(v_all) then raise exception 'You can only see your own branch' using errcode = '42501'; end if;
  if v_day > public.business_today() then raise exception 'This day has not come yet' using errcode = '22023'; end if;
  v_in := case when p_branch is null then v_all else array[p_branch] end;
  with x as materialized (select o.*, g.pos, g.name as grp, g.percent from public.loans_on(v_day, v_in) o cross join lateral public.late_group(o.days) g),
  g as (select branch_id, pos, count(*) as n, sum(owed) as o, sum(round(owed * percent / 100, 2)) as need from x group by 1, 2)
  select jsonb_build_object(
    'owed', (select coalesce(sum(owed), 0) from x), 'loans', (select count(*) from x), 'late', (select count(*) from x where days > 0),
    'over30', (select coalesce(sum(owed), 0) from x where days >= 30), 'over90', (select coalesce(sum(owed), 0) from x where days >= 90), 'needed', (select coalesce(sum(need), 0) from g),
    'classes', (select jsonb_agg(jsonb_build_object('pos', c.i, 'name', c.v->>0, 'from', (c.v->>1)::integer, 'percent', (c.v->>2)::numeric, 'loans', coalesce(s.n, 0), 'owed', coalesce(s.o, 0), 'needed', coalesce(s.need, 0)) order by c.i)
      from jsonb_array_elements(r->'classes') with ordinality c(v, i) left join (select pos, sum(n) as n, sum(o) as o, sum(need) as need from g group by 1) s on s.pos = c.i),
    'branches', (select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'loans', coalesce(s.n, 0), 'owed', coalesce(s.o, 0), 'over30', coalesce(s.late, 0), 'needed', coalesce(s.need, 0), 'booked', public.provision_booked(b.id),
        'last', (select max(p.as_of) from public.loan_provisions p where p.branch_id = b.id and p.status = 'Completed'), 'waits', exists (select 1 from public.loan_provisions p where p.branch_id = b.id and p.status = 'Pending')) order by b.name)
      from public.branches b left join lateral (select sum(n) as n, sum(o) as o, sum(need) as need, (select sum(x.owed) from x where x.branch_id = b.id and x.days >= 30) as late from g where g.branch_id = b.id) s on true
      where b.id = any(v_in) and (s.n is not null or b.is_active or public.provision_booked(b.id) <> 0)),
    'list', coalesce((select jsonb_agg(jsonb_build_object('pos', q.pos, 'days', q.days, 'owed', q.owed, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'member', m.full_name, 'phone', m.phone, 'branch', b.name) order by q.days desc, q.owed desc)
      from (select * from x where days > 0 order by days desc, owed desc limit 500) q join public.loans l on l.id = q.loan_id join public.members m on m.id = l.member_id join public.branches b on b.id = l.branch_id), '[]')) into j;
  return j || jsonb_build_object('day', v_day, 'today', public.business_today(), 'on', (r->>'on')::boolean, 'can_prepare', v_make and (r->>'on')::boolean,
    'choose', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name), '[]') from public.branches where id = any(v_all)),
    'entries', coalesce((select jsonb_agg(e.j order by e.w desc, e.at desc) from (select p.status = 'Pending' as w, p.prepared_at as at, jsonb_build_object('id', p.id, 'number', p.number, 'branch', b.name, 'day', p.as_of, 'owed', p.owed, 'needed', p.needed, 'before', p.before, 'amount', p.amount, 'classes', p.classes, 'status', p.status,
        'by', a.full_name, 'at', p.prepared_at, 'reviewer', v.full_name, 'reviewed_at', p.reviewed_at, 'note', p.review_note, 'mine', coalesce(p.prepared_by = auth.uid(), false), 'can', public.may_review_provision(p.branch_id), 'blocked', coalesce(p.prepared_by = public.second_person(), false)) as j
      from public.loan_provisions p join public.branches b on b.id = p.branch_id left join public.profiles a on a.id = p.prepared_by left join public.profiles v on v.id = p.reviewed_by
      where p.branch_id = any(v_in) order by (p.status = 'Pending') desc, p.prepared_at desc limit 200) e), '[]'));
end $$;

/* ---------- setting aside ---------- */
-- Without a branch: every branch of this person where something changed.
create or replace function public.prepare_provision(p_branch uuid, p_day date) returns jsonb language plpgsql security definer set search_path = public as $$
declare v_all uuid[] := public.bad_loan_branches(); b record; n record; v_before numeric; v_last date; v_why text; v_made integer := 0; v_left jsonb := '[]'; v_id uuid; v_no text; v_gm uuid;
begin
  if not (public.is_super_admin() or public.has_permission('finance.provision')) or not coalesce(p_branch = any(v_all), true) then raise exception 'Your access does not include setting money aside for bad loans' using errcode = '42501'; end if;
  if not (select (loan_provision->>'on')::boolean from public.org_settings where id) then raise exception 'Setting money aside for bad loans is switched off in Admin, Transactions' using errcode = '22023'; end if;
  if p_day is null or p_day > public.business_today() then raise exception 'Choose the day' using errcode = '22023'; end if;
  if p_day <> public.business_today() and p_day <> (date_trunc('month', p_day) + interval '1 month')::date - 1 then raise exception 'Choose today or the last day of a month' using errcode = '22023'; end if;
  if p_day < public.business_today() - 366 then raise exception 'This day is too long ago' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtext('vertex.dividend')); perform pg_advisory_xact_lock(hashtext('vertex.provision'));
  for b in select id, name from public.branches where id = any(case when p_branch is null then v_all else array[p_branch] end) order by name loop
    select max(as_of) into v_last from public.loan_provisions where branch_id = b.id and status = 'Completed';
    select * into n from public.provision_need(b.id, p_day); v_before := public.provision_booked(b.id);
    v_why := case when exists (select 1 from public.loan_provisions where branch_id = b.id and status = 'Pending') then 'An amount of this branch already waits for approval'
      when v_last > p_day then 'Money is already set aside up to ' || to_char(v_last, 'DD Mon YYYY') || '. Choose that day or a later one'
      when n.needed = v_before then 'Nothing changed. The right amount is already set aside'
      else public.cost_day_blocked(b.id, '', p_day) end;
    if v_why is not null then
      if p_branch is not null then raise exception '%', v_why using errcode = '22023'; end if;
      if n.needed <> v_before then v_left := v_left || jsonb_build_array(b.name || ': ' || v_why); end if;
      continue;
    end if;
    insert into public.loan_provisions(branch_id, as_of, owed, needed, before, amount, classes, prepared_by) values (b.id, p_day, n.owed, n.needed, v_before, n.needed - v_before, n.classes, auth.uid()) returning id, number into v_id, v_no;
    v_gm := public.general_manager_of(b.id); v_made := v_made + 1;
    perform public.notify_users(case when v_gm is null then array(select id from public.profiles where role = 'super_admin' and account_status = 'active') else array[v_gm] end, 'waiting_cost', 'Money for bad loans to approve',
      b.name || ', ' || to_char(p_day, 'DD Mon YYYY') || ': ' || case when n.needed > v_before then 'set aside ' else 'give back ' end || public.cost_money(abs(n.needed - v_before)) || ' (' || v_no || '). Open Finance, Bad Loans.', v_id);
  end loop;
  return jsonb_build_object('made', v_made, 'left', v_left);
end $$;

create or replace function public.review_provision(p_id uuid, p_yes boolean, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare p public.loan_provisions%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_yes boolean := coalesce(p_yes, false);
begin
  perform public.bad_loan_branches();
  perform pg_advisory_xact_lock(hashtext('vertex.dividend')); perform pg_advisory_xact_lock(hashtext('vertex.provision'));
  select * into p from public.loan_provisions where id = p_id for update;
  if p.id is null or not (public.may_review_provision(p.branch_id) or (not v_yes and p.prepared_by = auth.uid())) then raise exception 'The General Manager of the branch decides this' using errcode = '42501'; end if;
  if p.status <> 'Pending' then raise exception 'This amount is not waiting for approval' using errcode = '22023'; end if;
  if v_yes and p.prepared_by = public.second_person() then raise exception 'You prepared this amount, so another person must approve it' using errcode = '42501'; end if;
  if not v_yes and (v_note is null or length(v_note) not between 5 and 300) then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  update public.loan_provisions set status = case when v_yes then 'Completed' else 'Rejected' end, reviewed_by = auth.uid(), reviewed_at = now(), review_note = left(v_note, 300) where id = p.id;
  perform public.notify_users(array[p.prepared_by], 'result', case when v_yes then 'Money for bad loans approved' else 'Money for bad loans refused' end, p.number || ', ' || public.cost_money(abs(p.amount)) || coalesce('. ' || v_note, '') || '.', p.id);
end $$;

create or replace function public.save_provision_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare x jsonb; v_day integer := -1; v_pct numeric := 0;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if jsonb_typeof(p->'classes') is distinct from 'array' or jsonb_array_length(p->'classes') not between 2 and 8 then raise exception 'Use 2 to 8 groups' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p->'classes') loop
    if length(btrim(coalesce(x->>0, ''))) not between 2 and 30 then raise exception 'Every group needs a name of 2 to 30 letters' using errcode = '22023'; end if;
    if coalesce(x->>1, '') !~ '^[0-9]{1,4}$' or coalesce(x->>2, '') !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$' or (x->>2)::numeric > 100 then raise exception 'Enter whole days, and a percent from 0 to 100' using errcode = '22023'; end if;
    if v_day = -1 and (x->>1)::integer <> 0 then raise exception 'The first group starts at 0 days' using errcode = '22023'; end if;
    if (x->>1)::integer <= v_day then raise exception 'Every group must start later than the one before' using errcode = '22023'; end if;
    if (x->>2)::numeric < v_pct then raise exception 'The percent cannot be lower than in the group before' using errcode = '22023'; end if;
    v_day := (x->>1)::integer; v_pct := (x->>2)::numeric;
  end loop;
  update public.org_settings set loan_provision = jsonb_build_object('on', coalesce((p->>'on')::boolean, true), 'month', coalesce((p->>'month')::boolean, true),
    'classes', (select jsonb_agg(jsonb_build_array(btrim(c->>0), (c->>1)::integer, (c->>2)::numeric) order by i) from jsonb_array_elements(p->'classes') with ordinality q(c, i))), updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- existing functions, with the money for bad loans ---------- */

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
  select count(*) into n from public.branch_costs where status = 'Pending' and paid_on < v_end and (p_branch is null or branch_id = p_branch);
  if n > 0 then return n || ' running cost' || case n when 1 then ' of this period still waits' else 's of this period still wait' end || ' for approval'; end if;
  if exists (select 1 from public.loan_provisions where status = 'Pending' and as_of < v_end and (p_branch is null or branch_id = p_branch)) then return 'Money for bad loans still waits for approval, under Finance, Bad Loans'; end if;
  if p_kind = 'month' and p_branch is not null and (select (loan_provision->>'month')::boolean from public.org_settings where id) and public.provision_missing(p_branch, v_end - 1) then
    return 'The money for bad loans up to ' || to_char(v_end - 1, 'DD Mon YYYY') || ' is not set aside yet. Finance does it under Bad Loans';
  end if;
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

create or replace function public.prepare_reserve(p_day date) returns uuid language plpgsql security definer set search_path = public as $$
declare y record; v_id uuid; v_n integer; v_no text;
begin
  if not public.can_prepare_postings() then raise exception 'Your access does not include the legal reserve' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtext('vertex.dividend'));
  select * into y from public.profit_years() q where p_day >= q.starts and p_day < q.ends;
  if not found then raise exception 'Choose the year' using errcode = '22023'; end if;
  if y.ends > public.business_today() then raise exception 'This year has not ended yet' using errcode = '22023'; end if;
  if y.reserve_id is not null then raise exception 'The reserve of this year is already prepared or set aside' using errcode = '22023'; end if;
  if y.reserve <= 0 then raise exception '%', case when y.income <= y.costs then 'This year has no profit, so nothing is set aside' else 'Nothing has to be set aside for this year' end using errcode = '22023'; end if;
  select count(*) into v_n from public.branch_costs where status = 'Pending' and paid_on >= y.starts and paid_on < y.ends;
  if v_n > 0 then raise exception 'Costs of this year still wait for approval: %. Decide them first', v_n using errcode = '22023'; end if;
  select count(*) into v_n from public.loan_provisions where status = 'Pending' and as_of >= y.starts and as_of < y.ends;
  if v_n > 0 then raise exception 'Money for bad loans of this year still waits for approval. Decide it first, under Finance, Bad Loans' using errcode = '22023'; end if;
  select string_agg(b.name, ', ' order by b.name) into v_no from public.branches b where public.provision_missing(b.id, y.ends - 1);
  if v_no is not null then raise exception 'First set the money for bad loans aside up to %, under Finance, Bad Loans: %', to_char(y.ends - 1, 'DD Mon YYYY'), v_no using errcode = '22023'; end if;
  insert into public.year_reserves(starts_on, ends_on, branch_id, profit, amount, prepared_by)
  values (y.starts, y.ends, (select id from public.branches order by (office_type = 'Head Office') desc nulls last, created_at, id limit 1), y.income - y.costs, y.reserve, auth.uid()) returning id, number into v_id, v_no;
  perform public.notify_users(array(select id from public.profiles where role = 'super_admin' and account_status = 'active'), 'waiting_cost', 'Legal reserve to approve', public.dividend_label(y.starts, y.ends) || ', ' || public.cost_money(y.reserve) || ' (' || v_no || '). Open Finance, Profit Loss.', v_id);
  return v_id;
end $$;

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
      from public.ledger_lines where kind in ('deposit', 'withdrawal', 'settlement', 'cost') and class = 'Asset' and created_at < z and (b is null or branch_id = b) group by 1)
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
  elsif p_id = 'profit' then
    c := '[["Group","text"],["Account","text"],["Amount (ETB)","money"]]';
    with q as (select class, head, sum(case when (side = 'Credit') = (class = 'Income') then amount else -amount end) as amt from public.ledger_lines
      where class in ('Income', 'Expense') and created_at >= a and created_at < z and (b is null or branch_id = b) group by 1, 2),
    s as (select coalesce(sum(amt) filter (where class = 'Income'), 0) as i, coalesce(sum(amt) filter (where class = 'Expense'), 0) as e from q),
    l as (select 1 as o, 'Income' as g, head, amt from q where class = 'Income' and amt <> 0 union all select 2, 'Income', 'All income', i from s where i <> 0
      union all select 3, 'Costs', head, amt from q where class = 'Expense' and amt <> 0 union all select 4, 'Costs', 'All costs', e from s where e <> 0)
    select (select jsonb_agg(jsonb_build_array(g, head, amt) order by o, amt desc, head) from l), (select jsonb_build_array(case when i < e then 'Loss' else 'Profit' end, '', abs(i - e)) from s) into r, tot;
  elsif p_id = 'costs' then
    c := '[["Paid on","date"],["Number","text"],["Kind of cost","text"],["Paid to","text"],["Branch","text"],["Paid with","text"],["Receipt","text"],["Status","text"],["Amount (ETB)","money"]]';
    with q as (select x.paid_on, x.number, x.type_name, x.payee, br.name, x.method, x.reference, x.status, x.amount from public.branch_costs x join public.branches br on br.id = x.branch_id
      where x.status in ('Completed', 'Cancelled') and x.paid_on between v_from and v_to and (b is null or x.branch_id = b))
    select (select jsonb_agg(jsonb_build_array(paid_on, number, type_name, payee, name, method, reference, case status when 'Completed' then 'Approved' else status end, amount) order by paid_on desc, number) from (select * from q order by paid_on desc, number limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', '', '', coalesce(sum(amount) filter (where status = 'Completed'), 0)) from q) into r, tot;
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
    with q as (select br.name, (select count(*) from public.members m where m.branch_id = br.id and m.left_at is null) as m, (select count(*) from public.members m where m.branch_id = br.id and m.left_at is null and m.kyc_status = 'verified') as v,
        x.n, x.s, (select coalesce(sum(total_amount), 0) from public.shares s where s.branch_id = br.id and s.status = 'Verified') as sh,
        (select coalesce(sum(outstanding_balance), 0) from public.loans l where l.branch_id = br.id and l.status = 'Active') as l
      from public.branches br cross join lateral (select count(*) as n, coalesce(sum(balance), 0) as s from public.accounts y where y.branch_id = br.id) x where b is null or br.id = b)
    select jsonb_agg(jsonb_build_array(name, m, v, n, s, sh, l) order by name), jsonb_build_array('Total', sum(m), sum(v), sum(n), sum(s), sum(sh), sum(l)) into r, tot from q;
  elsif p_id in ('loan_status', 'loan_product', 'loan_gender') then
    c := jsonb_build_array(jsonb_build_array(case p_id when 'loan_status' then 'Status' when 'loan_product' then 'Product' else 'Gender' end, 'text'),
      '["Loans","num"]'::jsonb, '["Requested (ETB)","money"]'::jsonb, '["Paid out (ETB)","money"]'::jsonb, '["Outstanding (ETB)","money"]'::jsonb);
    with q as (select case p_id when 'loan_status' then l.status when 'loan_product' then l.product_type else coalesce(m.gender, case when m.kind = 'individual' then 'Not recorded' else 'Institution' end) end as k, count(*) as n, sum(l.principal) as p,
        coalesce(sum(l.paid_out) filter (where l.status in ('Active', 'Closed', 'Written off')), 0) as d, coalesce(sum(l.outstanding_balance) filter (where l.status = 'Active'), 0) as o
      from public.loans l join public.members m on m.id = l.member_id where l.created_at < z and (b is null or l.branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(k, n, p, d, o) order by k), jsonb_build_array('Total', sum(n), sum(p), sum(d), sum(o)) into r, tot from q;
  elsif p_id in ('loans_active', 'loans_closed', 'loans_past_term') then
    c := '[["Loan","text"],["Member","text"],["Product","text"],["Applied","date"],["Term (months)","num"],["End of term","date"],["Amount (ETB)","money"],["Repaid (ETB)","money"],["Outstanding (ETB)","money"]]';
    with q as (select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, (l.created_at at time zone 'Africa/Addis_Ababa')::date as d, l.term_months as t,
        ((l.created_at at time zone 'Africa/Addis_Ababa')::date + make_interval(months => l.term_months))::date as e, l.paid_out as p, l.outstanding_balance as o
      from public.loans l join public.members m on m.id = l.member_id where (b is null or l.branch_id = b) and l.status = case p_id when 'loans_closed' then 'Closed' else 'Active' end)
    select (select jsonb_agg(jsonb_build_array(no, full_name, product_type, d, t, e, p, p - o, o) order by e) from (select * from q where p_id <> 'loans_past_term' or e < v_to order by e limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(p), 0), coalesce(sum(p - o), 0), coalesce(sum(o), 0)) from q where p_id <> 'loans_past_term' or e < v_to) into r, tot;
  elsif p_id = 'loans_aging' then
    c := '[["Loan","text"],["Member","text"],["Phone","text"],["Branch","text"],["Product","text"],["Days late","num"],["Group","text"],["Still owed (ETB)","money"],["To set aside (%)","num"],["To set aside (ETB)","money"]]';
    with q as (select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, m.phone, br.name, l.product_type, x.days, g.name as grp, x.owed, g.percent, round(x.owed * g.percent / 100, 2) as need
      from public.loans_on(v_to, case when b is null then (select array_agg(id) from public.branches) else array[b] end) x join public.loans l on l.id = x.loan_id join public.members m on m.id = l.member_id join public.branches br on br.id = l.branch_id cross join lateral public.late_group(x.days) g)
    select (select jsonb_agg(jsonb_build_array(no, full_name, phone, name, product_type, days, grp, owed, percent, need) order by days desc, owed desc, no) from (select * from q order by days desc, owed desc, no limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', '', coalesce(sum(owed), 0), '', coalesce(sum(need), 0)) from q) into r, tot;
  elsif p_id = 'loans_parts' then
    c := '[["Loan","text"],["Member","text"],["Product","text"],["First part","date"],["Last part","date"],["Parts","num"],["Approved (ETB)","money"],["Paid out (ETB)","money"],["Still to pay out (ETB)","money"]]';
    with q as (select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, min(p.paid_on) as f, max(p.paid_on) as u, count(p.id) as n, l.principal as x, l.paid_out as y, public.loan_to_come(l) as o
      from public.loans l join public.members m on m.id = l.member_id left join public.loan_payouts p on p.loan_id = l.id
      where l.status = 'Active' and public.loan_to_come(l) > 0 and (b is null or l.branch_id = b) group by l.id, m.full_name)
    select (select jsonb_agg(jsonb_build_array(no, full_name, product_type, f, u, n, x, y, o) order by u, no) from (select * from q order by u, no limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', coalesce(sum(n), 0), coalesce(sum(x), 0), coalesce(sum(y), 0), coalesce(sum(o), 0)) from q) into r, tot;
  elsif p_id = 'loans_written_off' then
    c := '[["Written off on","date"],["Loan","text"],["Member","text"],["Product","text"],["Reason","text"],["Approved by","text"],["Written off (ETB)","money"],["Recovered (ETB)","money"],["Still owed (ETB)","money"]]';
    with q as (select (w.reviewed_at at time zone 'Africa/Addis_Ababa')::date as d, coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, w.reason, p.full_name as who, w.amount as x, w.amount - l.outstanding_balance as y, l.outstanding_balance as o
      from public.loan_write_offs w join public.loans l on l.id = w.loan_id join public.members m on m.id = w.member_id left join public.profiles p on p.id = w.reviewed_by
      where w.status = 'Completed' and w.reviewed_at >= a and w.reviewed_at < z and (b is null or w.branch_id = b))
    select (select jsonb_agg(jsonb_build_array(d, no, full_name, product_type, reason, who, x, y, o) order by d desc, no) from (select * from q order by d desc, no limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(x), 0), coalesce(sum(y), 0), coalesce(sum(o), 0)) from q) into r, tot;
  elsif p_id = 'top_borrowers' then
    c := '[["Member","text"],["Member number","text"],["Active loans","num"],["Borrowed (ETB)","money"],["Outstanding (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(full_name, member_number, n, p, o) order by o desc) into r from (select m.full_name, m.member_number, count(*) as n, sum(paid_out) as p, sum(outstanding_balance) as o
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
  elsif p_id in ('member_gender', 'member_kind', 'member_month', 'member_channel') then
    c := jsonb_build_array(case p_id when 'member_gender' then '["Gender","text"]'::jsonb when 'member_kind' then '["Kind of member","text"]'::jsonb when 'member_month' then '["Month","month"]'::jsonb else '["Registered through","text"]'::jsonb end,
      '["Members","num"]'::jsonb, '["Verified","num"]'::jsonb, '["Waiting for KYC","num"]'::jsonb, '["With mobile login","num"]'::jsonb);
    with q as (select case p_id when 'member_gender' then coalesce(gender, case when kind = 'individual' then 'Not recorded' else 'Institution' end) when 'member_kind' then case kind when 'individual' then case when employer_id is null then 'Person' else 'Person, worker of a member institution' end when 'institution' then 'Institution' else 'Mini-SACCO' end when 'member_month' then to_char(created_at at time zone 'Africa/Addis_Ababa', 'YYYY-MM') || '-01'
          else case channel when 'fayda' then 'Fayda ID' when 'phone' then 'Mobile app' else 'Branch, manual documents' end end as k,
        count(*) as n, count(*) filter (where kyc_status = 'verified') as v, count(*) filter (where kyc_status in ('pending', 'kyc_waiting')) as w, count(user_id) as u
      from public.members where (b is null or branch_id = b) and (left_at is null or p_id = 'member_month') group by 1)
    select jsonb_agg(jsonb_build_array(k, n, v, w, u) order by k desc), jsonb_build_array('Total', sum(n), sum(v), sum(w), sum(u)) into r, tot from q;
  elsif p_id = 'members_left' then
    c := '[["Left on","date"],["Number","text"],["Member","text"],["Member number","text"],["Branch","text"],["Why","text"],["Savings and shares (ETB)","money"],["Loans repaid (ETB)","money"],["Fee (ETB)","money"],["For the member or heirs (ETB)","money"],["Paid so far (ETB)","money"]]';
    with q as (select (e.settled_at at time zone 'Africa/Addis_Ababa')::date as day, e.number, m.full_name, m.member_number, br.name, case when e.kind = 'died' then 'Died' when e.returned_at is not null then 'Left, came back' when e.kind = 'removed' then 'Ended by Vertex' else 'Left' end as why,
        (e.figures->>'savings')::numeric + (e.figures->>'interest')::numeric + (e.figures->>'share_amount')::numeric as had, (e.figures->>'owed')::numeric as owed, (e.figures->>'fee')::numeric as fee, (e.figures->>'pays')::numeric as pays,
        (select coalesce(sum((h->>'amount')::numeric), 0) from jsonb_array_elements(e.heirs) h where h ? 'at') as paid
      from public.member_exits e join public.members m on m.id = e.member_id join public.branches br on br.id = e.branch_id where e.settled_at >= a and e.settled_at < z and (b is null or e.branch_id = b))
    select (select jsonb_agg(jsonb_build_array(day, number, full_name, member_number, name, why, had, owed, fee, pays, paid) order by day desc, number) from (select * from q order by day desc, number limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(had), 0), coalesce(sum(owed), 0), coalesce(sum(fee), 0), coalesce(sum(pays), 0), coalesce(sum(paid), 0)) from q) into r, tot;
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
    'reserves', case when public.is_super_admin() then (select count(*) from public.year_reserves where status = 'Pending') else 0 end,
    'postings', case when public.is_super_admin() then (select count(*) from public.posting_runs where status = 'Pending') else 0 end,
    'recoveries', (select count(*) from public.collateral_recoveries c where (c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)) or (c.status = 'Approved' and public.may_pay_loan(c.branch_id))),
    'guarantees', (select count(*) from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.status = 'Offered' and l.status = 'Pending' and public.may_enter_guarantee(g.branch_id)),
    'loans_manager', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is null and (branch_id = any(v_mine) or public.super_stands_in())),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is not null and public.may_pay_loan(branch_id)),
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when branch_approved_at is null then public.super_stands_in() or public.decides_for_branch(branch_id)
      when gm_needed and gm_approved_at is null then branch_id = any(v_mine) or public.super_stands_in() else public.may_pay_loan(branch_id) end));
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return case when cardinality(v_mine) > 0 or public.has_permission('finance.disburse_loan') or public.has_permission('branch.approve') or public.has_permission('exit.decide') or public.has_permission('exit.check_savings') or public.has_permission('exit.check_loans') or public.has_permission('exit.check_money') then v_steps else v_reports end; end if;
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

revoke all on function public.loan_days_late(public.loans, date), public.loans_on(date, uuid[]), public.late_group(integer), public.provision_need(uuid, date), public.provision_booked(uuid), public.provision_missing(uuid, date), public.may_review_provision(uuid), public.bad_loan_branches(),
  public.loan_aging(uuid, date), public.prepare_provision(uuid, date), public.review_provision(uuid, boolean, text), public.save_provision_rules(jsonb) from public, anon, authenticated;
grant execute on function public.loan_aging(uuid, date), public.prepare_provision(uuid, date), public.review_provision(uuid, boolean, text), public.save_provision_rules(jsonb) to authenticated;
