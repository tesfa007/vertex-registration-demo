-- First payment of a new member in the app: every bank and wallet of the design can be chosen, the payment is
-- saved for good together with the application, and the member reads the rules and the privacy policy before signing.
--
-- direct_pay: as long as a bank or wallet is not connected, the first payment runs inside the app and is saved
-- with a reference of the app. No outside service confirmed it, so the row is marked (direct) and the branch still
-- accepts it before it enters the books. TURN IT OFF in Admin, Transactions before real customers pay with the app.

alter table public.org_settings add column if not exists direct_pay boolean not null default true;
alter table public.payment_notices add column if not exists direct boolean not null default false;
-- One first payment per member that runs inside the app.
create unique index if not exists idx_payment_notices_direct on public.payment_notices(member_id) where direct and status <> 'refused';

create or replace function public.save_direct_pay(p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if p_on is null then raise exception 'Choose on or off' using errcode = '22023'; end if;
  update public.org_settings set direct_pay = p_on, updated_by = auth.uid(), updated_at = now() where id;
end; $$;
revoke all on function public.save_direct_pay(boolean) from public, anon;
grant execute on function public.save_direct_pay(boolean) to authenticated;

-- The application and its first payment in one step. A problem with the payment never loses the application.
create or replace function public.register_and_pay(p jsonb, p_pay jsonb default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb; v_why text;
begin
  r := public.register_as_member(p);
  if p_pay is null or jsonb_typeof(p_pay) <> 'object' then return r || jsonb_build_object('paid', false); end if;
  begin
    perform public.send_payment_notice(p_pay || jsonb_build_object('purpose', 'registration'));
  exception when others then
    v_why := case when sqlstate in ('22023', '42501') then sqlerrm else 'The payment could not be saved' end;
  end;
  return r || jsonb_build_object('paid', v_why is null, 'why', v_why);
end; $$;
revoke all on function public.register_and_pay(jsonb, jsonb) from public, anon;
grant execute on function public.register_and_pay(jsonb, jsonb) to authenticated;

-- Starting texts for the sections of the design. Only filled in where nothing was written yet; Vertex edits them
-- in Admin, Transactions. A line "1. Title" is shown as a heading.
update public.org_settings set app_terms = jsonb_build_object('rules', $t$1. Membership
Membership is open to people who are 18 or older and accept these rules. You apply with your own details and your ID. You become a member after a branch has checked your ID and accepted your application. Membership is personal, and you cannot give it to somebody else.

2. Shares and savings
Every member buys at least the smallest number of shares and saves every month. The share price, the smallest number of shares and the smallest monthly saving are shown in the app before you pay. Shares show your part in Vertex SACCO. They are not a savings account and are not paid out on request. Savings earn interest at the rate of the account you choose. Vertex can change the rates and tells members about it.

3. Loans
A member can ask for a loan after meeting the conditions of the loan policy. The amount depends on your savings, your payment history and the product. Vertex can ask for guarantors or other security. You pay the loan back on the agreed dates. A late payment can cost a penalty, and it can lower the amount you can borrow later.

4. Member duties
Give correct information and tell your branch when your phone number, address or nominee changes. Save every month and pay your loans on time. Keep your password and your PIN secret. Tell your branch at once if you lose your phone or see a payment that is not yours.

5. Closing an account
You can ask your branch to end your membership. Loans and other debts are paid first. Vertex then pays out your savings and handles your shares by its rules. If a member dies, the nominee contacts the branch.$t$, 'privacy', $t$1. Information we collect
We collect what you enter when you apply: your name, date of birth, gender, phone number, email, address, occupation, ID number and nominee. We also keep your shares, savings, loans and payments, your messages to the branch, and when and from which device you sign in.

2. How we use it
We use this information to check who you are, to open and run your accounts, to decide on loans, to send you messages about your accounts, and to protect you and Vertex against fraud.

3. Who we share it with
Staff of Vertex see the information they need for their work. We share information with banks and payment services when it is needed for your payment, and with authorities when the law asks for it. The companies that run our computer systems store it for us. We do not sell your information.

4. How long we keep it
We keep your information while you are a member. After that we keep the records for as long as the law and the accounts of Vertex need them.

5. Your choices
You can see your information in the app and ask your branch to correct it. You can turn messages in the app off in your profile. Some information is needed for membership, so we cannot remove it while you are a member. Ask your branch if you have a question about your information.$t$)
  || jsonb_strip_nulls(jsonb_build_object('rules', nullif(btrim(app_terms->>'rules'), ''), 'privacy', nullif(btrim(app_terms->>'privacy'), '')))
where id;

/* ---------- existing parts, extended ---------- */
create or replace function public.app_settings()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('share_price', o.share_price, 'min_shares', o.min_shares, 'monthly', public.monthly_minimum(), 'payment_accounts', o.payment_accounts, 'terms', o.app_terms,
    'direct_pay', o.direct_pay, 'max_deposit', (select max_amount from public.tx_rules where code = 'deposit'),
    'savings_rates', o.savings_rates, 'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'city', b.city) order by b.name) from public.branches b where b.is_active), '[]'::jsonb))
  from public.org_settings o where o.id;
$$;

create or replace function public.payment_channel(p_provider text)
returns text language sql immutable set search_path = public as $$
  select case p_provider when 'TB' then 'Telebirr SuperApp' when 'CBE' then 'CBE Birr' when 'AW' then 'AwashBirr' when 'AM' then 'Dashen Amole' when 'CH' then 'Chapa Gateway' else 'Bank Transfer' end;
$$;

create or replace function public.send_payment_notice(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; a public.accounts%rowtype; l public.loans%rowtype; r public.tx_rules%rowtype; o public.org_settings%rowtype;
  v_to jsonb; v_what text := p->>'purpose'; v_ref text := upper(regexp_replace(coalesce(p->>'reference', ''), '\s', '', 'g')); v_amount numeric; v_count integer; v_has integer; v_id uuid; v_direct boolean := false;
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
  -- The bank or wallet has no account of Vertex yet, so the first payment runs inside the app.
  if v_to is null and v_what = 'registration' and o.direct_pay and p->>'direct' = 'true' and p->>'provider' in ('TB', 'CBE', 'CB', 'AW', 'AM', 'CH', 'BOA', 'HB', 'ZB') then
    v_direct := true; v_to := jsonb_build_object('provider', p->>'provider', 'number', 'Vertex SACCO');
    if v_ref !~ '^VX-[A-Z0-9]{10}$' then raise exception 'The payment has no reference of the app' using errcode = '22023'; end if;
    if v_amount is distinct from (m.application->>'purchased')::numeric * o.share_price + (m.application->>'monthly')::numeric then raise exception 'The amount does not match your shares and monthly saving' using errcode = '22023'; end if;
    if exists (select 1 from public.payment_notices where member_id = m.id and purpose = 'registration' and status <> 'refused') then raise exception 'Your first payment is already saved' using errcode = '22023'; end if;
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
  perform public.notify_users(public.staff_who_can('finance.deposit', coalesce(a.branch_id, m.branch_id)), 'waiting_tx', 'Payment from the app to check',
    m.full_name || ', ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' (' || v_ref || ').', v_id);
  return jsonb_build_object('id', v_id, 'status', 'waiting');
end; $$;

create or replace function public.payment_notice_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(null);
begin
  return coalesce((select jsonb_agg(q.j order by q.w desc, q.created_at desc) from (
    select n.status = 'waiting' as w, n.created_at, jsonb_build_object('id', n.id, 'member', m.full_name, 'number', m.member_number, 'branch', br.name, 'purpose', n.purpose, 'shares', n.shares_count,
      'account', a.account_number, 'loan', case when l.id is not null then coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) end, 'amount', n.amount, 'provider', n.provider, 'paid_to', n.paid_to,
      'reference', n.reference, 'status', n.status, 'direct', n.direct, 'reason', n.reason, 'by', p.full_name, 'decided_at', n.decided_at, 'at', n.created_at, 'tx_ref', t.tx_ref,
      'can', n.status = 'waiting' and (public.is_super_admin() or public.has_permission('finance.deposit'))) j
    from public.payment_notices n join public.members m on m.id = n.member_id join public.branches br on br.id = n.branch_id
    left join public.accounts a on a.id = n.account_id left join public.loans l on l.id = n.loan_id left join public.profiles p on p.id = n.decided_by left join public.transactions t on t.id = n.transaction_id
    where b is null or n.branch_id = b order by (n.status = 'waiting') desc, n.created_at desc limit 200) q), '[]'::jsonb);
end; $$;

