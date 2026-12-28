-- For now a Super Admin can finish every task alone, also what the same person entered. Decided by the owner on 2026-12-28.
-- The switch is org_settings.super_admin_alone (Admin, Transactions). TURN IT OFF before real customers. Everybody else keeps
-- the second-person rule, and the records still show who entered and who approved.
alter table public.org_settings add column if not exists super_admin_alone boolean not null default true;

-- The person who may not approve the own work. Empty for a Super Admin while the switch is on, so no comparison with it is true.
create or replace function public.second_person()
returns uuid language sql stable security definer set search_path = public as $$
  select case when public.is_super_admin() and (select super_admin_alone from public.org_settings where id) then null else auth.uid() end;
$$;
revoke all on function public.second_person() from public, anon;
grant execute on function public.second_person() to authenticated;

create or replace function public.save_super_admin_alone(p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if p_on is null then raise exception 'Choose on or off' using errcode = '22023'; end if;
  update public.org_settings set super_admin_alone = p_on, updated_by = auth.uid(), updated_at = now() where id;
end; $$;
revoke all on function public.save_super_admin_alone(boolean) from public, anon;
grant execute on function public.save_super_admin_alone(boolean) to authenticated;

-- The functions below are the same as before. Only the comparison with the own work asks second_person() now.

CREATE OR REPLACE FUNCTION public.verify_blocked(m members)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select case
    when m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id)
      then 'This is your own membership, so another officer must verify the KYC'
    when m.registered_by = public.second_person() then 'You registered this member, so another officer must verify the KYC'
    when m.identity_changed_by = public.second_person() then 'You changed the details of this member, so another officer must verify the KYC'
  end
$function$;

CREATE OR REPLACE FUNCTION public.check_transaction(p_tx uuid, p_result text, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare t public.transactions%rowtype; v_note text := nullif(btrim(p_note), '');
begin
  if not (public.is_super_admin() or public.has_permission('audit.read_only')) then raise exception 'Your access does not include auditing' using errcode = '42501'; end if;
  if p_result is null or p_result not in ('Audited', 'Discrepant') then raise exception 'Unknown result' using errcode = '22023'; end if;
  select * into t from public.transactions where id = p_tx;
  if not found or t.status <> 'Completed' then raise exception 'Only completed transactions can be audited' using errcode = '22023'; end if;
  perform public.report_scope(t.branch_id);
  if public.second_person() in (t.maker_id, t.checker_id) then raise exception 'You posted or approved this transaction, so another person must audit it' using errcode = '42501'; end if;
  if p_result = 'Discrepant' and v_note is null then raise exception 'Say what is different from the ticket' using errcode = '22023'; end if;
  insert into public.transaction_checks(transaction_id, branch_id, tx_ref, result, note, checked_by) values (t.id, t.branch_id, t.tx_ref, p_result, v_note, auth.uid())
  on conflict (transaction_id) do update set result = excluded.result, note = excluded.note, checked_by = excluded.checked_by, checked_at = now();
end; $function$;

CREATE OR REPLACE FUNCTION public.audit_list(p_state text, p_type text, p_branch uuid DEFAULT NULL::uuid, p_search text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid := public.report_scope(p_branch); v_bal boolean := public.balances_visible(); q text := '%' || replace(replace(replace(coalesce(btrim(p_search), ''), '\', '\\'), '%', '\%'), '_', '\_') || '%';
begin
  if not (public.is_super_admin() or public.has_permission('audit.read_only')) then raise exception 'Your access does not include auditing' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.at desc) from (select t.id, t.tx_ref as ref, t.created_at as at, m.full_name as member, a.account_number as account, t.amount,
      t.balance_after >= t.balance_before as money_in, case when v_bal then t.balance_before end as before, case when v_bal then t.balance_after end as after,
      mk.full_name as maker, ck.full_name as checker, c.result, c.note, au.full_name as auditor,
      coalesce(public.second_person() in (t.maker_id, t.checker_id), false) as own
    from public.transactions t join public.members m on m.id = t.member_id join public.accounts a on a.id = t.account_id
    left join public.profiles mk on mk.id = t.maker_id left join public.profiles ck on ck.id = t.checker_id
    left join public.transaction_checks c on c.transaction_id = t.id left join public.profiles au on au.id = c.checked_by
    where t.status = 'Completed' and t.tx_type = p_type and coalesce(c.result, 'Unaudited') = p_state and (b is null or t.branch_id = b)
      and (t.tx_ref || ' ' || m.full_name || ' ' || a.account_number) ilike q
    order by t.created_at desc limit 200) x), '[]');
end; $function$;

CREATE OR REPLACE FUNCTION public.decide_instant_credit(p_loan uuid, p_yes boolean, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare l public.loans%rowtype; m public.members%rowtype; a public.accounts%rowtype; c jsonb; v_super boolean := public.is_super_admin(); v_branch boolean; v_note text := btrim(coalesce(p_note, '')); v_no text; v_amt text; v_tx uuid; v_ref text;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into l from public.loans where id = p_loan and product_type = 'Instant Credit' and from_app for update;
  if not found or not (v_super or public.decides_for_branch(l.branch_id)) then raise exception 'You cannot decide on this request. The loan officer or the manager of the branch approves first, then a Super Admin' using errcode = '42501'; end if;
  if l.status <> 'Pending' then raise exception 'This request was already decided' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse the request' using errcode = '22023'; end if;
  v_branch := l.branch_approved_at is null;
  if not v_branch and not v_super then raise exception 'The branch has approved this request. A Super Admin decides now' using errcode = '42501'; end if;
  select * into m from public.members where id = l.member_id for update;
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id) then raise exception 'This is your own request, so another person must decide' using errcode = '42501'; end if;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); v_amt := to_char(l.principal, 'FM999,999,999,990.00');

  if not p_yes then
    if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.loans set status = 'Rejected', decision_note = v_note where id = l.id;
    perform public.tell_member(m.user_id, 'loan', 'Credit request not approved', 'ETB ' || v_amt || ' (' || v_no || '). ' || v_note, l.id);
    return jsonb_build_object('status', 'Rejected');
  end if;

  if not v_branch and l.branch_approved_by = public.second_person() then raise exception 'You gave the approval of the branch, so another Super Admin must give the second one' using errcode = '42501'; end if;
  if m.kyc_status <> 'verified' or m.app_opened_at is not null then raise exception 'Check the ID of this member first' using errcode = '22023'; end if;
  c := public.instant_limit(m.id);
  if c is null then raise exception 'Instant credit is switched off in Admin, Transactions' using errcode = '22023'; end if;
  if c->>'reason' is not null then raise exception '%', case c->>'reason' when 'late' then 'This member has a late loan' else 'This member has no open savings account' end using errcode = '22023'; end if;
  if l.principal > (c->>'limit')::numeric then raise exception 'The limit of this member is ETB % now, so this request cannot be approved', to_char((c->>'limit')::numeric, 'FM999,999,999,990') using errcode = '22023'; end if;

  if v_branch then
    update public.loans set branch_approved_by = auth.uid(), branch_approved_at = now() where id = l.id;
    perform public.tell_member(m.user_id, 'loan', 'Your branch approved your credit', 'ETB ' || v_amt || ' (' || v_no || '). Head Office gives the last approval.', l.id);
    perform public.notify_users(array(select id from public.profiles where role = 'super_admin' and account_status = 'active'), 'waiting_loan', 'Instant credit to approve', m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). The branch has approved it.', l.id);
    return jsonb_build_object('status', 'Pending', 'stage', 'office');
  end if;

  select * into a from public.accounts where id = l.account_id for update;
  if a.status <> 'Verified' then raise exception 'The savings account of this member is not open (%)', a.status using errcode = '22023'; end if;
  perform set_config('vertex.app_service', m.id::text, true);
  update public.accounts set balance = a.balance + l.principal, updated_at = now() where id = a.id;
  update public.loans set status = 'Approved', approved_by = auth.uid(), policy_notes = jsonb_build_array('Approved by the branch and by a Super Admin. Step ' || (c->>'step') || ' of ' || (c->>'steps') || ', limit ETB ' || to_char((c->>'top')::numeric, 'FM999,999,999,990')) where id = l.id;
  update public.loans set status = 'Active', disbursement_gateway = 'Internal', paid_out = l.principal where id = l.id;
  v_ref := 'LN-' || upper(substr(gen_random_uuid()::text, 1, 8));
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
  values ('instant:' || l.id, encode(digest(l.id::text || '|' || l.principal::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, v_ref, 'loan_disbursement', l.principal, a.balance, a.balance + l.principal, 'Internal', auth.uid(), 'Completed',
    'Instant credit' || coalesce('. ' || l.payout_note || ' of the member', '')) returning id into v_tx;
  insert into public.loan_payouts(loan_id, tx_id, part_no, amount, paid_on, month_no, paid_by) values (l.id, v_tx, 1, l.principal, public.business_today(), 0, auth.uid());
  perform set_config('vertex.app_service', '', true);
  perform public.tell_member(m.user_id, 'loan', 'Instant credit received', 'ETB ' || v_amt || ' is in account ****' || right(a.account_number, 4) || '. Loan ' || v_no || ', ' || l.term_months || case when l.term_months = 1 then ' month' else ' months' end
    || '. First payment on ' || to_char(public.business_today() + make_interval(months => 1), 'FMDD Mon YYYY') || case when l.term_months > 1 then ', then every month' else '' end || '. Ref ' || v_ref || '.', l.id);
  perform public.notify_users(public.credit_deciders(l.branch_id), 'waiting_loan', 'Instant credit paid out', m.full_name || ', ETB ' || v_amt || ' (' || v_no || ').', l.id);
  return jsonb_build_object('status', 'Active', 'tx', v_tx, 'tx_ref', v_ref);
end; $function$;

CREATE OR REPLACE FUNCTION public.decide_payment_notice(p_id uuid, p_accept boolean, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id) then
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
  elsif n.purpose = 'registration' then v_next := 'The money is in the savings account. Now register the shares of the member' || case when coalesce((m.application->>'regfee')::numeric, 0) > 0 then ' and take the registration fee of ETB ' || to_char((m.application->>'regfee')::numeric, 'FM999,999,990.00') else '' end;
  end if;
  update public.payment_notices set status = 'accepted', account_id = a.id, transaction_id = (t->>'id')::uuid, decided_by = auth.uid(), decided_at = now() where id = n.id;
  return jsonb_build_object('status', 'accepted', 'tx_ref', t->'tx_ref', 'tx_status', t->'status', 'next', v_next);
end; $function$;

CREATE OR REPLACE FUNCTION public.decide_write_off(p_id uuid, p_approve boolean, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare w public.loan_write_offs%rowtype; l public.loans%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  -- The loan first, then the request: the same order as everywhere else.
  select l2.* into l from public.loans l2 join public.loan_write_offs x on x.loan_id = l2.id where x.id = p_id for update of l2;
  select * into w from public.loan_write_offs where id = p_id for update;
  if w.id is null or not public.can_approve_write_off(w.branch_id) then raise exception 'Not allowed to decide on this write-off' using errcode = '42501'; end if;
  if w.status <> 'Pending' then raise exception 'This write-off was already decided' using errcode = '22023'; end if;
  if p_approve is null then raise exception 'Approve or refuse the write-off' using errcode = '22023'; end if;
  if length(v_note) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  if w.requested_by = public.second_person() and p_approve then raise exception 'You asked for this write-off, so another person must approve it' using errcode = '42501'; end if;
  if p_approve and (exists (select 1 from public.members where id = w.member_id and user_id = public.second_person()) or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = w.member_id)) then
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
end; $function$;

CREATE OR REPLACE FUNCTION public.enforce_approval_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid; v_amount numeric; v_kind text := 'tx'; s record;
begin
  if tg_table_name = 'transactions' then
    if not (old.status = 'Pending' and new.status = 'Completed') then return new; end if;
    v_member := new.member_id; v_amount := new.amount;
  elsif tg_table_name = 'shares' then
    if not (old.status = 'Pending' and new.status = 'Verified') then return new; end if;
    v_member := old.member_id; v_amount := old.total_amount;
  else
    v_kind := 'loan';
    select member_id, principal into v_member, v_amount from public.loans where id = new.loan_id;
  end if;
  if auth.uid() is null then return new; end if;
  if v_kind = 'loan' then
    -- Committee membership is not a permission, so the calendar and device gate is checked here.
    select * into s from public.staff_access_state(auth.uid());
    if s.mode <> 'normal' then raise exception '%', s.reason using errcode = '42501'; end if;
  end if;
  if exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = v_member)
     or exists (select 1 from public.members where id = v_member and user_id = public.second_person()) then
    raise exception 'You cannot approve something for your own member account' using errcode = '42501';
  end if;
  -- Read through jsonb: only the votes table has a "vote" column.
  if v_kind = 'tx' or to_jsonb(new)->>'vote' = 'approve' then
    perform public.assert_within_approval_limit(v_kind, v_amount);
  end if;
  return new;
end; $function$;

CREATE OR REPLACE FUNCTION public.enforce_second_person()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid;
begin
  if auth.uid() is null then return new; end if;
  if tg_table_name = 'accounts' then
    if old.opened_by = public.second_person() and old.status in ('New', 'Pending') and new.status = 'Verified' then
      raise exception 'You opened this account, so another person must approve it' using errcode = '42501';
    end if;
  elsif tg_table_name = 'shares' then
    if old.registered_by = public.second_person() and old.status = 'Pending' and new.status = 'Verified' then
      raise exception 'You registered these shares, so another person must approve them' using errcode = '42501';
    end if;
  elsif tg_table_name = 'loan_committee_votes' then
    if exists (select 1 from public.loans where id = new.loan_id and requested_by = public.second_person()) then
      raise exception 'You entered this loan application, so other committee members must vote on it' using errcode = '42501';
    end if;
  elsif new.tx_type in ('savings_interest', 'dividend') then
    return new;  -- the same rule for every member, approved as one list
  elsif public.app_serves(new.member_id) or (new.tx_type = 'transfer' and coalesce(current_setting('vertex.app_service', true), '') <> '') then
    return new;  -- the member acts in the app
  else
    -- A payment of the app that finish_direct_payment books right now. Nobody of the staff entered it.
    if new.maker_id is null and exists (select 1 from public.payment_notices n where n.direct and n.status = 'waiting' and n.member_id = new.member_id
         and (new.idempotency_key = 'notice:' || n.id or new.idempotency_key like 'notice:' || n.id || ':loan%')) then return new; end if;
    v_member := new.member_id;
    if exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = v_member)
       or exists (select 1 from public.members where id = v_member and user_id = public.second_person()) then
      raise exception 'This is your own member account, so another officer must enter the transaction' using errcode = '42501';
    end if;
  end if;
  return new;
end; $function$;

CREATE OR REPLACE FUNCTION public.request_share_change(p_kind text, p_member uuid, p_count integer, p_to uuid, p_paid boolean, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m public.members%rowtype; t public.members%rowtype; s jsonb; v_amount numeric; v_fee numeric; v_id uuid; v_no text; v_from date;
begin
  if p_kind not in ('transfer', 'refund') then raise exception 'Unknown request' using errcode = '22023'; end if;
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into m from public.members where id = p_member for update;
  if not found or not (public.is_super_admin() or (public.has_permission('members.create_branch') and m.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'You are not allowed to change the shares of this member' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_reason, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  if exists (select 1 from public.members where user_id = public.second_person() and id in (p_member, p_to)) or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id in (p_member, p_to)) then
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
end; $function$;

CREATE OR REPLACE FUNCTION public.review_closing(p_id uuid, p_approve boolean, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if c.prepared_by = public.second_person() then raise exception 'You prepared this closing, so another person must approve it' using errcode = '42501'; end if;
  v_why := public.closing_blocked(c.kind, c.starts_on, c.branch_id);
  if v_why is not null then raise exception '%', v_why using errcode = '22023'; end if;
  -- For a day the cash count is what matters; transfers may still have been made after it.
  if c.kind = 'day' and public.branch_cash(c.branch_id, c.starts_on) = c.expected then
    update public.period_closings set figures = public.closing_figures(c.kind, c.starts_on, c.branch_id) where id = c.id;
  elsif public.closing_figures(c.kind, c.starts_on, c.branch_id) <> c.figures then raise exception 'The figures changed after this closing was prepared. Refuse it and prepare it again' using errcode = '22023'; end if;
  update public.period_closings set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = nullif(btrim(coalesce(p_note, '')), '') where id = c.id;
  perform public.notify_users(array[c.prepared_by], 'result', 'Closing approved', initcap(c.kind) || ' ' || to_char(c.starts_on, 'DD Mon YYYY') || '.', c.id);
end; $function$;

CREATE OR REPLACE FUNCTION public.review_pending_transaction(p_tx_id uuid, p_decision text, p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if v_tx.maker_id = public.second_person() then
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
$function$;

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
end; $function$;

CREATE OR REPLACE FUNCTION public.review_settlement(p_id uuid, p_approve boolean, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if s.prepared_by = public.second_person() then raise exception 'You recorded this payment, so another person must confirm it' using errcode = '42501'; end if;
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
end; $function$;

CREATE OR REPLACE FUNCTION public.review_share_change(p_id uuid, p_approve boolean, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if r.requested_by = public.second_person() then raise exception 'You entered this request, so another person must approve it' using errcode = '42501'; end if;
  if exists (select 1 from public.members where user_id = public.second_person() and id in (r.member_id, r.to_member_id)) or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id in (r.member_id, r.to_member_id)) then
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
end; $function$;

CREATE OR REPLACE FUNCTION public.review_share(p_share_id uuid, p_decision text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare s public.shares%rowtype; a public.accounts%rowtype; v_branch uuid; v_new numeric(14,2); v_key text;
begin
  if p_decision not in ('approve','reject') then raise exception 'Invalid decision' using errcode = '22023'; end if;
  if not (public.is_super_admin() or public.has_permission('branch.approve')) then
    raise exception 'Insufficient permissions to review shares' using errcode = '42501';
  end if;
  select * into s from public.shares where id = p_share_id for update;
  if not found then raise exception 'Share request not found'; end if;
  if s.status <> 'Pending' then raise exception 'Only pending share requests can be reviewed' using errcode = '22023'; end if;
  if not public.is_super_admin() then
    select branch_id into v_branch from public.current_active_profile();
    if v_branch is distinct from s.branch_id then raise exception 'Cross-branch share review denied' using errcode = '42501'; end if;
    if s.registered_by = public.second_person() then raise exception 'Maker cannot approve their own request' using errcode = '42501'; end if;
  end if;
  if p_decision = 'reject' then
    update public.shares set status = 'Rejected' where id = s.id;
    return;
  end if;
  select * into a from public.accounts where id = s.account_id for update;
  if a.status <> 'Verified' then raise exception 'Account is not active (%)', a.status using errcode = '22023'; end if;
  if a.balance < s.total_amount then raise exception 'Insufficient balance for share purchase'; end if;
  v_new := a.balance - s.total_amount;
  v_key := 'share-' || s.id::text;
  update public.accounts set balance = v_new, updated_at = now() where id = a.id;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref,
    tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
  values (v_key, encode(digest(v_key, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
    'TXN-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'share_purchase', s.total_amount,
    a.balance, v_new, 'Internal', auth.uid(), 'Completed');
  update public.shares set status = 'Verified' where id = s.id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.review_transfer_file(p_id uuid, p_approve boolean, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare f public.transfer_files%rowtype; l record; a public.accounts%rowtype; c public.accounts%rowtype; v_rows jsonb; v_bad record; v_hash text; v_dr uuid; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  perform public.require_staff();
  select * into f from public.transfer_files where id = p_id for update;
  if not found then raise exception 'This file was not found' using errcode = '22023'; end if;
  if f.status <> 'Pending' then raise exception 'This file was already decided' using errcode = '22023'; end if;
  if p_approve is null then raise exception 'Approve or refuse the file' using errcode = '22023'; end if;
  if not (not p_approve and f.prepared_by = auth.uid()) then
    if not public.is_super_admin() and not (public.has_permission('branch.approve') and public.my_branch() is not distinct from f.branch_id) then raise exception 'You cannot approve transfers of this branch' using errcode = '42501'; end if;
    if f.prepared_by = public.second_person() then raise exception 'You sent this file, so another person must approve it' using errcode = '42501'; end if;
  end if;
  if not p_approve then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.transfer_files set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = f.id;
    perform public.notify_users(array[f.prepared_by], 'result', 'Transfer file refused', 'MT-' || f.no || '. ' || v_note, f.id);
    return;
  end if;
  perform public.assert_within_approval_limit('tx', f.total);
  -- All accounts are locked in one order, then every row is checked again with the balances of now.
  perform 1 from public.accounts where id in (select from_id from public.transfer_file_lines where file_id = f.id union select to_id from public.transfer_file_lines where file_id = f.id) order by id for update;
  select jsonb_agg(jsonb_build_object('line', x.line, 'from', s.account_number, 'to', t.account_number, 'amount', x.amount::text, 'note', x.note) order by x.line) into v_rows
    from public.transfer_file_lines x join public.accounts s on s.id = x.from_id join public.accounts t on t.id = x.to_id where x.file_id = f.id;
  select r.line, r.problem into v_bad from public.transfer_rows(v_rows, f.branch_id) r where r.problem is not null limit 1;
  if found then raise exception 'Row %: %. Nothing was booked', v_bad.line, v_bad.problem using errcode = '22023'; end if;
  for l in select * from public.transfer_file_lines where file_id = f.id order by line loop
    begin
      select * into a from public.accounts where id = l.from_id;
      v_hash := encode(digest(l.from_id::text || '|' || l.to_id::text || '|' || l.amount::text, 'sha256'), 'hex');
      update public.accounts set balance = a.balance - l.amount, updated_at = now() where id = a.id;
      select * into c from public.accounts where id = l.to_id;
      update public.accounts set balance = c.balance + l.amount, updated_at = now() where id = c.id;
      insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, checker_id, status, narration)
      values ('MASS:' || f.id || ':' || l.line || ':dr', v_hash, a.id, a.member_id, a.branch_id, 'TRF-DR-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'transfer', l.amount, a.balance, a.balance - l.amount, 'Internal', f.prepared_by, auth.uid(), 'Completed', coalesce(l.note, 'Transfer') || ' (MT-' || f.no || ')')
      returning id into v_dr;
      insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, checker_id, status, narration)
      values ('MASS:' || f.id || ':' || l.line || ':cr', v_hash, c.id, c.member_id, c.branch_id, 'TRF-CR-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'transfer', l.amount, c.balance, c.balance + l.amount, 'Internal', f.prepared_by, auth.uid(), 'Completed', coalesce(l.note, 'Transfer') || ' (MT-' || f.no || ')');
      update public.transfer_file_lines set tx_id = v_dr where file_id = f.id and line = l.line;
    exception when others then raise exception 'Row %: %. Nothing was booked', l.line, sqlerrm using errcode = '22023';
    end;
  end loop;
  update public.transfer_files set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = f.id;
  perform public.notify_users(array[f.prepared_by], 'result', 'Transfer file approved', 'MT-' || f.no || ', ' || f.lines || ' transfers, ETB ' || to_char(f.total, 'FM999,999,999,990.00') || '.', f.id);
end; $function$;

CREATE OR REPLACE FUNCTION public.save_member_details(p_id uuid, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m public.members%rowtype; v_branch uuid; v_app jsonb; v_heirs jsonb := '[]'; v_old jsonb; h jsonb; k text; v text; v_total numeric := 0; v_dob date; v_was text;
  v_name text := regexp_replace(btrim(coalesce(p->>'full_name', '')), '\s+', ' ', 'g'); v_phone text; v_type text := btrim(coalesce(p->>'id_type', '')); v_no text := btrim(coalesce(p->>'id_number', '')); v_fan text;
begin
  select branch_id into v_branch from public.current_active_profile() where role <> 'customer';
  select * into m from public.members where id = p_id and kind = 'individual' for update;
  if m.id is null or not (public.is_super_admin() or (m.branch_id = v_branch and public.has_permission('members.update_branch'))) then
    raise exception 'You are not allowed to change this member' using errcode = '42501';
  end if;
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id) then
    raise exception 'This is your own membership, so another officer must change it' using errcode = '42501';
  end if;
  if m.updated_at is distinct from (p->>'version')::timestamptz then raise exception 'Somebody changed this member in the meantime. Close this window and open it again' using errcode = '22023'; end if;
  for k, v in select key, value from jsonb_each_text(p) where key <> 'heirs' loop
    if length(v) > 160 then raise exception 'One of the answers is too long' using errcode = '22023'; end if;
  end loop;

  if v_name !~ '\S+ \S+' then raise exception 'Enter the full name, with the father''s name' using errcode = '22023'; end if;
  if coalesce(p->>'gender', '') not in ('', 'Male', 'Female') then raise exception 'Choose the gender' using errcode = '22023'; end if;
  begin v_dob := nullif(p->>'date_of_birth', '')::date; exception when others then raise exception 'Check the date of birth' using errcode = '22023'; end;
  if v_dob < date '1900-01-01' or v_dob > public.business_today() then raise exception 'Check the date of birth' using errcode = '22023'; end if;
  -- The same number written in another way is not a change.
  v_phone := case when btrim(p->>'phone') = m.phone or public.sms_phone(p->>'phone') = public.sms_phone(m.phone) then m.phone else '0' || right(public.sms_phone(p->>'phone'), 9) end;
  if v_phone is null then raise exception 'Enter a valid Ethiopian mobile number' using errcode = '22023'; end if;

  if v_no = coalesce(m.fan, m.fin, m.id_number, '') and (v_type = coalesce(m.id_type, '') or v_no = '') then
    v_fan := m.fan; v_no := m.id_number; v_type := coalesce(m.id_type, '');
  elsif v_type = 'Fayda NID' then
    v_fan := regexp_replace(v_no, '[\s-]', '', 'g'); v_no := null;
    if v_fan !~ '^[0-9]{16}$' then raise exception 'The Fayda number (FAN) has 16 digits' using errcode = '22023'; end if;
  elsif v_type = '' or length(v_no) < 3 then raise exception 'Enter the ID type and the ID number' using errcode = '22023';
  end if;

  if jsonb_typeof(coalesce(p->'heirs', '[]')) <> 'array' or jsonb_array_length(coalesce(p->'heirs', '[]')) > 6 then raise exception 'A member can name up to 6 heirs' using errcode = '22023'; end if;
  for h in select x from jsonb_array_elements(coalesce(p->'heirs', '[]')) x loop
    if length(h::text) > 700 then raise exception 'One of the answers is too long' using errcode = '22023'; end if;
    if btrim(coalesce(h->>'name', '')) = '' or btrim(coalesce(h->>'rel', '')) = '' then raise exception 'Each heir needs a name and a relationship' using errcode = '22023'; end if;
    if coalesce(btrim(h->>'share'), '') <> '' then
      if h->>'share' !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$' then raise exception 'Check the shares of the heirs' using errcode = '22023'; end if;
      v_total := v_total + (h->>'share')::numeric;
    end if;
    v_heirs := v_heirs || jsonb_build_array((select jsonb_object_agg(key, btrim(value)) from jsonb_each_text(h) where key in ('name', 'rel', 'share', 'phone', 'region', 'woreda') and btrim(value) <> ''));
  end loop;
  if v_total > 100 then raise exception 'The shares of the heirs are more than 100 percent' using errcode = '22023'; end if;

  -- What was asked for at registration (shares, fees, witnesses, signature) stays as it was signed.
  v_app := coalesce(m.application, '{}');
  foreach k in array array['edu', 'mar', 'work', 'issue', 'expiry', 'kebele', 'house', 'email', 'pobox', 'efn', 'efa', 'egf', 'ecity', 'eworeda', 'ephone', 'eemail'] loop
    if p ? k then v_app := v_app - k || case when btrim(p->>k) <> '' then jsonb_build_object(k, btrim(p->>k)) else '{}'::jsonb end; end if;
  end loop;
  h := v_heirs->0;
  v_old := case when jsonb_array_length(coalesce(v_app->'heirs', '[]')) > 0 then v_app->'heirs' when m.nominee_name = 'Not given' then '[]'
    else jsonb_build_array(jsonb_build_object('name', m.nominee_name, 'rel', m.nominee_relationship, 'phone', case when m.nominee_phone = 'Not given' then '' else m.nominee_phone end)) end;
  -- An unchanged list keeps the old values, so it does not ask for a new check.
  if p->'heirs' is not null and v_heirs is distinct from coalesce((select jsonb_agg((select jsonb_object_agg(key, btrim(value)) from jsonb_each_text(x) where btrim(value) <> '')) from jsonb_array_elements(v_old) x), '[]') then
    v_app := case when h is null then v_app - 'heirs' else v_app || jsonb_build_object('heirs', v_heirs) end;
    m.nominee_name := coalesce(h->>'name', 'Not given'); m.nominee_phone := coalesce(h->>'phone', 'Not given');
    m.nominee_relationship := case when h->>'rel' ~* '\y(spouse|wife|husband)\y' then 'Spouse' when h->>'rel' ~* '\y(father|mother|parents?)\y' then 'Parent' when h->>'rel' ~* '\y(brother|sister|siblings?)\y' then 'Sibling'
      when h->>'rel' ~* '\y(son|daughter|child|children)\y' then 'Child' else 'Other' end;
  end if;

  v_was := m.kyc_status;
  update public.members set full_name = v_name, gender = nullif(p->>'gender', ''), date_of_birth = v_dob, phone = v_phone, occupation = nullif(btrim(p->>'occupation'), ''),
    city = coalesce(nullif(btrim(p->>'city'), ''), 'Not given'), subcity = coalesce(nullif(btrim(p->>'subcity'), ''), 'Not given'), woreda = nullif(btrim(p->>'woreda'), ''),
    id_type = nullif(v_type, ''), id_number = v_no, fan = v_fan, fin = case when v_fan is distinct from m.fan then null else m.fin end, application = nullif(v_app, '{}'),
    nominee_name = m.nominee_name, nominee_relationship = m.nominee_relationship, nominee_phone = m.nominee_phone, updated_at = clock_timestamp()
  where id = p_id returning kyc_status into v;
  return jsonb_build_object('status', v, 'recheck', v_was = 'verified' and v <> 'verified');
end; $function$;

CREATE OR REPLACE FUNCTION public.set_calendar_rule_status(p_id uuid, p_status text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.calendar_rules%rowtype; v_own uuid;
begin
  if not (public.is_super_admin() or public.has_permission('calendar.verify')) then
    raise exception 'You do not have permission to verify calendar rules' using errcode = '42501';
  end if;
  if p_status not in ('Active', 'Inactive') then raise exception 'Invalid status' using errcode = '22023'; end if;
  select * into r from public.calendar_rules where id = p_id for update;
  if not found then raise exception 'Calendar rule not found'; end if;
  if not public.is_super_admin() then
    select branch_id into v_own from public.current_active_profile();
    if r.branch_ids is distinct from array[v_own] then
      raise exception 'Only a Super Admin can change rules for other branches' using errcode = '42501';
    end if;
    if p_status = 'Active' and r.created_by = public.second_person() then
      raise exception 'Another person must verify a rule you created' using errcode = '42501';
    end if;
  end if;
  update public.calendar_rules set status = p_status, updated_by = auth.uid(), updated_at = now(),
    verified_by = case when p_status = 'Active' then auth.uid() else verified_by end where id = p_id;
end; $function$;

CREATE OR REPLACE FUNCTION public.set_monthly_saving(p_member uuid, p_amount numeric, p_from date, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m public.members%rowtype; v_from date := date_trunc('month', p_from)::date;
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into m from public.members where id = p_member;
  if not found or not (public.is_super_admin() or (public.has_permission('members.update_branch') and m.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'You are not allowed to update this member' using errcode = '42501';
  end if;
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where member_id = p_member and user_id = public.second_person()) then
    raise exception 'Another officer must change your own monthly saving' using errcode = '42501';
  end if;
  if p_amount is null or p_amount < 0 or p_amount > 10000000 then raise exception 'Enter the monthly saving, 0 or more' using errcode = '22023'; end if;
  if v_from is null or v_from < date_trunc('month', public.business_today())::date or v_from > public.business_today() + 366 then
    raise exception 'The new amount can start this month or up to one year from now' using errcode = '22023';
  end if;
  if length(btrim(coalesce(p_note, ''))) not between 5 and 200 then raise exception 'Write the reason, 5 to 200 characters' using errcode = '22023'; end if;
  insert into public.saving_plans(member_id, starts_on, amount, note, created_by) values (p_member, v_from, round(p_amount, 2), btrim(p_note), auth.uid())
  on conflict (member_id, starts_on) where member_id is not null do update set amount = excluded.amount, note = excluded.note, created_by = excluded.created_by, created_at = now();
end; $function$;

CREATE OR REPLACE FUNCTION public.return_member_documents(p_member uuid, p_docs text[], p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m public.members%rowtype; v_reason text := btrim(coalesce(p_reason, '')); v_names text;
begin
  select * into m from public.members where id = p_member for update;
  if m.id is null or not (public.is_super_admin() or (public.has_permission('kyc.verify_branch') and m.branch_id = (select branch_id from public.current_active_profile() where role <> 'customer'))) then
    raise exception 'You are not allowed to check this member' using errcode = '42501';
  end if;
  if m.user_id = public.second_person() then raise exception 'This is your own membership' using errcode = '42501'; end if;
  if m.kyc_status = 'verified' and m.app_opened_at is null then raise exception 'This member is already approved' using errcode = '22023'; end if;
  if char_length(v_reason) not between 5 and 300 then raise exception 'Write the reason in 5 to 300 letters' using errcode = '22023'; end if;
  select string_agg(l, ', ' order by o) into v_names from (values ('photo', 'photo', 1), ('scan', 'picture of the ID', 2), ('signature', 'signature', 3), ('licence', 'licence', 4), ('tin_certificate', 'TIN certificate', 5),
    ('authority_letter', 'authority letter', 6), ('contact_id', 'ID of the contact person', 7), ('bylaws', 'bylaws', 8)) x(k, l, o) where k = any(coalesce(p_docs, '{}'));
  if v_names is null then raise exception 'Choose what must be added again' using errcode = '22023'; end if;
  update public.kyc_documents set status = 'rejected', reviewed_by = auth.uid(), reviewed_at = now()
    where member_id = m.id and status <> 'rejected' and (doc_type = any(p_docs) or ('scan' = any(p_docs) and m.kind = 'individual' and doc_type not in ('photo', 'signature')));
  perform public.notify_users(array[m.user_id], 'account', 'Please send your ID again', 'Add again: ' || v_names || '. ' || v_reason || case when right(v_reason, 1) in ('.', '!', '?') then '' else '.' end || ' Open the ID check in the app.', m.id);
  perform public.notify_users(array[m.registered_by], 'result', 'Documents sent back', m.full_name || ', add again: ' || v_names || '. ' || v_reason, m.id);
end; $function$;

CREATE OR REPLACE FUNCTION public.transfer_rows(p_rows jsonb, p_branch uuid)
 RETURNS TABLE(line integer, from_no text, to_no text, from_id uuid, to_id uuid, branch_id uuid, amount numeric, note text, from_name text, to_name text, problem text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) = 0 then raise exception 'The file has no rows' using errcode = '22023'; end if;
  if jsonb_array_length(p_rows) > 500 then raise exception 'One file can have up to 500 rows. Split it into more files' using errcode = '22023'; end if;
  return query
  with x as (select (i.n)::integer as pos, case when i.r->>'line' ~ '^[0-9]{1,6}$' then (i.r->>'line')::integer else i.n::integer end as line, regexp_replace(coalesce(i.r->>'from', ''), '\s', '', 'g') as f, regexp_replace(coalesce(i.r->>'to', ''), '\s', '', 'g') as t,
      case when coalesce(i.r->>'amount', '') ~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then (i.r->>'amount')::numeric end as amt, nullif(btrim(coalesce(i.r->>'note', '')), '') as note
    from jsonb_array_elements(p_rows) with ordinality i(r, n)),
  y as (select x.*, a.id as fid, a.branch_id as fb, a.status as fs, a.balance, a.reserved_fund, a.matures_on, a.member_id as fm, fm.full_name as fn, fm.kyc_status as fk, fm.user_id as fu,
      c.id as tid, c.status as ts, tm.full_name as tn, tm.kyc_status as tk, tm.user_id as tu, c.member_id as tmid, c.branch_id as tb, tb.name as tbn, sum(x.amt) over (partition by a.id) as out_sum, count(*) over (partition by x.line) as same_line
    from x left join public.accounts a on a.account_number = x.f and (p_branch is null or a.branch_id = p_branch) left join public.members fm on fm.id = a.member_id
      left join public.accounts c on c.account_number = x.t left join public.members tm on tm.id = c.member_id left join public.branches tb on tb.id = c.branch_id)
  select y.line, y.f, y.t, y.fid, y.tid, y.fb, y.amt, y.note, y.fn,
    -- The full name of a receiver in another branch stays with that branch.
    case when p_branch is null or y.tb = p_branch then y.tn else split_part(y.tn, ' ', 1) || ', ' || y.tbn end,
    case when y.f = '' then 'The paying account is missing' when y.t = '' then 'The receiving account is missing' when y.same_line > 1 then 'This row number is there twice'
      when y.fid is null then case when p_branch is null then 'The paying account was not found' else 'The paying account was not found in your branch' end
      when y.tid is null then 'The receiving account was not found' when y.fid = y.tid then 'Both accounts are the same'
      when y.amt is null or y.amt <= 0 then 'The amount is not correct' when y.amt < r.min_amount then 'The smallest transfer is ETB ' || r.min_amount when y.amt > r.max_amount then 'The largest transfer is ETB ' || r.max_amount
      when length(y.note) > 120 then 'The note is too long, up to 120 letters'
      when y.fk <> 'verified' then 'The ID check of the paying member is not done' when y.tk <> 'verified' then 'The ID check of the receiving member is not done'
      when y.fs not in ('Verified', 'Credit Suspension') then 'The paying account is ' || lower(y.fs) when y.ts not in ('Verified', 'Debit Suspension') then 'The receiving account is ' || lower(y.ts)
      when y.matures_on > public.business_today() then 'The paying account is a locked time deposit'
      when public.second_person() in (y.fu, y.tu) or exists (select 1 from public.staff_settings s where s.user_id = public.second_person() and s.member_id in (y.fm, y.tmid)) then 'This is your own account, so another person must do it'
      when y.out_sum > y.balance - coalesce(y.reserved_fund, 0) then 'The paying account does not have enough money for all its rows' end
  from y cross join (select t.min_amount, t.max_amount from public.tx_rules t where t.code = 'transfer') r order by y.pos;
end; $function$;

CREATE OR REPLACE FUNCTION public.branch_claims()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid := public.report_scope(null); v_super boolean := public.is_super_admin(); v_pay boolean := public.has_permission('finance.transfer') and public.has_permission('branch.reports'); v_ok boolean := public.has_permission('branch.approve');
begin
  if not v_super and not public.has_permission('branch.reports') and not public.has_permission('audit.read_only') then raise exception 'Your access does not include payments between branches' using errcode = '42501'; end if;
  return jsonb_build_object('debts', coalesce((select jsonb_agg(jsonb_build_object('from', d.from_branch, 'to', d.to_branch, 'from_name', f.name, 'to_name', t.name, 'amount', d.amount, 'waiting', w.a,
      'can_pay', d.amount > w.a and (v_super or (v_pay and d.from_branch = b))) order by d.amount desc)
    from public.branch_debts() d join public.branches f on f.id = d.from_branch join public.branches t on t.id = d.to_branch
    cross join lateral (select coalesce(sum(amount), 0) as a from public.branch_settlements s where s.from_branch = d.from_branch and s.to_branch = d.to_branch and s.status = 'Pending') w
    where b is null or b in (d.from_branch, d.to_branch)), '[]'),
    'payments', coalesce((select jsonb_agg(q.j order by q.w desc, q.at desc) from (select s.status = 'Pending' as w, s.prepared_at as at, jsonb_build_object('id', s.id, 'number', s.number, 'from_name', f.name, 'to_name', t.name, 'amount', s.amount,
        'method', s.method, 'reference', s.reference, 'status', s.status, 'by', p.full_name, 'at', s.prepared_at, 'reviewer', c.full_name, 'note', s.review_note, 'own', coalesce(s.prepared_by = public.second_person(), false),
        'can_review', v_super or (v_ok and s.to_branch = b)) as j
      from public.branch_settlements s join public.branches f on f.id = s.from_branch join public.branches t on t.id = s.to_branch
      left join public.profiles p on p.id = s.prepared_by left join public.profiles c on c.id = s.reviewed_by
      where b is null or b in (s.from_branch, s.to_branch) order by (s.status = 'Pending') desc, s.prepared_at desc limit 200) q), '[]'));
end; $function$;

CREATE OR REPLACE FUNCTION public.closing_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid := public.report_scope(null); v_super boolean := public.is_super_admin();
begin
  if not v_super and not public.has_permission('branch.reports') and not public.has_permission('audit.read_only') then raise exception 'Your access does not include closing' using errcode = '42501'; end if;
  if not public.balances_visible() then raise exception 'Balances are hidden for your access' using errcode = '42501'; end if;
  return jsonb_build_object('today', public.business_today(), 'year_month', (select financial_year_month from public.org_settings where id), 'branch', b, 'rows', coalesce((select jsonb_agg(q.j order by q.w desc, q.at desc) from (
    select c.status = 'Pending' as w, c.prepared_at as at, jsonb_build_object('id', c.id, 'kind', c.kind, 'starts', c.starts_on, 'branch', coalesce(br.name, 'All branches'), 'status', c.status, 'figures', c.figures,
      'counted', c.counted, 'expected', c.expected, 'note', c.note, 'by', p.full_name, 'at', c.prepared_at, 'reviewer', r.full_name, 'reviewed_at', c.reviewed_at, 'review_note', c.review_note,
      'own', coalesce(c.prepared_by = public.second_person(), false), 'can_review', v_super or (c.branch_id is not null and public.has_permission('branch.approve')), 'can_reopen', v_super) as j
    from public.period_closings c left join public.branches br on br.id = c.branch_id left join public.profiles p on p.id = c.prepared_by left join public.profiles r on r.id = c.reviewed_by
    where b is null or c.branch_id = b order by (c.status = 'Pending') desc, c.prepared_at desc limit 200) q), '[]'));
end; $function$;

CREATE OR REPLACE FUNCTION public.share_request_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid := public.report_scope(null);
begin
  return coalesce((select jsonb_agg(q.j order by q.waiting desc, q.requested_at desc) from (select r.requested_at, r.status = 'Pending' as waiting, jsonb_build_object('id', r.id, 'number', r.number, 'kind', r.kind,
      'member', m.full_name, 'member_number', m.member_number, 'to', t.full_name, 'to_number', t.member_number, 'to_branch', case when r.to_branch_id <> r.branch_id then tb.name end, 'branch', b1.name,
      'count', r.shares_count, 'amount', r.amount, 'fee', r.fee, 'paid', r.paid, 'reason', r.reason, 'pay_from', r.pay_from, 'ready', r.pay_from <= public.business_today(), 'status', r.status,
      'by', p.full_name, 'at', r.requested_at, 'reviewer', c.full_name, 'reviewed_at', r.reviewed_at, 'note', r.review_note, 'own', coalesce(r.requested_by = public.second_person(), false),
      'can_review', public.is_super_admin() or (public.has_permission('branch.approve') and r.branch_id = b)) as j
    from public.share_requests r join public.members m on m.id = r.member_id join public.branches b1 on b1.id = r.branch_id left join public.members t on t.id = r.to_member_id left join public.branches tb on tb.id = r.to_branch_id
    left join public.profiles p on p.id = r.requested_by left join public.profiles c on c.id = r.reviewed_by
    where b is null or r.branch_id = b or r.to_branch_id = b order by (r.status = 'Pending') desc, r.requested_at desc limit 300) q), '[]');
end; $function$;

CREATE OR REPLACE FUNCTION public.posting_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.can_prepare_postings() then raise exception 'Your access does not include interest and dividends' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(q) order by q.prepared_at desc) from (select r.id, r.kind, r.period, r.rate, r.status, r.members, r.total, r.skipped, r.prepared_at,
    p.full_name as prepared_by, v.full_name as reviewed_by, public.is_super_admin() and r.status = 'Pending' as can_review, coalesce(r.prepared_by = public.second_person(), false) as own
    from public.posting_runs r left join public.profiles p on p.id = r.prepared_by left join public.profiles v on v.id = r.reviewed_by order by r.prepared_at desc limit 60) q), '[]');
end; $function$;

CREATE OR REPLACE FUNCTION public.transfer_file_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid := public.report_scope(null);
begin
  return jsonb_build_object('can_send', public.is_super_admin() or public.has_permission('finance.transfer'), 'rows', coalesce((select jsonb_agg(q.j order by q.w desc, q.prepared_at desc) from (
    select f.status = 'Pending' as w, f.prepared_at, jsonb_build_object('id', f.id, 'number', 'MT-' || f.no, 'file', f.file_name, 'lines', f.lines, 'total', f.total, 'status', f.status, 'branch', br.name, 'by', p.full_name, 'at', f.prepared_at,
      'reviewer', r.full_name, 'reviewed_at', f.reviewed_at, 'note', f.review_note, 'own', f.prepared_by = public.second_person(), 'can', f.status = 'Pending' and (public.is_super_admin() or public.has_permission('branch.approve'))) j
    from public.transfer_files f join public.branches br on br.id = f.branch_id left join public.profiles p on p.id = f.prepared_by left join public.profiles r on r.id = f.reviewed_by
    where b is null or f.branch_id = b order by (f.status = 'Pending') desc, f.prepared_at desc limit 200) q), '[]'::jsonb));
end; $function$;

CREATE OR REPLACE FUNCTION public.write_off_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
      'can', w.status = 'Pending' and public.can_approve_write_off(w.branch_id), 'mine', w.requested_by = public.second_person()) as j
    from public.loan_write_offs w join public.loans l on l.id = w.loan_id join public.members m on m.id = w.member_id join public.branches br on br.id = w.branch_id
      left join public.profiles p1 on p1.id = w.requested_by left join public.profiles p2 on p2.id = w.reviewed_by
    where b is null or w.branch_id = b order by (w.status = 'Pending') desc, w.requested_at desc limit 300) q), '[]');
end; $function$;

CREATE OR REPLACE FUNCTION public.instant_requests()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_super boolean := public.is_super_admin(); me record;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' or not (v_super or public.decides_for_branch(me.branch_id)) then raise exception 'The loan officers and the manager of the branch and the Super Admins see these requests' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(x.j order by x.open desc, x.created_at desc) from (
    select l.created_at, l.status = 'Pending' as open, jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member_id', m.id, 'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'branch', b.name,
      'amount', l.principal, 'months', l.term_months, 'rate', l.interest_rate, 'at', l.created_at, 'to', l.payout_note, 'status', l.status, 'note', l.decision_note,
      'stage', case when l.status = 'Pending' then case when l.branch_approved_at is null then 'branch' else 'office' end end, 'id_ok', m.kyc_status = 'verified' and m.app_opened_at is null,
      'branch_by', p.full_name, 'branch_at', l.branch_approved_at, 'office_by', q.full_name, 'credit', case when l.status = 'Pending' then public.instant_limit(m.id) end, 'points', case when l.status = 'Pending' then (select r.points from public.credit_rows(null, m.id) r) end,
      'can', l.status = 'Pending' and case when l.branch_approved_at is null then true else v_super and l.branch_approved_by is distinct from public.second_person() end) as j
    from public.loans l join public.members m on m.id = l.member_id left join public.branches b on b.id = l.branch_id left join public.profiles p on p.id = l.branch_approved_by left join public.profiles q on q.id = l.approved_by
    where l.product_type = 'Instant Credit' and l.from_app and (v_super or l.branch_id = me.branch_id) order by l.status = 'Pending' desc, l.created_at desc limit 200) x), '[]'::jsonb);
end; $function$;

CREATE OR REPLACE FUNCTION public.check_loan_payer()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare l public.loans%rowtype;
begin
  if auth.uid() is null or not exists (select 1 from public.profiles where id = auth.uid() and role <> 'customer') then return new; end if;
  select * into l from public.loans where id = new.loan_id;
  if l.requested_by = public.second_person() then raise exception 'You entered this loan application, so another person must pay it out' using errcode = '42501'; end if;
  if exists (select 1 from public.members where id = l.member_id and user_id = public.second_person()) or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = l.member_id) then
    raise exception 'This is your own loan, so another person must pay it out' using errcode = '42501';
  end if;
  return new;
end; $function$;

CREATE OR REPLACE FUNCTION public.cast_loan_committee_vote(p_loan_id uuid, p_vote text, p_comment text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_loan public.loans%rowtype;
  v_quorum integer;
  v_approves integer;
  v_rejects integer;
begin
  if p_vote not in ('approve', 'reject', 'abstain') then
    raise exception 'Invalid vote' using errcode = '22023';
  end if;
  if not (public.is_super_admin() or exists (select 1 from public.committee_members where user_id = auth.uid() and is_active = true)) then
    raise exception 'Only active Loan Approval Committee members can vote' using errcode = '42501';
  end if;

  select * into v_loan from public.loans where id = p_loan_id for update;
  if not found or v_loan.status <> 'Pending' then
    raise exception 'Loan application is not pending committee review';
  end if;
  if v_loan.product_type = 'Instant Credit' and v_loan.from_app then raise exception 'Instant credit is approved by the branch and a Super Admin, under Customer Loan Requests' using errcode = '22023'; end if;
  if not public.is_super_admin() and v_loan.branch_id <> (select branch_id from public.current_active_profile()) then
    raise exception 'Cross-branch committee voting denied' using errcode = '42501';
  end if;

  insert into public.loan_committee_votes (loan_id, voter_id, vote, comment)
  values (p_loan_id, auth.uid(), p_vote, p_comment);

  select required_quorum into v_quorum from public.approval_policies where policy_key = 'default_high_value';
  v_quorum := coalesce(v_quorum, 2);
  -- While a Super Admin may work alone, one vote of a Super Admin decides.
  if p_vote <> 'abstain' and public.second_person() is null then v_quorum := 1; end if;

  select count(*) filter (where vote = 'approve'), count(*) filter (where vote = 'reject')
  into v_approves, v_rejects
  from public.loan_committee_votes where loan_id = p_loan_id;

  if v_approves >= v_quorum then
    update public.loans set status = 'Approved', approved_by = auth.uid() where id = p_loan_id;
    return 'Approved';
  elsif v_rejects >= v_quorum then
    update public.loans set status = 'Rejected' where id = p_loan_id;
    return 'Rejected';
  end if;

  return 'Pending';
end;
$function$;

CREATE OR REPLACE FUNCTION public.work_waiting()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return '{}'::jsonb; end if;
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
    -- A branch waits for its own step, Head Office for the second one.
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when public.is_super_admin() then branch_approved_at is not null or public.second_person() is null else branch_approved_at is null and public.decides_for_branch(branch_id) end),
    'write_offs', (select count(*) from public.loan_write_offs where status = 'Pending' and (b is null or branch_id = b)),
    -- Not a task of today, so it is shown but does not light the menu.
    'loans_parts', (select count(*) from public.loans l where l.status = 'Active' and public.loan_to_come(l) > 0 and (b is null or l.branch_id = b)),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and (b is null or branch_id = b)));
end; $function$;

CREATE OR REPLACE FUNCTION public.member_check_people(m members)
 RETURNS uuid[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(array_agg(p.id), '{}') from public.profiles p
  where p.id = any(public.staff_who_can('kyc.verify_branch', m.branch_id)) and p.id is distinct from auth.uid()
    and ((p.role = 'super_admin' and (select super_admin_alone from public.org_settings where id)) or (p.id is distinct from m.registered_by and p.id is distinct from m.identity_changed_by and p.id is distinct from m.user_id
    and not exists (select 1 from public.staff_settings s where s.user_id = p.id and s.member_id = m.id)))
    and (p.role = 'super_admin' or not coalesce((select ho_verifies_members from public.org_settings where id), false));
$function$;

CREATE OR REPLACE FUNCTION public.staff_base_permission(p_uid uuid, p_perm text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_group uuid; v_role text;
begin
  select role into v_role from public.profiles where id = p_uid and account_status = 'active';
  if v_role is null then return false; end if;
  if v_role = 'super_admin' then return true; end if;
  if v_role <> 'super_admin' then
    select group_id into v_group from public.staff_settings where user_id = p_uid;
    if v_group is not null then
      return exists (select 1 from public.user_group_permissions gp join public.user_groups g on g.id = gp.group_id
                     where gp.group_id = v_group and gp.permission = p_perm and g.status = 'Active');
    end if;
  end if;
  return exists (select 1 from public.role_permissions where role = v_role and permission = p_perm)
      or exists (select 1 from public.employee_roles er join public.role_permissions rp on rp.role = er.role
                 where er.user_id = p_uid and rp.permission = p_perm);
end; $function$;
