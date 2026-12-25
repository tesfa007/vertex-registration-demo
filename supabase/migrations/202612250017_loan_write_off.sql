-- Write-off of a loan that cannot be collected. One person asks, another person approves.
-- The loan leaves the open loans and becomes a loss. The member still owes it, and what is paid later is income.
-- Idempotent: safe to re-run.
alter table public.loans drop constraint if exists loans_status_check;
alter table public.loans add constraint loans_status_check check (status in ('Pending', 'Approved', 'Active', 'Closed', 'Rejected', 'Written off'));
alter table public.loans add column if not exists written_off_on date;

create table if not exists public.loan_write_offs (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'WOF-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  loan_id uuid not null references public.loans(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  account_id uuid not null references public.accounts(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  amount numeric(14, 2) not null check (amount >= 0),
  interest numeric(14, 2) not null default 0,
  penalty numeric(14, 2) not null default 0,
  days_late integer not null default 0,
  reason text not null check (length(btrim(reason)) between 10 and 500),
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  requested_by uuid references public.profiles(id) on delete set null default auth.uid(),
  requested_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text
);
create unique index if not exists idx_write_offs_one on public.loan_write_offs(loan_id) where status <> 'Rejected';
create index if not exists idx_write_offs_branch on public.loan_write_offs(branch_id, status);
alter table public.loan_write_offs enable row level security;
revoke all on public.loan_write_offs from public, anon, authenticated;
grant select, insert, update, delete on public.loan_write_offs to service_role;
drop trigger if exists trg_audit on public.loan_write_offs;
create trigger trg_audit after insert or update on public.loan_write_offs for each row execute function public.write_audit_log('Loan write-off');

insert into public.permission_catalog (permission, module, label, sort) values ('loans.write_off', 'Loan', 'Approve the write-off of a loan that another person asked for', 46) on conflict do nothing;
insert into public.role_permissions (role, permission) values ('branch_manager', 'loans.write_off') on conflict do nothing;

create or replace function public.can_ask_write_off(p_branch uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.can_work_on_loan(p_branch) or (public.has_permission('finance.disburse_loan') and p_branch = (select branch_id from public.current_active_profile()));
$$;
create or replace function public.can_approve_write_off(p_branch uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or (public.has_permission('loans.write_off') and p_branch = (select branch_id from public.current_active_profile()));
$$;

create or replace function public.request_write_off(p_loan uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; w public.loan_write_offs%rowtype; v_days integer; v_name text;
begin
  select * into l from public.loans where id = p_loan for update;
  if not found or not public.can_ask_write_off(l.branch_id) then raise exception 'Not allowed to work on this loan' using errcode = '42501'; end if;
  if l.status <> 'Active' then raise exception 'This loan is not open' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) not between 10 and 500 then raise exception 'Write the reason and what was tried (10 to 500 letters)' using errcode = '22023'; end if;
  if exists (select 1 from public.loan_write_offs where loan_id = l.id and status = 'Pending') then raise exception 'A write-off of this loan is already waiting for approval' using errcode = '22023'; end if;
  v_days := (public.loan_late(l)->>'days')::integer;
  if v_days < 1 then raise exception 'Only a late loan can be written off' using errcode = '22023'; end if;
  insert into public.loan_write_offs(loan_id, member_id, account_id, branch_id, amount, interest, penalty, days_late, reason)
  values (l.id, l.member_id, l.account_id, l.branch_id, l.outstanding_balance, public.loan_interest_due(l), public.loan_penalty_due(l), v_days, btrim(p_reason)) returning * into w;
  select full_name into v_name from public.members where id = l.member_id;
  perform public.notify_users(array_remove(public.staff_who_can('loans.write_off', l.branch_id), auth.uid()), 'waiting_loan', 'Write-off of a loan to approve', v_name || ', ETB ' || to_char(w.amount, 'FM999,999,999,990.00') || ' (' || w.number || ').', w.id);
  return jsonb_build_object('number', w.number, 'amount', w.amount);
end; $$;

create or replace function public.decide_write_off(p_id uuid, p_approve boolean, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare w public.loan_write_offs%rowtype; l public.loans%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  -- The loan first, then the request: the same order as everywhere else.
  select l2.* into l from public.loans l2 join public.loan_write_offs x on x.loan_id = l2.id where x.id = p_id for update of l2;
  select * into w from public.loan_write_offs where id = p_id for update;
  if w.id is null or not public.can_approve_write_off(w.branch_id) then raise exception 'Not allowed to decide on this write-off' using errcode = '42501'; end if;
  if w.status <> 'Pending' then raise exception 'This write-off was already decided' using errcode = '22023'; end if;
  if p_approve is null then raise exception 'Approve or refuse the write-off' using errcode = '22023'; end if;
  if length(v_note) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  if w.requested_by = auth.uid() and p_approve then raise exception 'You asked for this write-off, so another person must approve it' using errcode = '42501'; end if;
  if p_approve and (exists (select 1 from public.members where id = w.member_id and user_id = auth.uid()) or exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id = w.member_id)) then
    raise exception 'This is your own loan, so another person must decide' using errcode = '42501';
  end if;
  if not p_approve then
    if v_note is null or length(v_note) < 5 then raise exception 'Write why it is refused' using errcode = '22023'; end if;
    update public.loan_write_offs set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = w.id;
  else
    if l.status <> 'Active' then raise exception 'This loan is not open any more' using errcode = '22023'; end if;
    -- The amounts of today: the member may have paid since the request.
    perform public.accrue_loan(l.id);
    select * into l from public.loans where id = l.id;
    if (public.loan_late(l)->>'days')::integer < 1 then raise exception 'This loan is not late any more. Refuse the write-off' using errcode = '22023'; end if;
    update public.loan_write_offs set status = 'Completed', amount = l.outstanding_balance, interest = l.interest_owed, penalty = l.penalty_owed, days_late = (public.loan_late(l)->>'days')::integer,
      reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = w.id;
    update public.loans set status = 'Written off', written_off_on = public.business_today() where id = l.id;
  end if;
  if w.requested_by <> auth.uid() then
    perform public.notify_users(array[w.requested_by], 'result', case when p_approve then 'Write-off approved' else 'Write-off refused' end, w.number || coalesce('. ' || v_note, ''), w.id);
  end if;
  return jsonb_build_object('status', case when p_approve then 'Completed' else 'Rejected' end);
end; $$;

create or replace function public.write_off_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(null); v_bal boolean := public.balances_visible();
begin
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then raise exception 'Your access does not include loans' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(q.j order by q.p desc, q.at desc) from (
    select w.status = 'Pending' as p, w.requested_at as at, jsonb_build_object('id', w.id, 'number', w.number, 'loan_id', l.id, 'loan', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type,
      'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'branch', br.name, 'status', w.status, 'reason', w.reason, 'days', w.days_late,
      'amount', case when w.status = 'Pending' then l.outstanding_balance else w.amount end, 'interest', case when w.status = 'Pending' then public.loan_interest_due(l) else w.interest end,
      'penalty', case when w.status = 'Pending' then public.loan_penalty_due(l) else w.penalty end,
      'owed', case when w.status = 'Completed' then l.outstanding_balance + l.interest_owed + l.penalty_owed end, 'recovered', case when w.status = 'Completed' then w.amount - l.outstanding_balance end,
      -- What could still be collected first.
      'savings', case when v_bal then (select coalesce(sum(balance), 0) from public.accounts a where a.member_id = m.id and a.status <> 'Closed') end,
      'shares', case when v_bal then (select coalesce(sum(total_amount), 0) from public.shares s where s.member_id = m.id and s.status = 'Verified') end,
      'steps', (select count(*) from public.loan_steps s where s.loan_id = l.id), 'by', p1.full_name, 'at', w.requested_at, 'decided_by', p2.full_name, 'decided_at', w.reviewed_at, 'note', w.review_note,
      'can', w.status = 'Pending' and public.can_approve_write_off(w.branch_id), 'mine', w.requested_by = auth.uid()) as j
    from public.loan_write_offs w join public.loans l on l.id = w.loan_id join public.members m on m.id = w.member_id join public.branches br on br.id = w.branch_id
      left join public.profiles p1 on p1.id = w.requested_by left join public.profiles p2 on p2.id = w.reviewed_by
    where b is null or w.branch_id = b order by (w.status = 'Pending') desc, w.requested_at desc limit 300) q), '[]');
end; $$;

-- No new loan while a written-off loan is unpaid.
create or replace function public.block_loan_after_write_off()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.loans where member_id = new.member_id and status = 'Written off' and id <> new.id) then
    if exists (select 1 from public.members where id = new.member_id and user_id = auth.uid()) then raise exception 'You have an earlier loan that is not paid back. Please contact your branch' using errcode = '22023'; end if;
    raise exception 'An earlier loan of this member was written off and is not paid back, so a new loan is not possible' using errcode = '22023';
  end if;
  return new;
end; $$;
drop trigger if exists trg_loan_after_write_off on public.loans;
create trigger trg_loan_after_write_off before insert on public.loans for each row execute function public.block_loan_after_write_off();
drop trigger if exists trg_payout_after_write_off on public.loans;
create trigger trg_payout_after_write_off before update of status on public.loans for each row
  when (old.status in ('Pending', 'Approved') and new.status in ('Approved', 'Active')) execute function public.block_loan_after_write_off();

-- A payment from before the write-off is part of the loss that was approved, so it stays.
create or replace function public.block_old_loan_reversal()
returns trigger language plpgsql security definer set search_path = public as $$
declare t public.transactions%rowtype;
begin
  select * into t from public.transactions where id = new.reverses;
  if t.tx_type in ('loan_repayment', 'loan_interest') and exists (select 1 from public.loan_write_offs w where w.loan_id = public.repaid_loan(t) and w.status = 'Completed' and w.reviewed_at > t.created_at) then
    raise exception 'The loan of this payment was written off afterwards, so the payment cannot be reversed' using errcode = '22023';
  end if;
  return new;
end; $$;
drop trigger if exists trg_old_loan_reversal on public.transactions;
create trigger trg_old_loan_reversal before insert or update of status on public.transactions for each row
  when (new.tx_type = 'reversal' and new.status <> 'Rejected') execute function public.block_old_loan_reversal();

revoke all on function public.can_ask_write_off(uuid), public.can_approve_write_off(uuid), public.block_loan_after_write_off(), public.block_old_loan_reversal() from public, anon, authenticated;
revoke all on function public.request_write_off(uuid, text), public.decide_write_off(uuid, boolean, text), public.write_off_list() from public, anon;
grant execute on function public.request_write_off(uuid, text), public.decide_write_off(uuid, boolean, text), public.write_off_list() to authenticated;

/* ---------- existing parts, extended ---------- */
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
where w.status = 'Completed' and w.amount > 0;

create or replace function public.repaid_loan(t public.transactions)
returns uuid language sql stable security definer set search_path = public, extensions as $$
  select id from public.loans where account_id = t.account_id and status in ('Active', 'Closed', 'Written off')
    and t.request_hash in (encode(digest(id::text || '|' || t.amount::text, 'sha256'), 'hex'), encode(digest(id::text || '|' || trim_scale(t.amount)::text, 'sha256'), 'hex'));
$$;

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
      interest_owed = interest_owed + case when t.tx_type = 'loan_interest' then r.amount else 0 end, status = case when written_off_on is null then 'Active' else 'Written off' end where id = v_loan;
  end if;
end; $$;

create or replace function public.repay_loan(p_idempotency_key text, p_loan_id uuid, p_amount numeric)
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare l public.loans%rowtype; a public.accounts%rowtype; v_branch uuid; v_tx uuid; v_pen numeric(14,2); v_int numeric(14,2); v_main numeric(14,2); v_bal numeric(14,2);
begin
  if p_idempotency_key is null or btrim(p_idempotency_key) = '' or p_loan_id is null or p_amount is null or round(p_amount, 2) <= 0 then
    raise exception 'Invalid repayment request' using errcode = '22023';
  end if;
  p_amount := round(p_amount, 2);
  if not exists (select 1 from public.current_active_profile()) then raise exception 'Inactive or unauthorized user' using errcode = '42501'; end if;
  select id into v_tx from public.transactions where idempotency_key in (p_idempotency_key, p_idempotency_key || ':int', p_idempotency_key || ':pen') order by idempotency_key limit 1;
  if v_tx is not null then return v_tx; end if;
  select * into l from public.loans where id = p_loan_id for update;
  if not found or l.status not in ('Active', 'Written off') then raise exception 'Only Active loans can be repaid' using errcode = '22023'; end if;
  if not public.is_super_admin() then
    select branch_id into v_branch from public.current_active_profile();
    if not ((public.has_permission('loans.process_branch') or public.has_permission('finance.deposit')) and v_branch is not distinct from l.branch_id) then
      raise exception 'Not allowed to record repayments for this loan' using errcode = '42501';
    end if;
  end if;
  perform public.accrue_loan(l.id);
  select * into l from public.loans where id = p_loan_id;
  if p_amount > l.outstanding_balance + l.interest_owed + l.penalty_owed then
    raise exception 'Amount exceeds outstanding balance (%)', l.outstanding_balance + l.interest_owed + l.penalty_owed using errcode = '22023';
  end if;
  select * into a from public.accounts where id = l.account_id for update;
  if a.balance < p_amount then raise exception 'Insufficient balance in the loan account'; end if;
  v_pen := least(p_amount, l.penalty_owed); v_int := least(p_amount - v_pen, l.interest_owed); v_main := p_amount - v_pen - v_int; v_bal := a.balance;
  -- After a write-off the lost loan is paid back first, then interest and penalty.
  if l.status = 'Written off' then v_main := least(p_amount, l.outstanding_balance); v_int := least(p_amount - v_main, l.interest_owed); v_pen := p_amount - v_main - v_int; end if;
  update public.accounts set balance = a.balance - p_amount, updated_at = now() where id = a.id;
  update public.loans set outstanding_balance = l.outstanding_balance - v_main, interest_owed = l.interest_owed - v_int, penalty_owed = l.penalty_owed - v_pen,
    status = case when l.outstanding_balance - v_main + l.interest_owed - v_int + l.penalty_owed - v_pen = 0 then 'Closed' else l.status end where id = l.id;
  if v_pen > 0 then
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
    values (p_idempotency_key || ':pen', encode(digest(l.id::text || '|penalty|' || v_pen::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
      'PEN-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'fee', v_pen, v_bal, v_bal - v_pen, 'Internal', auth.uid(), 'Completed', 'Late payment penalty') returning id into v_tx;
    v_bal := v_bal - v_pen;
  end if;
  if v_int > 0 then
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
    values (p_idempotency_key || ':int', encode(digest(l.id::text || '|' || v_int::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
      'LNI-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'loan_interest', v_int, v_bal, v_bal - v_int, 'Internal', auth.uid(), 'Completed') returning id into v_tx;
    v_bal := v_bal - v_int;
  end if;
  if v_main > 0 then
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
    values (p_idempotency_key, encode(digest(l.id::text || '|' || v_main::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
      case l.status when 'Written off' then 'LNW-' else 'LNR-' end || upper(substr(gen_random_uuid()::text, 1, 8)), 'loan_repayment', v_main, v_bal, v_bal - v_main, 'Internal', auth.uid(), 'Completed') returning id into v_tx;
  end if;
  return v_tx;
end; $$;

create or replace function public.enforce_account_closing()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.balance <> 0 then
    raise exception 'This account still holds ETB %. Pay it out or transfer it before closing', new.balance using errcode = '22023';
  end if;
  if exists (select 1 from public.loans where account_id = new.id and status in ('Approved', 'Active', 'Written off')) then
    raise exception 'This account has an open loan, so it cannot be closed' using errcode = '22023';
  end if;
  return new;
end; $$;

create or replace function public.share_change_check(p_kind text, p_member uuid, p_count integer, p_to uuid)
returns void language plpgsql stable security definer set search_path = public as $$
declare o public.org_settings%rowtype; v_has integer := public.shares_held(p_member); v_to integer; v_min integer := public.min_shares_for(p_member);
begin
  select * into o from public.org_settings where id;
  if not coalesce((o.share_rules->>p_kind)::boolean, false) then
    raise exception '%', case p_kind when 'transfer' then 'Share transfers are switched off' else 'Paying shares back is switched off' end using errcode = '42501';
  end if;
  if not exists (select 1 from public.members where id = p_member and kyc_status = 'verified') then raise exception 'The ID check of this member is not approved' using errcode = '22023'; end if;
  if p_count is null or p_count < 1 then raise exception 'Enter the number of shares' using errcode = '22023'; end if;
  if p_count > v_has then raise exception 'This member has % approved shares', v_has using errcode = '22023'; end if;
  if v_has - p_count between 1 and v_min - 1 then
    raise exception 'The member must keep at least % shares, or give up all %', v_min, v_has using errcode = '22023';
  end if;
  if exists (select 1 from public.shares where member_id = p_member and status = 'Pending') then raise exception 'A share purchase of this member is waiting for approval. Decide on it first' using errcode = '22023'; end if;
  if (o.share_rules->>'loan_block')::boolean and exists (select 1 from public.loans where member_id = p_member and status in ('Pending', 'Approved', 'Active', 'Written off')) then
    raise exception 'This member has an open loan, so the shares stay until it is repaid' using errcode = '22023';
  end if;
  if public.share_account(p_member) is null then raise exception 'This member has no active savings account' using errcode = '22023'; end if;
  if p_kind = 'transfer' then
    if p_to is null or p_to = p_member then raise exception 'Choose another member who receives the shares' using errcode = '22023'; end if;
    if not exists (select 1 from public.members where id = p_to and kyc_status = 'verified') then raise exception 'The ID check of the receiving member is not approved' using errcode = '22023'; end if;
    if public.share_account(p_to) is null then raise exception 'The receiving member has no active savings account' using errcode = '22023'; end if;
    v_to := public.shares_held(p_to) + p_count;
    v_min := public.min_shares_for(p_to);
    if v_to < v_min then raise exception 'The receiver needs at least % shares and would have %', v_min, v_to using errcode = '22023'; end if;
  end if;
end; $$;

create or replace function public.late_loans()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'member', m.full_name,
      'member_number', m.member_number, 'phone', m.phone, 'outstanding', l.outstanding_balance, 'penalty', public.loan_penalty_due(l), 'extensions', l.extensions, 'late', q.late,
      'steps', coalesce((select jsonb_agg(jsonb_build_object('step', s.step, 'note', s.note, 'at', s.created_at, 'by', p.full_name) order by s.created_at)
        from public.loan_steps s left join public.profiles p on p.id = s.created_by where s.loan_id = l.id), '[]')) order by (q.late->>'days')::integer desc)
    from public.loans l join public.members m on m.id = l.member_id cross join lateral (select public.loan_late(l) late) q
    where l.status = 'Active' and public.can_ask_write_off(l.branch_id) and (q.late->>'days')::integer > 0), '[]');
end; $$;

create or replace function public.send_payment_notice(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; a public.accounts%rowtype; l public.loans%rowtype; r public.tx_rules%rowtype; o public.org_settings%rowtype;
  v_to jsonb; v_what text := p->>'purpose'; v_ref text := upper(regexp_replace(coalesce(p->>'reference', ''), '\s', '', 'g')); v_amount numeric; v_count integer; v_has integer; v_id uuid;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if not found then raise exception 'Your sign-in is not linked to a member record yet. Please contact your branch' using errcode = '42501'; end if;
  if m.kyc_status = 'rejected' then raise exception 'Your ID check was not accepted. Please contact your branch' using errcode = '42501'; end if;
  select * into o from public.org_settings where id;
  if coalesce(v_what, '') not in ('savings', 'shares', 'loan', 'registration') then raise exception 'Choose what the payment is for' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then raise exception 'Enter the amount you paid' using errcode = '22023'; end if;
  v_amount := (p->>'amount')::numeric;
  select * into r from public.tx_rules where code = 'deposit';
  if v_amount < r.min_amount then raise exception 'The smallest deposit is ETB %', r.min_amount using errcode = '22023'; end if;
  if v_amount > r.max_amount then raise exception 'The largest deposit is ETB %. Please visit your branch', r.max_amount using errcode = '22023'; end if;
  select x into v_to from jsonb_array_elements(o.payment_accounts) x where x->>'provider' = p->>'provider';
  if v_to is null then raise exception 'Choose the bank or wallet you paid with' using errcode = '22023'; end if;
  if v_ref !~ '^[A-Z0-9/_-]{4,40}$' then raise exception 'Enter the reference number from your payment receipt' using errcode = '22023'; end if;
  if (select count(*) from public.payment_notices where member_id = m.id and status = 'waiting') >= 10 then raise exception 'Your branch is still checking 10 payments. Please wait for them first' using errcode = '22023'; end if;
  if exists (select 1 from public.payment_notices where provider = p->>'provider' and reference = v_ref and status <> 'refused') then raise exception 'This reference number was already sent' using errcode = '22023'; end if;

  if v_what = 'registration' then
    if m.kyc_status = 'verified' then raise exception 'Your membership is already active. Choose savings or shares' using errcode = '22023'; end if;
  elsif v_what = 'loan' then
    begin select * into l from public.loans where id = (p->>'loan_id')::uuid and member_id = m.id;
    exception when invalid_text_representation then l := null; end;
    if l.id is null or l.status not in ('Active', 'Written off') then raise exception 'Choose one of your active loans' using errcode = '22023'; end if;
    select * into a from public.accounts where id = l.account_id;
  else
    begin
      select * into a from public.accounts x where x.member_id = m.id and x.status = 'Verified' and x.category <> 'Time Deposit' and (nullif(p->>'account_id', '') is null or x.id = (p->>'account_id')::uuid) order by x.created_at limit 1;
    exception when invalid_text_representation then a := null; end;
    if a.id is null then raise exception 'You have no open savings account for this payment. Please contact your branch' using errcode = '22023'; end if;
    if v_what = 'shares' then
      if mod(v_amount, o.share_price) <> 0 then raise exception 'One share costs ETB %. Pay for whole shares', o.share_price using errcode = '22023'; end if;
      v_count := (v_amount / o.share_price)::integer;
      select coalesce(sum(shares_count), 0) into v_has from public.shares where member_id = m.id and status <> 'Rejected';
      if v_has + v_count < public.min_shares_for(m.id) then raise exception 'A member needs at least % shares', public.min_shares_for(m.id) using errcode = '22023'; end if;
    end if;
  end if;

  insert into public.payment_notices(member_id, branch_id, purpose, account_id, loan_id, shares_count, amount, provider, paid_to, reference)
  values (m.id, coalesce(a.branch_id, m.branch_id), v_what, a.id, l.id, v_count, v_amount, v_to->>'provider', v_to->>'number', v_ref) returning id into v_id;
  perform public.notify_users(public.staff_who_can('finance.deposit', coalesce(a.branch_id, m.branch_id)), 'waiting_tx', 'Payment from the app to check',
    m.full_name || ', ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' (' || v_ref || ').', v_id);
  return jsonb_build_object('id', v_id, 'status', 'waiting');
end; $$;

create or replace function public.decide_payment_notice(p_id uuid, p_accept boolean, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare n public.payment_notices%rowtype; me record; m public.members%rowtype; a public.accounts%rowtype; l public.loans%rowtype; o public.org_settings%rowtype;
  t jsonb; v_owed numeric; v_next text;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into n from public.payment_notices where id = p_id for update;
  if not found then raise exception 'Payment notice not found' using errcode = '22023'; end if;
  if not public.is_super_admin() and not (public.has_permission('finance.deposit') and me.branch_id is not distinct from n.branch_id) then
    raise exception 'Not allowed to decide on this payment' using errcode = '42501';
  end if;
  if n.status <> 'waiting' then raise exception 'This payment was already decided' using errcode = '22023'; end if;
  select * into m from public.members where id = n.member_id;
  if m.user_id = auth.uid() or exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id = m.id) then
    raise exception 'This is your own payment, so another person must check it' using errcode = '42501';
  end if;
  if p_accept is null then raise exception 'Accept or refuse the payment' using errcode = '22023'; end if;

  if not p_accept then
    if length(btrim(coalesce(p_reason, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.payment_notices set status = 'refused', reason = btrim(p_reason), decided_by = auth.uid(), decided_at = now() where id = n.id;
    perform public.notify_users(array[m.user_id], 'money', 'Payment not confirmed', 'ETB ' || to_char(n.amount, 'FM999,999,999,990.00') || ', reference ' || n.reference || '. ' || btrim(p_reason), n.id);
    return jsonb_build_object('status', 'refused');
  end if;

  if exists (select 1 from public.transactions where upper(regexp_replace(gateway_ref, '\s', '', 'g')) = n.reference and payment_gateway = public.payment_channel(n.provider) and tx_type = 'deposit' and status <> 'Rejected') then
    raise exception 'A deposit with the reference % is already recorded', n.reference using errcode = '22023';
  end if;
  if n.account_id is null then
    select * into a from public.accounts where member_id = m.id and status = 'Verified' and category <> 'Time Deposit' order by created_at limit 1;
    if not found then raise exception 'Verify the member and open the savings account first, then accept the payment' using errcode = '22023'; end if;
  else select * into a from public.accounts where id = n.account_id; end if;

  t := public.record_transaction('deposit', 'notice:' || n.id, a.id, n.amount, null, public.payment_channel(n.provider), n.reference, null);
  if n.purpose = 'loan' then
    perform public.accrue_loan(n.loan_id);
    select * into l from public.loans where id = n.loan_id;
    v_owed := least(n.amount, l.outstanding_balance + l.interest_owed + l.penalty_owed);
    if t->>'status' = 'Completed' and l.status in ('Active', 'Written off') and v_owed > 0 then
      perform public.repay_loan('notice:' || n.id || ':loan', l.id, v_owed);
    else v_next := 'The deposit is not finished. Record the loan repayment after it is approved'; end if;
  elsif n.purpose = 'shares' then
    select * into o from public.org_settings where id;
    if n.shares_count * o.share_price <> n.amount then v_next := 'The share price has changed. The money is in the savings account, so register the shares by hand';
    else
      insert into public.shares(member_id, account_id, branch_id, category, shares_count, unit_price, status, registered_by)
      values (m.id, a.id, a.branch_id, case when exists (select 1 from public.shares where member_id = m.id and status = 'Verified') then 'REGULAR SHARE' else 'MEMBERS SHARE' end, n.shares_count, o.share_price, 'Pending', auth.uid());
      v_next := 'The shares now wait for approval by another person';
    end if;
  elsif n.purpose = 'registration' then v_next := 'The money is in the savings account. Now register the shares of the member';
  end if;
  update public.payment_notices set status = 'accepted', account_id = a.id, transaction_id = (t->>'id')::uuid, decided_by = auth.uid(), decided_at = now() where id = n.id;
  return jsonb_build_object('status', 'accepted', 'tx_ref', t->'tx_ref', 'tx_status', t->'status', 'next', v_next);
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
      'nominee', m.nominee_name, 'nominee_relationship', case when m.kind = 'individual' then m.nominee_relationship else m.institution->>'contact_role' end, 'kind', m.kind, 'gender', m.gender, 'dob', m.date_of_birth, 'occupation', m.occupation, 'nominee_phone', m.nominee_phone, 'fan', m.fan is not null,
      'application', case when m.kyc_status in ('pending', 'kyc_waiting') then jsonb_build_object('shares', m.application->'purchased', 'monthly', m.application->'monthly') end, 'branch', (select name from public.branches where id = m.branch_id)),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category, 'balance', a.balance, 'reserved', a.reserved_fund,
        'rate', a.interest_rate, 'matures', a.matures_on, 'status', a.status) order by a.created_at) from public.accounts a where a.member_id = m.id), '[]'::jsonb),
    'saving', (select jsonb_build_object('monthly', s.monthly, 'behind', s.behind, 'months', s.months_behind) from public.saving_status(null, m.id) s where s.monthly > 0 or s.behind > 0),
    'shares', coalesce((select jsonb_agg(jsonb_build_object('count', s.shares_count, 'total', s.total_amount, 'status', s.status, 'at', s.created_at) order by s.created_at) from public.shares s where s.member_id = m.id), '[]'::jsonb),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'purpose', l.purpose, 'paid_out', l.disbursed_on,
        'next_due', case when l.status = 'Active' and l.disbursed_on is not null then (l.disbursed_on + make_interval(months => least(public.loan_months_due(l) + 1, l.term_months)))::date end, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'principal', l.principal, 'rate', l.interest_rate,
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'overdue', case when l.status = 'Written off' then to_jsonb(l.outstanding_balance + l.interest_owed + l.penalty_owed) else public.loan_late(l)->'overdue' end,
        -- The member still owes a written-off loan, so the app shows it as an open, late loan.
        'status', case l.status when 'Written off' then 'Active' else l.status end, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'notices', coalesce((select jsonb_agg(n.j order by n.created_at desc) from (select x.created_at, jsonb_build_object('purpose', x.purpose, 'amount', x.amount, 'provider', x.provider, 'reference', x.reference,
        'status', x.status, 'reason', x.reason, 'at', x.created_at) j from public.payment_notices x where x.member_id = m.id order by x.created_at desc limit 20) n), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
end; $$;

create or replace function public.credit_rows(p_branch uuid, p_member uuid)
returns table (member_id uuid, points integer, level text, times numeric, months integer, savings numeric, owed numeric, credit_limit numeric, reason text, parts jsonb)
language sql stable security definer set search_path = public as $$
  with r as (select credit_rules c, greatest(min_shares, 1) as min_shares, date_trunc('month', public.business_today()::timestamp) as m0 from public.org_settings where id),
    who as (select m.id, m.kyc_status from public.members m where (p_branch is null or m.branch_id = p_branch) and (p_member is null or m.id = p_member)
      and exists (select 1 from public.accounts a where a.member_id = m.id and a.status not in ('New', 'Pending', 'Closed'))),
    sav as (select a.member_id, sum(a.balance) as balance from public.accounts a join who on who.id = a.member_id where a.status not in ('New', 'Pending', 'Closed') group by 1),
    shr as (select s.member_id, sum(s.shares_count) as n from public.shares s join who on who.id = s.member_id where s.status = 'Verified' group by 1),
    dep as (select x.member_id, min(x.mon) as first, count(distinct x.mon) filter (where x.mon >= r.m0 - interval '11 months') as saved, bool_or(x.mon = r.m0) as this_month
      from r cross join (select t.member_id, date_trunc('month', t.created_at at time zone 'Africa/Addis_Ababa') as mon from public.counted_transactions t join who on who.id = t.member_id
        where t.tx_type = 'deposit' and t.status = 'Completed') x group by 1),
    lo as (select l.member_id, sum(l.outstanding_balance) filter (where l.status in ('Active', 'Written off')) as owed,
        coalesce(sum(case when l.status = 'Written off' then l.outstanding_balance + l.interest_owed + l.penalty_owed else (k.late->>'overdue')::numeric end), 0) as overdue,
        sum(l.principal) as lent, sum(l.principal - l.outstanding_balance) as paid
      from public.loans l join who on who.id = l.member_id left join lateral (select public.loan_late(l) as late where l.status = 'Active') k on true where l.status in ('Active', 'Closed', 'Written off') and l.principal > 0 group by 1),
    f as (select who.id, who.kyc_status, r.c, coalesce(sav.balance, 0) as savings, coalesce(lo.owed, 0) as owed, coalesce(lo.overdue, 0) as overdue,
        coalesce((extract(year from age(r.m0, dep.first)) * 12 + extract(month from age(r.m0, dep.first)))::integer, 0) as months, dep.first is not null as started,
        coalesce(dep.saved, 0) as saved, coalesce(dep.this_month, false) as this_month, least(1, coalesce(shr.n, 0)::numeric / r.min_shares) as shares, lo.lent, lo.paid
      from who cross join r left join sav on sav.member_id = who.id left join shr on shr.member_id = who.id left join dep on dep.member_id = who.id left join lo on lo.member_id = who.id),
    -- The current month counts as soon as the member saved in it. Fewer than six months of saving cannot give the full part.
    g as (select f.*, least(11, f.months) + f.this_month::integer as due from f),
    p as (select g.*, jsonb_build_object(
        'start', round(10 * (c->>'start')::numeric * started::integer),
        'shares', round(10 * (c->>'shares')::numeric * shares),
        'time', round(10 * (c->>'time')::numeric * least(1, months / (c->>'full_months')::numeric)),
        'regular', round(10 * (c->>'regular')::numeric * case when due > 0 then least(1, saved::numeric / due) * least(1, due / 6.0) else 0 end),
        'balance', round(10 * (c->>'balance')::numeric * greatest(0, least(1, savings / (c->>'full_balance')::numeric))),
        -- Without a loan so far: half of the part. A late payment takes all of it away.
        'repay', round(10 * (c->>'repay')::numeric * case when overdue > 0 then 0 when lent > 0 then 0.5 + 0.5 * greatest(0, least(1, paid / lent)) else 0.5 end)) as parts from g),
    s as (select p.*, least(1000, (select sum(v::numeric) from jsonb_each_text(p.parts) e(k, v)))::integer as points from p),
    l as (select s.*, case when points >= (c->>'gold_from')::integer then 'Gold' when points >= (c->>'silver_from')::integer then 'Silver' else 'Bronze' end as level from s),
    t as (select l.*, (c->>(lower(level) || '_times'))::numeric as times,
        case when kyc_status <> 'verified' then 'id' when overdue > 0 then 'late' when months < (c->>'min_months')::integer then 'months' end as reason from l)
  select id, points, level, times, months, savings, owed,
    case when reason is null then greatest(0, floor((least(savings * times, coalesce((c->>'max_limit')::numeric, savings * times)) - owed) / 100) * 100) else 0 end, reason, parts from t;
$$;

create or replace function public.work_waiting()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return '{}'::jsonb; end if;
  b := public.report_scope(null);
  return jsonb_build_object(
    'transactions', (select count(*) from public.transactions where status = 'Pending' and (b is null or branch_id = b)),
    'members', (select count(*) from public.members where kyc_status in ('pending', 'kyc_waiting') and (b is null or branch_id = b)),
    'accounts', (select count(*) from public.accounts where status in ('New', 'Pending') and (b is null or branch_id = b)),
    'shares', (select count(*) from public.shares where status = 'Pending' and (b is null or branch_id = b))
      + (select count(*) from public.share_requests where status = 'Pending' and pay_from <= public.business_today() and (b is null or branch_id = b)),
    'notices', (select count(*) from public.payment_notices where status = 'waiting' and (b is null or branch_id = b)),
    'loans_committee', (select count(*) from public.loans where status = 'Pending' and (b is null or branch_id = b)),
    'write_offs', (select count(*) from public.loan_write_offs where status = 'Pending' and (b is null or branch_id = b)),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and (b is null or branch_id = b)));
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
    with q as (select case p_id when 'loan_status' then l.status when 'loan_product' then l.product_type else coalesce(m.gender, case when m.kind = 'individual' then 'Not recorded' else 'Institution' end) end as k, count(*) as n, sum(l.principal) as p,
        coalesce(sum(l.principal) filter (where l.status in ('Active', 'Closed', 'Written off')), 0) as d, coalesce(sum(l.outstanding_balance) filter (where l.status = 'Active'), 0) as o
      from public.loans l join public.members m on m.id = l.member_id where l.created_at < z and (b is null or l.branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(k, n, p, d, o) order by k), jsonb_build_array('Total', sum(n), sum(p), sum(d), sum(o)) into r, tot from q;
  elsif p_id in ('loans_active', 'loans_closed', 'loans_past_term') then
    c := '[["Loan","text"],["Member","text"],["Product","text"],["Applied","date"],["Term (months)","num"],["End of term","date"],["Amount (ETB)","money"],["Repaid (ETB)","money"],["Outstanding (ETB)","money"]]';
    with q as (select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, (l.created_at at time zone 'Africa/Addis_Ababa')::date as d, l.term_months as t,
        ((l.created_at at time zone 'Africa/Addis_Ababa')::date + make_interval(months => l.term_months))::date as e, l.principal as p, l.outstanding_balance as o
      from public.loans l join public.members m on m.id = l.member_id where (b is null or l.branch_id = b) and l.status = case p_id when 'loans_closed' then 'Closed' else 'Active' end)
    select (select jsonb_agg(jsonb_build_array(no, full_name, product_type, d, t, e, p, p - o, o) order by e) from (select * from q where p_id <> 'loans_past_term' or e < v_to order by e limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(p), 0), coalesce(sum(p - o), 0), coalesce(sum(o), 0)) from q where p_id <> 'loans_past_term' or e < v_to) into r, tot;
  elsif p_id = 'loans_written_off' then
    c := '[["Written off on","date"],["Loan","text"],["Member","text"],["Product","text"],["Reason","text"],["Approved by","text"],["Written off (ETB)","money"],["Recovered (ETB)","money"],["Still owed (ETB)","money"]]';
    with q as (select (w.reviewed_at at time zone 'Africa/Addis_Ababa')::date as d, coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, w.reason, p.full_name as who, w.amount as x, w.amount - l.outstanding_balance as y, l.outstanding_balance as o
      from public.loan_write_offs w join public.loans l on l.id = w.loan_id join public.members m on m.id = w.member_id left join public.profiles p on p.id = w.reviewed_by
      where w.status = 'Completed' and w.reviewed_at >= a and w.reviewed_at < z and (b is null or w.branch_id = b))
    select (select jsonb_agg(jsonb_build_array(d, no, full_name, product_type, reason, who, x, y, o) order by d desc, no) from (select * from q order by d desc, no limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(x), 0), coalesce(sum(y), 0), coalesce(sum(o), 0)) from q) into r, tot;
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

