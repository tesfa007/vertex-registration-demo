-- Deposits, shares and loan payments of a member inside the app, the same way as the first payment.
--
-- As long as a bank or wallet has no account of Vertex in Admin, the payment runs inside the app and is saved with a
-- reference of the app. No outside service confirmed it, so the row is marked (direct), and staff still accept it
-- before it enters the books. org_settings.direct_pay is the switch for all of them: TURN IT OFF in Admin,
-- Transactions before real customers pay with the app.

-- Still one first payment per member. Other payments can be made again.
drop index if exists public.idx_payment_notices_direct;
create unique index if not exists idx_payment_notices_first on public.payment_notices(member_id) where direct and purpose = 'registration' and status <> 'refused';

/* ---------- existing part, extended ---------- */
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
  -- The bank or wallet has no account of Vertex yet, so the payment runs inside the app.
  if v_to is null and o.direct_pay and p->>'direct' = 'true' and p->>'provider' in ('TB', 'CBE', 'CB', 'AW', 'AM', 'CH', 'BOA', 'HB', 'ZB') then
    v_direct := true; v_to := jsonb_build_object('provider', p->>'provider', 'number', 'Vertex SACCO');
    if v_ref !~ '^VX-[A-Z0-9]{10}$' then raise exception 'The payment has no reference of the app' using errcode = '22023'; end if;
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
      raise exception 'This is more than you still have to pay for this loan. Payments that Vertex checks at the moment count too' using errcode = '22023';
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
  perform public.notify_users(public.staff_who_can('finance.deposit', coalesce(a.branch_id, m.branch_id)), 'waiting_tx', 'Payment from the app to check',
    m.full_name || ', ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' (' || v_ref || ').', v_id);
  return jsonb_build_object('id', v_id, 'status', 'waiting');
end; $$;

