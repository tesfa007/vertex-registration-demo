-- Withdrawal requests: maker creates a Pending ledger row (no balance change); a different
-- user with branch.approve executes it via review_pending_transaction (maker-checker).
create or replace function public.request_withdrawal(
  p_idempotency_key text, p_account_id uuid, p_amount numeric, p_gateway text, p_gateway_ref text default null)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare a public.accounts%rowtype; v_branch uuid; v_hash text; v_id uuid; v_ref text; v_exist record;
begin
  if p_idempotency_key is null or btrim(p_idempotency_key) = '' or p_account_id is null
     or p_amount is null or p_amount <= 0 then
    raise exception 'Invalid withdrawal request' using errcode = '22023';
  end if;
  if not exists (select 1 from public.current_active_profile()) then
    raise exception 'Inactive or unauthorized user' using errcode = '42501';
  end if;
  v_hash := encode(digest(p_account_id::text || '|withdrawal|' || p_amount::text || '|' || coalesce(p_gateway,'') || '|' || coalesce(p_gateway_ref,''), 'sha256'), 'hex');
  select id, tx_ref, request_hash into v_exist from public.transactions where idempotency_key = p_idempotency_key;
  if found then
    if v_exist.request_hash <> v_hash then raise exception 'Idempotency key reused with different parameters' using errcode = '22023'; end if;
    return jsonb_build_object('id', v_exist.id, 'tx_ref', v_exist.tx_ref, 'status', 'Pending');
  end if;
  select * into a from public.accounts where id = p_account_id;
  if not found then raise exception 'Account not found'; end if;
  if a.status not in ('Verified','Credit Suspension') then
    raise exception 'Account status (%) does not allow withdrawals', a.status using errcode = '42501';
  end if;
  if not public.is_super_admin() then
    select branch_id into v_branch from public.current_active_profile();
    if not (public.has_permission('finance.withdrawal') and v_branch is not distinct from a.branch_id) then
      raise exception 'Unauthorized financial operation (finance.withdrawal)' using errcode = '42501';
    end if;
  end if;
  if a.balance < p_amount then raise exception 'Insufficient balance'; end if;
  v_ref := 'TXN-' || upper(substr(gen_random_uuid()::text, 1, 8));
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref,
    tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, status)
  values (p_idempotency_key, v_hash, a.id, a.member_id, a.branch_id, v_ref,
    'withdrawal', p_amount, a.balance, a.balance, p_gateway, p_gateway_ref, auth.uid(), 'Pending')
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'tx_ref', v_ref, 'status', 'Pending');
end;
$$;
revoke execute on function public.request_withdrawal(text,uuid,numeric,text,text) from public, anon;
grant execute on function public.request_withdrawal(text,uuid,numeric,text,text) to authenticated;

-- transfer_between_accounts already enforces ownership / finance.transfer + branch scope itself.
revoke execute on function public.transfer_between_accounts(text,uuid,uuid,numeric) from public, anon;
grant execute on function public.transfer_between_accounts(text,uuid,uuid,numeric) to authenticated;
