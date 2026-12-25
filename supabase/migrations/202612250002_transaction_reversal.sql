-- Correct a posted transaction. The entry itself never changes: a linked entry with the opposite effect is
-- posted today, so the history, the statement and the ledger stay complete. One person asks with a reason,
-- another person approves it in the usual queue.
-- Also: an approved entry now stores the balance at the moment of approval. Before, it kept the balance of the
-- moment of the request, and money that moved in between could make a withdrawal look like money in.
-- Idempotent: safe to re-run.
alter table public.transactions add column if not exists reverses uuid references public.transactions(id) on delete restrict;
-- The browser may read this table column by column only.
grant select (reverses) on public.transactions to authenticated;
create unique index if not exists idx_transactions_reverses on public.transactions(reverses) where reverses is not null and status <> 'Rejected';
alter table public.transactions drop constraint if exists transactions_tx_type_check;
alter table public.transactions add constraint transactions_tx_type_check check (tx_type in
  ('deposit', 'withdrawal', 'transfer', 'share_purchase', 'fee', 'loan_disbursement', 'loan_repayment', 'reversal'));
alter table public.transactions drop constraint if exists transactions_reversal_link;
alter table public.transactions add constraint transactions_reversal_link check ((tx_type = 'reversal') = (reverses is not null));

insert into public.permission_catalog (permission, module, label, sort) values
  ('finance.reverse', 'Payments', 'Ask for a wrong transaction to be reversed', 24)
on conflict (permission) do update set module = excluded.module, label = excluded.label, sort = excluded.sort;
insert into public.role_permissions (role, permission) values
  ('staff_officer', 'finance.reverse'), ('customer_service_officer', 'finance.reverse'), ('finance_officer', 'finance.reverse'), ('branch_manager', 'finance.reverse')
on conflict do nothing;

-- For figures about activity: a deposit entered by mistake and reversed is not a deposit.
-- The ledger reports use ledger_lines, which shows both entries.
create or replace view public.counted_transactions as
select t.* from public.transactions t
where not exists (select 1 from public.transactions r where r.reverses = t.id and r.status = 'Completed');
revoke all on public.counted_transactions from public, anon, authenticated;

/* ---------- ledger: a correction uses the same heads as the entry it corrects, on the other side ---------- */
create or replace view public.ledger_lines as
select t.id as tx_id, t.created_at, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, t.tx_ref, t.tx_type,
  t.branch_id, t.member_id, t.account_id, l.head, l.class, l.side, t.amount, k.kind
from public.transactions t
join public.accounts a on a.id = t.account_id
left join public.transactions o on o.id = t.reverses
cross join lateral (select coalesce(o.tx_type, t.tx_type) as kind,
  t.tx_type in ('deposit', 'loan_disbursement') or (t.tx_type in ('transfer', 'reversal') and t.balance_after > t.balance_before) as money_in) k
cross join lateral (values
  (case k.kind when 'deposit' then coalesce(t.payment_gateway, 'Cash') when 'withdrawal' then coalesce(t.payment_gateway, 'Cash')
     when 'transfer' then 'Transfers between accounts' when 'share_purchase' then 'Share capital' when 'fee' then 'Fee income' else 'Loans to members' end,
   case k.kind when 'share_purchase' then 'Capital' when 'fee' then 'Income' when 'transfer' then 'Transfers' else 'Asset' end,
   case when k.money_in then 'Debit' else 'Credit' end),
  ('Savings: ' || a.category, 'Liability', case when k.money_in then 'Credit' else 'Debit' end)
) as l(head, class, side)
where t.status = 'Completed';
revoke all on public.ledger_lines from public, anon, authenticated;

/* ---------- ask ---------- */
-- A repayment does not store its loan, but its fingerprint was made from the loan and the amount.
create or replace function public.repaid_loan(t public.transactions)
returns uuid language sql stable security definer set search_path = public, extensions as $$
  select id from public.loans where account_id = t.account_id and status in ('Active', 'Closed')
    and t.request_hash in (encode(digest(id::text || '|' || t.amount::text, 'sha256'), 'hex'), encode(digest(id::text || '|' || trim_scale(t.amount)::text, 'sha256'), 'hex'));
$$;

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
  if t.tx_type in ('share_purchase', 'loan_disbursement') then
    raise exception 'Share purchases and loan payouts cannot be reversed here, because the shares or the loan would remain' using errcode = '22023';
  end if;
  if t.tx_type = 'loan_repayment' and public.repaid_loan(t) is null then raise exception 'The loan of this repayment was not found' using errcode = '22023'; end if;
  -- A transfer has two entries. The request is made on the receiving side, where the money must still be.
  if t.tx_type = 'transfer' and t.idempotency_key like '%:dr' then
    select * into t from public.transactions where idempotency_key = regexp_replace(t.idempotency_key, ':dr$', ':cr') and request_hash = t.request_hash for update;
    if not found then raise exception 'The other side of this transfer was not found' using errcode = '22023'; end if;
  end if;
  if exists (select 1 from public.transactions where reverses = t.id and status = 'Pending') then raise exception 'A reversal of this transaction is already waiting for approval' using errcode = '22023'; end if;
  if exists (select 1 from public.transactions where reverses = t.id and status = 'Completed') then raise exception 'This transaction is already reversed' using errcode = '22023'; end if;

  select * into a from public.accounts where id = t.account_id;
  v_out := t.tx_type in ('deposit', 'transfer');
  perform public.reversal_possible(a, v_out, t.amount);
  v_ref := 'REV-' || upper(substr(gen_random_uuid()::text, 1, 8));
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount,
    balance_before, balance_after, payment_gateway, maker_id, status, reverses, narration)
  values ('REV:' || gen_random_uuid(), encode(digest(t.id::text || '|reversal', 'sha256'), 'hex'), t.account_id, t.member_id, t.branch_id, v_ref, 'reversal', t.amount,
    a.balance, a.balance, t.payment_gateway, auth.uid(), 'Pending', t.id, 'Reversal of ' || t.tx_ref || ': ' || v_reason)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'tx_ref', v_ref, 'status', 'Pending');
end; $$;

create or replace function public.reversal_possible(a public.accounts, p_out boolean, p_amount numeric)
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if a.status = 'Closed' then raise exception 'Account % is closed, so this cannot be reversed', a.account_number using errcode = '22023'; end if;
  if p_out and a.balance - a.reserved_fund < p_amount then
    raise exception 'Account % has only ETB % available, less than the ETB % to take back', a.account_number, greatest(a.balance - a.reserved_fund, 0), p_amount using errcode = '22023';
  end if;
end; $$;

/* ---------- approve: called by review_pending_transaction after its checks ---------- */
create or replace function public.post_reversal(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare r public.transactions%rowtype; t public.transactions%rowtype; s public.transactions%rowtype; a public.accounts%rowtype; b public.accounts%rowtype; v_out boolean; v_new numeric(14,2); v_loan uuid;
begin
  select * into r from public.transactions where id = p_id and tx_type = 'reversal' and status = 'Pending' for update;
  if not found then raise exception 'Pending transaction not found'; end if;
  select * into t from public.transactions where id = r.reverses;
  v_out := t.tx_type in ('deposit', 'transfer');
  if t.tx_type = 'loan_repayment' then
    v_loan := public.repaid_loan(t);
    if v_loan is null then raise exception 'The loan of this repayment was not found' using errcode = '22023'; end if;
    perform 1 from public.loans where id = v_loan for update;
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
    update public.loans set outstanding_balance = outstanding_balance + r.amount, status = 'Active' where id = v_loan;
  end if;
end; $$;

revoke execute on function public.repaid_loan(public.transactions), public.reversal_possible(public.accounts, boolean, numeric), public.post_reversal(uuid) from public, anon, authenticated;
revoke execute on function public.request_reversal(uuid, text) from public, anon;
grant execute on function public.request_reversal(uuid, text) to authenticated;

-- The table of the old connection test page was open to everyone.
do $$ begin
  if to_regclass('public.connection_test') is not null then revoke all on public.connection_test from anon, authenticated; end if;
end $$;

/* ---------- existing functions, with corrections taken into account ---------- */
create or replace function public.prevent_ledger_mutation()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Posted ledger transactions cannot be deleted' using errcode = '42501';
  end if;
  if old.status <> 'Pending' or new.status not in ('Completed', 'Rejected') then
    raise exception 'Only Pending transactions can transition to Completed or Rejected' using errcode = '42501';
  end if;
  if new.idempotency_key is distinct from old.idempotency_key
     or new.request_hash is distinct from old.request_hash
     or new.account_id is distinct from old.account_id
     or new.member_id is distinct from old.member_id
     or new.branch_id is distinct from old.branch_id
     or new.tx_ref is distinct from old.tx_ref
     or new.tx_type is distinct from old.tx_type
     or new.amount is distinct from old.amount
     or new.reverses is distinct from old.reverses
     or (new.balance_before is distinct from old.balance_before and new.status <> 'Completed')
     or new.maker_id is distinct from old.maker_id then
    raise exception 'Financial ledger fields are immutable' using errcode = '42501';
  end if;
  return new;
end;
$$;

create or replace function public.enforce_money_safety()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  a record; v_kyc text;
  v_in boolean := new.tx_type in ('deposit', 'loan_disbursement') or (new.tx_type = 'transfer' and new.balance_after > new.balance_before);
begin
  -- Refusing a waiting entry must always work. Debts can be collected from a restricted account.
  -- A correction has its own checks in request_reversal and post_reversal.
  if new.status = 'Rejected' or new.tx_type in ('loan_repayment', 'reversal') then return new; end if;

  select status, balance, reserved_fund, branch_id into a from public.accounts where id = new.account_id;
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
    when 'loan_repayment' then 'Loan repayment' when 'transfer' then case when v_in then 'Transfer in' else 'Transfer out' end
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

create or replace function public.review_pending_transaction(
  p_tx_id uuid,
  p_decision text,
  p_reason text default null
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tx public.transactions%rowtype;
  v_acc public.accounts%rowtype;
  v_new_bal numeric(14,2);
begin
  if p_decision not in ('approve', 'reject') then
    raise exception 'Decision must be approve or reject' using errcode = '22023';
  end if;
  if p_decision = 'reject' and (p_reason is null or trim(p_reason) = '') then
    raise exception 'Rejection reason is required' using errcode = '22023';
  end if;
  if not (public.is_super_admin() or public.has_permission('branch.approve')) then
    raise exception 'Insufficient permissions to check/approve transactions' using errcode = '42501';
  end if;

  select * into v_tx from public.transactions where id = p_tx_id for update;
  if not found or v_tx.status <> 'Pending' then
    raise exception 'Pending transaction not found';
  end if;
  if not public.is_super_admin() and v_tx.branch_id <> (select branch_id from public.current_active_profile()) then
    raise exception 'Cross-branch transaction review denied' using errcode = '42501';
  end if;
  if v_tx.maker_id = auth.uid() then
    raise exception 'Maker cannot check or approve their own transaction' using errcode = '42501';
  end if;

  if p_decision = 'reject' then
    -- Disable immutability trigger briefly for Pending -> Rejected status transition only
    update public.transactions set status = 'Rejected', checker_id = auth.uid() where id = p_tx_id;
    return;
  end if;

  if v_tx.tx_type = 'reversal' then
    perform public.post_reversal(v_tx.id);
    return;
  end if;

  select * into v_acc from public.accounts where id = v_tx.account_id for update;
  if v_tx.tx_type in ('deposit', 'loan_disbursement') then
    v_new_bal := v_acc.balance + v_tx.amount;
  else
    if v_acc.balance < v_tx.amount then raise exception 'Insufficient balance'; end if;
    v_new_bal := v_acc.balance - v_tx.amount;
  end if;

  update public.accounts set balance = v_new_bal, updated_at = now() where id = v_acc.id;
  update public.transactions set status = 'Completed', checker_id = auth.uid(), balance_before = v_acc.balance, balance_after = v_new_bal where id = p_tx_id;
end;
$$;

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
        ('fee', null, 'Fee charged'), ('reversal', null, 'Correction on your account')) x(k, e, t) where k = new.tx_type;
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

create or replace function public.live_summary(p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); v_bal boolean := public.balances_visible(); d date := public.business_today(); m0 date := date_trunc('month', d)::date;
begin
  return jsonb_build_object('today', d, 'balances', v_bal, 'waiting', public.work_waiting(),
    'members', (select jsonb_build_object('total', count(*), 'verified', count(*) filter (where kyc_status = 'verified'),
        'pending', count(*) filter (where kyc_status = 'pending'), 'kyc_waiting', count(*) filter (where kyc_status = 'kyc_waiting'),
        'rejected', count(*) filter (where kyc_status = 'rejected'),
        'today', count(*) filter (where x.day = d), 'today_fayda', count(*) filter (where x.day = d and channel = 'fayda'),
        'today_phone', count(*) filter (where x.day = d and channel = 'phone'), 'today_manual', count(*) filter (where x.day = d and channel = 'manual'),
        'fayda', count(*) filter (where channel = 'fayda'), 'phone', count(*) filter (where channel = 'phone'), 'manual', count(*) filter (where channel = 'manual'),
        'login', count(user_id),
        'no_photo', count(*) filter (where not exists (select 1 from public.kyc_documents k where k.member_id = x.id and k.doc_type = 'photo')),
        'no_signature', count(*) filter (where not exists (select 1 from public.kyc_documents k where k.member_id = x.id and k.doc_type = 'signature')))
      from (select mm.*, (mm.created_at at time zone 'Africa/Addis_Ababa')::date as day from public.members mm where b is null or mm.branch_id = b) x),
    'accounts', coalesce((select jsonb_agg(to_jsonb(q) order by q.category, q.status) from (select category, status, count(*) as n,
        case when v_bal then sum(balance) end as balance from public.accounts where b is null or branch_id = b group by 1, 2) q), '[]'),
    'shares', coalesce((select jsonb_agg(to_jsonb(q) order by q.category, q.status) from (select category, status, count(*) as n, sum(shares_count) as shares,
        sum(total_amount) as amount, coalesce(sum(total_amount) filter (where created_at >= m0::timestamp at time zone 'Africa/Addis_Ababa'), 0) as this_month
        from public.shares where b is null or branch_id = b group by 1, 2) q), '[]'),
    'loans', coalesce((select jsonb_agg(to_jsonb(q) order by q.product, q.status) from (select product_type as product, status, count(*) as n,
        sum(principal) as principal, sum(outstanding_balance) as outstanding from public.loans where b is null or branch_id = b group by 1, 2) q), '[]'),
    -- A transfer has two ledger rows; it is counted once, on the sending side.
    'transactions', coalesce((select jsonb_agg(to_jsonb(q) order by q.type, q.status, q.channel) from (select tx_type as type, status, coalesce(payment_gateway, 'Internal') as channel,
        count(*) as n, sum(amount) as amount, count(*) filter (where day = d) as n_today, coalesce(sum(amount) filter (where day = d), 0) as today
        from (select t.*, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day from public.counted_transactions t
          where (b is null or t.branch_id = b) and not (t.tx_type = 'transfer' and t.balance_after > t.balance_before) and t.idempotency_key not like 'REV:%:dr') t group by 1, 2, 3) q), '[]'),
    'days', (select jsonb_agg(to_jsonb(q) order by q.at) from (select g::date as at,
        (select count(*) from public.members m where (b is null or m.branch_id = b) and (m.created_at at time zone 'Africa/Addis_Ababa')::date = g::date) as members, t.dep, t.wd
        from generate_series(d - 6, d, interval '1 day') g cross join lateral (select coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as dep,
          coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as wd from public.counted_transactions x where status = 'Completed' and (b is null or branch_id = b)
          and created_at >= g::timestamp at time zone 'Africa/Addis_Ababa' and created_at < (g + interval '1 day')::timestamp at time zone 'Africa/Addis_Ababa') t) q),
    'months', (select jsonb_agg(to_jsonb(q) order by q.at) from (select g::date as at,
        (select count(*) from public.members m where (b is null or m.branch_id = b) and m.created_at >= g::timestamp at time zone 'Africa/Addis_Ababa'
          and m.created_at < (g + interval '1 month')::timestamp at time zone 'Africa/Addis_Ababa') as members, t.dep, t.wd
        from generate_series(m0 - interval '11 months', m0, interval '1 month') g cross join lateral (select coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as dep,
          coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as wd from public.counted_transactions x where status = 'Completed' and (b is null or branch_id = b)
          and created_at >= g::timestamp at time zone 'Africa/Addis_Ababa' and created_at < (g + interval '1 month')::timestamp at time zone 'Africa/Addis_Ababa') t) q),
    'branches', coalesce((select jsonb_agg(to_jsonb(q) order by q.members desc, q.name) from (select br.name, br.code,
        (select count(*) from public.members m where m.branch_id = br.id) as members,
        (select count(*) from public.members m where m.branch_id = br.id and m.kyc_status = 'verified') as verified
        from public.branches br where br.is_active and (b is null or br.id = b)) q), '[]'),
    'recent', coalesce((select jsonb_agg(to_jsonb(q) order by q.created_at desc) from (select m.member_number as number, m.full_name as name, m.phone, m.channel, m.kyc_status as status,
        m.created_at, br.name as branch from public.members m join public.branches br on br.id = m.branch_id where b is null or m.branch_id = b order by m.created_at desc limit 10) q), '[]'),
    'committee', jsonb_build_object('quorum', coalesce((select required_quorum from public.approval_policies where policy_key = 'default_high_value'), 2),
      'people', coalesce((select jsonb_agg(p.full_name order by p.full_name) from public.committee_members c join public.profiles p on p.id = c.user_id
        where c.is_active and (b is null or c.branch_id is null or c.branch_id = b)), '[]')));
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
  elsif p_id in ('tx_deposit', 'tx_withdrawal', 'tx_transfer', 'tx_loan_disbursement', 'tx_loan_repayment', 'tx_share_purchase', 'tx_fee', 'tx_reversal', 'tx_not_posted', 'large_cash') then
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
  else
    raise exception 'Unknown report' using errcode = '22023';
  end if;
  r := coalesce(r, '[]');
  return jsonb_build_object('columns', c, 'rows', case when jsonb_array_length(r) > v_max then r - v_max else r end, 'total', case when jsonb_array_length(r) > 0 then tot end,
    'cut', jsonb_array_length(r) > v_max, 'from', v_from, 'to', v_to);
end; $$;
