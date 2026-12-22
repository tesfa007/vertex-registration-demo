-- Loan origination and repayment (committee vote + disbursement functions already exist).
create or replace function public.create_loan_application(
  p_account_id uuid, p_product_type text, p_principal numeric, p_term_months integer,
  p_interest_rate numeric default 9.5)
returns jsonb
language plpgsql security definer set search_path = public, extensions
as $$
declare a public.accounts%rowtype; v_branch uuid; v_id uuid;
begin
  if not exists (select 1 from public.current_active_profile()) then
    raise exception 'Inactive or unauthorized user' using errcode = '42501';
  end if;
  if p_principal is null or p_principal <= 0 or p_principal > 100000000 then
    raise exception 'Invalid loan amount' using errcode = '22023';
  end if;
  if p_term_months is null or p_term_months < 1 or p_term_months > 360 then
    raise exception 'Invalid loan term' using errcode = '22023';
  end if;
  if p_interest_rate is null or p_interest_rate < 0 or p_interest_rate > 100 then
    raise exception 'Invalid interest rate' using errcode = '22023';
  end if;
  if p_product_type is null or btrim(p_product_type) = '' then
    raise exception 'Loan product is required' using errcode = '22023';
  end if;
  select * into a from public.accounts where id = p_account_id;
  if not found then raise exception 'Account not found'; end if;
  if a.status <> 'Verified' then
    raise exception 'Loans can only be linked to a Verified account' using errcode = '22023';
  end if;
  if not public.is_super_admin() then
    select branch_id into v_branch from public.current_active_profile();
    if not (public.has_permission('loans.process_branch') and v_branch is not distinct from a.branch_id) then
      raise exception 'Not allowed to originate loans for this account' using errcode = '42501';
    end if;
  end if;
  insert into public.loans(member_id, account_id, branch_id, product_type, principal, interest_rate, term_months, outstanding_balance, status)
  values (a.member_id, a.id, a.branch_id, btrim(p_product_type), p_principal, p_interest_rate, p_term_months, p_principal, 'Pending')
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'Pending');
end;
$$;

create or replace function public.repay_loan(p_idempotency_key text, p_loan_id uuid, p_amount numeric)
returns uuid
language plpgsql security definer set search_path = public, extensions
as $$
declare l public.loans%rowtype; a public.accounts%rowtype; v_branch uuid; v_tx uuid; v_new numeric(14,2); v_key text;
begin
  if p_idempotency_key is null or btrim(p_idempotency_key) = '' or p_amount is null or p_amount <= 0 then
    raise exception 'Invalid repayment request' using errcode = '22023';
  end if;
  if not exists (select 1 from public.current_active_profile()) then
    raise exception 'Inactive or unauthorized user' using errcode = '42501';
  end if;
  select id into v_tx from public.transactions where idempotency_key = p_idempotency_key;
  if v_tx is not null then return v_tx; end if;
  select * into l from public.loans where id = p_loan_id for update;
  if not found or l.status <> 'Active' then raise exception 'Only Active loans can be repaid' using errcode = '22023'; end if;
  if not public.is_super_admin() then
    select branch_id into v_branch from public.current_active_profile();
    if not ((public.has_permission('loans.process_branch') or public.has_permission('finance.deposit'))
            and v_branch is not distinct from l.branch_id) then
      raise exception 'Not allowed to record repayments for this loan' using errcode = '42501';
    end if;
  end if;
  if p_amount > l.outstanding_balance then raise exception 'Amount exceeds outstanding balance (%)', l.outstanding_balance using errcode = '22023'; end if;
  select * into a from public.accounts where id = l.account_id for update;
  if a.balance < p_amount then raise exception 'Insufficient balance in the loan account'; end if;
  v_new := a.balance - p_amount;
  update public.accounts set balance = v_new, updated_at = now() where id = a.id;
  update public.loans set outstanding_balance = l.outstanding_balance - p_amount,
         status = case when l.outstanding_balance - p_amount = 0 then 'Closed' else 'Active' end
   where id = l.id;
  v_key := p_idempotency_key;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref,
    tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
  values (v_key, encode(digest(p_loan_id::text || '|' || p_amount::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
    'LNR-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'loan_repayment', p_amount, a.balance, v_new, 'Internal', auth.uid(), 'Completed')
  returning id into v_tx;
  return v_tx;
end;
$$;

revoke execute on function public.create_loan_application(uuid,text,numeric,integer,numeric) from public, anon;
revoke execute on function public.repay_loan(text,uuid,numeric) from public, anon;
grant execute on function public.create_loan_application(uuid,text,numeric,integer,numeric) to authenticated;
grant execute on function public.repay_loan(text,uuid,numeric) to authenticated;
