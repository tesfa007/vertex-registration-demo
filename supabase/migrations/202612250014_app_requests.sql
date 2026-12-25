-- The mobile app asks, the branch decides: payment notices, loan requests, and what the app needs before sign-in.

alter table public.org_settings add column if not exists payment_accounts jsonb not null default '[]';
alter table public.org_settings add column if not exists app_terms jsonb not null default '{}';
alter table public.loans add column if not exists from_app boolean not null default false;

create or replace function public.monthly_minimum()
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((select amount from public.saving_plans where member_id is null and starts_on <= public.business_today() order by starts_on desc limit 1), 0);
$$;

/* ---------- settings ---------- */
create or replace function public.save_payment_accounts(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare x jsonb; v jsonb := '[]';
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) > 20 then raise exception 'Check the list of payment accounts' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p) loop
    if coalesce(x->>'provider', '') not in ('TB', 'CBE', 'CB', 'AW', 'AM', 'BOA', 'HB', 'ZB') then raise exception 'Choose the bank or wallet' using errcode = '22023'; end if;
    if length(btrim(coalesce(x->>'name', ''))) not between 3 and 80 then raise exception 'Enter the name on the account' using errcode = '22023'; end if;
    if regexp_replace(coalesce(x->>'number', ''), '\s', '', 'g') !~ '^[0-9]{5,20}$' then raise exception 'The account number has 5 to 20 digits' using errcode = '22023'; end if;
    if exists (select 1 from jsonb_array_elements(v) y where y->>'provider' = x->>'provider') then raise exception 'Each bank or wallet can be listed once' using errcode = '22023'; end if;
    v := v || jsonb_build_object('provider', x->>'provider', 'name', btrim(x->>'name'), 'number', regexp_replace(x->>'number', '\s', '', 'g'));
  end loop;
  update public.org_settings set payment_accounts = v, updated_by = auth.uid(), updated_at = now() where id;
end; $$;

create or replace function public.save_app_terms(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if length(coalesce(p->>'rules', '')) > 20000 or length(coalesce(p->>'privacy', '')) > 20000 then raise exception 'Each text can have up to 20,000 characters' using errcode = '22023'; end if;
  update public.org_settings set app_terms = jsonb_strip_nulls(jsonb_build_object('rules', nullif(btrim(p->>'rules'), ''), 'privacy', nullif(btrim(p->>'privacy'), ''))),
    updated_by = auth.uid(), updated_at = now() where id;
end; $$;

-- Public facts only: the app shows them to people who are not members yet.
create or replace function public.app_settings()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('share_price', o.share_price, 'min_shares', o.min_shares, 'monthly', public.monthly_minimum(), 'payment_accounts', o.payment_accounts, 'terms', o.app_terms,
    'savings_rates', o.savings_rates, 'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'city', b.city) order by b.name) from public.branches b where b.is_active), '[]'::jsonb))
  from public.org_settings o where o.id;
$$;

/* ---------- payment notices ---------- */
create table if not exists public.payment_notices (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  purpose text not null check (purpose in ('savings', 'shares', 'loan', 'registration')),
  account_id uuid references public.accounts(id) on delete restrict,
  loan_id uuid references public.loans(id) on delete restrict,
  shares_count integer check (shares_count > 0),
  amount numeric(14,2) not null check (amount > 0),
  provider text not null,
  paid_to text not null,
  reference text not null check (length(reference) between 4 and 40),
  status text not null default 'waiting' check (status in ('waiting', 'accepted', 'refused')),
  reason text check (length(reason) <= 300),
  transaction_id uuid references public.transactions(id) on delete restrict,
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  created_at timestamptz not null default now(),
  check ((purpose = 'loan') = (loan_id is not null)), check ((purpose = 'shares') = (shares_count is not null))
);
-- One payment can be told once. A refused one can be sent again with the right details.
create unique index if not exists idx_payment_notices_ref on public.payment_notices(provider, reference) where status <> 'refused';
create index if not exists idx_payment_notices_branch on public.payment_notices(branch_id, created_at desc);
create index if not exists idx_payment_notices_member on public.payment_notices(member_id, created_at desc);
alter table public.payment_notices enable row level security;
revoke all on public.payment_notices from public, anon, authenticated;
grant select, insert, update, delete on public.payment_notices to service_role;
drop trigger if exists trg_audit on public.payment_notices;
create trigger trg_audit after insert or update on public.payment_notices for each row execute function public.write_audit_log('Payment notice');

create or replace function public.payment_channel(p_provider text)
returns text language sql immutable set search_path = public as $$
  select case p_provider when 'TB' then 'Telebirr SuperApp' when 'CBE' then 'CBE Birr' when 'AW' then 'AwashBirr' when 'AM' then 'Dashen Amole' else 'Bank Transfer' end;
$$;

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
    if l.id is null or l.status <> 'Active' then raise exception 'Choose one of your active loans' using errcode = '22023'; end if;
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

-- The officer checks the bank or wallet statement first. Accepting records the money the normal way, with every limit and second-person rule.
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
    if t->>'status' = 'Completed' and l.status = 'Active' and v_owed > 0 then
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

create or replace function public.payment_notice_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(null);
begin
  return coalesce((select jsonb_agg(q.j order by q.w desc, q.created_at desc) from (
    select n.status = 'waiting' as w, n.created_at, jsonb_build_object('id', n.id, 'member', m.full_name, 'number', m.member_number, 'branch', br.name, 'purpose', n.purpose, 'shares', n.shares_count,
      'account', a.account_number, 'loan', case when l.id is not null then coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) end, 'amount', n.amount, 'provider', n.provider, 'paid_to', n.paid_to,
      'reference', n.reference, 'status', n.status, 'reason', n.reason, 'by', p.full_name, 'decided_at', n.decided_at, 'at', n.created_at, 'tx_ref', t.tx_ref,
      'can', n.status = 'waiting' and (public.is_super_admin() or public.has_permission('finance.deposit'))) j
    from public.payment_notices n join public.members m on m.id = n.member_id join public.branches br on br.id = n.branch_id
    left join public.accounts a on a.id = n.account_id left join public.loans l on l.id = n.loan_id left join public.profiles p on p.id = n.decided_by left join public.transactions t on t.id = n.transaction_id
    where b is null or n.branch_id = b order by (n.status = 'waiting') desc, n.created_at desc limit 200) q), '[]'::jsonb);
end; $$;

/* ---------- a loan request from the app ---------- */
create or replace function public.customer_loan_request(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; a public.accounts%rowtype; i public.register_items%rowtype; v_amount numeric; v_months integer; v_why text := btrim(coalesce(p->>'purpose', '')); c jsonb; v_id uuid;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if not found or m.kyc_status is distinct from 'verified' then raise exception 'You can ask for a loan after your branch verified your membership' using errcode = '42501'; end if;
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

/* ---------- twelve months for the charts of the app ---------- */
create or replace function public.my_history()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_member uuid; v_now numeric;
begin
  perform public.require_customer();
  select id into v_member from public.members where user_id = auth.uid();
  if v_member is null then return '[]'::jsonb; end if;
  select coalesce(sum(balance), 0) into v_now from public.accounts where member_id = v_member;
  return (select jsonb_agg(jsonb_build_object('month', to_char(g, 'YYYY-MM'),
      'savings', v_now - coalesce((select sum(t.balance_after - t.balance_before) from public.transactions t where t.member_id = v_member and t.status = 'Completed' and t.created_at >= z.until), 0),
      'shares', coalesce((select sum(s.total_amount) from public.shares s where s.member_id = v_member and s.status = 'Verified' and s.created_at < z.until), 0),
      'in', coalesce((select sum(t.amount) from public.counted_transactions t where t.member_id = v_member and t.status = 'Completed' and t.tx_type = 'deposit' and t.created_at >= z.since and t.created_at < z.until), 0),
      'out', coalesce((select sum(t.amount) from public.counted_transactions t where t.member_id = v_member and t.status = 'Completed' and t.tx_type = 'withdrawal' and t.created_at >= z.since and t.created_at < z.until), 0)) order by g)
    from generate_series(date_trunc('month', public.business_today()::timestamp) - interval '11 months', date_trunc('month', public.business_today()::timestamp), interval '1 month') g
    cross join lateral (select g at time zone 'Africa/Addis_Ababa' as since, (g + interval '1 month') at time zone 'Africa/Addis_Ababa' as until) z);
end; $$;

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
    v_app := jsonb_build_object('purchased', v_shares, 'monthly', v_monthly, 'signname', btrim(p->>'signname'), 'app', true);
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
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'overdue', public.loan_late(l)->'overdue', 'status', l.status, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'notices', coalesce((select jsonb_agg(n.j order by n.created_at desc) from (select x.created_at, jsonb_build_object('purpose', x.purpose, 'amount', x.amount, 'provider', x.provider, 'reference', x.reference,
        'status', x.status, 'reason', x.reason, 'at', x.created_at) j from public.payment_notices x where x.member_id = m.id order by x.created_at desc limit 20) n), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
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
    'notices', (select count(*) from public.payment_notices where status = 'waiting' and (b is null or branch_id = b)),
    'loans_committee', (select count(*) from public.loans where status = 'Pending' and (b is null or branch_id = b)),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and (b is null or branch_id = b)));
end; $$;

revoke all on function public.monthly_minimum(), public.payment_channel(text) from public, anon, authenticated;
revoke all on function public.app_settings() from public;
grant execute on function public.app_settings() to anon, authenticated;
revoke all on function public.save_payment_accounts(jsonb), public.save_app_terms(jsonb), public.send_payment_notice(jsonb), public.decide_payment_notice(uuid, boolean, text), public.payment_notice_list(),
  public.customer_loan_request(jsonb), public.my_history() from public, anon;
grant execute on function public.save_payment_accounts(jsonb), public.save_app_terms(jsonb), public.send_payment_notice(jsonb), public.decide_payment_notice(uuid, boolean, text), public.payment_notice_list(),
  public.customer_loan_request(jsonb), public.my_history() to authenticated;
