-- Running costs and profit. A cost (salaries, rent, power...) is recorded by Finance and approved by a second person: the branch manager,
-- or the General Manager for a large amount. Only then it is in the ledger, so the trial balance, the cash count and the closing include it.
-- Profit = income less costs. From the profit of a finished year a part goes to the legal reserve, and dividends cannot be more than the profit that is left.

-- gm_above: larger costs go to the General Manager. back_days: how far back a cost can be dated.
alter table public.org_settings add column if not exists cost_rules jsonb not null default '{"gm_above": 50000, "back_days": 31}';
-- reserve: percent of the profit. cap: the reserve stops growing at this percent of the share capital (0: never). limit: dividends only from profit.
alter table public.org_settings add column if not exists profit_rules jsonb not null default '{"reserve": 30, "cap": 30, "limit": true}';

insert into public.permission_catalog (permission, module, label, sort) values ('finance.costs', 'Payments', 'Record running costs, such as salaries and rent, for approval', 26)
on conflict (permission) do update set module = excluded.module, label = excluded.label, sort = excluded.sort;
insert into public.role_permissions (role, permission) values ('finance_officer', 'finance.costs') on conflict do nothing;
insert into public.user_group_permissions (group_id, permission) select group_id, 'finance.costs' from public.user_group_permissions where permission = 'finance.post_interest' on conflict do nothing;

alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check check (kind in ('waiting_tx', 'waiting_member', 'waiting_account', 'waiting_loan', 'waiting_report', 'waiting_cost', 'my_report', 'result', 'money', 'account', 'loan'));

-- The kinds of costs are a list the Super Admin can change.
alter table public.register_items drop constraint if exists register_items_kind_check;
alter table public.register_items add constraint register_items_kind_check check (kind in ('loan_product', 'loan_category', 'collateral_category', 'collateral', 'loan_group', 'charge', 'asset', 'cost_type'));
insert into public.register_items(kind, code, name, data)
select 'cost_type', v.code, v.name, jsonb_build_object('description', v.what) from (values
  ('SAL', 'Salaries and benefits', 'Pay, pension and allowances of staff'), ('RENT', 'Rent', 'Offices and stores'), ('UTIL', 'Water and electricity', 'Bills of the branch'),
  ('COM', 'Phone and internet', 'Lines, data and SMS'), ('OFF', 'Office supplies', 'Paper, printing and small equipment'), ('TRV', 'Transport and fuel', 'Travel for work'),
  ('REP', 'Repairs and cleaning', 'Building, furniture and computers'), ('TRN', 'Training and meetings', 'Members meetings, committees and staff training'), ('MKT', 'Marketing', 'Posters, adverts and events'),
  ('AUD', 'Audit and legal fees', 'Outside auditors and lawyers'), ('TAX', 'Taxes and licences', 'Paid to the government'), ('BANK', 'Bank charges', 'Taken by banks and wallets'), ('OTH', 'Other costs', 'What fits nowhere else')) as v(code, name, what)
where not exists (select 1 from public.register_items where kind = 'cost_type');

create table if not exists public.branch_costs (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'EXP-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  branch_id uuid not null references public.branches(id) on delete restrict,
  -- The name as it was that day: the ledger keeps it when the list changes later.
  type_name text not null,
  payee text not null,
  detail text,
  amount numeric(14,2) not null check (amount > 0),
  method text not null check (method in ('Cash', 'Bank Transfer', 'Telebirr SuperApp')),
  reference text not null,
  paid_on date not null,
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected', 'Cancelled')),
  prepared_by uuid references public.profiles(id) on delete set null,
  prepared_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  -- An approved cost is never deleted. Somebody asks to cancel it, another person agrees, and the opposite entry is posted that day.
  cancel_by uuid references public.profiles(id) on delete set null,
  cancel_at timestamptz,
  cancel_note text,
  cancelled_by uuid references public.profiles(id) on delete set null,
  cancelled_at timestamptz
);
create index if not exists branch_costs_branch on public.branch_costs(branch_id, paid_on desc);
create index if not exists branch_costs_open on public.branch_costs(status) where status = 'Pending' or cancel_at is not null;

create table if not exists public.year_reserves (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'RSV-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  starts_on date not null,
  ends_on date not null,
  branch_id uuid not null references public.branches(id) on delete restrict,
  profit numeric(16,2) not null,
  amount numeric(14,2) not null check (amount > 0),
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  prepared_by uuid references public.profiles(id) on delete set null,
  prepared_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text
);
create unique index if not exists year_reserves_once on public.year_reserves(starts_on) where status <> 'Rejected';

do $$ declare t text; begin
  foreach t in array array['branch_costs', 'year_reserves'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant all on public.%I to service_role', t);
    execute format('drop trigger if exists trg_audit on public.%I', t);
  end loop;
end $$;
create trigger trg_audit after insert or update on public.branch_costs for each row execute function public.write_audit_log('Running cost');
create trigger trg_audit after insert or update on public.year_reserves for each row execute function public.write_audit_log('Legal reserve');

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
where y.status = 'Completed';

/* ---------- running costs ---------- */
create or replace function public.cost_money(v numeric) returns text language sql immutable set search_path = public as $$ select 'ETB ' || to_char(v, 'FM999,999,999,990.00') $$;

create or replace function public.may_review_cost(p_branch uuid, p_amount numeric) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or p_branch = any(public.my_gm_branches())
    or (public.has_permission('branch.approve') and p_branch = public.my_branch() and p_amount <= (select (cost_rules->>'gm_above')::numeric from public.org_settings where id));
$$;

-- Why a cost cannot be posted on this day. Null: it can.
create or replace function public.cost_day_blocked(p_branch uuid, p_method text, p_day date) returns text language plpgsql stable security definer set search_path = public as $$
declare v text;
begin
  select initcap(kind) || ' ' || to_char(starts_on, case kind when 'year' then 'YYYY' else 'Mon YYYY' end) into v from public.period_closings
    where kind in ('month', 'year') and status in ('Pending', 'Completed') and (branch_id is null or branch_id = p_branch) and p_day >= starts_on and p_day < public.closing_end(kind, starts_on) limit 1;
  if v is not null then return v || ' is closed or waits for its closing. Choose a later day'; end if;
  if exists (select 1 from public.year_reserves where status <> 'Rejected' and p_day >= starts_on and p_day < ends_on) then return 'The profit of that year is final, because its legal reserve is set aside. Choose a day of this year'; end if;
  if p_method = 'Cash' and exists (select 1 from public.period_closings where kind = 'day' and branch_id = p_branch and status in ('Pending', 'Completed') and starts_on >= p_day) then
    return 'The cash of that day is already counted. Choose a later day';
  end if;
  return null;
end $$;

create or replace function public.record_cost(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare v_branch uuid := coalesce(nullif(p->>'branch', '')::uuid, public.my_branch()); v_type text; v_amt numeric; v_day date; v_today date := public.business_today(); v_why text; v_cash numeric; c public.branch_costs%rowtype; r jsonb; v_to uuid[]; v_gm boolean;
begin
  if not (public.is_super_admin() or (public.has_permission('finance.costs') and v_branch = public.my_branch())) then raise exception 'The finance officer of the branch records its costs' using errcode = '42501'; end if;
  if v_branch is null or not exists (select 1 from public.branches where id = v_branch and is_active) then raise exception 'Choose the branch' using errcode = '22023'; end if;
  select name into v_type from public.register_items where kind = 'cost_type' and status = 'Active' and id::text = p->>'type';
  if v_type is null then raise exception 'Choose the kind of cost' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' or (p->>'amount')::numeric <= 0 then raise exception 'Enter the amount' using errcode = '22023'; end if;
  v_amt := (p->>'amount')::numeric;
  if coalesce(p->>'method', '') not in ('Cash', 'Bank Transfer', 'Telebirr SuperApp') then raise exception 'Choose how it was paid' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'payee', ''))) not between 2 and 100 then raise exception 'Write who was paid' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'reference', ''))) not between 1 and 60 then raise exception 'Enter the number of the receipt or bank transfer' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'detail', ''))) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  if coalesce(p->>'day', '') !~ '^\d{4}-\d\d-\d\d$' then raise exception 'Choose the day it was paid' using errcode = '22023'; end if;
  v_day := (p->>'day')::date;
  if v_day > v_today then raise exception 'This day has not come yet' using errcode = '22023'; end if;
  if v_day < v_today - (select (cost_rules->>'back_days')::integer from public.org_settings where id) then raise exception 'A cost can be dated up to % days back', (select cost_rules->>'back_days' from public.org_settings where id) using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('close:' || v_branch, 0)); perform pg_advisory_xact_lock(hashtextextended('cash:' || v_branch, 0));
  v_why := public.cost_day_blocked(v_branch, p->>'method', v_day); if v_why is not null then raise exception '%', v_why using errcode = '22023'; end if;
  if exists (select 1 from public.branch_costs where branch_id = v_branch and status in ('Pending', 'Completed') and amount = v_amt and method = p->>'method' and lower(reference) = lower(btrim(p->>'reference')) and lower(payee) = lower(btrim(p->>'payee'))) then
    raise exception 'This cost is already recorded with the same receipt number' using errcode = '22023';
  end if;
  if p->>'method' = 'Cash' then
    v_cash := public.branch_cash(v_branch, v_today) - (select coalesce(sum(amount), 0) from public.branch_costs where branch_id = v_branch and status = 'Pending' and method = 'Cash');
    if v_cash < v_amt then raise exception 'The branch has only % in cash for this', public.cost_money(greatest(v_cash, 0)) using errcode = '22023'; end if;
  end if;
  insert into public.branch_costs(branch_id, type_name, payee, detail, amount, method, reference, paid_on, prepared_by)
  values (v_branch, v_type, btrim(p->>'payee'), nullif(btrim(coalesce(p->>'detail', '')), ''), v_amt, p->>'method', btrim(p->>'reference'), v_day, auth.uid()) returning * into c;
  v_gm := v_amt > (select (cost_rules->>'gm_above')::numeric from public.org_settings where id);
  v_to := case when v_gm then array[public.general_manager_of(v_branch)] || array(select id from public.profiles where role = 'super_admin' and account_status = 'active') else public.staff_who_can('branch.approve', v_branch) end;
  perform public.notify_users(v_to, 'waiting_cost', 'Cost to approve', v_type || ', ' || public.cost_money(v_amt) || ' to ' || c.payee || ' (' || c.number || '). Open Finance, Running Costs.', c.id);
  return jsonb_build_object('id', c.id, 'number', c.number, 'gm', v_gm);
end $$;

-- p_yes for a waiting cost: approve. For a cost somebody asked to cancel: agree with cancelling it.
create or replace function public.review_cost(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare c public.branch_costs%rowtype; v_why text; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_cancel boolean; v_by uuid;
begin
  if auth.uid() is null or not exists (select 1 from public.current_active_profile() x where x.role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  select branch_id into c.branch_id from public.branch_costs where id = p_id;
  perform pg_advisory_xact_lock(hashtextextended('close:' || c.branch_id, 0)); perform pg_advisory_xact_lock(hashtextextended('cash:' || c.branch_id, 0));
  select * into c from public.branch_costs where id = p_id for update;
  v_cancel := c.status = 'Completed' and c.cancel_at is not null;
  if c.id is null or not (c.status = 'Pending' or v_cancel) then raise exception 'This cost is not waiting for a decision' using errcode = '22023'; end if;
  v_by := case when v_cancel then c.cancel_by else c.prepared_by end;
  -- Whoever recorded it can take it back without the right to approve.
  if not public.may_review_cost(c.branch_id, c.amount) and (coalesce(p_yes, false) or v_by is distinct from auth.uid()) then
    raise exception '%', case when c.amount > (select (cost_rules->>'gm_above')::numeric from public.org_settings where id) then 'The General Manager decides on a cost of this size' else 'The branch manager decides on this cost' end using errcode = '42501';
  end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    if v_cancel then update public.branch_costs set cancel_by = null, cancel_at = null, cancel_note = null, review_note = 'Not cancelled: ' || v_note where id = c.id;
    else update public.branch_costs set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = c.id; end if;
    perform public.notify_users(array[v_by], 'result', case when v_cancel then 'Cost stays as it is' else 'Cost refused' end, c.number || ': ' || v_note, c.id);
    return jsonb_build_object('status', case when v_cancel then 'Completed' else 'Rejected' end);
  end if;
  if v_by = public.second_person() then raise exception '%', case when v_cancel then 'You asked for this, so another person must agree' else 'You recorded this cost, so another person must approve it' end using errcode = '42501'; end if;
  -- Large costs are the job of the General Manager, so the personal limit is for everybody else.
  if not c.branch_id = any(public.my_gm_branches()) then perform public.assert_within_approval_limit('tx', c.amount); end if;
  if v_cancel then
    if c.method = 'Cash' then perform public.assert_cash_open(c.branch_id); end if;
    update public.branch_costs set status = 'Cancelled', cancelled_by = auth.uid(), cancelled_at = now() where id = c.id;
    perform public.notify_users(array[c.cancel_by, c.prepared_by], 'result', 'Cost cancelled', c.number || ', ' || public.cost_money(c.amount) || '. The opposite entry is posted.', c.id);
    return jsonb_build_object('status', 'Cancelled');
  end if;
  v_why := public.cost_day_blocked(c.branch_id, c.method, c.paid_on); if v_why is not null then raise exception '%', v_why using errcode = '22023'; end if;
  if c.method = 'Cash' and public.branch_cash(c.branch_id, public.business_today()) < c.amount then raise exception 'The branch does not have this cash any more' using errcode = '22023'; end if;
  update public.branch_costs set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = c.id;
  perform public.notify_users(array[c.prepared_by], 'result', 'Cost approved', c.number || ', ' || c.type_name || ', ' || public.cost_money(c.amount) || '.', c.id);
  return jsonb_build_object('status', 'Completed');
end $$;

create or replace function public.ask_cost_cancel(p_id uuid, p_note text) returns void language plpgsql security definer set search_path = public as $$
declare c public.branch_costs%rowtype; v_to uuid[];
begin
  select * into c from public.branch_costs where id = p_id for update;
  if not found or not (public.may_review_cost(c.branch_id, c.amount) or (public.has_permission('finance.costs') and c.branch_id = public.my_branch())) then raise exception 'Your access does not include this cost' using errcode = '42501'; end if;
  if c.status <> 'Completed' or c.cancel_at is not null then raise exception 'This cost cannot be cancelled now' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_note, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  update public.branch_costs set cancel_by = auth.uid(), cancel_at = now(), cancel_note = btrim(p_note) where id = c.id;
  v_to := array(select id from public.profiles where role = 'super_admin' and account_status = 'active') || public.general_manager_of(c.branch_id)
    || case when c.amount <= (select (cost_rules->>'gm_above')::numeric from public.org_settings where id) then public.staff_who_can('branch.approve', c.branch_id) else '{}' end;
  perform public.notify_users(v_to, 'waiting_cost', 'Cost to cancel', c.number || ', ' || public.cost_money(c.amount) || ': ' || btrim(p_note) || '. Open Finance, Running Costs.', c.id);
end $$;

create or replace function public.cost_list(p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_all boolean := public.is_super_admin(); v_mine uuid[] := public.my_gm_branches(); v_rec boolean; v_first date := date_trunc('month', public.business_today())::date;
begin
  if not v_all then
    if not exists (select 1 from public.current_active_profile() x where x.role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
    if public.has_permission('finance.costs') or public.has_permission('branch.approve') or public.has_permission('branch.reports') or public.has_permission('audit.read_only') then v_mine := v_mine || public.my_branch(); end if;
    if cardinality(array_remove(v_mine, null)) = 0 then raise exception 'Your access does not include running costs' using errcode = '42501'; end if;
    if p_branch is not null and not p_branch = any(v_mine) then raise exception 'You can only see your own branch' using errcode = '42501'; end if;
  end if;
  v_rec := v_all or public.has_permission('finance.costs');
  return (with q as (select c.*, b.name as branch, p.full_name as by_name, r.full_name as reviewer, k.full_name as cancel_name, x.full_name as cancelled_name, c.status = 'Pending' or (c.status = 'Completed' and c.cancel_at is not null) as waits
      from public.branch_costs c join public.branches b on b.id = c.branch_id left join public.profiles p on p.id = c.prepared_by left join public.profiles r on r.id = c.reviewed_by left join public.profiles k on k.id = c.cancel_by left join public.profiles x on x.id = c.cancelled_by
      where (v_all or c.branch_id = any(v_mine)) and (p_branch is null or c.branch_id = p_branch))
    select jsonb_build_object('today', public.business_today(), 'can_record', v_rec, 'can_choose', v_all, 'gm_above', (select (cost_rules->>'gm_above')::numeric from public.org_settings where id), 'back_days', (select (cost_rules->>'back_days')::integer from public.org_settings where id),
      'types', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'what', data->>'description') order by code = 'OTH', name), '[]') from public.register_items where kind = 'cost_type' and status = 'Active'),
      'waiting', (select count(*) from q where waits), 'waiting_sum', (select coalesce(sum(amount), 0) from q where status = 'Pending'),
      'month', (select coalesce(sum(amount), 0) from q where status = 'Completed' and paid_on >= v_first), 'last_month', (select coalesce(sum(amount), 0) from q where status = 'Completed' and paid_on >= (v_first - interval '1 month') and paid_on < v_first),
      'by_type', (select coalesce(jsonb_agg(jsonb_build_array(type_name, s) order by s desc), '[]') from (select type_name, sum(amount) as s from q where status = 'Completed' and paid_on >= v_first group by 1) t),
      'rows', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', l.number, 'branch', l.branch, 'type', l.type_name, 'payee', l.payee, 'detail', l.detail, 'amount', l.amount, 'method', l.method, 'reference', l.reference, 'day', l.paid_on, 'status', l.status,
          'by', l.by_name, 'at', l.prepared_at, 'reviewer', l.reviewer, 'reviewed_at', l.reviewed_at, 'note', l.review_note, 'cancel', l.cancel_at is not null, 'cancel_by', l.cancel_name, 'cancel_note', l.cancel_note, 'cancelled_by', l.cancelled_name, 'cancelled_at', l.cancelled_at,
          'waits', l.waits, 'gm', l.amount > (select (cost_rules->>'gm_above')::numeric from public.org_settings where id), 'can', l.waits and public.may_review_cost(l.branch_id, l.amount), 'own', l.waits and coalesce(case when l.cancel_at is null then l.prepared_by else l.cancel_by end = auth.uid(), false),
          'blocked', l.waits and coalesce(case when l.cancel_at is null then l.prepared_by else l.cancel_by end = public.second_person(), false), 'can_cancel', l.status = 'Completed' and l.cancel_at is null and (v_rec or public.may_review_cost(l.branch_id, l.amount))) order by l.waits desc, l.paid_on desc, l.prepared_at desc)
        from (select * from q order by waits desc, paid_on desc, prepared_at desc limit 300) l), '[]'), 'more', (select count(*) > 300 from q)));
end $$;

create or replace function public.save_cost_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'gm_above', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then raise exception 'Enter from which amount the General Manager approves a cost' using errcode = '22023'; end if;
  if coalesce(p->>'back_days', '') !~ '^[0-9]{1,3}$' or (p->>'back_days')::integer > 365 then raise exception 'A cost can be dated 0 to 365 days back' using errcode = '22023'; end if;
  if coalesce(p->>'reserve', '') !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$' or (p->>'reserve')::numeric > 100 then raise exception 'The legal reserve can be 0 to 100 percent of the profit' using errcode = '22023'; end if;
  if coalesce(p->>'cap', '') !~ '^[0-9]{1,4}(\.[0-9]{1,2})?$' then raise exception 'Enter where the reserve stops growing. 0 means it never stops' using errcode = '22023'; end if;
  update public.org_settings set cost_rules = jsonb_build_object('gm_above', (p->>'gm_above')::numeric, 'back_days', (p->>'back_days')::integer),
    profit_rules = jsonb_build_object('reserve', (p->>'reserve')::numeric, 'cap', (p->>'cap')::numeric, 'limit', coalesce((p->>'limit')::boolean, true)), updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- profit, legal reserve and dividends, per financial year of all branches ---------- */
-- kept: the profit that is still there at the end of the year, after the reserve and the dividends of it and of all years before.
create or replace function public.profit_years() returns table(starts date, ends date, income numeric, costs numeric, reserve numeric, reserve_status text, reserve_id uuid, dividends numeric, kept numeric)
language plpgsql stable security definer set search_path = public as $$
declare r jsonb := (select profit_rules from public.org_settings where id); v_now date := public.report_start('year', public.business_today()); v_from date; v_room numeric; v_shares numeric; v_kept numeric := 0; v_put numeric := 0; m jsonb; x record;
begin
  -- One look at the ledger, by month.
  select jsonb_object_agg(mon, jsonb_build_array(i, e)), min(mon) into m, v_from from (select date_trunc('month', day)::date as mon, coalesce(sum(case side when 'Credit' then amount else -amount end) filter (where class = 'Income'), 0) as i,
    coalesce(sum(case side when 'Debit' then amount else -amount end) filter (where class = 'Expense'), 0) as e from public.ledger_lines where class in ('Income', 'Expense') group by 1) q;
  v_from := public.report_start('year', least(v_from, (select min(period) from public.posting_runs where kind = 'dividend' and status <> 'Rejected'), v_now));
  select coalesce(sum(total_amount), 0) into v_shares from public.shares where status = 'Verified';
  for x in select g::date as s, (g + interval '1 year')::date as e from generate_series(v_from::timestamp, v_now::timestamp, interval '1 year') g loop
    starts := x.s; ends := x.e;
    select coalesce(sum((v->>0)::numeric), 0), coalesce(sum((v->>1)::numeric), 0) into income, costs from jsonb_each(coalesce(m, '{}')) as j(k, v) where k::date >= x.s and k::date < x.e;
    reserve := null; reserve_status := null; reserve_id := null;
    select y.amount, y.status, y.id into reserve, reserve_status, reserve_id from public.year_reserves y where y.starts_on = x.s and y.status <> 'Rejected';
    if reserve is null then
      v_room := case when coalesce((r->>'cap')::numeric, 0) = 0 then null else greatest(round(v_shares * (r->>'cap')::numeric / 100, 2) - v_put, 0) end;
      reserve := greatest(least(round(greatest(income - costs, 0) * (r->>'reserve')::numeric / 100, 2), v_room), 0);
    end if;
    v_put := v_put + reserve;
    select coalesce(sum(p.total), 0) into dividends from public.posting_runs p where p.kind = 'dividend' and p.status <> 'Rejected' and p.period >= x.s and p.period < x.e;
    v_kept := v_kept + income - costs - reserve - dividends; kept := v_kept;
    return next;
  end loop;
end $$;

-- What can still be paid as dividend for the year of this day. Dividends of later years already used a part of the same profit.
create or replace function public.dividend_room(p_day date) returns numeric language sql stable security definer set search_path = public as $$
  select min(y.kept) from public.profit_years() y where (p_day >= y.starts and p_day < y.ends) or (y.starts > p_day and y.dividends > 0);
$$;

create or replace function public.may_see_profit() returns boolean language sql stable security definer set search_path = public as $$
  select (public.can_prepare_postings() or cardinality(public.my_gm_branches()) > 0) and public.balances_visible();
$$;

create or replace function public.profit_overview() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r jsonb := (select profit_rules from public.org_settings where id);
begin
  if not public.may_see_profit() then raise exception 'Your access does not include the profit of all branches' using errcode = '42501'; end if;
  return jsonb_build_object('rules', r, 'can_prepare', public.can_prepare_postings(), 'can_review', public.is_super_admin(), 'shares', (select coalesce(sum(total_amount), 0) from public.shares where status = 'Verified'),
    'kept_reserve', (select coalesce(sum(amount), 0) from public.year_reserves where status = 'Completed'),
    'years', (select jsonb_agg(jsonb_build_object('starts', y.starts, 'name', public.dividend_label(y.starts, y.ends), 'running', y.ends > public.business_today(), 'income', y.income, 'costs', y.costs, 'profit', y.income - y.costs, 'reserve', y.reserve, 'reserve_status', y.reserve_status, 'reserve_id', y.reserve_id,
        'dividends', y.dividends, 'kept', y.kept, 'by', p.full_name, 'reviewer', v.full_name, 'number', q.number, 'own', coalesce(q.prepared_by = auth.uid(), false), 'blocked', coalesce(q.prepared_by = public.second_person(), false)) order by y.starts desc)
      from public.profit_years() y left join public.year_reserves q on q.id = y.reserve_id left join public.profiles p on p.id = q.prepared_by left join public.profiles v on v.id = q.reviewed_by));
end $$;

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
  insert into public.year_reserves(starts_on, ends_on, branch_id, profit, amount, prepared_by)
  values (y.starts, y.ends, (select id from public.branches order by (office_type = 'Head Office') desc nulls last, created_at, id limit 1), y.income - y.costs, y.reserve, auth.uid()) returning id, number into v_id, v_no;
  perform public.notify_users(array(select id from public.profiles where role = 'super_admin' and account_status = 'active'), 'waiting_cost', 'Legal reserve to approve', public.dividend_label(y.starts, y.ends) || ', ' || public.cost_money(y.reserve) || ' (' || v_no || '). Open Finance, Profit Loss.', v_id);
  return v_id;
end $$;

create or replace function public.review_reserve(p_id uuid, p_yes boolean, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare y public.year_reserves%rowtype; v record;
begin
  perform pg_advisory_xact_lock(hashtext('vertex.dividend'));
  select * into y from public.year_reserves where id = p_id for update;
  if not found or y.status <> 'Pending' then raise exception 'This reserve is not waiting for approval' using errcode = '22023'; end if;
  if not public.is_super_admin() and (coalesce(p_yes, false) or y.prepared_by is distinct from auth.uid() or not public.can_prepare_postings()) then raise exception 'Only a Super Admin can approve the legal reserve' using errcode = '42501'; end if;
  if not coalesce(p_yes, false) then
    if length(btrim(coalesce(p_note, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.year_reserves set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = btrim(p_note) where id = y.id;
    perform public.notify_users(array[y.prepared_by], 'result', 'Legal reserve refused', y.number || ': ' || btrim(p_note), y.id);
    return;
  end if;
  if y.prepared_by = public.second_person() then raise exception 'You prepared this reserve, so another person must approve it' using errcode = '42501'; end if;
  select * into v from public.profit_years() q where q.starts = y.starts_on;
  if v.income - v.costs is distinct from y.profit then raise exception 'The profit of this year changed after the reserve was prepared. Refuse it and prepare it again' using errcode = '22023'; end if;
  update public.year_reserves set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = nullif(btrim(coalesce(p_note, '')), '') where id = y.id;
  perform public.notify_users(array[y.prepared_by], 'result', 'Legal reserve set aside', y.number || ', ' || public.cost_money(y.amount) || '.', y.id);
end $$;

-- Stops a dividend that is more than the profit allows. The list is already counted in the room.
create or replace function public.assert_dividend_room(p_run uuid) returns void language plpgsql stable security definer set search_path = public as $$
declare r public.posting_runs%rowtype; v_room numeric; v_rate numeric;
begin
  select * into r from public.posting_runs where id = p_run;
  if r.kind <> 'dividend' or not (select coalesce((profit_rules->>'limit')::boolean, true) from public.org_settings where id) then return; end if;
  v_room := public.dividend_room(r.period);
  if v_room >= 0 then return; end if;
  v_rate := trunc(greatest(v_room + r.total, 0) * r.rate / r.total, 2);
  raise exception '%', case when v_rate > 0 then 'The profit of this year allows ' || public.cost_money(v_room + r.total) || ' as dividend, and this list needs ' || public.cost_money(r.total) || '. Choose ' || trim_scale(v_rate) || ' percent or less'
    else 'There is no profit left to pay as dividend for this year. See Finance, Profit Loss' end using errcode = '22023';
end $$;

/* ---------- changes in older functions ---------- */
CREATE OR REPLACE FUNCTION public.save_register_item(p_id uuid, p_kind text, p_data jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me record; r public.register_items%rowtype; v_keys text[]; v_need text[] := '{}'; v_extra jsonb := '{}'; k text; x text; v_branch uuid; v_id uuid;
  c_num constant text[] := array['rate', 'max_ltv', 'amount', 'estimated', 'max_members', 'opening', 'depreciation', 'rate_women', 'commission', 'max_loan'];
  c_long constant text[] := array['documents', 'used_for', 'details']; l jsonb; i integer;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  if p_id is not null then
    select * into r from public.register_items where id = p_id for update;
    if not found then raise exception 'Not found' using errcode = '22023'; end if;
    p_kind := r.kind;
  end if;
  case p_kind
    when 'loan_product' then v_keys := '{category,rate,rate_women,commission,commission_at_payout,agreed,staff_only,used_for,documents}'; v_need := '{rate}';
    when 'loan_category', 'cost_type' then v_keys := '{description}';
    when 'collateral_category' then v_keys := '{max_ltv,max_loan,documents,details}';
    when 'charge' then v_keys := '{applies,type,amount,at_payout}'; v_need := '{amount}';
    when 'asset' then v_keys := '{opening,depreciation,method,rate}'; v_need := '{opening}';
    when 'collateral' then v_keys := '{category,owner,estimated,insurance}'; v_need := '{owner,estimated}';
    when 'loan_group' then v_keys := '{max_members,guarantee}'; v_need := '{max_members}';
    else raise exception 'Unknown list' using errcode = '22023';
  end case;
  if not public.is_super_admin() then
    if p_kind not in ('collateral', 'loan_group') then raise exception 'Only a Super Admin can change this list' using errcode = '42501'; end if;
    if not public.has_permission('loans.process_branch') then raise exception 'Your access does not include loans' using errcode = '42501'; end if;
    if p_id is not null and r.branch_id is distinct from me.branch_id then raise exception 'This belongs to another branch' using errcode = '42501'; end if;
    v_branch := me.branch_id;
  else
    v_branch := coalesce(nullif(p_data->>'branch_id', '')::uuid, r.branch_id);
  end if;
  if p_kind in ('collateral', 'loan_group', 'asset') and v_branch is null then raise exception 'Choose the branch' using errcode = '22023'; end if;
  if p_kind not in ('collateral', 'loan_group', 'asset') then v_branch := null; end if;

  r.code := upper(btrim(coalesce(p_data->>'code', r.code, ''))); r.name := btrim(coalesce(p_data->>'name', r.name, ''));
  if r.code !~ '^[A-Z0-9][A-Z0-9 ./_-]{0,29}$' then raise exception 'The code needs 1 to 30 letters or numbers' using errcode = '22023'; end if;
  if r.name = '' or length(r.name) > 100 then raise exception 'The name is required (up to 100 characters)' using errcode = '22023'; end if;
  if p_kind = 'loan_product' and r.name ~ '[()%]' then raise exception 'The product name cannot contain brackets or a percent sign' using errcode = '22023'; end if;
  foreach k in array v_keys loop
    x := btrim(coalesce(p_data->>k, r.data->>k, ''));
    if x = '' then
      if k = any(v_need) then raise exception 'Fill in: %', replace(k, '_', ' ') using errcode = '22023'; end if;
      continue;
    end if;
    if length(x) > (case when k = any(c_long) then 1500 else 100 end) then
      raise exception 'Text is too long (up to % characters)', case when k = any(c_long) then 1500 else 100 end using errcode = '22023';
    end if;
    if k = any(c_num) then
      if x !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception '% must be a number of 0 or more', initcap(replace(k, '_', ' ')) using errcode = '22023'; end if;
      if k in ('rate', 'max_ltv', 'rate_women', 'commission') and x::numeric > 100 then raise exception 'A percentage cannot be above 100' using errcode = '22023'; end if;
      v_extra := v_extra || jsonb_build_object(k, x::numeric);
    else v_extra := v_extra || jsonb_build_object(k, x); end if;
  end loop;
  if v_extra->>'type' = 'Percentage' and (v_extra->>'amount')::numeric > 100 then raise exception 'A percentage cannot be above 100' using errcode = '22023'; end if;
  if v_extra->>'at_payout' = 'Yes' and v_extra->>'applies' is distinct from 'Loan' then
    raise exception 'Only a charge that applies to loans can be taken at loan payout' using errcode = '22023';
  end if;
  if p_kind = 'loan_product' then
    -- One level: months saved, savings %, shares %, largest loan, longest term (null: set by the board).
    l := coalesce(p_data->'levels', r.data->'levels', '[]');
    if jsonb_typeof(l) <> 'array' or jsonb_array_length(l) > 6 or (l = '[]' and coalesce(p_data->>'status', r.status, 'Active') = 'Active') then raise exception 'Enter the largest loan of at least one level' using errcode = '22023'; end if;
    for i in 0..jsonb_array_length(l) - 1 loop
      if jsonb_typeof(l->i) <> 'array' or jsonb_array_length(l->i) <> 5 or exists (select 1 from jsonb_array_elements(l->i) with ordinality e(v, n)
          where jsonb_typeof(v) <> 'number' and not (n = 5 and v = 'null'::jsonb)) then
        raise exception 'Level %: fill in numbers only', i + 1 using errcode = '22023';
      end if;
      if (l->i->>0)::numeric not between 0 and 600 or (l->i->>1)::numeric not between 0 and 100 or (l->i->>2)::numeric not between 0 and 100
         or (l->i->>3)::numeric not between 1 and 100000000 or coalesce((l->i->>4)::numeric, 1) not between 1 and 360
         or (l->i->>0)::numeric % 1 <> 0 or coalesce((l->i->>4)::numeric, 1) % 1 <> 0 then
        raise exception 'Level %: check the months, percentages and amounts', i + 1 using errcode = '22023';
      end if;
    end loop;
    v_extra := v_extra || jsonb_build_object('levels', l);
  end if;
  -- Details and pictures of collateral come from save_collateral and stay.
  if p_kind = 'collateral' and p_id is not null then v_extra := (r.data - v_keys) || v_extra; end if;
  r.status := coalesce(p_data->>'status', r.status, 'Active');
  if p_kind = 'collateral' and r.status = 'Inactive' and exists (select 1 from public.loan_guarantees g join public.loans o on o.id = g.loan_id where g.item_id = p_id and g.status = 'Accepted' and o.status in ('Pending', 'Approved', 'Active', 'Written off')) then
    raise exception 'This collateral covers an open loan, so it stays on' using errcode = '22023';
  end if;
  if p_kind = 'cost_type' and lower(r.name) in ('cash', 'bank transfer', 'loan losses', 'interest paid on savings') then raise exception 'Choose another name, because the ledger already uses this one' using errcode = '22023'; end if;
  if p_kind in ('loan_product', 'cost_type') and r.status = 'Active' and exists (select 1 from public.register_items i2 where i2.kind = p_kind
      and i2.status = 'Active' and lower(i2.name) = lower(r.name) and i2.id is distinct from p_id) then
    raise exception 'Another active item has this name' using errcode = '22023';
  end if;
  if exists (select 1 from public.register_items i where i.kind = p_kind and i.code = r.code and i.id is distinct from p_id) then
    raise exception 'The code % is already used', r.code using errcode = '22023';
  end if;
  if p_id is null then
    insert into public.register_items(kind, branch_id, code, name, data, status, created_by, updated_by)
    values (p_kind, v_branch, r.code, r.name, v_extra, r.status, auth.uid(), auth.uid()) returning id into v_id;
  else
    update public.register_items set branch_id = v_branch, code = r.code, name = r.name, data = v_extra, status = r.status,
      updated_by = auth.uid(), updated_at = now() where id = p_id returning id into v_id;
  end if;
  return v_id;
end; $function$;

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
    with q as (select br.name, (select count(*) from public.members m where m.branch_id = br.id) as m, (select count(*) from public.members m where m.branch_id = br.id and m.kyc_status = 'verified') as v,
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
  if p_kind = 'dividend' then perform public.assert_dividend_room(v_id); end if;
  return v_id;
end; $function$;

CREATE OR REPLACE FUNCTION public.review_posting(p_run uuid, p_approve boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare r public.posting_runs%rowtype; l record; a public.accounts%rowtype; v_sum numeric(14,2) := 0; v_n integer := 0; v_skip integer := 0; v_key text;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can approve this list' using errcode = '42501'; end if;
  select * into r from public.posting_runs where id = p_run for update;
  if not found or r.status <> 'Pending' then raise exception 'This list is not waiting for approval' using errcode = '22023'; end if;
  if not coalesce(p_approve, false) then
    update public.posting_runs set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now() where id = r.id;
    return;
  end if;
  if r.prepared_by = public.second_person() then raise exception 'You prepared this list, so another person must approve it' using errcode = '42501'; end if;
  if r.kind = 'dividend' then perform pg_advisory_xact_lock(hashtext('vertex.dividend')); perform public.assert_dividend_room(r.id); end if;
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
      case r.kind when 'dividend' then 'Dividend ' || public.dividend_label(r.period, coalesce(r.period_end, (r.period + interval '1 year')::date)) else 'Savings interest ' || to_char(r.period, 'MM/YYYY') end);
    if r.kind = 'dividend' then
      update public.shares set dividend_earned = dividend_earned + round(total_amount * r.rate / 100, 2)
      where account_id = a.id and status = 'Verified' and created_at < coalesce(r.period_end, (r.period + interval '1 year')::date)::timestamp at time zone 'Africa/Addis_Ababa';
    end if;
    v_sum := v_sum + l.amount; v_n := v_n + 1;
  end loop;
  update public.posting_runs set status = 'Completed', members = v_n, total = v_sum, skipped = v_skip, reviewed_by = auth.uid(), reviewed_at = now() where id = r.id;
end; $function$;

create or replace function public.dividend_years() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.can_prepare_postings() then raise exception 'Your access does not include interest and dividends' using errcode = '42501'; end if;
  return (select jsonb_agg(jsonb_build_object('day', q.y, 'name', public.dividend_label(coalesce(d.starts, q.y), coalesce(d.ends, (q.y + interval '1 year')::date)), 'done', d.starts is null, 'room', case when coalesce((select (profit_rules->>'limit')::boolean from public.org_settings where id), true) then greatest(public.dividend_room(q.y), 0) end, 'running', coalesce(d.ends, (q.y + interval '1 year')::date) > public.business_today()) order by q.y desc)
    from (select (public.report_start('year', public.business_today()) - make_interval(years => n))::date as y from generate_series(0, 2) n) q left join lateral public.dividend_period(q.y) d on true);
end $$;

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
    'costs', (select count(*) from public.branch_costs c where (c.status = 'Pending' or (c.status = 'Completed' and c.cancel_at is not null)) and public.may_review_cost(c.branch_id, c.amount)),
    'reserves', case when public.is_super_admin() then (select count(*) from public.year_reserves where status = 'Pending') else 0 end,
    'postings', case when public.is_super_admin() then (select count(*) from public.posting_runs where status = 'Pending') else 0 end,
    'recoveries', (select count(*) from public.collateral_recoveries c where (c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)) or (c.status = 'Approved' and public.may_pay_loan(c.branch_id))),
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

create or replace function public.save_notification_settings(p_muted text[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'Sign in first' using errcode = '42501'; end if;
  if not coalesce(p_muted, '{}') <@ array['waiting_tx', 'waiting_member', 'waiting_account', 'waiting_loan', 'waiting_report', 'waiting_cost', 'my_report', 'result', 'money', 'account', 'loan'] then raise exception 'Unknown choice' using errcode = '22023'; end if;
  insert into public.notification_settings(user_id, muted) values (auth.uid(), coalesce(p_muted, '{}')) on conflict (user_id) do update set muted = excluded.muted, updated_at = now();
end; $$;

revoke all on function public.cost_money(numeric), public.may_review_cost(uuid, numeric), public.cost_day_blocked(uuid, text, date), public.record_cost(jsonb), public.review_cost(uuid, boolean, text), public.ask_cost_cancel(uuid, text), public.cost_list(uuid), public.save_cost_rules(jsonb),
  public.profit_years(), public.dividend_room(date), public.may_see_profit(), public.profit_overview(), public.prepare_reserve(date), public.review_reserve(uuid, boolean, text), public.assert_dividend_room(uuid) from public, anon, authenticated;
grant execute on function public.record_cost(jsonb), public.review_cost(uuid, boolean, text), public.ask_cost_cancel(uuid, text), public.cost_list(uuid), public.save_cost_rules(jsonb), public.profit_overview(), public.prepare_reserve(date), public.review_reserve(uuid, boolean, text) to authenticated;
