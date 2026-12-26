-- Deposits, shares and loan payments of a member inside the app.
--
-- As long as a bank or wallet has no account of Vertex in Admin, the payment runs inside the app with a reference of
-- the app. NO BANK CONFIRMS IT, AND IT IS BOOKED AT ONCE: the balance or the loan changes, the member gets a message,
-- and staff get a message and see it in Transaction, App Payments. This exists to show the full flow before the real
-- payment services are connected. org_settings.direct_pay is the switch: TURN IT OFF in Admin, Transactions before
-- real customers use the app, because members can add money to their own accounts with it.
--
-- Still decided by people: the first payment of a new member (the ID check comes first), the approval of shares, and
-- deposits above the amount that needs a second person.

-- Still one first payment per member. Other payments can be made again.
drop index if exists public.idx_payment_notices_direct;
create unique index if not exists idx_payment_notices_first on public.payment_notices(member_id) where direct and purpose = 'registration' and status <> 'refused';

-- The booking of a loan repayment, without the question who may do it. Only other functions of the database call it:
-- repay_loan after its permission check, and finish_direct_payment.
create or replace function public.post_loan_repayment(p_idempotency_key text, p_loan_id uuid, p_amount numeric, p_maker uuid)
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare l public.loans%rowtype; a public.accounts%rowtype; v_tx uuid; v_pen numeric(14,2); v_int numeric(14,2); v_main numeric(14,2); v_bal numeric(14,2);
begin
  if p_idempotency_key is null or btrim(p_idempotency_key) = '' or p_loan_id is null or p_amount is null or round(p_amount, 2) <= 0 then
    raise exception 'Invalid repayment request' using errcode = '22023';
  end if;
  p_amount := round(p_amount, 2);
  select id into v_tx from public.transactions where idempotency_key in (p_idempotency_key, p_idempotency_key || ':int', p_idempotency_key || ':pen') order by idempotency_key limit 1;
  if v_tx is not null then return v_tx; end if;
  select * into l from public.loans where id = p_loan_id for update;
  if not found or l.status not in ('Active', 'Written off') then raise exception 'Only Active loans can be repaid' using errcode = '22023'; end if;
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
    status = case when l.outstanding_balance - v_main + l.interest_owed - v_int + l.penalty_owed - v_pen = 0 and public.loan_to_come(l) = 0 then 'Closed' else l.status end where id = l.id;
  if v_pen > 0 then
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
    values (p_idempotency_key || ':pen', encode(digest(l.id::text || '|penalty|' || v_pen::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
      'PEN-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'fee', v_pen, v_bal, v_bal - v_pen, 'Internal', p_maker, 'Completed', 'Late payment penalty') returning id into v_tx;
    v_bal := v_bal - v_pen;
  end if;
  if v_int > 0 then
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
    values (p_idempotency_key || ':int', encode(digest(l.id::text || '|' || v_int::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
      'LNI-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'loan_interest', v_int, v_bal, v_bal - v_int, 'Internal', p_maker, 'Completed') returning id into v_tx;
    v_bal := v_bal - v_int;
  end if;
  if v_main > 0 then
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
    values (p_idempotency_key, encode(digest(l.id::text || '|' || v_main::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
      case l.status when 'Written off' then 'LNW-' else 'LNR-' end || upper(substr(gen_random_uuid()::text, 1, 8)), 'loan_repayment', v_main, v_bal, v_bal - v_main, 'Internal', p_maker, 'Completed') returning id into v_tx;
  end if;
  return v_tx;
end; $$;

revoke all on function public.post_loan_repayment(text, uuid, numeric, uuid) from public, anon, authenticated;

create or replace function public.repay_loan(p_idempotency_key text, p_loan_id uuid, p_amount numeric)
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare l public.loans%rowtype; v_branch uuid; v_tx uuid;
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
  return public.post_loan_repayment(p_idempotency_key, p_loan_id, p_amount, auth.uid());
end; $$;


-- Books a payment that ran inside the app. The entries have no officer (maker), because nobody entered them.
create or replace function public.finish_direct_payment(p_id uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare n public.payment_notices%rowtype; m public.members%rowtype; a public.accounts%rowtype; o public.org_settings%rowtype; v_tx uuid; v_ref text; v_gate text; v_amt text; v_loan text;
begin
  select * into n from public.payment_notices where id = p_id and direct and status = 'waiting' and purpose in ('savings', 'shares', 'loan') for update;
  if not found then return null; end if;
  select * into m from public.members where id = n.member_id; select * into o from public.org_settings where id;
  if m.kyc_status <> 'verified' or n.amount > o.deposit_approval_above then return null; end if;  -- staff decide
  select * into a from public.accounts where id = n.account_id for update;
  v_gate := public.payment_channel(n.provider); v_ref := 'TXN-' || upper(substr(gen_random_uuid()::text, 1, 8)); v_amt := to_char(n.amount, 'FM999,999,999,990.00');
  update public.accounts set balance = a.balance + n.amount, updated_at = now() where id = a.id;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, status, narration)
  values ('notice:' || n.id, encode(digest(a.id::text || '|deposit|' || n.amount::text || '|' || v_gate || '|' || n.reference, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, v_ref, 'deposit', n.amount, a.balance, a.balance + n.amount,
    v_gate, n.reference, null, 'Completed', 'Paid in the app') returning id into v_tx;
  if n.purpose = 'loan' then
    perform public.post_loan_repayment('notice:' || n.id || ':loan', n.loan_id, n.amount, null);
    select coalesce(loan_number, 'LN-' || upper(left(id::text, 8))) into v_loan from public.loans where id = n.loan_id;
  elsif n.purpose = 'shares' then
    insert into public.shares(member_id, account_id, branch_id, category, shares_count, unit_price, status, registered_by)
    values (m.id, a.id, a.branch_id, case when exists (select 1 from public.shares where member_id = m.id and status = 'Verified') then 'REGULAR SHARE' else 'MEMBERS SHARE' end, n.shares_count, o.share_price, 'Pending', null);
  end if;
  update public.payment_notices set status = 'accepted', transaction_id = v_tx, decided_at = now() where id = n.id;

  -- notify_users leaves out the person who acts, and here that is the member, so the message is written directly.
  insert into public.notifications(user_id, kind, title, body, ref_id)
  select m.user_id, x.k, x.t, x.b, n.id from (select case n.purpose when 'loan' then 'loan' else 'money' end as k,
      case n.purpose when 'loan' then 'Loan payment received' when 'shares' then 'Payment for shares received' else 'Deposit received' end as t,
      'ETB ' || v_amt || case n.purpose when 'loan' then ' for loan ' || v_loan || '. ' when 'shares' then ' for ' || n.shares_count || ' shares. Vertex approves the shares next. ' else ' to account ****' || right(a.account_number, 4) || '. ' end || 'Ref ' || v_ref || '.' as b) x
  where m.user_id is not null and not exists (select 1 from public.notification_settings s where s.user_id = m.user_id and x.k = any(coalesce(s.muted, '{}')));
  perform public.notify_users(public.staff_who_can('finance.deposit', a.branch_id) || case when n.purpose = 'loan' then public.staff_who_can('loans.process_branch', a.branch_id) else '{}' end, 'waiting_tx', 'Payment from the app received',
    m.full_name || ', ETB ' || v_amt || case n.purpose when 'loan' then ' for loan ' || v_loan when 'shares' then ' for ' || n.shares_count || ' shares' else ' to savings' end || ' (' || v_ref || '). Booked without a bank.', n.id);
  return v_ref;
end; $$;
revoke all on function public.finish_direct_payment(uuid) from public, anon, authenticated;

/* ---------- existing parts, extended ---------- */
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
    -- A payment of the app that finish_direct_payment books right now. Nobody of the staff entered it.
    if new.maker_id is null and exists (select 1 from public.payment_notices n where n.direct and n.status = 'waiting' and n.member_id = new.member_id
         and (new.idempotency_key = 'notice:' || n.id or new.idempotency_key like 'notice:' || n.id || ':loan%')) then return new; end if;
    v_member := new.member_id;
    if exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id = v_member)
       or exists (select 1 from public.members where id = v_member and user_id = auth.uid()) then
      raise exception 'This is your own member account, so another officer must enter the transaction' using errcode = '42501';
    end if;
  end if;
  return new;
end; $$;

create or replace function public.send_payment_notice(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; a public.accounts%rowtype; l public.loans%rowtype; r public.tx_rules%rowtype; o public.org_settings%rowtype;
  v_to jsonb; v_what text := p->>'purpose'; v_ref text := upper(regexp_replace(coalesce(p->>'reference', ''), '\s', '', 'g')); v_amount numeric; v_count integer; v_has integer; v_id uuid; v_seen record; v_direct boolean := false; v_tx text;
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
  -- The bank or wallet has no account of Vertex yet, so the payment runs inside the app.
  if v_to is null and o.direct_pay and p->>'direct' = 'true' and p->>'provider' in ('TB', 'CBE', 'CB', 'AW', 'AM', 'CH', 'BOA', 'HB', 'ZB') then
    v_direct := true; v_to := jsonb_build_object('provider', p->>'provider', 'number', 'Vertex SACCO');
    if v_ref !~ '^VX-[A-Z0-9]{10}$' then raise exception 'The payment has no reference of the app' using errcode = '22023'; end if;
    -- The answer got lost and the app asks again: the same payment is not made twice.
    select n.id, n.status, t.tx_ref into v_seen from public.payment_notices n left join public.transactions t on t.id = n.transaction_id
      where n.member_id = m.id and n.direct and n.reference = v_ref and n.provider = p->>'provider' and n.purpose = v_what and n.amount = v_amount and n.status <> 'refused';
    if found then return jsonb_build_object('id', v_seen.id, 'status', v_seen.status, 'tx_ref', v_seen.tx_ref); end if;
    if v_what = 'registration' and v_amount is distinct from (m.application->>'purchased')::numeric * o.share_price + (m.application->>'monthly')::numeric then raise exception 'The amount does not match your shares and monthly saving' using errcode = '22023'; end if;
    if v_what = 'registration' and exists (select 1 from public.payment_notices where member_id = m.id and purpose = 'registration' and status <> 'refused') then raise exception 'Your first payment is already saved' using errcode = '22023'; end if;
  end if;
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
    if v_direct and v_amount > l.outstanding_balance + public.loan_interest_due(l) + public.loan_penalty_due(l) - coalesce((select sum(x.amount) from public.payment_notices x where x.loan_id = l.id and x.status = 'waiting'), 0) then
      raise exception 'This is more than you still have to pay for this loan' using errcode = '22023';
    end if;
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

  insert into public.payment_notices(member_id, branch_id, purpose, account_id, loan_id, shares_count, amount, provider, paid_to, reference, direct)
  values (m.id, coalesce(a.branch_id, m.branch_id), v_what, a.id, l.id, v_count, v_amount, v_to->>'provider', v_to->>'number', v_ref, v_direct) returning id into v_id;
  if v_direct then
    v_tx := public.finish_direct_payment(v_id);
    if v_tx is not null then return jsonb_build_object('id', v_id, 'status', 'accepted', 'tx_ref', v_tx); end if;
  end if;
  perform public.notify_users(public.staff_who_can('finance.deposit', coalesce(a.branch_id, m.branch_id)), 'waiting_tx', 'Payment from the app to check',
    m.full_name || ', ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' (' || v_ref || ').', v_id);
  return jsonb_build_object('id', v_id, 'status', 'waiting');
end; $$;

