-- 1. The registration fee of the app design: a setting, part of the first payment, booked as income.
-- 2. Basic ID check first: a member who joined in the app can pay in, save and buy shares. Credit, transfers and
--    withdrawals open after the member gave ID number, ID picture, photo and signature and the branch checked them.
-- 3. Instant credit is a request: the member sees the whole repayment plan first, the branch of the member approves,
--    then a Super Admin (another person). The money is paid out with the second approval.
alter table public.org_settings add column if not exists registration_fee numeric(12,2) not null default 200 check (registration_fee >= 0);
alter table public.loans add column if not exists request_key text, add column if not exists payout_note text, add column if not exists decision_note text,
  add column if not exists branch_approved_by uuid references public.profiles(id), add column if not exists branch_approved_at timestamptz;
create unique index if not exists loans_request_key on public.loans(request_key) where request_key is not null;

create or replace function public.save_registration_fee(p_fee numeric)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if p_fee is null or p_fee < 0 or p_fee > 1000000 then raise exception 'Enter the registration fee, 0 or more' using errcode = '22023'; end if;
  update public.org_settings set registration_fee = round(p_fee, 2), updated_by = auth.uid(), updated_at = now() where id;
end; $$;
revoke all on function public.save_registration_fee(numeric) from public, anon;
grant execute on function public.save_registration_fee(numeric) to authenticated;

/* ---------- registration fee ---------- */
create or replace function public.app_settings()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('share_price', o.share_price, 'min_shares', o.min_shares, 'monthly', public.monthly_minimum(), 'payment_accounts', o.payment_accounts, 'terms', o.app_terms,
    'direct_pay', o.direct_pay, 'auto', o.app_auto, 'instant', o.instant_credit, 'reg_fee', o.registration_fee,
    -- For the receipt of the first payment, before the person has a sign-in. The website shows the same contacts.
    'org', jsonb_build_object('name', o.name, 'short_name', o.short_name, 'city', o.city, 'address', nullif(concat_ws(', ', nullif(btrim(o.subtown), ''), nullif(btrim(o.kebele), '')), ''), 'phones', o.phones, 'email', o.email, 'tin', o.tin, 'color', o.primary_color), 'max_deposit', (select max_amount from public.tx_rules where code = 'deposit'),
    'savings_rates', o.savings_rates, 'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'city', b.city) order by b.name) from public.branches b where b.is_active), '[]'::jsonb))
  from public.org_settings o where o.id;
$$;

create or replace function public.register_as_member(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_phone text := public.sms_phone(p->>'phone'); v_nphone text := public.sms_phone(p->>'nominee_phone');
  v_name text := regexp_replace(btrim(coalesce(p->>'full_name', '')), '\s+', ' ', 'g');
  v_fan text := nullif(regexp_replace(coalesce(p->>'fan', ''), '[\s-]', '', 'g'), '');
  v_dob date; v_branch uuid; k text; m public.members%rowtype; v_app jsonb; v_shares integer; v_monthly numeric; v_least numeric;
begin
  perform public.require_customer();
  if exists (select 1 from public.members where user_id = auth.uid()) then
    raise exception 'You already have a membership or an application' using errcode = '22023';
  end if;
  foreach k in array array['full_name', 'occupation', 'city', 'subcity', 'woreda', 'nominee_name'] loop
    if length(coalesce(p->>k, '')) > 120 then raise exception 'One of the answers is too long' using errcode = '22023'; end if;
  end loop;
  if v_name !~ '\S+ \S+' then raise exception 'Enter your full name, with your father''s name' using errcode = '22023'; end if;
  if v_phone is null then raise exception 'Enter a valid Ethiopian mobile number' using errcode = '22023'; end if;
  if coalesce(p->>'gender', '') not in ('Male', 'Female') then raise exception 'Choose your gender' using errcode = '22023'; end if;
  begin v_dob := (p->>'date_of_birth')::date; v_branch := (p->>'branch_id')::uuid;
  exception when others then raise exception 'Check the date of birth and the branch' using errcode = '22023'; end;
  if v_dob is null or v_dob < date '1900-01-01' then raise exception 'Enter your date of birth' using errcode = '22023'; end if;
  if v_dob > public.business_today() - interval '18 years' then raise exception 'You must be 18 or older to apply in the app. Please visit a branch' using errcode = '22023'; end if;
  if v_fan is not null and v_fan !~ '^[0-9]{16}$' then raise exception 'The Fayda number (FAN) has 16 digits' using errcode = '22023'; end if;
  if btrim(coalesce(p->>'city', '')) = '' or btrim(coalesce(p->>'subcity', '')) = '' then raise exception 'Enter your city and sub-city' using errcode = '22023'; end if;
  if btrim(coalesce(p->>'nominee_name', '')) = '' or v_nphone is null then raise exception 'Enter the name and a valid mobile number of your nominee' using errcode = '22023'; end if;
  if coalesce(p->>'nominee_relationship', '') not in ('Spouse', 'Parent', 'Sibling', 'Child', 'Other') then raise exception 'Choose how your nominee is related to you' using errcode = '22023'; end if;
  if not exists (select 1 from public.branches where id = v_branch and is_active) then raise exception 'Choose a branch' using errcode = '22023'; end if;

  -- What the member wants to start with. Older pages of the app do not send it.
  if p ? 'shares' then
    if coalesce(p->>'shares', '') !~ '^[0-9]{1,6}$' or coalesce(p->>'monthly', '') !~ '^[0-9]{1,8}(\.[0-9]{1,2})?$' then raise exception 'Enter the number of shares and the monthly saving' using errcode = '22023'; end if;
    v_shares := (p->>'shares')::integer; v_monthly := (p->>'monthly')::numeric; v_least := public.monthly_minimum();
    if v_shares < (select min_shares from public.org_settings where id) then raise exception 'A new member buys at least % shares', (select min_shares from public.org_settings where id) using errcode = '22023'; end if;
    if v_monthly < v_least then raise exception 'The monthly saving is at least ETB %', v_least using errcode = '22023'; end if;
    if length(btrim(coalesce(p->>'signname', ''))) not between 3 and 120 then raise exception 'Sign with your full name' using errcode = '22023'; end if;
    v_app := jsonb_build_object('purchased', v_shares, 'monthly', v_monthly, 'signname', btrim(p->>'signname'), 'app', true, 'regfee', (select registration_fee from public.org_settings where id));
  end if;

  -- 'phone' and the ID text tell the officer that nothing was checked yet.
  insert into public.members(user_id, branch_id, channel, fan, id_type, full_name, gender, date_of_birth, occupation, phone, city, subcity, woreda,
    nominee_name, nominee_relationship, nominee_phone, kyc_status, application)
  values (auth.uid(), v_branch, 'phone', v_fan, 'Mobile app, not checked', v_name, p->>'gender', v_dob, nullif(btrim(p->>'occupation'), ''),
    '0' || right(v_phone, 9), btrim(p->>'city'), btrim(p->>'subcity'), nullif(btrim(p->>'woreda'), ''),
    btrim(p->>'nominee_name'), p->>'nominee_relationship', '0' || right(v_nphone, 9), 'pending', v_app)
  returning * into m;
  return jsonb_build_object('member_number', m.member_number);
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
    if v_what = 'registration' and v_amount is distinct from (m.application->>'purchased')::numeric * o.share_price + (m.application->>'monthly')::numeric + coalesce((m.application->>'regfee')::numeric, 0) then raise exception 'The amount does not match your shares, the registration fee and the monthly saving' using errcode = '22023'; end if;
    if v_what = 'registration' and exists (select 1 from public.payment_notices where member_id = m.id and purpose = 'registration' and status <> 'refused') then raise exception 'Your first payment is already saved' using errcode = '22023'; end if;
  end if;
  if v_to is null then raise exception 'Choose the bank or wallet you paid with' using errcode = '22023'; end if;
  if v_ref !~ '^[A-Z0-9/_-]{4,40}$' then raise exception 'Enter the reference number from your payment receipt' using errcode = '22023'; end if;
  if (select count(*) from public.payment_notices where member_id = m.id and status = 'waiting') >= 10 then raise exception 'Your branch is still checking 10 payments. Please wait for them first' using errcode = '22023'; end if;
  if exists (select 1 from public.payment_notices where provider = p->>'provider' and reference = v_ref and status <> 'refused') then raise exception 'This reference number was already sent' using errcode = '22023'; end if;

  -- Whoever pays in the app has an account from now on.
  if v_direct and v_what in ('savings', 'shares') then perform public.open_app_member(m.id); end if;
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

create or replace function public.finish_direct_payment(p_id uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare n public.payment_notices%rowtype; m public.members%rowtype; a public.accounts%rowtype; o public.org_settings%rowtype; v_tx uuid; v_ref text; v_gate text; v_amt text; v_loan text; v_acc uuid; v_shares integer; v_fee numeric := 0; v_bal numeric;
begin
  select * into n from public.payment_notices where id = p_id and direct and status = 'waiting' and (purpose in ('savings', 'shares', 'loan') or (select app_auto from public.org_settings where id)) for update;
  if not found then return null; end if;
  if n.purpose = 'registration' then
    -- The first payment opens the membership and the account. The shares are bought with it, the rest is the first saving.
    v_acc := public.open_app_member(n.member_id);
    if v_acc is null then return null; end if;
    update public.payment_notices set account_id = v_acc where id = n.id;
    n.account_id := v_acc;
  end if;
  select * into m from public.members where id = n.member_id; select * into o from public.org_settings where id;
  perform set_config('vertex.app_service', m.id::text, true);
  if m.kyc_status <> 'verified' or n.amount > o.deposit_approval_above then return null; end if;  -- staff decide
  select * into a from public.accounts where id = n.account_id for update;
  v_gate := public.payment_channel(n.provider); v_ref := 'TXN-' || upper(substr(gen_random_uuid()::text, 1, 8)); v_amt := to_char(n.amount, 'FM999,999,999,990.00');
  update public.accounts set balance = a.balance + n.amount, updated_at = now() where id = a.id;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, status, narration)
  values ('notice:' || n.id, encode(digest(a.id::text || '|deposit|' || n.amount::text || '|' || v_gate || '|' || n.reference, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, v_ref, 'deposit', n.amount, a.balance, a.balance + n.amount,
    v_gate, n.reference, null, 'Completed', case n.purpose when 'registration' then 'First payment in the app' else 'Paid in the app' end) returning id into v_tx;
  if n.purpose = 'loan' then
    perform public.post_loan_repayment('notice:' || n.id || ':loan', n.loan_id, n.amount, null);
    select coalesce(loan_number, 'LN-' || upper(left(id::text, 8))) into v_loan from public.loans where id = n.loan_id;
  elsif o.app_auto and n.purpose in ('shares', 'registration') then
    v_shares := case n.purpose when 'shares' then n.shares_count else (m.application->>'purchased')::integer end;
    if v_shares > 0 and v_shares * o.share_price <= n.amount then
      insert into public.shares(member_id, account_id, branch_id, category, shares_count, unit_price, status, registered_by)
      values (m.id, a.id, a.branch_id, case when exists (select 1 from public.shares where member_id = m.id and status = 'Verified') then 'REGULAR SHARE' else 'MEMBERS SHARE' end, v_shares, o.share_price, 'Verified', null);
      update public.accounts set balance = a.balance + n.amount - v_shares * o.share_price where id = a.id;
      insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
      values ('notice:' || n.id || ':shares', encode(digest(a.id::text || '|shares|' || n.id::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'TXN-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'share_purchase', v_shares * o.share_price,
        a.balance + n.amount, a.balance + n.amount - v_shares * o.share_price, 'Internal', null, 'Completed', v_shares || ' shares bought in the app');
    end if;
  elsif n.purpose = 'shares' then
    insert into public.shares(member_id, account_id, branch_id, category, shares_count, unit_price, status, registered_by)
    values (m.id, a.id, a.branch_id, case when exists (select 1 from public.shares where member_id = m.id and status = 'Verified') then 'REGULAR SHARE' else 'MEMBERS SHARE' end, n.shares_count, o.share_price, 'Pending', null);
  end if;
  -- The registration fee, once: from the first payment, or from the first saving of somebody who joined without paying.
  if o.app_auto and (n.purpose = 'registration' or (n.purpose = 'savings' and m.app_opened_at is not null and not exists (select 1 from public.payment_notices where member_id = m.id and purpose = 'registration' and status <> 'refused')))
     and not exists (select 1 from public.transactions where member_id = m.id and idempotency_key like 'notice:%:fee') then
    v_fee := coalesce((m.application->>'regfee')::numeric, 0);
    select balance into v_bal from public.accounts where id = a.id;
    if v_fee > 0 and v_bal >= v_fee then
      update public.accounts set balance = v_bal - v_fee where id = a.id;
      insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, status, narration)
      values ('notice:' || n.id || ':fee', encode(digest(a.id::text || '|fee|' || n.id::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'FEE-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'fee', v_fee, v_bal, v_bal - v_fee, 'Internal', n.reference, null, 'Completed', 'Registration fee');
    else v_fee := 0; end if;
  end if;
  update public.payment_notices set status = 'accepted', transaction_id = v_tx, decided_at = now() where id = n.id;

  -- notify_users leaves out the person who acts, and here that is the member, so the message is written directly.
  insert into public.notifications(user_id, kind, title, body, ref_id)
  select m.user_id, x.k, x.t, x.b, n.id from (select case n.purpose when 'loan' then 'loan' else 'money' end as k,
      case n.purpose when 'loan' then 'Loan payment received' when 'shares' then 'Payment for shares received' when 'registration' then 'Your account is open' else 'Deposit received' end as t,
      'ETB ' || v_amt || case n.purpose when 'loan' then ' for loan ' || v_loan || '. ' when 'shares' then ' for ' || n.shares_count || case when o.app_auto then ' shares. The shares are yours. ' else ' shares. Vertex approves the shares next. ' end when 'registration' then ' received: ' || coalesce(v_shares, 0) || ' shares, ' || case when v_fee > 0 then 'the registration fee of ETB ' || to_char(v_fee, 'FM999,999,990.00') || ' ' else '' end || 'and your first saving in account ****' || right(a.account_number, 4) || '. ' else ' to account ****' || right(a.account_number, 4) || '. ' || case when v_fee > 0 then 'The registration fee of ETB ' || to_char(v_fee, 'FM999,999,990.00') || ' was taken from it. ' else '' end end || 'Ref ' || v_ref || '.' as b) x
  where m.user_id is not null and not exists (select 1 from public.notification_settings s where s.user_id = m.user_id and x.k = any(coalesce(s.muted, '{}')));
  perform public.notify_users(public.staff_who_can('finance.deposit', a.branch_id) || case when n.purpose = 'loan' then public.staff_who_can('loans.process_branch', a.branch_id) else '{}' end, 'waiting_tx', 'Payment from the app received',
    m.full_name || ', ETB ' || v_amt || case n.purpose when 'loan' then ' for loan ' || v_loan when 'shares' then ' for ' || n.shares_count || ' shares' when 'registration' then ' as first payment, the account is open. The ID check is still to do' else ' to savings' end || ' (' || v_ref || '). Booked without a bank.', n.id);
  perform set_config('vertex.app_service', '', true);
  return v_ref;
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
  elsif n.purpose = 'registration' then v_next := 'The money is in the savings account. Now register the shares of the member' || case when coalesce((m.application->>'regfee')::numeric, 0) > 0 then ' and take the registration fee of ETB ' || to_char((m.application->>'regfee')::numeric, 'FM999,999,990.00') else '' end;
  end if;
  update public.payment_notices set status = 'accepted', account_id = a.id, transaction_id = (t->>'id')::uuid, decided_by = auth.uid(), decided_at = now() where id = n.id;
  return jsonb_build_object('status', 'accepted', 'tx_ref', t->'tx_ref', 'tx_status', t->'status', 'next', v_next);
end; $$;

/* ---------- the ID check comes before money goes out ---------- */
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

  -- Joined in the app and not checked yet: paying in, saving and buying shares work, money out and loans wait.
  if (new.tx_type in ('withdrawal', 'loan_disbursement') or (new.tx_type = 'transfer' and not v_in)) and exists (select 1 from public.members where id = new.member_id and app_opened_at is not null) then
    raise exception 'The ID check is not finished yet, so money cannot go out' using errcode = '42501';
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

  -- Members send money with send_to_member. For everything else, owning the account is not enough.
  if new.tx_type = 'transfer' and not v_in and auth.uid() is not null and not public.app_serves(new.member_id) and not public.is_super_admin()
     and not (public.has_permission('finance.transfer')
       and a.branch_id is not distinct from (select branch_id from public.current_active_profile())) then
    raise exception 'Transfers are made by authorized staff only' using errcode = '42501';
  end if;
  return new;
end; $$;

create or replace function public.customer_loan_request(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; a public.accounts%rowtype; i public.register_items%rowtype; v_amount numeric; v_months integer; v_why text := btrim(coalesce(p->>'purpose', '')); c jsonb; v_id uuid;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if not found or m.kyc_status is distinct from 'verified' then raise exception 'You can ask for a loan after your branch verified your membership' using errcode = '42501'; end if;
  if m.app_opened_at is not null then raise exception 'Finish your ID check first. Then you can ask for a loan' using errcode = '42501'; end if;
  select * into a from public.accounts where member_id = m.id and status = 'Verified' and category <> 'Time Deposit' order by created_at limit 1;
  if not found then raise exception 'You need an open savings account to ask for a loan. Please contact your branch' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' or (p->>'amount')::numeric <= 0 then raise exception 'Enter the amount of the loan' using errcode = '22023'; end if;
  if coalesce(p->>'months', '') !~ '^[0-9]{1,3}$' or (p->>'months')::integer not between 1 and 360 then raise exception 'Enter the number of months' using errcode = '22023'; end if;
  v_amount := (p->>'amount')::numeric; v_months := (p->>'months')::integer;
  if length(v_why) not between 5 and 300 then raise exception 'Write what the loan is for' using errcode = '22023'; end if;
  select * into i from public.register_items where kind = 'loan_product' and status = 'Active' and name = btrim(p->>'product') and data->>'staff_only' is distinct from 'Yes' order by code limit 1;
  if not found then raise exception 'This loan product is not offered in the app' using errcode = '22023'; end if;
  if (select count(*) from public.loans where member_id = m.id and status = 'Pending') >= 3 then raise exception 'Three of your loan requests are still waiting for a decision' using errcode = '22023'; end if;
  c := public.loan_policy_check(m.id, i.name, v_amount, v_months, (i.data->>'rate')::numeric, null);
  if jsonb_array_length(c->'notes') > 0 and (select loan_policy_strict from public.org_settings where id) then
    raise exception 'This loan cannot be asked for in the app. %. Please visit your branch', (select string_agg(x, '. ') from jsonb_array_elements_text(c->'notes') x) using errcode = '22023';
  end if;
  -- requested_by stays empty: no member of staff entered it, so the whole committee can vote.
  insert into public.loans(member_id, account_id, branch_id, product_type, principal, interest_rate, term_months, outstanding_balance, status, purpose, policy_notes, requested_by, from_app)
  values (m.id, a.id, a.branch_id, c->>'product', v_amount, (c->>'rate')::numeric, v_months, v_amount, 'Pending', v_why, c->'notes', null, true) returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'Pending', 'rate', c->'rate', 'notes', c->'notes');
end; $$;

-- What the member still has to give for the ID check.
create or replace function public.my_id_check()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype;
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'This sign-in is not active. Please contact your branch' using errcode = '42501'; end if;
  select * into m from public.members where user_id = auth.uid();
  if not found or m.kind <> 'individual' then return null; end if;
  return jsonb_build_object('id', m.id, 'done', m.kyc_status = 'verified' and m.app_opened_at is null, 'refused', m.kyc_status = 'rejected', 'missing', to_jsonb(public.member_missing(m)),
    'id_type', m.id_type, 'fayda', nullif(btrim(coalesce(m.fan, m.fin)), '') is not null, 'number', '****' || right(coalesce(nullif(btrim(m.fan), ''), nullif(btrim(m.fin), ''), nullif(btrim(m.id_number), '')), 4),
    'branch', (select name from public.branches where id = m.branch_id));
end; $$;

create or replace function public.save_my_id(p_type text, p_number text)
returns void language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v text := btrim(coalesce(p_number, ''));
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if not found or m.kind <> 'individual' then raise exception 'Please contact your branch' using errcode = '42501'; end if;
  if m.kyc_status = 'verified' and m.app_opened_at is null then raise exception 'Your ID is already checked. Your branch can change it' using errcode = '22023'; end if;
  if m.kyc_status = 'rejected' then raise exception 'Your ID check was not accepted. Please contact your branch' using errcode = '42501'; end if;
  if coalesce(p_type, '') not in ('Fayda NID', 'Kebele ID', 'Passport', 'Driver’s licence') then raise exception 'Choose the kind of ID' using errcode = '22023'; end if;
  if p_type = 'Fayda NID' then v := regexp_replace(v, '[\s-]', '', 'g'); end if;
  if p_type = 'Fayda NID' and v !~ '^[0-9]{16}$' then raise exception 'The Fayda number (FAN) has 16 digits' using errcode = '22023'; end if;
  if length(v) not between 3 and 40 then raise exception 'Enter the number of your ID' using errcode = '22023'; end if;
  perform set_config('vertex.app_service', m.id::text, true);
  if p_type = 'Fayda NID' then update public.members set id_type = p_type, fan = v, id_number = null where id = m.id;
  else update public.members set id_type = p_type, id_number = v, fan = null, fin = null where id = m.id; end if;
  perform set_config('vertex.app_service', '', true);
end; $$;

-- Everything is there: the branch hears that it can check now.
create or replace function public.send_my_id()
returns void language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_missing text[];
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid();
  if not found then raise exception 'Please contact your branch' using errcode = '42501'; end if;
  if m.kyc_status = 'verified' and m.app_opened_at is null then return; end if;
  v_missing := public.member_missing(m);
  if cardinality(v_missing) > 0 then raise exception 'Still missing: %', array_to_string(v_missing, ', ') using errcode = '22023'; end if;
  if exists (select 1 from public.notifications where ref_id = m.id and title = 'ID check to do' and created_at > now() - interval '1 hour') then return; end if;
  perform public.notify_users(public.staff_who_can('kyc.verify_branch', m.branch_id), 'waiting_member', 'ID check to do', m.full_name || ' (' || coalesce(m.member_number, '') || ') sent ID, photo and signature in the app.', m.id);
end; $$;
revoke all on function public.my_id_check(), public.save_my_id(text, text), public.send_my_id() from public, anon;
grant execute on function public.my_id_check(), public.save_my_id(text, text), public.send_my_id() to authenticated;

/* ---------- instant credit: the limit needs the ID check ---------- */
create or replace function public.instant_step(p_member uuid, p_points integer, p_reason text, p_owed numeric)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.org_settings%rowtype; c jsonb; v_reason text; v_good integer; v_late integer; v_base integer; v_step integer; v_n integer; v_lift integer; v_most numeric; v_ceiling integer; v_need numeric; v_top numeric; v_cap numeric; v_next jsonb;
begin
  select * into o from public.org_settings where id;
  c := o.instant_credit;
  if not o.app_auto or not (c->>'on')::boolean then return null; end if;
  v_reason := case when p_reason in ('account', 'id', 'late') then p_reason when exists (select 1 from public.loans where member_id = p_member and status = 'Written off') then 'late' end;
  if v_reason is distinct from 'account' and v_reason is distinct from 'id' and exists (select 1 from public.members where id = p_member and app_opened_at is not null) then v_reason := 'check'; end if;
  select count(*) filter (where not paid_late and paid_off_on - disbursed_on >= (c->>'days')::integer), count(*) filter (where paid_late),
      coalesce(max(principal) filter (where not paid_late and paid_off_on - disbursed_on >= (c->>'days')::integer), 0)
    into v_good, v_late, v_most from public.loans where member_id = p_member and status = 'Closed';
  v_n := jsonb_array_length(c->'steps');
  select count(*) into v_base from jsonb_array_elements(c->'steps') s where (s->>0)::numeric <= coalesce(p_points, 0);
  v_lift := least((c->>'rise')::integer, v_good - v_late);
  select greatest((c->>'start')::integer, count(*) + 1) into v_ceiling from jsonb_array_elements(c->'steps') s where (s->>1)::numeric <= 2 * v_most;
  v_step := greatest(1, least(v_n, v_base + v_lift, v_ceiling));
  v_cap := coalesce((o.credit_rules->>'max_limit')::numeric, 'Infinity');
  v_top := least(v_cap, (c->'steps'->(v_step - 1)->>1)::numeric);
  -- What the member can do to come higher: repay on time, or raise the score when the lift is used up.
  if v_step < v_n and (c->'steps'->v_step->>1)::numeric <= v_cap then
    -- The smallest loan that opens the next step, when the ceiling is reached.
    if v_step = v_ceiling then v_need := ceil(v_top / 200) * 100; end if;
    v_next := jsonb_build_object('limit', (c->'steps'->v_step->>1)::numeric, 'by', case when v_base + v_lift > v_step or v_lift < (c->>'rise')::integer then 'repay' else 'score' end, 'amount', v_need, 'points', case when v_base < v_n then (c->'steps'->v_base->>0)::integer end);
  end if;
  return jsonb_build_object('limit', case when v_reason is null then greatest(0, floor((v_top - coalesce(p_owed, 0)) / 100) * 100) else 0 end, 'reason', v_reason, 'rate', (c->>'rate')::numeric,
    'smallest', (c->>'smallest')::numeric, 'step', v_step, 'steps', v_n, 'top', v_top, 'next', v_next, 'waiting', exists (select 1 from public.loans where member_id = p_member and status = 'Pending' and product_type = 'Instant Credit'), 'interest_on', o.loan_interest, 'on_time', v_good, 'late', v_late);
end; $$;

/* ---------- the repayment plan, before and after the credit ---------- */
create or replace function public.instant_plan(p_amount numeric, p_months integer)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.org_settings%rowtype; r numeric; m numeric; v_pay numeric; v_left numeric := round(p_amount, 2); v_i numeric; v_p numeric; v_sum numeric := 0; v_rows jsonb := '[]'; v_from date := public.business_today();
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'This sign-in is not active. Please contact your branch' using errcode = '42501'; end if;
  if p_amount is null or p_amount < 1 or p_amount > 999999999 or p_months is null or p_months not in (1, 3, 6, 12) then raise exception 'Choose the amount and 1, 3, 6 or 12 months' using errcode = '22023'; end if;
  select * into o from public.org_settings where id;
  r := (o.instant_credit->>'rate')::numeric; m := case when o.loan_interest then r / 1200 else 0 end;
  v_pay := round(case when m = 0 then v_left / p_months else v_left * m / (1 - power(1 + m, -p_months)) end, 2);
  for n in 1..p_months loop
    v_i := round(v_left * m, 2); v_p := case when n = p_months then v_left else least(greatest(v_pay - v_i, 0), v_left) end;
    v_left := v_left - v_p; v_sum := v_sum + v_i;
    v_rows := v_rows || jsonb_build_array(jsonb_build_array(n, (v_from + make_interval(months => n))::date, v_p, v_i, v_p + v_i, v_left));
  end loop;
  return jsonb_build_object('rows', v_rows, 'payment', v_pay, 'interest', v_sum, 'total', round(p_amount, 2) + v_sum, 'rate', case when m = 0 then 0 else r end, 'penalty', (o.loan_late->>'penalty')::numeric);
end; $$;
revoke all on function public.instant_plan(numeric, integer) from public, anon;
grant execute on function public.instant_plan(numeric, integer) to authenticated;

-- The member sees the plan of the own loan. my_loan_plan checks the owner and leaves out the names of the staff.
create or replace function public.loan_schedule(p_loan uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype; m numeric; v_pay numeric[] := '{}'; v_bal numeric[] := '{}'; v_on date[] := '{}'; v_k integer[] := '{}'; v_left numeric; v_i numeric; v_p numeric; v_isum numeric; v_psum numeric;
  v_rows jsonb := '[]'; v_from date; v_due date; v_prev date; x record;
begin
  select * into l from public.loans where id = p_loan;
  if not found or not (public.is_super_admin() or public.app_serves(l.member_id) or (public.has_permission('members.view_branch') and l.branch_id = (select branch_id from public.current_active_profile()))) then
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
end; $$;

create or replace function public.my_loan_plan(p_loan uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; v jsonb;
begin
  perform public.require_customer();
  select x.* into l from public.loans x join public.members m on m.id = x.member_id where x.id = p_loan and m.user_id = auth.uid();
  if not found then raise exception 'Loan not found' using errcode = '42501'; end if;
  perform set_config('vertex.app_service', l.member_id::text, true);
  v := public.loan_schedule(p_loan);
  perform set_config('vertex.app_service', '', true);
  return (v - 'parts') || jsonb_build_object('penalty', (select (loan_late->>'penalty')::numeric from public.org_settings where id));
end; $$;
revoke all on function public.my_loan_plan(uuid) from public, anon;
grant execute on function public.my_loan_plan(uuid) to authenticated;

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
        'principal', case when l.status in ('Active', 'Closed', 'Written off') then coalesce(l.paid_out, l.principal) else l.principal end, 'approved', l.principal, 'stage', case when l.status = 'Pending' and l.product_type = 'Instant Credit' then case when l.branch_approved_at is null then 'branch' else 'office' end end, 'note', case when l.status = 'Rejected' then l.decision_note end, 'to_come', case when l.status = 'Active' then public.loan_to_come(l) else 0 end, 'rate', l.interest_rate,
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'overdue', case when l.status = 'Written off' then to_jsonb(l.outstanding_balance + l.interest_owed + l.penalty_owed) else public.loan_late(l)->'overdue' end,
        -- The member still owes a written-off loan, so the app shows it as an open, late loan.
        'status', case l.status when 'Written off' then 'Active' else l.status end, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'notices', coalesce((select jsonb_agg(n.j order by n.created_at desc) from (select x.created_at, jsonb_build_object('purpose', x.purpose, 'amount', x.amount, 'provider', x.provider, 'reference', x.reference,
        'status', x.status, 'reason', x.reason, 'at', x.created_at) j from public.payment_notices x where x.member_id = m.id order by x.created_at desc limit 20) n), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
end; $$;

/* ---------- the request ---------- */
-- The name stays, because older pages of the app still call it. It no longer pays anything out.
create or replace function public.take_instant_credit(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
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
  perform public.tell_member(m.user_id, 'loan', 'Credit request sent', 'ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' (' || v_no || '). Your branch looks at it first, then Head Office. You get a message about every step.', l.id);
  perform public.notify_users(public.credit_deciders(m.branch_id), 'waiting_loan', 'Instant credit to approve', m.full_name || ', ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' for ' || v_months || case when v_months = 1 then ' month' else ' months' end || ' (' || v_no || '). The branch approves first.', l.id);
  return jsonb_build_object('id', l.id, 'status', 'Pending', 'amount', v_amount, 'loan', v_no);
end; $$;

/* ---------- the two approvals ---------- */
-- Who may give the approval of the branch: its loan officers and its manager.
create or replace function public.credit_deciders(p_branch uuid)
returns uuid[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(id), '{}') from public.profiles where account_status = 'active' and role <> 'customer'
    and (branch_id = p_branch and (role = 'branch_manager' or public.staff_base_permission(id, 'loans.process_branch')));
$$;
create or replace function public.decides_for_branch(p_branch uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.current_active_profile() p where p.role <> 'customer' and p.branch_id = p_branch and (p.role = 'branch_manager' or public.has_permission('loans.process_branch')));
$$;
revoke all on function public.credit_deciders(uuid), public.decides_for_branch(uuid) from public, anon, authenticated;

create or replace function public.decide_instant_credit(p_loan uuid, p_yes boolean, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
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
  if m.user_id = auth.uid() or exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id = m.id) then raise exception 'This is your own request, so another person must decide' using errcode = '42501'; end if;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); v_amt := to_char(l.principal, 'FM999,999,999,990.00');

  if not p_yes then
    if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.loans set status = 'Rejected', decision_note = v_note where id = l.id;
    perform public.tell_member(m.user_id, 'loan', 'Credit request not approved', 'ETB ' || v_amt || ' (' || v_no || '). ' || v_note, l.id);
    return jsonb_build_object('status', 'Rejected');
  end if;

  if not v_branch and l.branch_approved_by = auth.uid() then raise exception 'You gave the approval of the branch, so another Super Admin must give the second one' using errcode = '42501'; end if;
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
end; $$;

-- The list for the staff: open requests and the last decided ones, with everything needed for a decision.
create or replace function public.instant_requests()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_super boolean := public.is_super_admin(); me record;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' or not (v_super or public.decides_for_branch(me.branch_id)) then raise exception 'The loan officers and the manager of the branch and the Super Admins see these requests' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(x.j order by x.open desc, x.created_at desc) from (
    select l.created_at, l.status = 'Pending' as open, jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member_id', m.id, 'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'branch', b.name,
      'amount', l.principal, 'months', l.term_months, 'rate', l.interest_rate, 'at', l.created_at, 'to', l.payout_note, 'status', l.status, 'note', l.decision_note,
      'stage', case when l.status = 'Pending' then case when l.branch_approved_at is null then 'branch' else 'office' end end, 'id_ok', m.kyc_status = 'verified' and m.app_opened_at is null,
      'branch_by', p.full_name, 'branch_at', l.branch_approved_at, 'office_by', q.full_name, 'credit', case when l.status = 'Pending' then public.instant_limit(m.id) end, 'points', case when l.status = 'Pending' then (select r.points from public.credit_rows(null, m.id) r) end,
      'can', l.status = 'Pending' and case when l.branch_approved_at is null then true else v_super and l.branch_approved_by is distinct from auth.uid() end) as j
    from public.loans l join public.members m on m.id = l.member_id left join public.branches b on b.id = l.branch_id left join public.profiles p on p.id = l.branch_approved_by left join public.profiles q on q.id = l.approved_by
    where l.product_type = 'Instant Credit' and l.from_app and (v_super or l.branch_id = me.branch_id) order by l.status = 'Pending' desc, l.created_at desc limit 200) x), '[]'::jsonb);
end; $$;
revoke all on function public.decide_instant_credit(uuid, boolean, text), public.instant_requests() from public, anon;
grant execute on function public.decide_instant_credit(uuid, boolean, text), public.instant_requests() to authenticated;

/* ---------- the committee does not vote on instant credit, and it is counted on its own ---------- */
create or replace function public.cast_loan_committee_vote(
  p_loan_id uuid,
  p_vote text,
  p_comment text default null
) returns text
language plpgsql
security definer
set search_path = public
as $$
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
    'members', (select count(*) from public.members where (kyc_status in ('pending', 'kyc_waiting') or (kyc_status = 'verified' and app_opened_at is not null)) and (b is null or branch_id = b)),
    'accounts', (select count(*) from public.accounts where status in ('New', 'Pending') and (b is null or branch_id = b)),
    'shares', (select count(*) from public.shares where status = 'Pending' and (b is null or branch_id = b))
      + (select count(*) from public.share_requests where status = 'Pending' and pay_from <= public.business_today() and (b is null or branch_id = b)),
    'notices', (select count(*) from public.payment_notices where status = 'waiting' and (b is null or branch_id = b)),
    'transfers', (select count(*) from public.transfer_files where status = 'Pending' and (b is null or branch_id = b)),
    'loans_committee', (select count(*) from public.loans where status = 'Pending' and not (from_app and product_type = 'Instant Credit') and (b is null or branch_id = b)),
    -- A branch waits for its own step, Head Office for the second one.
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when public.is_super_admin() then branch_approved_at is not null else branch_approved_at is null and public.decides_for_branch(branch_id) end),
    'write_offs', (select count(*) from public.loan_write_offs where status = 'Pending' and (b is null or branch_id = b)),
    -- Not a task of today, so it is shown but does not light the menu.
    'loans_parts', (select count(*) from public.loans l where l.status = 'Active' and public.loan_to_come(l) > 0 and (b is null or l.branch_id = b)),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and (b is null or branch_id = b)));
end; $$;

/* ---------- messages: instant credit has its own, so the usual ones about loan requests stay away ---------- */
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
    if new.from_app and new.product_type = 'Instant Credit' then return null; end if;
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
end; $$;
