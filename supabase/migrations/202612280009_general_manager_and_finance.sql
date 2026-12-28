-- Order of a loan: 1. the credit committee votes, 2. the General Manager approves, 3. Finance pays out.
-- Order of instant credit from the app: 1. the branch, 2. the General Manager, 3. Finance pays out.
-- The General Manager is one person, chosen by a Super Admin in Admin, Transactions. A Super Admin can stand in for the
-- General Manager and for Finance only while all rights are open (org_settings.super_admin_alone).
alter table public.org_settings add column if not exists general_manager uuid references public.profiles(id) on delete set null;
alter table public.loans add column if not exists gm_approved_by uuid references public.profiles(id) on delete set null;
alter table public.loans add column if not exists gm_approved_at timestamptz;

-- Paying out belongs to Finance.
delete from public.role_permissions where role = 'branch_manager' and permission = 'finance.disburse_loan';

-- The active General Manager. Empty when nobody is chosen or the person cannot sign in any more.
create or replace function public.active_general_manager()
returns uuid language sql stable security definer set search_path = public as $$
  select p.id from public.org_settings o join public.profiles p on p.id = o.general_manager where o.id and p.account_status = 'active' and p.role <> 'customer';
$$;
revoke all on function public.active_general_manager() from public, anon, authenticated;

create or replace function public.is_general_manager()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.active_general_manager() = auth.uid() and (select mode from public.staff_access_state(auth.uid())) = 'normal', false);
$$;
revoke all on function public.is_general_manager() from public, anon;
grant execute on function public.is_general_manager() to authenticated;

-- While all rights are open, a Super Admin may take the step of the General Manager or of Finance.
create or replace function public.super_stands_in()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and public.is_super_admin() and public.second_person() is null;
$$;
revoke all on function public.super_stands_in() from public, anon;
grant execute on function public.super_stands_in() to authenticated;

-- Finance staff of the branch. A branch without Finance is served by Finance of the Head Office.
create or replace function public.loan_payers(p_branch uuid)
returns uuid[] language sql stable security definer set search_path = public as $$
  with f as (select p.id, p.branch_id = p_branch as here, b.office_type = 'Head Office' as head from public.profiles p left join public.branches b on b.id = p.branch_id
    where p.account_status = 'active' and p.role not in ('customer', 'super_admin') and public.staff_base_permission(p.id, 'finance.disburse_loan'))
  select coalesce(array_agg(id), '{}') from f where here or (head and not exists (select 1 from f x where x.here));
$$;
revoke all on function public.loan_payers(uuid) from public, anon, authenticated;

create or replace function public.may_pay_loan(p_branch uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.super_stands_in() or (public.has_permission('finance.disburse_loan') and auth.uid() = any(public.loan_payers(p_branch)));
$$;
revoke all on function public.may_pay_loan(uuid) from public, anon;
grant execute on function public.may_pay_loan(uuid) to authenticated;

create or replace function public.super_admins()
returns uuid[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(id), '{}') from public.profiles where role = 'super_admin' and account_status = 'active';
$$;
revoke all on function public.super_admins() from public, anon, authenticated;

-- Tells the next person. When nobody has the step, the Super Admins hear it, so a loan never waits unseen.
create or replace function public.tell_general_manager(p_text text, p_ref uuid)
returns void language sql security definer set search_path = public as $$
  select public.notify_users(coalesce(array[(select public.active_general_manager())], '{}') || case when public.active_general_manager() is null then public.super_admins() else '{}' end,
    'waiting_loan', 'Loan for the General Manager', p_text || case when public.active_general_manager() is null then ' No General Manager is chosen yet (Admin, Transactions).' else '' end, p_ref);
$$;
revoke all on function public.tell_general_manager(text, uuid) from public, anon, authenticated;

create or replace function public.tell_loan_payers(p_branch uuid, p_text text, p_ref uuid)
returns void language sql security definer set search_path = public as $$
  select public.notify_users(case when cardinality(public.loan_payers(p_branch)) > 0 then public.loan_payers(p_branch) else public.super_admins() end,
    'waiting_loan', 'Loan ready to pay out', p_text || case when cardinality(public.loan_payers(p_branch)) > 0 then '' else ' No active finance officer can pay it yet (Admin, Users).' end, p_ref);
$$;
revoke all on function public.tell_loan_payers(uuid, text, uuid) from public, anon, authenticated;

create or replace function public.save_general_manager(p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if p_user is not null and not exists (select 1 from public.profiles where id = p_user and account_status = 'active' and role not in ('customer', 'super_admin')) then
    raise exception 'Choose an active staff member who is not a Super Admin' using errcode = '22023';
  end if;
  update public.org_settings set general_manager = p_user, updated_by = auth.uid(), updated_at = now() where id;
  if p_user is not null then perform public.notify_users(array[p_user], 'result', 'You are the General Manager', 'Loans come to you after the credit committee. Open Loan, Manager and Finance.', null); end if;
end; $$;
revoke all on function public.save_general_manager(uuid) from public, anon;
grant execute on function public.save_general_manager(uuid) to authenticated;

-- The step of the General Manager for a loan the committee has approved.
create or replace function public.decide_loan_manager(p_loan uuid, p_yes boolean, p_note text default null)
returns text language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; m public.members%rowtype; v_note text := btrim(coalesce(p_note, '')); v_no text; v_amt text;
begin
  if not (public.is_general_manager() or public.super_stands_in()) then raise exception 'Only the General Manager can decide on this step' using errcode = '42501'; end if;
  select * into l from public.loans where id = p_loan for update;
  if not found or l.status <> 'Approved' then raise exception 'The credit committee must approve this loan first' using errcode = '22023'; end if;
  if l.gm_approved_at is not null then raise exception 'This loan was already approved. Finance pays it out now' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse the loan' using errcode = '22023'; end if;
  select * into m from public.members where id = l.member_id;
  if l.requested_by = public.second_person() then raise exception 'You entered this loan application, so another person must decide' using errcode = '42501'; end if;
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id) then raise exception 'This is your own loan, so another person must decide' using errcode = '42501'; end if;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); v_amt := to_char(l.principal, 'FM999,999,999,990.00');
  if not p_yes then
    if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.loans set status = 'Rejected', decision_note = v_note where id = l.id;
    perform public.notify_users(array[l.requested_by], 'result', 'Loan refused by the General Manager', m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). ' || v_note, l.id);
    perform public.notify_users(array[m.user_id], 'loan', 'Your loan was not approved', 'Request ' || v_no || ' of ETB ' || v_amt || '. ' || v_note, l.id);
    perform public.queue_event_sms('loan.request.rejected', l.member_id, l.branch_id, l.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', to_char(now() at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI')));
    return 'Rejected';
  end if;
  update public.loans set gm_approved_by = auth.uid(), gm_approved_at = now() where id = l.id;
  perform public.tell_loan_payers(l.branch_id, m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). The General Manager approved it.', l.id);
  perform public.notify_users(array[l.requested_by], 'result', 'Loan approved', m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). Finance pays it out now.', l.id);
  perform public.notify_users(array[m.user_id], 'loan', 'Your loan was approved', 'Request ' || v_no || ' of ETB ' || v_amt || '. Finance pays it to your account next.', l.id);
  perform public.queue_event_sms('loan.request.approved', l.member_id, l.branch_id, l.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', to_char(now() at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI')));
  return 'Approved';
end; $$;
revoke all on function public.decide_loan_manager(uuid, boolean, text) from public, anon;
grant execute on function public.decide_loan_manager(uuid, boolean, text) to authenticated;

-- Loans after the committee that this person can approve or pay out now, of every branch the person serves.
create or replace function public.loan_desk()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_gm boolean := public.is_general_manager(); v_in boolean := public.super_stands_in(); v_super boolean := public.is_super_admin();
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  return jsonb_build_object('manager', (select p.full_name from public.profiles p where p.id = public.active_general_manager()), 'is_manager', v_gm, 'list', coalesce((select jsonb_agg(x.j order by x.at) from (
    select l.created_at as at, jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'branch', b.name, 'product', l.product_type,
      'amount', l.principal, 'rate', l.interest_rate, 'months', l.term_months, 'purpose', l.purpose, 'at', l.created_at, 'notes', coalesce(l.policy_notes, '[]'), 'entered_by', e.full_name,
      'votes', (select coalesce(jsonb_agg(jsonb_build_object('name', v.full_name, 'vote', c.vote, 'comment', c.comment) order by v.full_name), '[]') from public.loan_committee_votes c join public.profiles v on v.id = c.voter_id where c.loan_id = l.id),
      'stage', case when l.gm_approved_at is null then 'manager' else 'finance' end, 'manager_by', g.full_name, 'manager_at', l.gm_approved_at,
      'payers', (select coalesce(jsonb_agg(p.full_name order by p.full_name), '[]') from public.profiles p where p.id = any(public.loan_payers(l.branch_id))),
      'can', case when l.gm_approved_at is null then v_gm or v_in else public.may_pay_loan(l.branch_id) end) as j
    from public.loans l join public.members m on m.id = l.member_id left join public.branches b on b.id = l.branch_id left join public.profiles e on e.id = l.requested_by left join public.profiles g on g.id = l.gm_approved_by
    where l.status = 'Approved' and (v_super or v_gm or public.may_pay_loan(l.branch_id) or (public.has_permission('members.view_branch') and l.branch_id = (select branch_id from public.current_active_profile())))
    limit 300) x), '[]'));
end; $$;
revoke all on function public.loan_desk() from public, anon;
grant execute on function public.loan_desk() to authenticated;

-- The branch step belongs to the staff of the branch. A Super Admin has every right, but is not counted as branch staff.
create or replace function public.decides_for_branch(p_branch uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.current_active_profile() p where p.role not in ('customer', 'super_admin') and p.branch_id = p_branch and (p.role = 'branch_manager' or public.has_permission('loans.process_branch')));
$$;

-- The functions below are the same as before, with the new steps.

CREATE OR REPLACE FUNCTION public.tell_people()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    if new.from_app and new.product_type = 'Instant Credit' then return null; end if;
    v_amt := to_char(new.principal, 'FM999,999,999,990.00'); v_no := coalesce(new.loan_number, 'LN-' || upper(left(new.id::text, 8)));
    if tg_op = 'INSERT' and new.status = 'Pending' then
      perform public.notify_users((select coalesce(array_agg(user_id), '{}') from public.committee_members where is_active and branch_id = new.branch_id) || public.staff_who_can('-', new.branch_id),
        'waiting_loan', 'Loan request for the committee', v_name || ', ETB ' || v_amt || ' (' || v_no || ').', new.id);
    elsif tg_op = 'UPDATE' and v_old = 'Pending' and new.status in ('Approved', 'Rejected') then
      if new.status = 'Approved' then
        -- The answer for the member comes after the step of the General Manager.
        perform public.tell_general_manager(v_name || ', ETB ' || v_amt || ' (' || v_no || '). The credit committee approved it.', new.id);
        perform public.notify_users(array[new.requested_by], 'result', 'Loan approved by the committee', v_name || ', ETB ' || v_amt || ' (' || v_no || '). The General Manager decides now.', new.id);
        perform public.notify_users(array[v_login], 'loan', 'The committee approved your loan', 'Request ' || v_no || ' of ETB ' || v_amt || '. The General Manager looks at it next.', new.id);
        return null;
      end if;
      perform public.notify_users(array[new.requested_by], 'result', 'Loan rejected', v_name || ', ETB ' || v_amt || ' (' || v_no || ').', new.id);
      perform public.notify_users(array[v_login], 'loan', 'Your loan was not approved', 'Request ' || v_no || ' of ETB ' || v_amt || '.', new.id);
      perform public.queue_event_sms('loan.request.rejected', new.member_id, new.branch_id, new.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', v_day));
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
      perform public.notify_users(case when new.idempotency_key like 'instant:%' then '{}' else array[v_login] end, case when new.tx_type like 'loan%' then 'loan' else 'money' end, v_title, 'ETB ' || v_amt || ', account ' || v_acc || '. Ref ' || new.tx_ref || '.', new.id);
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
end; $function$;

CREATE OR REPLACE FUNCTION public.pay_loan_part(p_idempotency_key text, p_loan_id uuid, p_amount numeric, p_paid_before numeric, p_gateway text DEFAULT 'Internal'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare l public.loans%rowtype; a public.accounts%rowtype; t public.transactions%rowtype; v_tx uuid; v_before numeric(14,2); v_left numeric(14,2); v_amount numeric(14,2) := round(p_amount, 2);
  v_fee numeric(14,2); v_bal numeric(14,2); v_no integer; v_month integer := 0; f record;
begin
  if p_idempotency_key is null or btrim(p_idempotency_key) = '' then raise exception 'Idempotency key is required' using errcode = '22023'; end if;
  if not (public.super_stands_in() or public.has_permission('finance.disburse_loan')) then
    raise exception 'Only authorized Finance Officers can disburse loans' using errcode = '42501';
  end if;
  select * into l from public.loans where id = p_loan_id for update;
  if l.id is not null and public.is_super_admin() and not public.super_stands_in() then raise exception 'Finance pays out loans. A Super Admin can do it only while all rights are open' using errcode = '42501'; end if;
  if l.id is not null and not public.may_pay_loan(l.branch_id) then raise exception 'Cross-branch loan disbursement denied' using errcode = '42501'; end if;
  select * into t from public.transactions where idempotency_key = p_idempotency_key;
  if found then
    if t.tx_type <> 'loan_disbursement' or t.account_id is distinct from l.account_id or t.amount <> coalesce(v_amount, t.amount) then raise exception 'This payout number was already used for another payment' using errcode = '22023'; end if;
    return t.id;
  end if;
  if l.id is null or l.status not in ('Approved', 'Active') then raise exception 'Loan must be Approved by committee before disbursement' using errcode = '42501'; end if;
  if l.status = 'Approved' and l.gm_approved_at is null then raise exception 'The General Manager must approve this loan before it is paid out' using errcode = '42501'; end if;
  v_left := public.loan_to_come(l); v_before := case when l.status = 'Approved' then 0 else coalesce(l.paid_out, l.principal) end;
  if v_left <= 0 then raise exception '%', case when l.payout_ended_on is null then 'This loan is already paid out in full' else 'The payout of this loan was ended' end using errcode = '22023'; end if;
  if p_paid_before is null or p_paid_before <> v_before then raise exception 'A part of this loan was paid out in the meantime. Open the payout again' using errcode = '22023'; end if;
  v_amount := coalesce(v_amount, v_left);
  if v_amount <= 0 then raise exception 'Enter the amount to pay out' using errcode = '22023'; end if;
  if v_amount > v_left then raise exception 'Only ETB % of this loan is left to pay out', to_char(v_left, 'FM999,999,999,990.00') using errcode = '22023'; end if;

  if l.status = 'Active' then
    if (public.loan_late(l)->>'days')::integer > 0 then raise exception 'This member is late with the loan. The next part can be paid out after the late payment' using errcode = '22023'; end if;
    if exists (select 1 from public.loan_write_offs where loan_id = l.id and status = 'Pending') then raise exception 'A write-off of this loan is waiting for a decision' using errcode = '22023'; end if;
    if exists (select 1 from public.loans where member_id = l.member_id and status = 'Written off') then raise exception 'Another loan of this member was written off and is not paid back, so no further part can be paid out' using errcode = '22023'; end if;
    if public.business_today() >= (l.disbursed_on + make_interval(months => l.term_months))::date then raise exception 'The term of this loan is over, so no further part can be paid out' using errcode = '22023'; end if;
    select min(n) into v_month from generate_series(0, l.term_months) n where (l.disbursed_on + make_interval(months => n))::date >= public.business_today();
    v_month := least(v_month, l.term_months - 1);
    -- Interest up to today counts only the money paid out before.
    perform public.accrue_loan(l.id);
  end if;

  select * into a from public.accounts where id = l.account_id for update;
  update public.accounts set balance = a.balance + v_amount, updated_at = now() where id = a.id;
  if l.status = 'Approved' then
    update public.loans set status = 'Active', disbursement_gateway = p_gateway, paid_out = v_amount, outstanding_balance = v_amount where id = l.id;
  else
    update public.loans set paid_out = v_before + v_amount, outstanding_balance = outstanding_balance + v_amount where id = l.id;
  end if;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
  values (p_idempotency_key, encode(digest(l.id::text || '|' || v_amount::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'LN-' || upper(substr(gen_random_uuid()::text, 1, 8)),
    'loan_disbursement', v_amount, a.balance, a.balance + v_amount, p_gateway, auth.uid(), 'Completed') returning id into v_tx;
  select coalesce(max(part_no), 0) + 1 into v_no from public.loan_payouts where loan_id = l.id;
  insert into public.loan_payouts(loan_id, tx_id, part_no, amount, paid_on, month_no) values (l.id, v_tx, v_no, v_amount, public.business_today(), v_month);

  -- Charges marked for loan payout are taken once, from the first part. They are counted on the whole approved loan.
  v_bal := a.balance + v_amount;
  if l.status = 'Approved' then
    for f in select code, name, data from public.register_items where kind = 'charge' and status = 'Active' and data->>'at_payout' = 'Yes'
      union all (select 'COMMISSION', 'Loan commission', jsonb_build_object('type', 'Percentage', 'amount', data->'commission') from public.register_items
        where kind = 'loan_product' and name = l.product_type and data->>'commission_at_payout' = 'Yes' and data ? 'commission' order by status, code limit 1)
      order by 1 loop
      v_fee := case when f.data->>'type' = 'Percentage' then l.principal * (f.data->>'amount')::numeric / 100 else (f.data->>'amount')::numeric end;
      continue when v_fee <= 0;
      v_bal := v_bal - v_fee;
      if v_bal < a.balance then raise exception '%', case when v_amount < l.principal then 'The charges are higher than the first part. Pay out more now' else 'The charges are higher than the loan' end using errcode = '22023'; end if;
      update public.accounts set balance = v_bal, updated_at = now() where id = a.id;
      insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
      values (p_idempotency_key || ':' || f.code, encode(digest(l.id::text || '|' || f.code || '|' || v_fee::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'FEE-' || upper(substr(gen_random_uuid()::text, 1, 8)),
        'fee', v_fee, v_bal + v_fee, v_bal, 'Internal', auth.uid(), 'Completed', f.name);
    end loop;
  end if;
  return v_tx;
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
  if l.gm_approved_by = public.second_person() then raise exception 'You approved this loan, so another person must pay it out' using errcode = '42501'; end if;
  if l.branch_approved_by = public.second_person() then raise exception 'You gave the approval of the branch, so another person must pay it out' using errcode = '42501'; end if;
  return new;
end; $function$;

CREATE OR REPLACE FUNCTION public.decide_instant_credit(p_loan uuid, p_yes boolean, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare l public.loans%rowtype; m public.members%rowtype; a public.accounts%rowtype; c jsonb; v_super boolean := public.is_super_admin(); v_branch boolean; v_note text := btrim(coalesce(p_note, '')); v_no text; v_amt text; v_tx uuid; v_ref text; v_one boolean; v_stage text;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into l from public.loans where id = p_loan and product_type = 'Instant Credit' and from_app for update;
  if not found or not (v_super or public.decides_for_branch(l.branch_id) or public.is_general_manager() or public.may_pay_loan(l.branch_id)) then raise exception 'You cannot decide on this request. The branch approves first, then the General Manager, then Finance pays' using errcode = '42501'; end if;
  if l.status <> 'Pending' then raise exception 'This request was already decided' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse the request' using errcode = '22023'; end if;
  v_branch := l.branch_approved_at is null;
  v_stage := case when v_branch then 'branch' when l.gm_approved_at is null then 'manager' else 'finance' end;
  if v_stage = 'branch' and not (v_super or public.decides_for_branch(l.branch_id)) then raise exception 'The branch of the member approves this request first' using errcode = '42501'; end if;
  if v_stage = 'manager' and not (public.is_general_manager() or public.super_stands_in()) then raise exception 'The branch has approved this request. The General Manager decides now' using errcode = '42501'; end if;
  if v_stage = 'finance' and not public.may_pay_loan(l.branch_id) then raise exception 'The General Manager has approved this request. Finance pays it out now' using errcode = '42501'; end if;
  select * into m from public.members where id = l.member_id for update;
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id) then raise exception 'This is your own request, so another person must decide' using errcode = '42501'; end if;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); v_amt := to_char(l.principal, 'FM999,999,999,990.00');

  if not p_yes then
    if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.loans set status = 'Rejected', decision_note = v_note where id = l.id;
    perform public.tell_member(m.user_id, 'loan', 'Credit request not approved', 'ETB ' || v_amt || ' (' || v_no || '). ' || v_note, l.id);
    return jsonb_build_object('status', 'Rejected');
  end if;

  if v_stage = 'manager' and l.branch_approved_by = public.second_person() then raise exception 'You gave the approval of the branch, so another person must give the next one' using errcode = '42501'; end if;
  if v_stage = 'finance' and public.second_person() in (l.branch_approved_by, l.gm_approved_by) then raise exception 'You approved this request, so another person must pay it out' using errcode = '42501'; end if;
  if m.kyc_status <> 'verified' or m.app_opened_at is not null then raise exception 'Check the ID of this member first' using errcode = '22023'; end if;
  c := public.instant_limit(m.id);
  if c is null then raise exception 'Instant credit is switched off in Admin, Transactions' using errcode = '22023'; end if;
  if c->>'reason' is not null then raise exception '%', case c->>'reason' when 'late' then 'This member has a late loan' else 'This member has no open savings account' end using errcode = '22023'; end if;
  if l.principal > (c->>'limit')::numeric then raise exception 'The limit of this member is ETB % now, so this request cannot be approved', to_char((c->>'limit')::numeric, 'FM999,999,999,990') using errcode = '22023'; end if;

  -- While all rights are open, one approval of a Super Admin is the step of the branch and of the General Manager. Paying stays a step of its own.
  v_one := v_stage = 'branch' and public.super_stands_in();
  if v_stage = 'branch' then
    update public.loans set branch_approved_by = auth.uid(), branch_approved_at = now() where id = l.id;
    if not v_one then
      perform public.tell_member(m.user_id, 'loan', 'Your branch approved your credit', 'ETB ' || v_amt || ' (' || v_no || '). The General Manager decides next.', l.id);
      perform public.tell_general_manager('Instant credit of ' || m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). The branch approved it.', l.id);
      return jsonb_build_object('status', 'Pending', 'stage', 'manager');
    end if;
  end if;
  if v_stage = 'manager' or v_one then
    update public.loans set gm_approved_by = auth.uid(), gm_approved_at = now(), approved_by = auth.uid() where id = l.id;
    perform public.tell_member(m.user_id, 'loan', 'Your credit is approved', 'ETB ' || v_amt || ' (' || v_no || '). Finance pays it to your savings account next.', l.id);
    perform public.tell_loan_payers(l.branch_id, 'Instant credit of ' || m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). The General Manager approved it.', l.id);
    return jsonb_build_object('status', 'Pending', 'stage', 'finance');
  end if;

  select * into a from public.accounts where id = l.account_id for update;
  if a.status <> 'Verified' then raise exception 'The savings account of this member is not open (%)', a.status using errcode = '22023'; end if;
  perform set_config('vertex.app_service', m.id::text, true);
  update public.accounts set balance = a.balance + l.principal, updated_at = now() where id = a.id;
  update public.loans set status = 'Approved', policy_notes = jsonb_build_array('Approved by the branch and the General Manager. Step ' || (c->>'step') || ' of ' || (c->>'steps') || ', limit ETB ' || to_char((c->>'top')::numeric, 'FM999,999,999,990')) where id = l.id;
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

CREATE OR REPLACE FUNCTION public.take_instant_credit(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m public.members%rowtype; a public.accounts%rowtype; l public.loans%rowtype; c jsonb; v_amount numeric; v_months integer; v_key text; v_to text := coalesce(p->>'payout', ''); v_no text;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if not found then raise exception 'Your sign-in is not linked to a member record yet. Please contact your branch' using errcode = '42501'; end if;
  if coalesce(p->>'key', '') !~ '^[A-Za-z0-9-]{8,40}$' then raise exception 'Please try again' using errcode = '22023'; end if;
  v_key := 'instant:' || m.id || ':' || (p->>'key');
  select * into l from public.loans where request_key = v_key;
  if found then return jsonb_build_object('id', l.id, 'status', l.status, 'amount', l.principal); end if;  -- the app asks again after a lost connection
  c := public.instant_limit(m.id);
  if c is null then raise exception 'Instant credit is switched off at the moment. Apply for a loan instead' using errcode = '22023'; end if;
  if c->>'reason' is not null then raise exception '%', case c->>'reason' when 'late' then 'Pay the late loan first' when 'id' then 'Your membership is not open yet' when 'check' then 'Finish your ID check first' else 'Open your savings account first' end using errcode = '22023'; end if;
  if (c->>'waiting')::boolean then raise exception 'Your last request is still waiting for a decision' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,9}$' or (p->>'amount')::numeric < (c->>'smallest')::numeric then raise exception 'The smallest instant credit is ETB %', to_char((c->>'smallest')::numeric, 'FM999,999,990') using errcode = '22023'; end if;
  v_amount := (p->>'amount')::numeric;
  if v_amount > (c->>'limit')::numeric then raise exception 'You can take up to ETB % now', to_char((c->>'limit')::numeric, 'FM999,999,999,990') using errcode = '22023'; end if;
  if coalesce(p->>'months', '') not in ('1', '3', '6', '12') then raise exception 'Choose 1, 3, 6 or 12 months' using errcode = '22023'; end if;
  v_months := (p->>'months')::integer;
  if p->>'provider' not in ('TB', 'CBE', 'CB') or p->>'provider' is null or v_to !~ (case p->>'provider' when 'CB' then '^[0-9]{13}$' else '^0[79][0-9]{8}$' end) then raise exception 'Check the phone or account number' using errcode = '22023'; end if;
  select * into a from public.accounts where member_id = m.id and status = 'Verified' and category <> 'Time Deposit' order by category <> 'Compulsory Saving', created_at limit 1;
  if not found then raise exception 'You have no open savings account. Please contact your branch' using errcode = '22023'; end if;
  insert into public.loans(member_id, account_id, branch_id, product_type, principal, interest_rate, term_months, outstanding_balance, status, purpose, policy_notes, requested_by, from_app, request_key, payout_note)
  values (m.id, a.id, m.branch_id, 'Instant Credit', v_amount, (c->>'rate')::numeric, v_months, v_amount, 'Pending', 'Instant credit from the app', '[]', null, true, v_key, public.payment_channel(p->>'provider') || ' ****' || right(v_to, 4)) returning * into l;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8)));
  perform public.tell_member(m.user_id, 'loan', 'Credit request sent', 'ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' (' || v_no || '). Your branch looks at it first, then the General Manager, and Finance pays it. You get a message about every step.', l.id);
  perform public.notify_users(case when cardinality(public.credit_deciders(m.branch_id)) > 0 then public.credit_deciders(m.branch_id)
    else array(select id from public.profiles where role = 'super_admin' and account_status = 'active') end, 'waiting_loan', 'Instant credit to approve', m.full_name || ', ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' for ' || v_months || case when v_months = 1 then ' month' else ' months' end || ' (' || v_no || '). ' || case when cardinality(public.credit_deciders(m.branch_id)) > 0 then 'The branch approves first.' else 'Nobody in the branch can decide, so a Super Admin must.' end, l.id);
  return jsonb_build_object('id', l.id, 'status', 'Pending', 'amount', v_amount, 'loan', v_no);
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
  if not found or me.role = 'customer' or not (v_super or public.decides_for_branch(me.branch_id) or public.is_general_manager() or public.has_permission('finance.disburse_loan')) then raise exception 'The loan officers and the manager of the branch, the General Manager and Finance see these requests' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(x.j order by x.open desc, x.created_at desc) from (
    select l.created_at, l.status = 'Pending' as open, jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member_id', m.id, 'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'branch', b.name,
      'amount', l.principal, 'months', l.term_months, 'rate', l.interest_rate, 'at', l.created_at, 'to', l.payout_note, 'status', l.status, 'note', l.decision_note,
      'stage', case when l.status = 'Pending' then case when l.branch_approved_at is null then 'branch' when l.gm_approved_at is null then 'manager' else 'finance' end end, 'id_ok', m.kyc_status = 'verified' and m.app_opened_at is null,
      'branch_by', p.full_name, 'branch_at', l.branch_approved_at, 'manager_by', q.full_name, 'paid_by', (select f.full_name from public.loan_payouts y join public.profiles f on f.id = y.paid_by where y.loan_id = l.id order by y.part_no limit 1), 'credit', case when l.status = 'Pending' then public.instant_limit(m.id) end, 'points', case when l.status = 'Pending' then (select r.points from public.credit_rows(null, m.id) r) end,
      'one_step', v_super and l.status = 'Pending' and l.branch_approved_at is null and public.second_person() is null,
      'people', case when l.status = 'Pending' then (select coalesce(jsonb_agg(jsonb_build_object('name', s.full_name, 'role', s.role) order by s.role <> 'branch_manager', s.full_name), '[]') from public.profiles s
        where s.id = any(case when l.branch_approved_at is null then public.credit_deciders(l.branch_id) when l.gm_approved_at is null then array[public.active_general_manager()] else public.loan_payers(l.branch_id) end)) end,
      'can', l.status = 'Pending' and case when l.branch_approved_at is null then v_super or public.decides_for_branch(l.branch_id) when l.gm_approved_at is null then public.is_general_manager() or public.super_stands_in() else public.may_pay_loan(l.branch_id) end) as j
    from public.loans l join public.members m on m.id = l.member_id left join public.branches b on b.id = l.branch_id left join public.profiles p on p.id = l.branch_approved_by left join public.profiles q on q.id = coalesce(l.gm_approved_by, l.approved_by)
    where l.product_type = 'Instant Credit' and l.from_app and (v_super or public.is_general_manager() or (l.branch_id = me.branch_id and (public.decides_for_branch(l.branch_id) or public.has_permission('finance.disburse_loan'))) or public.may_pay_loan(l.branch_id)) order by l.status = 'Pending' desc, l.created_at desc limit 200) x), '[]'::jsonb);
end; $function$;

CREATE OR REPLACE FUNCTION public.work_waiting()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid; v_steps jsonb;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  v_steps := jsonb_build_object(
    'loans_manager', case when public.is_general_manager() or public.super_stands_in() then (select count(*) from public.loans where status = 'Approved' and gm_approved_at is null) else 0 end,
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is not null and public.may_pay_loan(branch_id)),
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when branch_approved_at is null then public.super_stands_in() or public.decides_for_branch(branch_id)
      when gm_approved_at is null then public.is_general_manager() or public.super_stands_in() else public.may_pay_loan(branch_id) end));
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return case when public.is_general_manager() then v_steps else '{}'::jsonb end; end if;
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

CREATE OR REPLACE FUNCTION public.my_account()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.profiles%rowtype; m public.members%rowtype;
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'This sign-in is not active. Please contact your branch' using errcode = '42501'; end if;
  select * into me from public.profiles where id = auth.uid();
  if me.role <> 'customer' then return jsonb_build_object('role', 'staff'); end if;
  select * into m from public.members where user_id = me.id;
  if not found then return jsonb_build_object('role', 'customer', 'name', me.full_name, 'member', null); end if;
  return jsonb_build_object('role', 'customer', 'name', m.full_name,
    'member', jsonb_build_object('number', m.member_number, 'phone', m.phone, 'kyc', m.kyc_status, 'id_waiting', m.app_opened_at is not null, 'id_sent', m.app_opened_at is not null and coalesce(cardinality(public.member_missing(m)), 0) = 0, 'since', m.created_at, 'city', m.city, 'subcity', m.subcity,
      'nominee', m.nominee_name, 'nominee_relationship', case when m.kind = 'individual' then m.nominee_relationship else m.institution->>'contact_role' end, 'kind', m.kind, 'gender', m.gender, 'dob', m.date_of_birth, 'occupation', m.occupation, 'nominee_phone', m.nominee_phone, 'fan', m.fan is not null,
      'application', case when m.kyc_status in ('pending', 'kyc_waiting') then jsonb_build_object('shares', m.application->'purchased', 'monthly', m.application->'monthly') end, 'branch', (select name from public.branches where id = m.branch_id)),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category, 'balance', a.balance, 'reserved', a.reserved_fund,
        'rate', a.interest_rate, 'matures', a.matures_on, 'status', a.status) order by a.created_at) from public.accounts a where a.member_id = m.id), '[]'::jsonb),
    'saving', (select jsonb_build_object('monthly', s.monthly, 'behind', s.behind, 'months', s.months_behind) from public.saving_status(null, m.id) s where s.monthly > 0 or s.behind > 0),
    'shares', coalesce((select jsonb_agg(jsonb_build_object('count', s.shares_count, 'total', s.total_amount, 'status', s.status, 'at', s.created_at) order by s.created_at) from public.shares s where s.member_id = m.id), '[]'::jsonb),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'purpose', l.purpose, 'paid_out', l.disbursed_on,
        'next_due', case when l.status = 'Active' and l.disbursed_on is not null and l.outstanding_balance > 0 then (l.disbursed_on + make_interval(months => least(public.loan_months_due(l) + 1, l.term_months)))::date end, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 
        -- Of a loan paid out in parts, the app counts only the money the member already has.
        'principal', case when l.status in ('Active', 'Closed', 'Written off') then coalesce(l.paid_out, l.principal) else l.principal end, 'approved', l.principal, 'stage', case when l.status = 'Pending' and l.product_type = 'Instant Credit' then case when l.branch_approved_at is null then 'branch' when l.gm_approved_at is null then 'manager' else 'finance' end when l.status = 'Approved' then case when l.gm_approved_at is null then 'manager' else 'finance' end end, 'note', case when l.status = 'Rejected' then l.decision_note end, 'to_come', case when l.status = 'Active' then public.loan_to_come(l) else 0 end, 'rate', l.interest_rate,
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'overdue', case when l.status = 'Written off' then to_jsonb(l.outstanding_balance + l.interest_owed + l.penalty_owed) else public.loan_late(l)->'overdue' end,
        -- The member still owes a written-off loan, so the app shows it as an open, late loan.
        'status', case l.status when 'Written off' then 'Active' else l.status end, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'notices', coalesce((select jsonb_agg(n.j order by n.created_at desc) from (select x.created_at, jsonb_build_object('purpose', x.purpose, 'amount', x.amount, 'provider', x.provider, 'reference', x.reference,
        'status', x.status, 'reason', x.reason, 'at', x.created_at) j from public.payment_notices x where x.member_id = m.id order by x.created_at desc limit 20) n), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
end; $function$;

CREATE OR REPLACE FUNCTION public.loan_schedule(p_loan uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare l public.loans%rowtype; m numeric; v_pay numeric[] := '{}'; v_bal numeric[] := '{}'; v_on date[] := '{}'; v_k integer[] := '{}'; v_left numeric; v_i numeric; v_p numeric; v_isum numeric; v_psum numeric;
  v_rows jsonb := '[]'; v_from date; v_due date; v_prev date; x record;
begin
  select * into l from public.loans where id = p_loan;
  if not found or not (public.is_super_admin() or public.is_general_manager() or public.may_pay_loan(l.branch_id) or public.app_serves(l.member_id) or (public.has_permission('members.view_branch') and l.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'Loan not found' using errcode = '42501';
  end if;
  m := case when (select loan_interest from public.org_settings where id) then l.interest_rate / 1200 else 0 end;
  v_from := coalesce(l.disbursed_on, public.business_today());
  for x in select p.amount, p.month_no, case when p.part_no = 1 then v_from else p.paid_on end as paid_on from public.loan_payouts p where p.loan_id = l.id order by p.part_no loop
    v_bal := v_bal || x.amount; v_on := v_on || x.paid_on; v_k := v_k || x.month_no;
  end loop;
  -- Not paid out yet: the plan of the whole approved amount.
  if cardinality(v_bal) = 0 then v_bal := array[coalesce(l.paid_out, l.principal)]; v_on := array[v_from]; v_k := array[0]; end if;
  for j in 1..cardinality(v_bal) loop
    v_pay := v_pay || round(case when m = 0 then v_bal[j] / (l.term_months - v_k[j]) else v_bal[j] * m / (1 - power(1 + m, -(l.term_months - v_k[j]))) end, 2);
  end loop;
  for n in 1..l.term_months loop
    v_due := (v_from + make_interval(months => n))::date; v_prev := (v_from + make_interval(months => n - 1))::date; v_isum := 0; v_psum := 0; v_left := 0;
    for j in 1..cardinality(v_bal) loop
      continue when v_on[j] > v_due;
      v_i := round(case when v_on[j] <= v_prev or m = 0 then v_bal[j] * m else v_bal[j] * l.interest_rate / 100 * (v_due - v_on[j]) / 365 end, 2);
      v_p := case when n = l.term_months then v_bal[j] when n <= v_k[j] then 0 else least(greatest(v_pay[j] - v_i, 0), v_bal[j]) end;
      v_bal[j] := v_bal[j] - v_p; v_isum := v_isum + v_i; v_psum := v_psum + v_p; v_left := v_left + v_bal[j];
    end loop;
    v_rows := v_rows || jsonb_build_array(jsonb_build_array(n, v_due, v_psum, v_isum, v_psum + v_isum, v_left));
  end loop;
  return jsonb_build_object('rows', v_rows, 'payment', (select sum(p) from unnest(v_pay) p), 'rate', l.interest_rate, 'interest_on', m > 0, 'started', l.disbursed_on, 'status', l.status,
    'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'late', public.loan_late(l),
    'approved', l.principal, 'paid_out', coalesce(l.paid_out, 0), 'to_come', public.loan_to_come(l), 'payout_ended_on', l.payout_ended_on,
    'parts', coalesce((select jsonb_agg(jsonb_build_object('no', p.part_no, 'on', p.paid_on, 'amount', p.amount, 'ref', t.tx_ref, 'by', q.full_name) order by p.part_no)
      from public.loan_payouts p left join public.transactions t on t.id = p.tx_id left join public.profiles q on q.id = p.paid_by where p.loan_id = l.id), '[]'));
end; $function$;
