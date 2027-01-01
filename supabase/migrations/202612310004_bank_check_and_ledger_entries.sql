-- Two parts for the accountants.
-- 1. Ledger entries by hand: one person writes them, another approves, and only then they are in the ledger. A wrong entry is corrected with the opposite entry, never deleted.
-- 2. Bank check: the statement of a bank or wallet is compared with the ledger. What fits is matched, what is left is shown, and another person approves the result.
-- Savings, shares, loans, cash, equipment and money between branches always come from their own screens, so an entry by hand cannot touch them.
-- Idempotent: safe to re-run.

do $$ begin
  if not exists (select 1 from public.permission_catalog where permission = 'finance.books') then
    insert into public.permission_catalog (permission, module, label, sort) values ('finance.books', 'Payments', 'Write ledger entries and compare bank statements, for approval', 28);
    insert into public.role_permissions (role, permission) values ('finance_officer', 'finance.books') on conflict do nothing;
    insert into public.user_group_permissions (group_id, permission) select group_id, 'finance.books' from public.user_group_permissions where permission = 'finance.costs' on conflict do nothing;
  end if;
end $$;

/* ---------- ledger accounts that are not made by a transaction ---------- */
create table if not exists public.ledger_accounts (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 3 and 60),
  class text not null check (class in ('Asset', 'Liability', 'Capital', 'Income', 'Expense')),
  is_active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);
create unique index if not exists idx_ledger_accounts_name on public.ledger_accounts(lower(name));
insert into public.ledger_accounts(name, class) select v.n, v.c from (values ('Money owed to Vertex', 'Asset'), ('Bills not paid yet', 'Liability'), ('To be cleared up', 'Liability'), ('Interest received from banks', 'Income'), ('Other income', 'Income'), ('Bank differences', 'Expense')) v(n, c)
where not exists (select 1 from public.ledger_accounts);

create table if not exists public.ledger_entries (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'JRN-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  branch_id uuid not null references public.branches(id) on delete restrict,
  day date not null,
  reason text not null check (length(btrim(reason)) between 10 and 300),
  paper text not null check (length(btrim(paper)) between 1 and 60),
  -- [{"head": "Bank Transfer", "class": "Asset", "side": "Debit", "amount": 100, "bank": true}]
  lines jsonb not null,
  amount numeric(14,2) not null check (amount > 0),
  reverses uuid references public.ledger_entries(id) on delete restrict,
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  prepared_by uuid references public.profiles(id) on delete set null default auth.uid(),
  prepared_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  check (status = 'Pending' or reviewed_at is not null)
);
create index if not exists idx_ledger_entries_branch on public.ledger_entries(branch_id, day);
create unique index if not exists idx_ledger_entries_reverses on public.ledger_entries(reverses) where status <> 'Rejected' and reverses is not null;

/* ---------- bank statements ---------- */
create table if not exists public.bank_statements (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'BNK-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  channel text not null check (channel in ('Bank Transfer', 'Telebirr SuperApp', 'CBE Birr', 'AwashBirr', 'Dashen Amole', 'Chapa Gateway')),
  -- Empty: one account for all branches.
  branch_id uuid references public.branches(id) on delete restrict,
  from_day date not null,
  to_day date not null check (to_day >= from_day),
  opening numeric(14,2) not null,
  closing numeric(14,2) not null,
  file_name text,
  status text not null default 'Open' check (status in ('Open', 'Waiting', 'Completed')),
  figures jsonb,
  note text,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  sent_by uuid references public.profiles(id) on delete set null,
  sent_at timestamptz,
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text
);
create unique index if not exists idx_bank_statements_days on public.bank_statements(channel, coalesce(branch_id, '00000000-0000-0000-0000-000000000000'), from_day);
create table if not exists public.bank_matches (
  id uuid primary key default gen_random_uuid(),
  statement_id uuid not null references public.bank_statements(id) on delete cascade,
  how text not null check (how in ('Reference', 'Amount and day', 'By hand', 'Cancelled in the ledger')),
  made_by uuid references public.profiles(id) on delete set null default auth.uid(),
  made_at timestamptz not null default now()
);
create index if not exists idx_bank_matches_statement on public.bank_matches(statement_id);
create table if not exists public.bank_lines (
  id uuid primary key default gen_random_uuid(),
  statement_id uuid not null references public.bank_statements(id) on delete cascade,
  row_no integer not null,
  day date not null,
  text text not null default '',
  reference text not null default '',
  -- Above 0: money that came in.
  amount numeric(14,2) not null check (amount <> 0),
  match_id uuid references public.bank_matches(id) on delete set null
);
create index if not exists idx_bank_lines_statement on public.bank_lines(statement_id, row_no);
create index if not exists idx_bank_lines_match on public.bank_lines(match_id) where match_id is not null;
-- The ledger side of a match. The key names one line of the ledger: entry and side.
create table if not exists public.bank_marks (
  book_key text primary key,
  match_id uuid not null references public.bank_matches(id) on delete cascade
);
create index if not exists idx_bank_marks_match on public.bank_marks(match_id);

do $$ declare t text; begin
  foreach t in array array['ledger_accounts', 'ledger_entries', 'bank_statements', 'bank_matches', 'bank_lines', 'bank_marks'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
    execute format('drop trigger if exists trg_audit on public.%I', t);
  end loop;
end $$;
create trigger trg_audit after insert or update on public.ledger_accounts for each row execute function public.write_audit_log('Ledger account');
create trigger trg_audit after insert or update on public.ledger_entries for each row execute function public.write_audit_log('Ledger entry');
create trigger trg_audit after insert or update or delete on public.bank_statements for each row execute function public.write_audit_log('Bank statement');

/* ---------- the ledger, with the entries by hand ---------- */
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
where t.status = 'Closed' and t.difference <> 0
union all
-- Entries by hand, approved by a second person. The line of a bank counts with the costs, so cash reports include it.
select j.id, case when j.day = (j.reviewed_at at time zone 'Africa/Addis_Ababa')::date then j.reviewed_at else (j.day + time '12:00') at time zone 'Africa/Addis_Ababa' end, j.day, j.number, 'journal', j.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, l.amount::numeric(14,2), case when l.bank then 'cost' else 'journal' end
from public.ledger_entries j cross join lateral jsonb_to_recordset(j.lines) as l(head text, class text, side text, amount numeric, bank boolean)
where j.status = 'Completed';

/* ---------- who may do what ---------- */
-- Without a branch: one bank account for all branches. Finance of the Head Office works on it.
-- coalesce: an empty answer means no. Otherwise "not empty" would let somebody pass.
create or replace function public.may_write_books(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(public.has_permission('finance.books') and case when p_branch is null then exists (select 1 from public.branches where id = public.my_branch() and office_type = 'Head Office') else p_branch = public.my_branch() end, false);
$$;
create or replace function public.may_approve_bank(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = any(public.my_gm_branches()), false) or coalesce(public.has_permission('branch.approve') and p_branch = public.my_branch(), false);
$$;
create or replace function public.may_read_books(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.may_write_books(p_branch) or public.may_approve_bank(p_branch) or coalesce(p_branch = public.my_branch() and (public.has_permission('branch.reports') or public.has_permission('audit.read_only')), false);
$$;
-- The same care for the rules of the tills and of the member page.
create or replace function public.may_keep_vault(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(public.has_permission('cash.vault') and p_branch = public.my_branch(), false);
$$;
create or replace function public.may_use_till(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = public.my_branch() and (public.has_permission('finance.deposit') or public.has_permission('finance.withdrawal')
    or public.has_permission('members.create_branch') or public.has_permission('finance.disburse_loan') or public.has_permission('branch.approve')), false);
$$;
create or replace function public.may_see_member(m public.members) returns boolean language sql stable security definer set search_path = public as $$
  select m.id is not null and (public.is_super_admin() or coalesce(m.branch_id = any(public.my_gm_branches()), false) or coalesce(m.branch_id = public.my_branch() and (public.has_permission('members.view_branch') or public.has_permission('audit.read_only')), false));
$$;

/* ---------- ledger entries ---------- */
create or replace function public.bank_channels() returns text[] language sql immutable set search_path = public as $$ select array['Bank Transfer', 'Telebirr SuperApp', 'CBE Birr', 'AwashBirr', 'Dashen Amole', 'Chapa Gateway'] $$;
-- The accounts an entry by hand may use.
create or replace function public.entry_heads() returns table(head text, class text, bank boolean) language sql stable security definer set search_path = public as $$
  select c, 'Asset', true from unnest(public.bank_channels()) c
  union all select x, 'Income', false from unnest(array['Fee income', 'Loan interest income']) x
  union all select name, 'Expense', false from public.register_items where kind = 'cost_type' and status = 'Active' and coalesce(data->>'asset', '') <> 'Yes'
  union all select name, a.class, false from public.ledger_accounts a where is_active;
$$;

create or replace function public.save_ledger_account(p_id uuid, p_name text, p_class text, p_active boolean default true) returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v text := btrim(coalesce(p_name, '')); a public.ledger_accounts%rowtype;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change this list' using errcode = '42501'; end if;
  if p_id is not null then
    select * into a from public.ledger_accounts where id = p_id for update;
    if a.id is null then raise exception 'Not found' using errcode = '22023'; end if;
    -- The name is in the entries, so it stays. Only its use for new entries changes.
    update public.ledger_accounts set is_active = coalesce(p_active, true) where id = p_id; return p_id;
  end if;
  if length(v) not between 3 and 60 then raise exception 'Write the name of the account, 3 to 60 characters' using errcode = '22023'; end if;
  if p_class is null or p_class not in ('Asset', 'Liability', 'Capital', 'Income', 'Expense') then raise exception 'Choose the group of the account' using errcode = '22023'; end if;
  if lower(v) like 'savings:%' or lower(v) = 'cash' or exists (select 1 from public.ledger_accounts where lower(name) = lower(v)) or exists (select 1 from public.entry_heads() h where lower(h.head) = lower(v)) or exists (select 1 from public.ledger_lines l where lower(l.head) = lower(v))
    or lower(v) in ('loans to members', 'share capital', 'transfers between accounts', 'equipment', 'legal reserve', 'profit set aside', 'dividends paid', 'loan losses', 'set aside for bad loans', 'cost of bad loans', 'interest paid on savings', 'loss of value of equipment', 'equipment owned before', 'written-off loans recovered', 'cash missing in tills', 'cash found too much in tills')
  then raise exception 'An account with this name already exists' using errcode = '22023'; end if;
  insert into public.ledger_accounts(name, class) values (v, p_class) returning id into v_id; return v_id;
end $$;

create or replace function public.entry_text(e public.ledger_entries) returns text language sql stable security definer set search_path = public as $$ select e.number || ', ' || public.cost_money(e.amount) || ': ' || left(e.reason, 80) $$;

create or replace function public.record_entry(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare v_branch uuid := coalesce(nullif(p->>'branch', '')::uuid, public.my_branch()); r public.ledger_entries%rowtype; e public.ledger_entries%rowtype; v_day date; v_why text; x jsonb; h record; v_lines jsonb := '[]'; v_dr numeric := 0; v_cr numeric := 0; v_amt numeric; v_gm boolean;
begin
  if nullif(p->>'reverses', '') is not null then
    select * into r from public.ledger_entries where id = (p->>'reverses')::uuid for update; v_branch := r.branch_id;
    if r.id is null or r.status <> 'Completed' then raise exception 'Only an approved entry can be corrected with the opposite entry' using errcode = '22023'; end if;
    if r.reverses is not null then raise exception 'This entry is already a correction. Write a new entry instead' using errcode = '22023'; end if;
    if exists (select 1 from public.ledger_entries where reverses = r.id and status <> 'Rejected') then raise exception 'The opposite entry already exists' using errcode = '22023'; end if;
  end if;
  if v_branch is null or not exists (select 1 from public.branches where id = v_branch) then raise exception 'Choose the branch' using errcode = '22023'; end if;
  if not public.may_write_books(v_branch) then raise exception 'The finance officer of the branch writes ledger entries' using errcode = '42501'; end if;
  if coalesce(p->>'day', '') !~ '^\d{4}-\d\d-\d\d$' then raise exception 'Choose the day' using errcode = '22023'; end if;
  v_day := (p->>'day')::date; if v_day > public.business_today() then raise exception 'This day has not come yet' using errcode = '22023'; end if;
  if v_day < public.business_today() - 366 then raise exception 'An entry can be dated up to one year back' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'reason', ''))) not between 10 and 300 then raise exception 'Write why this entry is needed, 10 to 300 characters' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'paper', ''))) not between 1 and 60 then raise exception 'Enter the number of the paper or bank reference' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('close:' || v_branch, 0));
  v_why := public.cost_day_blocked(v_branch, 'Bank Transfer', v_day); if v_why is not null then raise exception '%', v_why using errcode = '22023'; end if;
  if r.id is not null then
    select jsonb_agg(l || jsonb_build_object('side', case l->>'side' when 'Debit' then 'Credit' else 'Debit' end)) into v_lines from jsonb_array_elements(r.lines) l; v_dr := r.amount;
  else
    if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') not between 2 and 20 then raise exception 'An entry needs 2 to 20 lines' using errcode = '22023'; end if;
    for x in select * from jsonb_array_elements(p->'lines') loop
      select * into h from public.entry_heads() where head = x->>'head' limit 1;
      if h.head is null then raise exception 'Choose an account from the list: %', coalesce(nullif(x->>'head', ''), 'empty') using errcode = '22023'; end if;
      if exists (select 1 from jsonb_array_elements(v_lines) l where l->>'head' = h.head) then raise exception '% is used twice. Put it on one line', h.head using errcode = '22023'; end if;
      if coalesce(x->>'side', '') not in ('Debit', 'Credit') then raise exception 'Choose debit or credit for every line' using errcode = '22023'; end if;
      if coalesce(x->>'amount', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' or (x->>'amount')::numeric <= 0 then raise exception 'Enter the amount of every line' using errcode = '22023'; end if;
      v_amt := (x->>'amount')::numeric; if x->>'side' = 'Debit' then v_dr := v_dr + v_amt; else v_cr := v_cr + v_amt; end if;
      v_lines := v_lines || jsonb_build_object('head', h.head, 'class', h.class, 'side', x->>'side', 'amount', v_amt, 'bank', h.bank);
    end loop;
    if v_dr <> v_cr then raise exception 'Debit is % and credit is %. They must be equal', public.cost_money(v_dr), public.cost_money(v_cr) using errcode = '22023'; end if;
  end if;
  insert into public.ledger_entries(branch_id, day, reason, paper, lines, amount, reverses) values (v_branch, v_day, btrim(p->>'reason'), btrim(p->>'paper'), v_lines, v_dr, r.id) returning * into e;
  v_gm := v_dr > (select (cost_rules->>'gm_above')::numeric from public.org_settings where id);
  perform public.notify_users(array_remove(case when v_gm then array[public.general_manager_of(v_branch)] || public.super_admins() else public.staff_who_can('branch.approve', v_branch) end, auth.uid()), 'waiting_cost', 'Ledger entry to approve', public.entry_text(e) || '. Open Finance, Ledger Entries.', e.id);
  return jsonb_build_object('id', e.id, 'number', e.number, 'gm', v_gm);
end $$;

create or replace function public.review_entry(p_id uuid, p_yes boolean, p_note text default null) returns text language plpgsql security definer set search_path = public as $$
declare e public.ledger_entries%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_why text;
begin
  perform public.require_staff();
  select * into e from public.ledger_entries where id = p_id; if e.id is null then raise exception 'This entry is not waiting' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('close:' || e.branch_id, 0));
  select * into e from public.ledger_entries where id = p_id for update;
  if e.status <> 'Pending' then raise exception 'This entry is not waiting' using errcode = '22023'; end if;
  if not public.may_review_cost(e.branch_id, e.amount) and (coalesce(p_yes, false) or e.prepared_by is distinct from auth.uid()) then
    raise exception '%', case when e.amount > (select (cost_rules->>'gm_above')::numeric from public.org_settings where id) then 'The General Manager decides on an entry of this size' else 'The branch manager decides on this entry' end using errcode = '42501';
  end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.ledger_entries set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = e.id;
    if e.prepared_by is distinct from auth.uid() then perform public.notify_users(array[e.prepared_by], 'result', 'Ledger entry refused', e.number || ': ' || v_note, e.id); end if;
    return 'Rejected';
  end if;
  if e.prepared_by = public.second_person() then raise exception 'You wrote this entry, so another person must approve it' using errcode = '42501'; end if;
  v_why := public.cost_day_blocked(e.branch_id, 'Bank Transfer', e.day); if v_why is not null then raise exception '%', v_why using errcode = '22023'; end if;
  update public.ledger_entries set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = e.id;
  if e.prepared_by is distinct from auth.uid() then perform public.notify_users(array[e.prepared_by], 'result', 'Ledger entry approved', public.entry_text(e) || '.', e.id); end if;
  return 'Completed';
end $$;

create or replace function public.entry_page() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_all boolean := public.is_super_admin(); b uuid := public.my_branch(); v_mine uuid[] := public.my_gm_branches();
begin
  perform public.require_staff();
  if not v_all and not public.may_read_books(b) and cardinality(v_mine) = 0 then raise exception 'Your access does not include ledger entries' using errcode = '42501'; end if;
  return jsonb_build_object('can_write', v_all or public.may_write_books(b), 'admin', v_all, 'today', public.business_today(), 'gm_above', (select (cost_rules->>'gm_above')::numeric from public.org_settings where id),
    'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name) order by x.name), '[]') from public.branches x where x.is_active and (v_all or x.id = b)),
    'heads', (select coalesce(jsonb_agg(jsonb_build_object('head', h.head, 'class', h.class) order by h.class, h.head), '[]') from public.entry_heads() h),
    'accounts', case when v_all then (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'class', a.class, 'active', a.is_active) order by a.class, a.name), '[]') from public.ledger_accounts a) end,
    'rows', (select coalesce(jsonb_agg(x.j order by x.w desc, x.at desc), '[]') from (select e.status = 'Pending' as w, e.prepared_at as at, jsonb_build_object('id', e.id, 'number', e.number, 'branch', br.name, 'day', e.day, 'reason', e.reason, 'paper', e.paper, 'lines', e.lines, 'amount', e.amount, 'status', e.status, 'by', p.full_name, 'at', e.prepared_at, 'reviewer', r.full_name, 'reviewed_at', e.reviewed_at, 'note', e.review_note,
        'reverses', o.number, 'reversed', (select n.number from public.ledger_entries n where n.reverses = e.id and n.status <> 'Rejected'), 'can', e.status = 'Pending' and public.may_review_cost(e.branch_id, e.amount), 'own', coalesce(e.prepared_by = public.second_person(), false), 'mine', coalesce(e.prepared_by = auth.uid(), false), 'write', public.may_write_books(e.branch_id)) as j
      from public.ledger_entries e join public.branches br on br.id = e.branch_id left join public.profiles p on p.id = e.prepared_by left join public.profiles r on r.id = e.reviewed_by left join public.ledger_entries o on o.id = e.reverses
      where v_all or e.branch_id = any(v_mine) or (e.branch_id = b and public.may_read_books(b)) order by 1 desc, 2 desc limit 300) x));
end $$;

/* ---------- the bank check ---------- */
-- Every movement of a bank or wallet in the ledger, with the reference to look for.
create or replace view public.bank_book as
select l.tx_id::text || ':' || l.side as book_key, l.head as channel, l.branch_id, l.day, l.created_at, l.tx_ref, case l.side when 'Debit' then l.amount else -l.amount end as amount,
  coalesce(t.gateway_ref, c.reference, s.reference, j.paper, '') as paper,
  case when t.id is not null then initcap(replace(t.tx_type, '_', ' ')) || ', ' || m.full_name when c.id is not null then c.type_name || ', ' || c.payee when s.id is not null then 'Payment between branches' when j.id is not null then j.reason else l.tx_type end as text
from public.ledger_lines l left join public.transactions t on t.id = l.tx_id left join public.members m on m.id = t.member_id left join public.branch_costs c on l.tx_type = 'cost' and c.id = l.tx_id left join public.branch_settlements s on l.tx_type = 'settlement' and s.id = l.tx_id left join public.ledger_entries j on l.tx_type = 'journal' and j.id = l.tx_id
where l.class = 'Asset' and l.kind in ('deposit', 'withdrawal', 'settlement', 'cost') and l.head <> 'Cash';
revoke all on public.bank_book from public, anon, authenticated;

create or replace function public.bank_code(p text) returns text language sql immutable set search_path = public as $$ select upper(regexp_replace(coalesce(p, ''), '[^A-Za-z0-9]', '', 'g')) $$;
create or replace function public.lock_bank(p_channel text, p_branch uuid) returns void language sql security definer set search_path = public as $$ select pg_advisory_xact_lock(hashtextextended('bank:' || p_channel || coalesce(p_branch::text, 'all'), 0)) $$;

-- The bank and the ledger side by side. What explains the difference: how it was at the start, what only the bank has, and what only the ledger has.
create or replace function public.bank_figures(s public.bank_statements) returns jsonb language sql stable security definer set search_path = public as $$
  with f as (select from_day, opening from public.bank_statements where channel = s.channel and branch_id is not distinct from s.branch_id order by from_day limit 1),
  k as (select coalesce(sum(b.amount) filter (where b.day < f.from_day), 0) as was, coalesce(sum(b.amount), 0) as now, coalesce(sum(b.amount) filter (where b.day >= f.from_day and x.book_key is null), 0) as open, count(*) filter (where b.day >= f.from_day and x.book_key is null) as n
    from f left join public.bank_book b on b.channel = s.channel and (s.branch_id is null or b.branch_id = s.branch_id) and b.day <= s.to_day left join public.bank_marks x on x.book_key = b.book_key where b.book_key is not null or true group by f.from_day),
  l as (select coalesce(sum(b.amount) filter (where b.match_id is null), 0) as open, count(*) filter (where b.match_id is null) as n, count(*) filter (where b.statement_id = s.id) as lines, count(*) filter (where b.statement_id = s.id and b.match_id is not null) as done
    from public.bank_lines b join public.bank_statements q on q.id = b.statement_id where q.channel = s.channel and q.branch_id is not distinct from s.branch_id and q.from_day <= s.from_day)
  select jsonb_build_object('bank', s.closing, 'book', k.now, 'difference', s.closing - k.now, 'start', f.opening - k.was, 'bank_only', l.open, 'bank_n', l.n, 'book_only', k.open, 'book_n', k.n, 'lines', l.lines, 'done', l.done) from f, k, l;
$$;

-- Everything is found in whole sets, so a statement with thousands of lines is quick too. Answers how many bank lines were matched.
create or replace function public.match_bank_auto(p_id uuid) returns integer language plpgsql security definer set search_path = public as $$
declare s public.bank_statements%rowtype; v_first date; n integer := 0; k integer;
begin
  select * into s from public.bank_statements where id = p_id;
  select min(from_day) into v_first from public.bank_statements where channel = s.channel and branch_id is not distinct from s.branch_id;
  drop table if exists pg_temp.bl_book; drop table if exists pg_temp.bl_line; drop table if exists pg_temp.bl_pair;
  create temp table bl_book on commit drop as select b.book_key, split_part(b.book_key, ':', 1)::uuid as tx_id, b.amount, b.day, public.bank_code(b.paper) as code from public.bank_book b
    where b.channel = s.channel and (s.branch_id is null or b.branch_id = s.branch_id) and b.day between v_first and s.to_day and not exists (select 1 from public.bank_marks m where m.book_key = b.book_key);
  create temp table bl_line on commit drop as select l.id, l.amount, l.day, public.bank_code(l.text || ' ' || l.reference) as code, public.bank_code(l.reference) as ref from public.bank_lines l join public.bank_statements q on q.id = l.statement_id
    where q.channel = s.channel and q.branch_id is not distinct from s.branch_id and q.from_day <= s.from_day and l.match_id is null;
  create temp table bl_pair (match_id uuid default gen_random_uuid(), line_id uuid, book_key text, other_key text) on commit drop;
  analyze bl_book; analyze bl_line;

  -- An entry and its own opposite are zero together: a corrected ledger entry, a reversed payment, a cancelled cost, or money between two branches of the same account.
  insert into bl_pair(book_key, other_key) select a.book_key, b.book_key from bl_book a join bl_book b on b.amount = -a.amount and b.book_key <> a.book_key
    where (a.tx_id = b.tx_id and a.amount > 0) or exists (select 1 from public.ledger_entries e where e.id = b.tx_id and e.reverses = a.tx_id) or exists (select 1 from public.transactions t where t.id = b.tx_id and t.reverses = a.tx_id);
  insert into public.bank_matches(id, statement_id, how) select match_id, s.id, 'Cancelled in the ledger' from bl_pair;
  insert into public.bank_marks(book_key, match_id) select book_key, match_id from bl_pair union all select other_key, match_id from bl_pair;
  delete from bl_book b using bl_pair p where b.book_key in (p.book_key, p.other_key); truncate bl_pair;

  -- The same reference and amount, when there is one possible pair on both sides.
  insert into bl_pair(line_id, book_key) select id, book_key from (select l.id, b.book_key, count(*) over (partition by l.id) as x, count(*) over (partition by b.book_key) as y
    from bl_line l join bl_book b on b.amount = l.amount and length(b.code) >= 4 and (b.code = l.ref or position(b.code in l.code) > 0)) q where x = 1 and y = 1;
  insert into public.bank_matches(id, statement_id, how) select match_id, s.id, 'Reference' from bl_pair;
  update public.bank_lines l set match_id = p.match_id from bl_pair p where l.id = p.line_id; get diagnostics k = row_count; n := n + k;
  insert into public.bank_marks(book_key, match_id) select book_key, match_id from bl_pair;
  delete from bl_line l using bl_pair p where l.id = p.line_id; delete from bl_book b using bl_pair p where b.book_key = p.book_key; truncate bl_pair;

  -- Then the same amount within 5 days, again only one possible pair. A reference on both sides that is not the same means two different payments.
  insert into bl_pair(line_id, book_key) select id, book_key from (select l.id, b.book_key, count(*) over (partition by l.id) as x, count(*) over (partition by b.book_key) as y
    from bl_line l join bl_book b on b.amount = l.amount and abs(b.day - l.day) <= 5 and (length(b.code) < 4 or length(l.ref) < 4)) q where x = 1 and y = 1;
  insert into public.bank_matches(id, statement_id, how) select match_id, s.id, 'Amount and day' from bl_pair;
  update public.bank_lines l set match_id = p.match_id from bl_pair p where l.id = p.line_id; get diagnostics k = row_count; n := n + k;
  insert into public.bank_marks(book_key, match_id) select book_key, match_id from bl_pair;
  return n;
end $$;

create or replace function public.add_bank_statement(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare v_branch uuid := nullif(p->>'branch', '')::uuid; c text := p->>'channel'; f date; t date; o numeric; z numeric; v_sum numeric; n integer; q public.bank_statements%rowtype; s public.bank_statements%rowtype; v_n integer;
begin
  perform public.require_staff();
  if not public.may_write_books(v_branch) then raise exception '%', case when v_branch is null then 'Finance of the Head Office compares the account of all branches' else 'The finance officer of the branch compares its bank account' end using errcode = '42501'; end if;
  if c is null or not c = any(public.bank_channels()) then raise exception 'Choose the bank or wallet' using errcode = '22023'; end if;
  if coalesce(p->>'from', '') !~ '^\d{4}-\d\d-\d\d$' or coalesce(p->>'to', '') !~ '^\d{4}-\d\d-\d\d$' then raise exception 'Choose the first and the last day of the statement' using errcode = '22023'; end if;
  f := (p->>'from')::date; t := (p->>'to')::date;
  if f > t then raise exception 'The first day must be before the last day' using errcode = '22023'; end if;
  if t > public.business_today() then raise exception 'The last day has not come yet' using errcode = '22023'; end if;
  if coalesce(p->>'opening', '') !~ '^-?[0-9]{1,12}(\.[0-9]{1,2})?$' or coalesce(p->>'closing', '') !~ '^-?[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception 'Enter the balance at the start and at the end of the statement' using errcode = '22023'; end if;
  o := (p->>'opening')::numeric; z := (p->>'closing')::numeric;
  if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') > 5000 then raise exception 'A statement can have up to 5,000 lines. Use a shorter period' using errcode = '22023'; end if;
  perform public.lock_bank(c, null); perform public.lock_bank(c, v_branch);
  if v_branch is null and exists (select 1 from public.bank_statements where channel = c and branch_id is not null) then raise exception 'The branches compare their own accounts of this bank already' using errcode = '22023'; end if;
  if v_branch is not null and exists (select 1 from public.bank_statements where channel = c and branch_id is null) then raise exception 'This bank is already compared for all branches together' using errcode = '22023'; end if;
  select * into q from public.bank_statements where channel = c and branch_id is not distinct from v_branch order by from_day desc limit 1;
  if q.id is not null then
    if q.status <> 'Completed' then raise exception 'Finish the statement % first', q.number using errcode = '22023'; end if;
    if f <> q.to_day + 1 then raise exception 'The next statement starts on %, the day after the last one', to_char(q.to_day + 1, 'DD Mon YYYY') using errcode = '22023'; end if;
    if o <> q.closing then raise exception 'The last statement ended with %. This one must start with the same balance', public.cost_money(q.closing) using errcode = '22023'; end if;
  end if;
  insert into public.bank_statements(channel, branch_id, from_day, to_day, opening, closing, file_name) values (c, v_branch, f, t, o, z, left(p->>'file', 120)) returning * into s;
  begin
    insert into public.bank_lines(statement_id, row_no, day, text, reference, amount)
    select s.id, i, (x->>'day')::date, left(btrim(coalesce(x->>'text', '')), 300), left(btrim(coalesce(x->>'ref', '')), 100), (x->>'amount')::numeric from jsonb_array_elements(p->'lines') with ordinality e(x, i);
  exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow or not_null_violation or check_violation or numeric_value_out_of_range then raise exception 'A line of the statement has no day or no amount' using errcode = '22023'; end;
  select count(*) into n from public.bank_lines where statement_id = s.id and day not between f and t;
  if n > 0 then raise exception '% lines are outside the days of the statement', n using errcode = '22023'; end if;
  select coalesce(sum(amount), 0) into v_sum from public.bank_lines where statement_id = s.id;
  if o + v_sum <> z then raise exception 'The lines do not add up. Start % and all lines give %, but the statement ends with %', public.cost_money(o), public.cost_money(o + v_sum), public.cost_money(z) using errcode = '22023'; end if;
  v_n := public.match_bank_auto(s.id);
  return jsonb_build_object('id', s.id, 'number', s.number, 'matched', v_n, 'lines', jsonb_array_length(p->'lines'));
end $$;

-- Internal: the statement, when this person may work on it now.
create or replace function public.open_bank_statement(p_id uuid) returns public.bank_statements language plpgsql security definer set search_path = public as $$
declare s public.bank_statements%rowtype;
begin
  perform public.require_staff();
  select * into s from public.bank_statements where id = p_id;
  if s.id is null or not public.may_write_books(s.branch_id) then raise exception 'Your access does not include this bank statement' using errcode = '42501'; end if;
  perform public.lock_bank(s.channel, s.branch_id);
  select * into s from public.bank_statements where id = p_id for update;
  if s.status <> 'Open' then raise exception 'This statement is already sent or finished' using errcode = '22023'; end if;
  return s;
end $$;

create or replace function public.match_bank(p_id uuid, p_lines uuid[], p_books text[]) returns void language plpgsql security definer set search_path = public as $$
declare s public.bank_statements%rowtype := public.open_bank_statement(p_id); a numeric; b numeric; n integer; m integer; v_first date; v_id uuid;
begin
  p_lines := array(select distinct unnest(coalesce(p_lines, '{}'))); p_books := array(select distinct unnest(coalesce(p_books, '{}')));
  if cardinality(p_lines) + cardinality(p_books) < 2 then raise exception 'Choose what belongs together' using errcode = '22023'; end if;
  select min(from_day) into v_first from public.bank_statements where channel = s.channel and branch_id is not distinct from s.branch_id;
  select coalesce(sum(l.amount), 0), count(*) into a, n from public.bank_lines l join public.bank_statements q on q.id = l.statement_id where l.id = any(p_lines) and l.match_id is null and q.channel = s.channel and q.branch_id is not distinct from s.branch_id and q.from_day <= s.from_day;
  select coalesce(sum(k.amount), 0), count(*) into b, m from public.bank_book k where k.book_key = any(p_books) and k.channel = s.channel and (s.branch_id is null or k.branch_id = s.branch_id) and k.day between v_first and s.to_day and not exists (select 1 from public.bank_marks x where x.book_key = k.book_key);
  if n <> cardinality(p_lines) or m <> cardinality(p_books) then raise exception 'One of these is already matched. Load the page again' using errcode = '22023'; end if;
  if a <> b then raise exception 'The bank side is % and the ledger side is %. They must be equal', public.cost_money(a), public.cost_money(b) using errcode = '22023'; end if;
  insert into public.bank_matches(statement_id, how) values (s.id, 'By hand') returning id into v_id;
  update public.bank_lines set match_id = v_id where id = any(p_lines); insert into public.bank_marks(book_key, match_id) select unnest(p_books), v_id;
end $$;
create or replace function public.unmatch_bank(p_id uuid, p_match uuid) returns void language plpgsql security definer set search_path = public as $$
declare s public.bank_statements%rowtype := public.open_bank_statement(p_id);
begin
  delete from public.bank_matches where id = p_match and statement_id = s.id;
  if not found then raise exception 'This match belongs to another statement' using errcode = '22023'; end if;
end $$;
create or replace function public.rematch_bank(p_id uuid) returns integer language plpgsql security definer set search_path = public as $$
declare s public.bank_statements%rowtype := public.open_bank_statement(p_id); begin return public.match_bank_auto(s.id); end $$;
create or replace function public.drop_bank_statement(p_id uuid) returns void language plpgsql security definer set search_path = public as $$
declare s public.bank_statements%rowtype := public.open_bank_statement(p_id); begin delete from public.bank_statements where id = s.id; end $$;

create or replace function public.send_bank_statement(p_id uuid, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare s public.bank_statements%rowtype := public.open_bank_statement(p_id); f jsonb := public.bank_figures(s); v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if ((f->>'bank_n')::integer > 0 or (f->>'book_n')::integer > 0 or (f->>'start')::numeric <> 0) and length(coalesce(v_note, '')) < 5 then raise exception 'Something is still open. Write what explains it' using errcode = '22023'; end if;
  if length(v_note) > 500 then raise exception 'The note can have up to 500 characters' using errcode = '22023'; end if;
  update public.bank_statements set status = 'Waiting', note = v_note, sent_by = auth.uid(), sent_at = now(), figures = f where id = s.id;
  perform public.notify_users(array_remove(case when s.branch_id is null then public.super_admins() else public.staff_who_can('branch.approve', s.branch_id) end, auth.uid()), 'waiting_cost', 'Bank check to approve', s.number || ', ' || s.channel || ' up to ' || to_char(s.to_day, 'DD Mon YYYY') || '. Open Finance, Bank Check.', s.id);
end $$;
create or replace function public.review_bank_statement(p_id uuid, p_yes boolean, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare s public.bank_statements%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  perform public.require_staff();
  select * into s from public.bank_statements where id = p_id for update;
  if s.id is null or s.status <> 'Waiting' then raise exception 'This bank check is not waiting' using errcode = '22023'; end if;
  if not public.may_approve_bank(s.branch_id) and (coalesce(p_yes, false) or s.sent_by is distinct from auth.uid()) then raise exception '%', case when s.branch_id is null then 'A Super Admin approves the check of all branches' else 'The branch manager approves this bank check' end using errcode = '42501'; end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.bank_statements set status = 'Open', review_note = v_note, reviewed_by = auth.uid(), reviewed_at = now(), figures = null where id = s.id;
    if s.sent_by is distinct from auth.uid() then perform public.notify_users(array[s.sent_by], 'result', 'Look at the bank check again', s.number || ': ' || v_note, s.id); end if;
    return;
  end if;
  if public.second_person() in (s.sent_by, s.created_by) then raise exception 'You made this bank check, so another person must approve it' using errcode = '42501'; end if;
  if public.bank_figures(s) <> s.figures then raise exception 'The ledger changed after this was sent. Send it back, so it can be checked again' using errcode = '22023'; end if;
  update public.bank_statements set status = 'Completed', review_note = v_note, reviewed_by = auth.uid(), reviewed_at = now() where id = s.id;
  if s.sent_by is distinct from auth.uid() then perform public.notify_users(array[s.sent_by], 'result', 'Bank check approved', s.number || ', ' || s.channel || '.', s.id); end if;
end $$;

create or replace function public.bank_page() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_all boolean := public.is_super_admin(); b uuid := public.my_branch(); v_mine uuid[] := public.my_gm_branches();
begin
  perform public.require_staff();
  if not v_all and not public.may_read_books(b) and cardinality(v_mine) = 0 then raise exception 'Your access does not include the bank check' using errcode = '42501'; end if;
  return jsonb_build_object('today', public.business_today(), 'all', public.may_write_books(null), 'can', v_all or public.may_write_books(b), 'channels', to_jsonb(public.bank_channels()), 'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name) order by x.name), '[]') from public.branches x where x.is_active and public.may_write_books(x.id)),
    -- What the ledger says now, for every bank and wallet that was used.
    'books', case when public.balances_visible() then (select coalesce(jsonb_agg(jsonb_build_object('channel', q.channel, 'balance', q.v, 'checked', (select max(to_day) from public.bank_statements s where s.channel = q.channel and s.status = 'Completed')) order by q.v desc), '[]') from (select channel, sum(amount) as v from public.bank_book where v_all or branch_id = b or branch_id = any(v_mine) or public.may_write_books(null) group by 1) q) end,
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'number', s.number, 'channel', s.channel, 'branch', coalesce(br.name, 'All branches'), 'from', s.from_day, 'to', s.to_day, 'opening', s.opening, 'closing', s.closing, 'status', s.status, 'by', p.full_name, 'at', s.created_at, 'reviewer', r.full_name, 'reviewed_at', s.reviewed_at, 'figures', coalesce(s.figures, public.bank_figures(s)),
        'can', s.status = 'Waiting' and public.may_approve_bank(s.branch_id) and coalesce(public.second_person() not in (s.sent_by, s.created_by), true), 'work', s.status = 'Open' and public.may_write_books(s.branch_id)) order by s.status = 'Completed', s.to_day desc), '[]')
      from (select * from public.bank_statements x where case when x.branch_id is null then v_all or public.may_write_books(null) else v_all or x.branch_id = any(v_mine) or public.may_read_books(x.branch_id) end order by x.to_day desc limit 100) s left join public.branches br on br.id = s.branch_id left join public.profiles p on p.id = s.created_by left join public.profiles r on r.id = s.reviewed_by));
end $$;

create or replace function public.bank_statement(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.bank_statements%rowtype; v_first date; v_book jsonb; v_matches jsonb;
begin
  perform public.require_staff();
  select * into s from public.bank_statements where id = p_id;
  if s.id is null or not (public.is_super_admin() or public.may_write_books(s.branch_id) or public.may_approve_bank(s.branch_id) or (s.branch_id is not null and public.may_read_books(s.branch_id))) then raise exception 'Your access does not include this bank statement' using errcode = '42501'; end if;
  select min(from_day) into v_first from public.bank_statements where channel = s.channel and branch_id is not distinct from s.branch_id;
  -- The ledger is read once for both lists, so a statement with thousands of lines opens quickly.
  with k as materialized (select x.*, m.match_id, br.name as branch_name from public.bank_book x left join public.bank_marks m on m.book_key = x.book_key left join public.branches br on br.id = x.branch_id
      where x.channel = s.channel and (s.branch_id is null or x.branch_id = s.branch_id) and x.day between v_first and s.to_day),
    o as (select * from k where match_id is null order by day desc limit 1000),
    mm as materialized (select m.*, p.full_name from public.bank_matches m left join public.profiles p on p.id = m.made_by where m.statement_id = s.id order by m.made_at desc, m.id limit 500),
    bl as (select l.match_id, jsonb_agg(jsonb_build_object('day', l.day, 'text', l.text, 'ref', l.reference, 'amount', l.amount) order by l.day, l.row_no) as j from public.bank_lines l join mm on mm.id = l.match_id group by l.match_id),
    bk as (select k.match_id, jsonb_agg(jsonb_build_object('day', k.day, 'text', k.text, 'ref', k.tx_ref, 'amount', k.amount) order by k.day, k.tx_ref) as j from k join mm on mm.id = k.match_id group by k.match_id)
  select (select coalesce(jsonb_agg(jsonb_build_object('key', o.book_key, 'day', o.day, 'text', o.text, 'ref', o.tx_ref, 'paper', o.paper, 'amount', o.amount, 'branch', o.branch_name) order by o.day, o.tx_ref), '[]') from o),
    (select coalesce(jsonb_agg(jsonb_build_object('id', mm.id, 'how', mm.how, 'by', mm.full_name, 'bank', coalesce(bl.j, '[]'), 'book', coalesce(bk.j, '[]')) order by mm.how, mm.made_at), '[]') from mm left join bl on bl.match_id = mm.id left join bk on bk.match_id = mm.id) into v_book, v_matches;
  return jsonb_build_object('id', s.id, 'number', s.number, 'channel', s.channel, 'branch', coalesce((select name from public.branches where id = s.branch_id), 'All branches'), 'branch_id', s.branch_id, 'from', s.from_day, 'to', s.to_day, 'opening', s.opening, 'closing', s.closing, 'status', s.status, 'note', s.note, 'review_note', s.review_note, 'file', s.file_name,
    'by', (select full_name from public.profiles where id = s.created_by), 'at', s.created_at, 'reviewer', (select full_name from public.profiles where id = s.reviewed_by), 'reviewed_at', s.reviewed_at, 'mine', coalesce(s.sent_by = auth.uid(), false),
    'figures', coalesce(s.figures, public.bank_figures(s)), 'work', s.status = 'Open' and public.may_write_books(s.branch_id), 'can', s.status = 'Waiting' and public.may_approve_bank(s.branch_id), 'own', coalesce(public.second_person() in (s.sent_by, s.created_by), false),
    'bank', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'day', l.day, 'text', l.text, 'ref', l.reference, 'amount', l.amount, 'old', l.statement_id <> s.id) order by l.day, l.row_no), '[]') from public.bank_lines l join public.bank_statements q on q.id = l.statement_id where q.channel = s.channel and q.branch_id is not distinct from s.branch_id and q.from_day <= s.from_day and l.match_id is null),
    'book', v_book, 'matches', v_matches);
end $$;

/* ---------- the reports of money, with a line for ledger entries ---------- */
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
    with q as (select l.created_at, l.side, l.amount, l.tx_type, l.kind, case when l.kind = 'deposit' then 1 when l.kind = 'withdrawal' then 2 when l.kind = 'settlement' then 6 when l.tx_type = 'till' then 5 when l.tx_type = 'journal' then 7 when bc.is_asset then 4 else 3 end as o
      from public.ledger_lines l left join public.branch_costs bc on l.tx_type = 'cost' and bc.id = l.tx_id
      where l.class = 'Asset' and l.kind in ('deposit', 'withdrawal', 'settlement', 'cost') and l.created_at < z and (b is null or l.branch_id = b)),
    s as (select coalesce(sum(case side when 'Debit' then amount else -amount end) filter (where created_at < a), 0) as was, coalesce(sum(case side when 'Debit' then amount else -amount end), 0) as is_now from q),
    -- A correction takes money off the line it corrects.
    n as (select o, coalesce(sum(amount) filter (where side = 'Debit'), 0) as i, coalesce(sum(amount) filter (where side = 'Credit'), 0) as w from q where created_at >= a group by o),
    l as (select 0 as o, 'Start' as g, 'Money on the first day' as what, was as i, null::numeric as w from s
      union all select o, case when o < 3 then 'Members' when o = 4 then 'Equipment' when o = 6 then 'Between branches' else 'Running Vertex' end,
        (array['Deposits of members', 'Withdrawals of members', 'Running costs', 'Equipment bought', 'Differences found in tills', 'Payments between branches', 'Ledger entries by hand'])[o],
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

revoke all on function public.may_write_books(uuid), public.may_approve_bank(uuid), public.may_read_books(uuid), public.bank_channels(), public.entry_heads(), public.save_ledger_account(uuid, text, text, boolean), public.entry_text(public.ledger_entries), public.record_entry(jsonb), public.review_entry(uuid, boolean, text), public.entry_page(), public.bank_code(text), public.lock_bank(text, uuid), public.bank_figures(public.bank_statements), public.match_bank_auto(uuid),
  public.add_bank_statement(jsonb), public.open_bank_statement(uuid), public.match_bank(uuid, uuid[], text[]), public.unmatch_bank(uuid, uuid), public.rematch_bank(uuid), public.drop_bank_statement(uuid), public.send_bank_statement(uuid, text), public.review_bank_statement(uuid, boolean, text), public.bank_page(), public.bank_statement(uuid) from public, anon, authenticated;
grant execute on function public.save_ledger_account(uuid, text, text, boolean), public.record_entry(jsonb), public.review_entry(uuid, boolean, text), public.entry_page(), public.add_bank_statement(jsonb), public.match_bank(uuid, uuid[], text[]), public.unmatch_bank(uuid, uuid), public.rematch_bank(uuid), public.drop_bank_statement(uuid), public.send_bank_statement(uuid, text), public.review_bank_statement(uuid, boolean, text), public.bank_page(), public.bank_statement(uuid) to authenticated;

/* ---------- existing functions, with the new work ---------- */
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
  if exists (select 1 from public.ledger_entries where status = 'Pending' and day < v_end and (p_branch is null or branch_id = p_branch)) then return 'A ledger entry of this period still waits for approval, under Finance, Ledger Entries'; end if;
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
