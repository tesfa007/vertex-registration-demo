-- Tills and the vault of a branch, and three reports: balance sheet, cash flow, and cash kept for savings (liquidity).
-- Every teller opens a till, asks cash from the vault, and counts the till at the end. Another person confirms each step.
-- The vault is what is left: the cash of the branch in the ledger less what is in the open tills. So the two can never tell a different story.
-- A branch without tills works as before. Idempotent: safe to re-run.

-- need: in a branch with tills, cash is only taken in or paid out by somebody with an open till.
alter table public.org_settings add column if not exists till_rules jsonb not null default '{"need": true}';
-- Percent of the savings that must be there as cash or in the bank.
alter table public.org_settings add column if not exists liquidity_min numeric(5,2) not null default 20;

-- Only the first time: a right that was taken away later stays away.
do $$ begin
  if not exists (select 1 from public.permission_catalog where permission = 'cash.vault') then
    insert into public.permission_catalog (permission, module, label, sort) values ('cash.vault', 'Payments', 'Keep the vault: give cash to tills, take it back and check their count', 27);
    insert into public.role_permissions (role, permission) values ('branch_manager', 'cash.vault') on conflict do nothing;
    insert into public.user_group_permissions (group_id, permission) select group_id, 'cash.vault' from public.user_group_permissions where permission = 'branch.approve' on conflict do nothing;
  end if;
end $$;

create table if not exists public.tills (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branches(id) on delete restrict,
  name text not null check (length(btrim(name)) between 2 and 40),
  is_active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create unique index if not exists idx_tills_name on public.tills(branch_id, lower(name));

create table if not exists public.till_sessions (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'TIL-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  till_id uuid not null references public.tills(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  officer_id uuid not null references public.profiles(id) on delete restrict,
  status text not null default 'Open' check (status in ('Open', 'Counted', 'Closed')),
  opened_at timestamptz not null default now(),
  notes jsonb,
  counted numeric(14,2) check (counted >= 0),
  expected numeric(14,2),
  difference numeric(14,2) generated always as (counted - expected) stored,
  note text,
  counted_by uuid references public.profiles(id) on delete set null,
  counted_at timestamptz,
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  check (status = 'Open' or (counted is not null and expected is not null and counted_at is not null))
);
create unique index if not exists idx_till_sessions_till on public.till_sessions(till_id) where status <> 'Closed';
create unique index if not exists idx_till_sessions_officer on public.till_sessions(officer_id, branch_id) where status <> 'Closed';
create index if not exists idx_till_sessions_branch on public.till_sessions(branch_id, opened_at desc);

-- Cash that moves inside the branch. No till on one side means the vault.
create table if not exists public.till_moves (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'TMV-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  branch_id uuid not null references public.branches(id) on delete restrict,
  from_session uuid references public.till_sessions(id) on delete restrict,
  to_session uuid references public.till_sessions(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  note text,
  asked_by uuid references public.profiles(id) on delete set null,
  asked_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  check (from_session is distinct from to_session)
);
create index if not exists idx_till_moves_from on public.till_moves(from_session);
create index if not exists idx_till_moves_to on public.till_moves(to_session);
create index if not exists idx_till_moves_branch on public.till_moves(branch_id, asked_at desc);

alter table public.transactions add column if not exists till_session_id uuid references public.till_sessions(id) on delete restrict;
create index if not exists idx_transactions_till on public.transactions(till_session_id) where till_session_id is not null;

-- The browser reaches these tables only through the functions below.
do $$ declare t text; begin
  foreach t in array array['tills', 'till_sessions', 'till_moves'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
    execute format('drop trigger if exists trg_audit on public.%I', t);
  end loop;
end $$;
create trigger trg_audit after insert or update on public.tills for each row execute function public.write_audit_log('Till');
create trigger trg_audit after insert or update on public.till_sessions for each row execute function public.write_audit_log('Till session');
create trigger trg_audit after insert or update on public.till_moves for each row execute function public.write_audit_log('Cash move');

/* ---------- the ledger, with the differences found in tills ---------- */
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
select c.id, x.at, (x.at at time zone 'Africa/Addis_Ababa')::date, c.number, 'cost', c.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, c.amount, l.kind
from public.branch_costs c
cross join lateral (values (case when c.paid_on = (c.reviewed_at at time zone 'Africa/Addis_Ababa')::date then c.reviewed_at else (c.paid_on + time '12:00') at time zone 'Africa/Addis_Ababa' end, true), (c.cancelled_at, false)) as x(at, pays)
cross join lateral (values (case when c.is_asset then 'Equipment' else c.type_name end, case when c.is_asset then 'Asset' else 'Expense' end, case when x.pays then 'Debit' else 'Credit' end, case when c.is_asset then 'equipment' else 'cost' end), (c.method, 'Asset', case when x.pays then 'Credit' else 'Debit' end, 'cost')) as l(head, class, side, kind)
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
where p.status = 'Completed'
union all
-- The yearly loss of value of equipment, on the last day of the year. Old equipment comes into the books with its first loss.
select e.id, (e.ends_on + time '12:00') at time zone 'Africa/Addis_Ababa', e.ends_on, e.number, 'equipment', e.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, l.amount::numeric(14,2), 'equipment'
from public.equipment_losses e
cross join lateral (values ('Equipment', 'Asset', 'Debit', e.taken_in), ('Equipment owned before', 'Capital', 'Credit', e.taken_in), ('Loss of value of equipment', 'Expense', 'Debit', e.amount), ('Equipment', 'Asset', 'Credit', e.amount)) as l(head, class, side, amount)
where e.status = 'Completed' and l.amount > 0
union all
-- What was missing or too much when a till was counted. The line of the cash itself counts with the costs, so cash reports include it.
select t.id, t.counted_at, (t.counted_at at time zone 'Africa/Addis_Ababa')::date, t.number, 'till', t.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, abs(t.difference)::numeric(14,2), l.kind
from public.till_sessions t
cross join lateral (values (case when t.difference < 0 then 'Cash missing in tills' else 'Cash found too much in tills' end, case when t.difference < 0 then 'Expense' else 'Income' end, case when t.difference < 0 then 'Debit' else 'Credit' end, 'till'),
  ('Cash', 'Asset', case when t.difference < 0 then 'Credit' else 'Debit' end, 'cost')) as l(head, class, side, kind)
where t.status = 'Closed' and t.difference <> 0;

/* ---------- who may do what ---------- */
create or replace function public.may_keep_vault(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or (public.has_permission('cash.vault') and p_branch = public.my_branch());
$$;
create or replace function public.may_use_till(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or (p_branch = public.my_branch() and (public.has_permission('finance.deposit') or public.has_permission('finance.withdrawal')
    or public.has_permission('members.create_branch') or public.has_permission('finance.disburse_loan') or public.has_permission('branch.approve')));
$$;

/* ---------- how much cash is where ---------- */
create or replace function public.till_cash(p_session uuid) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((select sum(case when to_session = p_session then amount else -amount end) from public.till_moves where status = 'Completed' and p_session in (from_session, to_session)), 0)
    + coalesce((select sum(case when tx_type = 'deposit' or (tx_type = 'reversal' and balance_after > balance_before) then amount else -amount end) from public.transactions where till_session_id = p_session and status = 'Completed'), 0);
$$;
-- What can still be given away: less what is promised but not confirmed yet.
create or replace function public.till_free(p_session uuid) returns numeric language sql stable security definer set search_path = public as $$
  select public.till_cash(p_session) - coalesce((select sum(amount) from public.till_moves where status = 'Pending' and from_session = p_session), 0)
    - coalesce((select sum(t.amount) from public.transactions t left join public.transactions o on o.id = t.reverses where t.till_session_id = p_session and t.status = 'Pending' and (t.tx_type = 'withdrawal' or o.tx_type = 'deposit')), 0);
$$;
create or replace function public.vault_cash(p_branch uuid) returns numeric language sql stable security definer set search_path = public as $$
  select public.branch_cash(p_branch, public.business_today()) - coalesce((select sum(public.till_cash(s.id)) from public.till_sessions s where s.branch_id = p_branch and s.status <> 'Closed'), 0);
$$;
create or replace function public.lock_cash(p_branch uuid) returns void language sql security definer set search_path = public as $$
  select pg_advisory_xact_lock(hashtextextended('cash:' || p_branch, 0));
$$;

/* ---------- cash of members goes through the till of the officer ---------- */
create or replace function public.enforce_till() returns trigger language plpgsql security definer set search_path = public as $$
declare s public.till_sessions%rowtype; v_from text; v_out boolean; v_free numeric;
begin
  if tg_op = 'INSERT' then new.till_session_id := null; else new.till_session_id := old.till_session_id; end if;
  if coalesce(new.payment_gateway, 'Cash') <> 'Cash' or new.tx_type not in ('deposit', 'withdrawal', 'reversal') then return new; end if;
  if new.tx_type = 'reversal' then
    select tx_type into v_from from public.transactions where id = new.reverses;
    if v_from not in ('deposit', 'withdrawal') then return new; end if;
  end if;
  v_out := new.tx_type = 'withdrawal' or v_from = 'deposit';
  if tg_op = 'INSERT' then
    -- An entry for an earlier day is not in the till of today; it belongs to the vault.
    if new.entered_at is not null or new.status = 'Rejected' then return new; end if;
    select * into s from public.till_sessions where officer_id = new.maker_id and branch_id = new.branch_id and status = 'Open' for update;
    if s.id is null then
      if new.tx_type <> 'reversal' and (select (till_rules->>'need')::boolean from public.org_settings where id)
        and exists (select 1 from public.tills where branch_id = new.branch_id and is_active)
        and exists (select 1 from public.profiles where id = new.maker_id and role <> 'customer') then
        raise exception 'Open your till first, under Transaction, Tills' using errcode = '22023';
      end if;
      return new;
    end if;
    v_free := public.till_free(s.id);
    if v_out and v_free < new.amount then raise exception 'Your till has only % free. Ask for cash from the vault first', public.cost_money(greatest(v_free, 0)) using errcode = '22023'; end if;
    new.till_session_id := s.id;
  elsif new.till_session_id is not null and old.status = 'Pending' and new.status = 'Completed' then
    -- A till with waiting entries cannot be counted, so it is still open here.
    select * into s from public.till_sessions where id = new.till_session_id for update;
    if s.status <> 'Open' then raise exception 'The till of this entry is already counted' using errcode = '22023'; end if;
    if v_out and public.till_cash(s.id) < new.amount then raise exception 'The till has only % in cash', public.cost_money(greatest(public.till_cash(s.id), 0)) using errcode = '22023'; end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_till on public.transactions;
create trigger trg_till before insert or update of status on public.transactions for each row execute function public.enforce_till();

-- Costs and payments to other branches are paid from the vault, so the money must be there and not in a till.
create or replace function public.enforce_vault() returns trigger language plpgsql security definer set search_path = public as $$
declare n jsonb := to_jsonb(new); v_branch uuid := coalesce(n->>'branch_id', n->>'from_branch')::uuid;
begin
  if n->>'method' <> 'Cash' or n->>'status' not in ('Pending', 'Completed') or (tg_op = 'UPDATE' and to_jsonb(old)->>'status' <> 'Pending') then return new; end if;
  if exists (select 1 from public.till_sessions where branch_id = v_branch and status <> 'Closed') and public.vault_cash(v_branch) < new.amount then
    raise exception 'The vault has only % in cash. Take cash back from a till first', public.cost_money(greatest(public.vault_cash(v_branch), 0)) using errcode = '22023';
  end if;
  return new;
end $$;
drop trigger if exists trg_vault on public.branch_costs;
create trigger trg_vault before insert or update of status on public.branch_costs for each row execute function public.enforce_vault();
drop trigger if exists trg_vault on public.branch_settlements;
create trigger trg_vault before insert or update of status on public.branch_settlements for each row execute function public.enforce_vault();

/* ---------- the list of tills ---------- */
create or replace function public.save_till(p_id uuid, p_branch uuid, p_name text, p_active boolean default true) returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_branch uuid := p_branch;
begin
  if p_id is not null then select branch_id into v_branch from public.tills where id = p_id for update; end if;
  if v_branch is null or not exists (select 1 from public.branches where id = v_branch and is_active) then raise exception 'Choose the branch' using errcode = '22023'; end if;
  if not public.may_keep_vault(v_branch) then raise exception 'The person who keeps the vault changes the tills' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_name, ''))) not between 2 and 40 then raise exception 'Write the name of the till, 2 to 40 characters' using errcode = '22023'; end if;
  if exists (select 1 from public.tills where branch_id = v_branch and lower(name) = lower(btrim(p_name)) and id is distinct from p_id) then raise exception 'This branch already has a till with this name' using errcode = '22023'; end if;
  if p_id is null then
    insert into public.tills(branch_id, name, created_by) values (v_branch, btrim(p_name), auth.uid()) returning id into v_id; return v_id;
  end if;
  if not coalesce(p_active, true) and exists (select 1 from public.till_sessions where till_id = p_id and status <> 'Closed') then raise exception 'Count and close this till first' using errcode = '22023'; end if;
  update public.tills set name = btrim(p_name), is_active = coalesce(p_active, true) where id = p_id;
  return p_id;
end $$;

/* ---------- cash between the vault and the tills ---------- */
-- ask: from the vault to my till. give: from my till to the vault, or to the till of a colleague.
create or replace function public.move_cash(p_session uuid, p_kind text, p_amount numeric, p_to uuid default null, p_note text default null) returns uuid language plpgsql security definer set search_path = public as $$
declare s public.till_sessions%rowtype; o public.till_sessions%rowtype; v_id uuid; v_amt numeric := round(p_amount, 2); v_who text; v_to uuid[];
begin
  select * into s from public.till_sessions where id = p_session;
  if s.id is null or not public.may_use_till(s.branch_id) or not (s.officer_id = auth.uid() or public.is_super_admin()) then raise exception 'This is not your till' using errcode = '42501'; end if;
  perform public.lock_cash(s.branch_id); perform public.assert_cash_open(s.branch_id);
  select * into s from public.till_sessions where id = p_session for update;
  if s.status <> 'Open' then raise exception 'This till is not open' using errcode = '22023'; end if;
  if p_kind is null or p_kind not in ('ask', 'give') then raise exception 'Choose where the cash goes' using errcode = '22023'; end if;
  if v_amt is null or v_amt <= 0 or v_amt > 99999999999 then raise exception 'Enter the amount' using errcode = '22023'; end if;
  if length(coalesce(p_note, '')) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  select full_name into v_who from public.profiles where id = auth.uid();
  if p_kind = 'give' then
    if public.till_free(s.id) < v_amt then raise exception 'This till has only % free', public.cost_money(greatest(public.till_free(s.id), 0)) using errcode = '22023'; end if;
    if p_to is not null then
      select * into o from public.till_sessions where id = p_to;
      if o.id is null or o.branch_id <> s.branch_id or o.status <> 'Open' or o.id = s.id then raise exception 'Choose an open till of this branch' using errcode = '22023'; end if;
    end if;
  elsif p_to is not null then raise exception 'Cash is asked from the vault' using errcode = '22023';
  end if;
  insert into public.till_moves(branch_id, from_session, to_session, amount, note, asked_by)
  values (s.branch_id, case when p_kind = 'give' then s.id end, case when p_kind = 'ask' then s.id else p_to end, v_amt, nullif(btrim(coalesce(p_note, '')), ''), auth.uid()) returning id into v_id;
  v_to := case when o.id is not null then array[o.officer_id] else array_remove(public.staff_who_can('cash.vault', s.branch_id), auth.uid()) end;
  perform public.notify_users(v_to, 'waiting_tx', case when p_kind = 'ask' then 'Cash asked from the vault' else 'Cash to receive' end, v_who || ', ' || public.cost_money(v_amt) || '. Open Transaction, Tills.', v_id);
  return v_id;
end $$;

create or replace function public.may_review_move(m public.till_moves) returns boolean language sql stable security definer set search_path = public as $$
  select case when m.from_session is not null and m.to_session is not null then public.is_super_admin() or exists (select 1 from public.till_sessions where id = m.to_session and officer_id = auth.uid())
    else public.may_keep_vault(m.branch_id) end;
$$;

create or replace function public.review_move(p_id uuid, p_yes boolean, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare m public.till_moves%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_cash numeric;
begin
  if not exists (select 1 from public.current_active_profile() x where x.role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into m from public.till_moves where id = p_id;
  if m.id is null then raise exception 'This cash is not waiting' using errcode = '22023'; end if;
  perform public.lock_cash(m.branch_id);
  select * into m from public.till_moves where id = p_id for update;
  if m.status <> 'Pending' then raise exception 'This cash is not waiting' using errcode = '22023'; end if;
  if not public.may_review_move(m) and (coalesce(p_yes, false) or m.asked_by is distinct from auth.uid()) then
    raise exception '%', case when m.from_session is null then 'The person who keeps the vault gives this cash' else 'The person who receives the cash confirms it' end using errcode = '42501';
  end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.till_moves set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = m.id;
    if m.asked_by is distinct from auth.uid() then perform public.notify_users(array[m.asked_by], 'result', 'Cash not moved', m.number || ': ' || v_note, m.id); end if;
    return;
  end if;
  if m.asked_by = public.second_person() then raise exception 'You asked for this, so another person must confirm it' using errcode = '42501'; end if;
  perform public.assert_cash_open(m.branch_id);
  if m.from_session is null then
    v_cash := public.vault_cash(m.branch_id);
    if v_cash < m.amount then raise exception 'The vault has only % in cash', public.cost_money(greatest(v_cash, 0)) using errcode = '22023'; end if;
  elsif public.till_cash(m.from_session) < m.amount then raise exception 'The till does not have this cash any more' using errcode = '22023'; end if;
  update public.till_moves set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = m.id;
  if m.asked_by is distinct from auth.uid() then perform public.notify_users(array[m.asked_by], 'result', 'Cash moved', m.number || ', ' || public.cost_money(m.amount) || '.', m.id); end if;
end $$;

/* ---------- opening, counting and closing a till ---------- */
create or replace function public.open_till(p_till uuid, p_amount numeric default 0, p_note text default null) returns uuid language plpgsql security definer set search_path = public as $$
declare t public.tills%rowtype; v_id uuid; v_name text;
begin
  select * into t from public.tills where id = p_till;
  if t.id is null or not t.is_active then raise exception 'Choose a till' using errcode = '22023'; end if;
  if not public.may_use_till(t.branch_id) then raise exception 'Your access does not include this till' using errcode = '42501'; end if;
  perform public.lock_cash(t.branch_id); perform public.assert_cash_open(t.branch_id);
  if p_amount is null or p_amount < 0 then raise exception 'Enter the amount' using errcode = '22023'; end if;
  select p.full_name into v_name from public.till_sessions s join public.profiles p on p.id = s.officer_id where s.till_id = t.id and s.status <> 'Closed';
  if found then raise exception '% is in use by %', t.name, v_name using errcode = '22023'; end if;
  if exists (select 1 from public.till_sessions where officer_id = auth.uid() and branch_id = t.branch_id and status <> 'Closed') then raise exception 'You already have a till. Count and close it first' using errcode = '22023'; end if;
  insert into public.till_sessions(till_id, branch_id, officer_id) values (t.id, t.branch_id, auth.uid()) returning id into v_id;
  if round(p_amount, 2) > 0 then perform public.move_cash(v_id, 'ask', p_amount, null, p_note); end if;
  return v_id;
end $$;

-- p_notes: how many of each banknote, and the coins as an amount.
create or replace function public.count_till(p_session uuid, p_notes jsonb, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare s public.till_sessions%rowtype; k text; v text; v_sum numeric := 0; v_exp numeric; n integer; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_till text;
begin
  select * into s from public.till_sessions where id = p_session;
  if s.id is null or not ((s.officer_id = auth.uid() and public.may_use_till(s.branch_id)) or public.may_keep_vault(s.branch_id)) then raise exception 'This is not your till' using errcode = '42501'; end if;
  perform public.lock_cash(s.branch_id);
  select * into s from public.till_sessions where id = p_session for update;
  if s.status <> 'Open' then raise exception 'This till is not open' using errcode = '22023'; end if;
  if jsonb_typeof(p_notes) is distinct from 'object' then raise exception 'Count the banknotes' using errcode = '22023'; end if;
  for k, v in select * from jsonb_each_text(p_notes) loop
    if coalesce(v, '') = '' then continue; end if;
    if k = 'coins' then
      if v !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then raise exception 'Enter the coins as an amount' using errcode = '22023'; end if;
      v_sum := v_sum + v::numeric;
    elsif k in ('200', '100', '50', '10', '5', '1') then
      if v !~ '^[0-9]{1,7}$' then raise exception 'Enter how many banknotes of ETB % there are', k using errcode = '22023'; end if;
      v_sum := v_sum + k::numeric * v::numeric;
    else raise exception 'Unknown banknote' using errcode = '22023'; end if;
  end loop;
  select count(*) into n from public.till_moves where status = 'Pending' and s.id in (from_session, to_session);
  if n > 0 then raise exception 'Cash of this till still waits for confirmation' using errcode = '22023'; end if;
  select count(*) into n from public.transactions where till_session_id = s.id and status = 'Pending';
  if n > 0 then raise exception '%', n || case n when 1 then ' transaction of this till still waits' else ' transactions of this till still wait' end || ' for a second person' using errcode = '22023'; end if;
  v_exp := public.till_cash(s.id);
  if v_sum <> v_exp and length(coalesce(v_note, '')) < 5 then
    raise exception 'The system has % in this till and you counted %. Count again, or write what explains the difference', public.cost_money(v_exp), public.cost_money(v_sum) using errcode = '22023';
  end if;
  if length(v_note) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  update public.till_sessions set status = 'Counted', notes = p_notes, counted = v_sum, expected = v_exp, note = v_note, counted_by = auth.uid(), counted_at = now(), reviewed_by = null, reviewed_at = null, review_note = null where id = s.id;
  select name into v_till from public.tills where id = s.till_id;
  perform public.notify_users(array_remove(public.staff_who_can('cash.vault', s.branch_id), auth.uid()), 'waiting_tx', 'Till count to check', v_till || ', ' || public.cost_money(v_sum) || case when v_sum < v_exp then ', ' || public.cost_money(v_exp - v_sum) || ' missing' when v_sum > v_exp then ', ' || public.cost_money(v_sum - v_exp) || ' too much' else '' end || '. Open Transaction, Tills.', s.id);
  return jsonb_build_object('counted', v_sum, 'expected', v_exp);
end $$;

-- Yes: the counted cash goes back to the vault, and a difference is booked. No: the till is open again and must be counted once more.
create or replace function public.review_till(p_session uuid, p_yes boolean, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare s public.till_sessions%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  select * into s from public.till_sessions where id = p_session;
  if s.id is null or not (public.may_keep_vault(s.branch_id) or (not coalesce(p_yes, false) and s.counted_by = auth.uid() and public.may_use_till(s.branch_id))) then raise exception 'The person who keeps the vault checks the count' using errcode = '42501'; end if;
  perform public.lock_cash(s.branch_id);
  select * into s from public.till_sessions where id = p_session for update;
  if s.status <> 'Counted' then raise exception 'This till is not waiting for a check' using errcode = '22023'; end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.till_sessions set status = 'Open', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = s.id;
    if s.officer_id <> auth.uid() then perform public.notify_users(array[s.officer_id], 'result', 'Count the till again', v_note, s.id); end if;
    return;
  end if;
  if public.second_person() in (s.officer_id, s.counted_by) then raise exception 'This is your own till or count, so another person must check it' using errcode = '42501'; end if;
  update public.till_sessions set status = 'Closed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = s.id;
  if s.officer_id <> auth.uid() then perform public.notify_users(array[s.officer_id], 'result', 'Till closed', s.number || ', ' || public.cost_money(s.counted) || ' is back in the vault.', s.id); end if;
end $$;

/* ---------- what the screen shows ---------- */
create or replace function public.till_page(p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_all boolean := public.is_super_admin(); b uuid := public.my_branch(); v_see boolean;
begin
  if not exists (select 1 from public.current_active_profile() x where x.role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  if v_all then b := p_branch;
  elsif b is null or (p_branch is not null and p_branch <> b) then raise exception 'You can only see your own branch' using errcode = '42501'; end if;
  -- Tellers see their own till. The vault and the other tills are for who keeps the vault, reads reports or audits.
  v_see := v_all or public.may_keep_vault(b) or public.has_permission('branch.reports') or public.has_permission('audit.read_only');
  if not v_see and not public.may_use_till(b) then raise exception 'Your access does not include tills' using errcode = '42501'; end if;
  return jsonb_build_object('see', v_see, 'need', (select (till_rules->>'need')::boolean from public.org_settings where id),
    'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'keep', public.may_keep_vault(x.id), 'use', public.may_use_till(x.id),
        'closed', exists (select 1 from public.period_closings c where c.kind = 'day' and c.branch_id = x.id and c.starts_on = public.business_today() and c.status in ('Pending', 'Completed')),
        'cash', case when v_see then public.branch_cash(x.id, public.business_today()) end, 'vault', case when v_see then public.vault_cash(x.id) end) order by x.name), '[]')
      from public.branches x where x.is_active and (b is null or x.id = b)),
    'tills', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'branch', t.branch_id, 'name', t.name, 'active', t.is_active, 'session', s.id, 'status', s.status, 'officer', p.full_name, 'mine', coalesce(s.officer_id = auth.uid(), false),
        'opened_at', s.opened_at, 'number', s.number) || case when s.id is not null and (v_see or s.officer_id = auth.uid()) then jsonb_build_object('cash', public.till_cash(s.id), 'free', public.till_free(s.id), 'counted', s.counted, 'expected', s.expected, 'difference', s.difference, 'notes', s.notes, 'note', s.note, 'review_note', s.review_note,
          'own', coalesce(public.second_person() in (s.officer_id, s.counted_by), false), 'counted_mine', coalesce(s.counted_by = auth.uid(), false),
          'in', (select coalesce(sum(amount), 0) from public.transactions where till_session_id = s.id and status = 'Completed' and tx_type = 'deposit'), 'out', (select coalesce(sum(amount), 0) from public.transactions where till_session_id = s.id and status = 'Completed' and tx_type = 'withdrawal'),
          'waiting', (select count(*) from public.transactions where till_session_id = s.id and status = 'Pending')) else '{}' end order by t.name), '[]')
      from public.tills t left join public.till_sessions s on s.till_id = t.id and s.status <> 'Closed' left join public.profiles p on p.id = s.officer_id where b is null or t.branch_id = b),
    'moves', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'number', m.number, 'branch', m.branch_id, 'from', coalesce(ft.name, 'Vault'), 'to', coalesce(tt.name, 'Vault'), 'amount', m.amount, 'note', m.note, 'by', p.full_name, 'at', m.asked_at,
        'mine', coalesce(m.asked_by = auth.uid(), false), 'own', coalesce(m.asked_by = public.second_person(), false), 'can', public.may_review_move(m), 'ask', m.from_session is null) order by m.asked_at), '[]')
      from public.till_moves m left join public.till_sessions f on f.id = m.from_session left join public.tills ft on ft.id = f.till_id left join public.till_sessions o on o.id = m.to_session left join public.tills tt on tt.id = o.till_id left join public.profiles p on p.id = m.asked_by
      where m.status = 'Pending' and (b is null or m.branch_id = b) and (v_see or m.asked_by = auth.uid() or o.officer_id = auth.uid())),
    'history', (select coalesce(jsonb_agg(to_jsonb(q) order by q.counted_at desc), '[]') from (select s.id, s.number, t.name as till, x.name as branch, p.full_name as officer, s.opened_at, s.counted_at, s.counted, s.expected, s.difference, s.note, r.full_name as reviewer
      from public.till_sessions s join public.tills t on t.id = s.till_id join public.branches x on x.id = s.branch_id join public.profiles p on p.id = s.officer_id left join public.profiles r on r.id = s.reviewed_by
      where s.status = 'Closed' and (b is null or s.branch_id = b) and (v_see or s.officer_id = auth.uid()) order by s.counted_at desc limit 40) q));
end $$;

-- Everything that happened in one till, from opening to the count.
create or replace function public.till_detail(p_session uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.till_sessions%rowtype;
begin
  select * into s from public.till_sessions where id = p_session;
  if s.id is null or not exists (select 1 from public.current_active_profile() x where x.role <> 'customer') or not (s.officer_id = auth.uid() or public.may_keep_vault(s.branch_id) or (s.branch_id = public.my_branch() and (public.has_permission('branch.reports') or public.has_permission('audit.read_only')))) then
    raise exception 'Your access does not include this till' using errcode = '42501';
  end if;
  return jsonb_build_object('number', s.number, 'till', (select name from public.tills where id = s.till_id), 'branch', (select name from public.branches where id = s.branch_id), 'officer', (select full_name from public.profiles where id = s.officer_id), 'status', s.status, 'opened_at', s.opened_at,
    'cash', public.till_cash(s.id), 'counted', s.counted, 'expected', s.expected, 'difference', s.difference, 'notes', s.notes, 'note', s.note, 'counted_at', s.counted_at, 'counter', (select full_name from public.profiles where id = s.counted_by),
    'reviewer', (select full_name from public.profiles where id = s.reviewed_by), 'reviewed_at', s.reviewed_at, 'review_note', s.review_note,
    'lines', (select coalesce(jsonb_agg(jsonb_build_array(at, what, ref, status, amount) order by at), '[]') from (
      select coalesce(m.reviewed_at, m.asked_at) as at, case when m.to_session = s.id then 'From ' || coalesce(ft.name, 'the vault') else 'To ' || coalesce(tt.name, 'the vault') end as what, m.number as ref, m.status, case when m.to_session = s.id then m.amount else -m.amount end as amount
        from public.till_moves m left join public.till_sessions f on f.id = m.from_session left join public.tills ft on ft.id = f.till_id left join public.till_sessions o on o.id = m.to_session left join public.tills tt on tt.id = o.till_id where s.id in (m.from_session, m.to_session)
      union all select t.created_at, case t.tx_type when 'deposit' then 'Deposit, ' when 'withdrawal' then 'Withdrawal, ' else 'Reversal, ' end || m.full_name, t.tx_ref, t.status, case when t.tx_type = 'deposit' or o.tx_type = 'withdrawal' then t.amount else -t.amount end
        from public.transactions t join public.members m on m.id = t.member_id left join public.transactions o on o.id = t.reverses where t.till_session_id = s.id) q));
end $$;

create or replace function public.save_till_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if jsonb_typeof(p->'need') is distinct from 'boolean' then raise exception 'Choose yes or no' using errcode = '22023'; end if;
  if coalesce(p->>'liquidity', '') !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$' or (p->>'liquidity')::numeric > 100 then raise exception 'The part of the savings to keep is between 0 and 100%%' using errcode = '22023'; end if;
  update public.org_settings set till_rules = jsonb_build_object('need', (p->>'need')::boolean), liquidity_min = (p->>'liquidity')::numeric, updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- three reports, in the same form as run_report ---------- */
create or replace function public.money_report(p_id text, p_branch uuid default null, p_from date default null, p_to date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); v_to date := coalesce(p_to, public.business_today()); v_from date := coalesce(p_from, date_trunc('month', coalesce(p_to, public.business_today()))::date);
  a timestamptz; z timestamptz; y timestamptz; c jsonb; r jsonb; tot jsonb; v_min numeric;
begin
  if not (public.is_super_admin() or public.has_permission('branch.reports') or public.has_permission('audit.read_only')) then raise exception 'Your access does not include reports' using errcode = '42501'; end if;
  if not public.balances_visible() then raise exception 'Balances are hidden for your access' using errcode = '42501'; end if;
  if v_from > v_to then raise exception 'The first date must be before the last date' using errcode = '22023'; end if;
  a := v_from::timestamp at time zone 'Africa/Addis_Ababa'; z := (v_to + 1)::timestamp at time zone 'Africa/Addis_Ababa';

  if p_id = 'balance_sheet' then
    c := '[["Group","text"],["Account","text"],["Amount (ETB)","money"]]';
    y := public.report_start('year', v_to)::timestamp at time zone 'Africa/Addis_Ababa';
    -- v is what Vertex has; the other groups are counted the other way round.
    with q as (select head, class, created_at >= y as now, sum(case side when 'Debit' then amount else -amount end) as v from public.ledger_lines where created_at < z and (b is null or branch_id = b) group by 1, 2, 3),
    g as (select 1 as o, 'What Vertex has' as grp, head, sum(v) as amt from q where class = 'Asset' group by head
      union all select case when sum(v) > 0 then 1 else 3 end, case when sum(v) > 0 then 'What Vertex has' else 'What Vertex owes' end, case when sum(v) > 0 then 'Owed by other branches' else 'Owed to other branches' end, abs(sum(v)) from q where class = 'Transfers'
      union all select 3, 'What Vertex owes', head, -sum(v) from q where class = 'Liability' group by head
      union all select 5, 'Capital of the members', head, -sum(v) from q where class = 'Capital' group by head
      union all select 6, 'Capital of the members', case when now then 'Profit of this financial year' else 'Profit of earlier years' end, -sum(v) from q where class in ('Income', 'Expense') group by now),
    l as (select * from g where amt <> 0
      union all select 2, 'What Vertex has', 'All that Vertex has', coalesce(sum(amt) filter (where o = 1), 0) from g
      union all select 4, 'What Vertex owes', 'All that Vertex owes', coalesce(sum(amt) filter (where o = 3), 0) from g
      union all select 7, 'Capital of the members', 'All capital', coalesce(sum(amt) filter (where o > 3), 0) from g)
    select jsonb_agg(jsonb_build_array(grp, head, amt) order by o, amt desc, head), (select jsonb_build_array('Owed and capital together', '', coalesce(sum(amt) filter (where o > 1), 0)) from g) into r, tot from l;
  elsif p_id = 'cash_flow' then
    c := '[["Group","text"],["What","text"],["Money in (ETB)","money"],["Money out (ETB)","money"]]';
    with q as (select l.created_at, l.side, l.amount, l.tx_type, l.kind, case when l.kind = 'deposit' then 1 when l.kind = 'withdrawal' then 2 when l.kind = 'settlement' then 6 when l.tx_type = 'till' then 5 when bc.is_asset then 4 else 3 end as o
      from public.ledger_lines l left join public.branch_costs bc on l.tx_type = 'cost' and bc.id = l.tx_id
      where l.class = 'Asset' and l.kind in ('deposit', 'withdrawal', 'settlement', 'cost') and l.created_at < z and (b is null or l.branch_id = b)),
    s as (select coalesce(sum(case side when 'Debit' then amount else -amount end) filter (where created_at < a), 0) as was, coalesce(sum(case side when 'Debit' then amount else -amount end), 0) as is_now from q),
    -- A correction takes money off the line it corrects.
    n as (select o, coalesce(sum(amount) filter (where side = 'Debit'), 0) as i, coalesce(sum(amount) filter (where side = 'Credit'), 0) as w from q where created_at >= a group by o),
    l as (select 0 as o, 'Start' as g, 'Money on the first day' as what, was as i, null::numeric as w from s
      union all select o, case when o < 3 then 'Members' when o = 4 then 'Equipment' when o = 6 then 'Between branches' else 'Running Vertex' end,
        (array['Deposits of members', 'Withdrawals of members', 'Running costs', 'Equipment bought', 'Differences found in tills', 'Payments between branches'])[o],
        case when o = 1 then i - w when o in (2, 3, 4) then null else i end, case when o = 1 then null when o in (2, 3, 4) then w - i else w end from n)
    select jsonb_agg(jsonb_build_array(g, what, i, w) order by o), (select jsonb_build_array('Money on the last day', '', is_now, '') from s) into r, tot from l;
  elsif p_id = 'liquidity' then
    c := '[["Branch","text"],["Cash (ETB)","money"],["Banks and wallets (ETB)","money"],["Savings (ETB)","money"],["Needed (ETB)","money"],["More than needed (ETB)","money"],["Part of the savings","text"],["Result","text"]]';
    select liquidity_min into v_min from public.org_settings where id;
    with q as (select br.name, coalesce(sum(case side when 'Debit' then amount else -amount end) filter (where l.class = 'Asset' and l.head = 'Cash'), 0) as cash,
        coalesce(sum(case side when 'Debit' then amount else -amount end) filter (where l.class = 'Asset' and l.head <> 'Cash' and l.kind in ('deposit', 'withdrawal', 'settlement', 'cost')), 0) as bank,
        coalesce(sum(case side when 'Credit' then amount else -amount end) filter (where l.class = 'Liability'), 0) as sav
      from public.branches br join public.ledger_lines l on l.branch_id = br.id where l.created_at < z and (b is null or br.id = b) group by br.id, br.name),
    t as (select 0 as o, * from q union all select 1, 'Total', sum(cash), sum(bank), sum(sav) from q having count(*) > 0),
    x as (select o, jsonb_build_array(name, cash, bank, sav, round(sav * v_min / 100, 2), cash + bank - round(sav * v_min / 100, 2), case when sav > 0 then round((cash + bank) * 100 / sav, 1) || '%' else 'No savings' end,
        case when cash + bank >= round(sav * v_min / 100, 2) then 'Enough' else 'Too little' end) as v from t)
    select jsonb_agg(v order by v->>0) filter (where o = 0), (array_agg(v) filter (where o = 1))[1] into r, tot from x;
  else raise exception 'Unknown report' using errcode = '22023'; end if;
  return jsonb_build_object('columns', c, 'rows', coalesce(r, '[]'), 'total', case when r is null then null else tot end, 'from', v_from, 'to', v_to, 'cut', false);
end $$;

revoke all on function public.may_keep_vault(uuid), public.may_use_till(uuid), public.till_cash(uuid), public.till_free(uuid), public.vault_cash(uuid), public.lock_cash(uuid), public.enforce_till(), public.enforce_vault(), public.may_review_move(public.till_moves),
  public.save_till(uuid, uuid, text, boolean), public.move_cash(uuid, text, numeric, uuid, text), public.review_move(uuid, boolean, text), public.open_till(uuid, numeric, text), public.count_till(uuid, jsonb, text), public.review_till(uuid, boolean, text),
  public.till_page(uuid), public.till_detail(uuid), public.save_till_rules(jsonb), public.money_report(text, uuid, date, date) from public, anon, authenticated;
grant execute on function public.save_till(uuid, uuid, text, boolean), public.move_cash(uuid, text, numeric, uuid, text), public.review_move(uuid, boolean, text), public.open_till(uuid, numeric, text), public.count_till(uuid, jsonb, text), public.review_till(uuid, boolean, text),
  public.till_page(uuid), public.till_detail(uuid), public.save_till_rules(jsonb), public.money_report(text, uuid, date, date) to authenticated;

/* ---------- existing functions, with the tills ---------- */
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
  select string_agg(q.name, ', ' order by q.name) into v from public.till_sessions x join public.tills q on q.id = x.till_id where x.status <> 'Closed' and x.opened_at < z and (p_branch is null or x.branch_id = p_branch);
  if v is not null then return 'These tills are not counted and checked yet: ' || v; end if;
  if p_kind = 'month' and p_branch is not null and (select (loan_provision->>'month')::boolean from public.org_settings where id) and public.provision_missing(p_branch, v_end - 1) then
    return 'The money for bad loans up to ' || to_char(v_end - 1, 'DD Mon YYYY') || ' is not set aside yet. Finance does it under Bad Loans';
  end if;
  if exists (select 1 from public.equipment_losses where status = 'Pending' and ends_on >= p_start and ends_on < v_end and (p_branch is null or branch_id = p_branch)) then return 'The loss of value of equipment still waits for approval, under Finance, Asset Management'; end if;
  if p_kind = 'month' and p_branch is not null and public.report_start('year', v_end) = v_end and public.equipment_missing(p_branch, public.report_start('year', p_start)) then
    return 'The loss of value of equipment of this year is not counted yet. Finance does it under Asset Management';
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
    'tills', (select count(*) from public.till_moves m where m.status = 'Pending' and m.asked_by is distinct from public.second_person() and public.may_review_move(m))
      + (select count(*) from public.till_sessions s where s.status = 'Counted' and public.may_keep_vault(s.branch_id) and not coalesce(public.second_person() in (s.officer_id, s.counted_by), false)),
    'reserves', case when public.is_super_admin() then (select count(*) from public.year_reserves where status = 'Pending') else 0 end,
    'postings', case when public.is_super_admin() then (select count(*) from public.posting_runs where status = 'Pending') else 0 end,
    'recoveries', (select count(*) from public.collateral_recoveries c where (c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)) or (c.status = 'Approved' and public.may_pay_loan(c.branch_id))),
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
