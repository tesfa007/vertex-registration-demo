-- Share transfers between members, and shares paid back. One officer asks, the branch manager approves.

alter table public.org_settings add column if not exists share_rules jsonb not null
  default '{"transfer": true, "transfer_fee": 0, "refund": true, "refund_wait": 0, "refund_fee": 0, "loan_block": true}';

-- Shares that leave a member are written as a line with a minus, so the history stays and every total is right.
alter table public.shares drop constraint if exists shares_shares_count_check;
alter table public.shares add constraint shares_shares_count_check check (shares_count <> 0);

create table if not exists public.share_requests (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'SHR-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  kind text not null check (kind in ('transfer', 'refund')),
  branch_id uuid not null references public.branches(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  account_id uuid not null references public.accounts(id) on delete restrict,
  to_branch_id uuid references public.branches(id) on delete restrict,
  to_member_id uuid references public.members(id) on delete restrict,
  to_account_id uuid references public.accounts(id) on delete restrict,
  shares_count integer not null check (shares_count > 0),
  amount numeric(14,2) not null check (amount > 0),
  paid boolean not null default false,
  fee numeric(14,2) not null default 0 check (fee >= 0),
  reason text not null check (length(reason) between 5 and 300),
  pay_from date not null,
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  requested_by uuid references public.profiles(id) on delete set null,
  requested_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text check (length(review_note) <= 300),
  check ((kind = 'transfer') = (to_member_id is not null)), check (to_member_id is distinct from member_id)
);
create unique index if not exists idx_share_requests_open on public.share_requests(member_id) where status = 'Pending';
create index if not exists idx_share_requests_branch on public.share_requests(branch_id, requested_at);
alter table public.share_requests enable row level security;
revoke all on public.share_requests from public, anon, authenticated;
grant select, insert, update, delete on public.share_requests to service_role;
drop trigger if exists trg_audit on public.share_requests;
create trigger trg_audit after insert or update on public.share_requests for each row execute function public.write_audit_log('Share transfer or refund');
alter table public.shares add column if not exists request_id uuid references public.share_requests(id) on delete restrict;

alter table public.transactions drop constraint if exists transactions_tx_type_check;
alter table public.transactions add constraint transactions_tx_type_check check (tx_type in
  ('deposit', 'withdrawal', 'transfer', 'share_purchase', 'fee', 'loan_disbursement', 'loan_repayment', 'reversal', 'loan_interest', 'savings_interest', 'dividend', 'share_refund'));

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
where r.status = 'Completed' and r.kind = 'transfer' and not r.paid;
revoke all on public.ledger_lines from public, anon, authenticated;

/* ---------- rules ---------- */
create or replace function public.save_share_rules(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_fee numeric := (p->>'transfer_fee')::numeric(12,2); v_wait integer := (p->>'refund_wait')::integer; v_cut numeric := (p->>'refund_fee')::numeric(5,2);
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if v_fee is null or v_fee not between 0 and 1000000 then raise exception 'Enter the transfer fee, 0 or more' using errcode = '22023'; end if;
  if v_wait is null or v_wait not between 0 and 730 then raise exception 'The waiting time must be between 0 and 730 days' using errcode = '22023'; end if;
  if v_cut is null or v_cut not between 0 and 99 then raise exception 'The part kept back must be between 0 and 99 percent' using errcode = '22023'; end if;
  update public.org_settings set share_rules = jsonb_build_object('transfer', coalesce((p->>'transfer')::boolean, false), 'transfer_fee', v_fee, 'refund', coalesce((p->>'refund')::boolean, false),
    'refund_wait', v_wait, 'refund_fee', v_cut, 'loan_block', coalesce((p->>'loan_block')::boolean, false)), updated_by = auth.uid(), updated_at = now() where id;
end; $$;

/* ---------- internal helpers ---------- */
create or replace function public.shares_held(p_member uuid)
returns integer language sql stable security definer set search_path = public as $$
  select coalesce(sum(shares_count), 0)::integer from public.shares where member_id = p_member and status = 'Verified';
$$;
-- The account that pays or receives: the oldest active one that is not a time deposit.
create or replace function public.share_account(p_member uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select id from public.accounts where member_id = p_member and status = 'Verified' and category <> 'Time Deposit' order by created_at, id limit 1;
$$;
-- The oldest shares leave first, at the price that was paid for them.
create or replace function public.share_lots(p_member uuid, p_count integer)
returns table(account_id uuid, category text, unit_price numeric, take integer) language sql stable security definer set search_path = public as $$
  select q.account_id, q.category, q.unit_price, least(q.n, p_count - q.before)::integer from (
    select g.*, coalesce(sum(g.n) over (order by g.first_at, g.account_id, g.category, g.unit_price rows between unbounded preceding and 1 preceding), 0) as before
    from (select s.account_id, s.category, s.unit_price, sum(s.shares_count) as n, min(s.created_at) as first_at from public.shares s
      where s.member_id = p_member and s.status = 'Verified' group by 1, 2, 3 having sum(s.shares_count) > 0) g) q
  where q.before < p_count;
$$;
-- Used when a request is made and again when it is approved.
create or replace function public.share_change_check(p_kind text, p_member uuid, p_count integer, p_to uuid)
returns void language plpgsql stable security definer set search_path = public as $$
declare o public.org_settings%rowtype; v_has integer := public.shares_held(p_member); v_to integer;
begin
  select * into o from public.org_settings where id;
  if not coalesce((o.share_rules->>p_kind)::boolean, false) then
    raise exception '%', case p_kind when 'transfer' then 'Share transfers are switched off' else 'Paying shares back is switched off' end using errcode = '42501';
  end if;
  if not exists (select 1 from public.members where id = p_member and kyc_status = 'verified') then raise exception 'The ID check of this member is not approved' using errcode = '22023'; end if;
  if p_count is null or p_count < 1 then raise exception 'Enter the number of shares' using errcode = '22023'; end if;
  if p_count > v_has then raise exception 'This member has % approved shares', v_has using errcode = '22023'; end if;
  if v_has - p_count between 1 and o.min_shares - 1 then
    raise exception 'The member must keep at least % shares, or give up all %', o.min_shares, v_has using errcode = '22023';
  end if;
  if exists (select 1 from public.shares where member_id = p_member and status = 'Pending') then raise exception 'A share purchase of this member is waiting for approval. Decide on it first' using errcode = '22023'; end if;
  if (o.share_rules->>'loan_block')::boolean and exists (select 1 from public.loans where member_id = p_member and status in ('Pending', 'Approved', 'Active')) then
    raise exception 'This member has an open loan, so the shares stay until it is repaid' using errcode = '22023';
  end if;
  if public.share_account(p_member) is null then raise exception 'This member has no active savings account' using errcode = '22023'; end if;
  if p_kind = 'transfer' then
    if p_to is null or p_to = p_member then raise exception 'Choose another member who receives the shares' using errcode = '22023'; end if;
    if not exists (select 1 from public.members where id = p_to and kyc_status = 'verified') then raise exception 'The ID check of the receiving member is not approved' using errcode = '22023'; end if;
    if public.share_account(p_to) is null then raise exception 'The receiving member has no active savings account' using errcode = '22023'; end if;
    v_to := public.shares_held(p_to) + p_count;
    if v_to < o.min_shares then raise exception 'A member needs at least % shares. The receiver would have %', o.min_shares, v_to using errcode = '22023'; end if;
  end if;
end; $$;

/* ---------- ask ---------- */
-- Finds the receiver by the exact member number, also in another branch, so the officer can check the name.
create or replace function public.share_receiver(p_number text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.is_super_admin() or public.has_permission('members.create_branch')) then raise exception 'Your access does not include shares' using errcode = '42501'; end if;
  return (select jsonb_build_object('id', m.id, 'name', m.full_name, 'number', m.member_number, 'branch', b.name, 'verified', m.kyc_status = 'verified')
    from public.members m join public.branches b on b.id = m.branch_id where upper(m.member_number) = upper(btrim(p_number)));
end; $$;

create or replace function public.request_share_change(p_kind text, p_member uuid, p_count integer, p_to uuid, p_paid boolean, p_reason text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; t public.members%rowtype; s jsonb; v_amount numeric; v_fee numeric; v_id uuid; v_no text; v_from date;
begin
  if p_kind not in ('transfer', 'refund') then raise exception 'Unknown request' using errcode = '22023'; end if;
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into m from public.members where id = p_member for update;
  if not found or not (public.is_super_admin() or (public.has_permission('members.create_branch') and m.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'You are not allowed to change the shares of this member' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_reason, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  if exists (select 1 from public.members where user_id = auth.uid() and id in (p_member, p_to)) or exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id in (p_member, p_to)) then
    raise exception 'These are your own shares, so another officer must enter the request' using errcode = '42501';
  end if;
  if exists (select 1 from public.share_requests where member_id = p_member and status = 'Pending') then raise exception 'A request for this member is already waiting for approval' using errcode = '22023'; end if;
  if p_kind = 'refund' then p_to := null; end if;
  perform public.share_change_check(p_kind, p_member, p_count, p_to);
  if p_to is not null then select * into t from public.members where id = p_to; end if;
  select share_rules into s from public.org_settings where id;
  select sum(l.take * l.unit_price) into v_amount from public.share_lots(p_member, p_count) l;
  v_fee := case p_kind when 'transfer' then (s->>'transfer_fee')::numeric else round(v_amount * (s->>'refund_fee')::numeric / 100, 2) end;
  v_from := public.business_today() + case p_kind when 'refund' then (s->>'refund_wait')::integer else 0 end;
  insert into public.share_requests(kind, branch_id, member_id, account_id, to_branch_id, to_member_id, to_account_id, shares_count, amount, paid, fee, reason, pay_from, requested_by)
  values (p_kind, m.branch_id, m.id, public.share_account(m.id), t.branch_id, t.id, case when t.id is not null then public.share_account(t.id) end, p_count, v_amount,
    p_kind = 'transfer' and coalesce(p_paid, false), v_fee, btrim(p_reason), v_from, auth.uid()) returning id, number into v_id, v_no;
  perform public.notify_users(public.staff_who_can('branch.approve', m.branch_id), 'waiting_account', case p_kind when 'transfer' then 'Share transfer to approve' else 'Share refund to approve' end,
    m.full_name || ', ' || p_count || ' shares (' || v_no || ').', v_id);
  return jsonb_build_object('id', v_id, 'number', v_no, 'amount', v_amount, 'fee', v_fee, 'pay_from', v_from);
end; $$;

/* ---------- decide ---------- */
-- Internal: one completed entry on an account that is already locked.
create or replace function public.post_share_entry(r public.share_requests, p_account uuid, p_type text, p_amount numeric, p_text text)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare a public.accounts%rowtype; v_new numeric(14,2); v_key text := 'SHR:' || r.id || ':' || p_type;
begin
  select * into a from public.accounts where id = p_account for update;
  v_new := a.balance + case p_type when 'share_refund' then p_amount else -p_amount end;
  if v_new < a.reserved_fund then raise exception 'Account % has only ETB % available. ETB % is needed', a.account_number, greatest(a.balance - a.reserved_fund, 0), p_amount using errcode = '22023'; end if;
  update public.accounts set balance = v_new, updated_at = now() where id = a.id;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, checker_id, status, narration)
  values (v_key, encode(digest(v_key, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'TXN-' || upper(substr(gen_random_uuid()::text, 1, 8)), p_type, p_amount, a.balance, v_new,
    'Internal', r.number, r.requested_by, auth.uid(), 'Completed', p_text);
end; $$;

create or replace function public.review_share_change(p_id uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare r public.share_requests%rowtype; l record; v_sum numeric := 0; v_n integer := 0; v_to_acc uuid; v_acc uuid; v_name text; v_other text;
begin
  select * into r from public.share_requests where id = p_id for update;
  if not found or r.status <> 'Pending' then raise exception 'This request is not waiting for approval' using errcode = '22023'; end if;
  if not coalesce(p_approve, false) and r.requested_by = auth.uid() and exists (select 1 from public.current_active_profile()) then
    null;  -- the officer who asked can take the request back
  elsif not (public.is_super_admin() or (public.has_permission('branch.approve') and r.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'The branch manager of the member decides on this request' using errcode = '42501';
  end if;
  if not coalesce(p_approve, false) then
    if length(btrim(coalesce(p_note, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.share_requests set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = btrim(p_note) where id = r.id;
    perform public.notify_users(array[r.requested_by], 'result', 'Share request refused', r.number || ': ' || btrim(p_note), r.id);
    return;
  end if;
  if r.requested_by = auth.uid() then raise exception 'You entered this request, so another person must approve it' using errcode = '42501'; end if;
  if exists (select 1 from public.members where user_id = auth.uid() and id in (r.member_id, r.to_member_id)) or exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id in (r.member_id, r.to_member_id)) then
    raise exception 'You cannot approve something for your own member account' using errcode = '42501';
  end if;
  if r.pay_from > public.business_today() then raise exception 'The waiting time ends on %', to_char(r.pay_from, 'DD Mon YYYY') using errcode = '22023'; end if;
  perform public.assert_within_approval_limit('tx', r.amount);
  -- Two approvals for the same people wait for each other; accounts are locked in one order.
  perform 1 from public.members where id in (r.member_id, r.to_member_id) order by id for update;
  perform public.share_change_check(r.kind, r.member_id, r.shares_count, r.to_member_id);
  v_acc := public.share_account(r.member_id); v_to_acc := case when r.to_member_id is not null then public.share_account(r.to_member_id) end;
  perform 1 from public.accounts where id in (v_acc, v_to_acc) order by id for update;

  for l in select * from public.share_lots(r.member_id, r.shares_count) loop
    insert into public.shares(member_id, account_id, branch_id, category, shares_count, unit_price, status, registered_by, request_id)
    values (r.member_id, l.account_id, r.branch_id, l.category, -l.take, l.unit_price, 'Verified', r.requested_by, r.id);
    if r.kind = 'transfer' then
      insert into public.shares(member_id, account_id, branch_id, category, shares_count, unit_price, status, registered_by, request_id)
      values (r.to_member_id, v_to_acc, r.to_branch_id, l.category, l.take, l.unit_price, 'Verified', r.requested_by, r.id);
    end if;
    v_sum := v_sum + l.take * l.unit_price; v_n := v_n + l.take;
  end loop;
  if v_n <> r.shares_count or v_sum <> r.amount then raise exception 'The shares of this member changed after the request. Refuse it and enter it again' using errcode = '22023'; end if;

  select full_name into v_name from public.members where id = r.member_id;
  select full_name into v_other from public.members where id = r.to_member_id;
  if r.paid then
    perform public.post_share_entry(r, v_to_acc, 'share_purchase', r.amount, r.shares_count || ' shares bought from ' || v_name);
    perform public.post_share_entry(r, v_acc, 'share_refund', r.amount, r.shares_count || ' shares sold to ' || v_other);
  elsif r.kind = 'refund' then
    perform public.post_share_entry(r, v_acc, 'share_refund', r.amount, r.shares_count || ' shares paid back');
  end if;
  if r.fee > 0 then perform public.post_share_entry(r, v_acc, 'fee', r.fee, case r.kind when 'transfer' then 'Share transfer fee' else 'Kept back from the shares' end); end if;
  update public.share_requests set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = nullif(btrim(coalesce(p_note, '')), ''), account_id = v_acc, to_account_id = v_to_acc where id = r.id;
  perform public.notify_users(array[r.requested_by], 'result', 'Share request approved', v_name || ', ' || r.shares_count || ' shares (' || r.number || ').', r.id);
  if not r.paid and r.kind = 'transfer' then
    perform public.notify_users(array(select user_id from public.members where id = r.member_id), 'money', 'Shares given', r.shares_count || ' shares to ' || v_other || '. Ref ' || r.number || '.', r.id);
    perform public.notify_users(array(select user_id from public.members where id = r.to_member_id), 'money', 'Shares received', r.shares_count || ' shares from ' || v_name || '. Ref ' || r.number || '.', r.id);
  end if;
end; $$;

create or replace function public.share_request_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(null);
begin
  return coalesce((select jsonb_agg(q.j order by q.waiting desc, q.requested_at desc) from (select r.requested_at, r.status = 'Pending' as waiting, jsonb_build_object('id', r.id, 'number', r.number, 'kind', r.kind,
      'member', m.full_name, 'member_number', m.member_number, 'to', t.full_name, 'to_number', t.member_number, 'to_branch', case when r.to_branch_id <> r.branch_id then tb.name end, 'branch', b1.name,
      'count', r.shares_count, 'amount', r.amount, 'fee', r.fee, 'paid', r.paid, 'reason', r.reason, 'pay_from', r.pay_from, 'ready', r.pay_from <= public.business_today(), 'status', r.status,
      'by', p.full_name, 'at', r.requested_at, 'reviewer', c.full_name, 'reviewed_at', r.reviewed_at, 'note', r.review_note, 'own', r.requested_by is not distinct from auth.uid(),
      'can_review', public.is_super_admin() or (public.has_permission('branch.approve') and r.branch_id = b)) as j
    from public.share_requests r join public.members m on m.id = r.member_id join public.branches b1 on b1.id = r.branch_id left join public.members t on t.id = r.to_member_id left join public.branches tb on tb.id = r.to_branch_id
    left join public.profiles p on p.id = r.requested_by left join public.profiles c on c.id = r.reviewed_by
    where b is null or r.branch_id = b or r.to_branch_id = b order by (r.status = 'Pending') desc, r.requested_at desc limit 300) q), '[]');
end; $$;

/* ---------- functions that know every kind of entry ---------- */
create or replace function public.enforce_money_safety()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  a record; v_kyc text;
  v_in boolean := new.tx_type in ('deposit', 'loan_disbursement', 'savings_interest', 'dividend', 'share_refund') or (new.tx_type = 'transfer' and new.balance_after > new.balance_before);
begin
  -- Refusing a waiting entry must always work. Debts can be collected from a restricted account.
  -- A correction has its own checks in request_reversal and post_reversal.
  if new.status = 'Rejected' or new.tx_type in ('loan_repayment', 'loan_interest', 'reversal')
     or (new.tx_type = 'fee' and new.tx_ref like 'PEN-%') then return new; end if;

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
        ('fee', null, 'Fee charged'), ('loan_interest', null, 'Loan interest paid'), ('savings_interest', null, 'Interest added to your savings'), ('dividend', null, 'Dividend paid to you'), ('share_refund', null, 'Money for your shares'), ('reversal', null, 'Correction on your account')) x(k, e, t) where k = new.tx_type;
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
    'loans_committee', (select count(*) from public.loans where status = 'Pending' and (b is null or branch_id = b)),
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

revoke all on function public.shares_held(uuid), public.share_account(uuid), public.share_lots(uuid, integer), public.share_change_check(text, uuid, integer, uuid),
  public.post_share_entry(public.share_requests, uuid, text, numeric, text) from public, anon, authenticated;
revoke all on function public.save_share_rules(jsonb), public.share_receiver(text), public.request_share_change(text, uuid, integer, uuid, boolean, text), public.review_share_change(uuid, boolean, text), public.share_request_list() from public, anon;
grant execute on function public.save_share_rules(jsonb), public.share_receiver(text), public.request_share_change(text, uuid, integer, uuid, boolean, text), public.review_share_change(uuid, boolean, text), public.share_request_list() to authenticated;
