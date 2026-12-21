-- Secure server-side operations for creating accounts and registering/approving shares.
-- Direct INSERT on accounts/shares stays blocked; clients call these functions.
create sequence if not exists public.account_number_seq start 1004510001;

create or replace function public.create_member_account(
  p_member_id uuid, p_category text, p_account_type text default 'Personal')
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare m record; v_branch uuid; v_no text; v_id uuid;
begin
  if not exists (select 1 from public.current_active_profile()) then
    raise exception 'Inactive or unauthorized user' using errcode = '42501';
  end if;
  select id, branch_id, kyc_status into m from public.members where id = p_member_id;
  if not found then raise exception 'Member not found'; end if;
  if not public.is_super_admin() then
    select branch_id into v_branch from public.current_active_profile();
    if not (public.has_permission('members.create_branch') or public.has_permission('members.create_all'))
       or v_branch is distinct from m.branch_id then
      raise exception 'Not allowed to open accounts for this member' using errcode = '42501';
    end if;
  end if;
  if m.kyc_status <> 'verified' then
    raise exception 'Member KYC must be verified before opening an account' using errcode = '22023';
  end if;
  if p_category not in ('Compulsory Saving','Voluntary Saving','Regular Saving','Kids Saving','Time Deposit') then
    raise exception 'Invalid account category' using errcode = '22023';
  end if;
  if coalesce(p_account_type,'Personal') not in ('Personal','Group','Company') then
    raise exception 'Invalid account type' using errcode = '22023';
  end if;
  v_no := nextval('public.account_number_seq')::text;
  insert into public.accounts(member_id, branch_id, account_number, category, account_type, status)
  values (m.id, m.branch_id, v_no, p_category, coalesce(p_account_type,'Personal'), 'Pending')
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'account_number', v_no, 'status', 'Pending');
end;
$$;

create or replace function public.register_shares(
  p_account_id uuid, p_category text, p_shares_count integer)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare a public.accounts%rowtype; v_branch uuid; v_id uuid;
begin
  if not exists (select 1 from public.current_active_profile()) then
    raise exception 'Inactive or unauthorized user' using errcode = '42501';
  end if;
  if p_shares_count is null or p_shares_count < 1 or p_shares_count > 100000 then
    raise exception 'Invalid number of shares' using errcode = '22023';
  end if;
  if p_category not in ('MEMBERS SHARE','REGULAR SHARE','MEMBERSHIP SHARE_NEW') then
    raise exception 'Invalid share category' using errcode = '22023';
  end if;
  select * into a from public.accounts where id = p_account_id;
  if not found then raise exception 'Account not found'; end if;
  if a.status <> 'Verified' then
    raise exception 'Account must be Verified (active) to buy shares' using errcode = '22023';
  end if;
  if not public.is_super_admin() then
    select branch_id into v_branch from public.current_active_profile();
    if not (public.has_permission('members.create_branch') or public.has_permission('members.create_all'))
       or v_branch is distinct from a.branch_id then
      raise exception 'Not allowed to register shares for this account' using errcode = '42501';
    end if;
  end if;
  insert into public.shares(member_id, account_id, branch_id, category, shares_count, status, registered_by)
  values (a.member_id, a.id, a.branch_id, p_category, p_shares_count, 'Pending', auth.uid())
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'Pending', 'total_amount', p_shares_count * 1000);
end;
$$;

-- Approve (debits the account through the ledger) or reject a pending share request.
create or replace function public.review_share(p_share_id uuid, p_decision text)
returns void
language plpgsql security definer set search_path = public
as $$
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
    if s.registered_by = auth.uid() then raise exception 'Maker cannot approve their own request' using errcode = '42501'; end if;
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
$$;

revoke execute on function public.create_member_account(uuid,text,text) from public, anon;
revoke execute on function public.register_shares(uuid,text,integer) from public, anon;
revoke execute on function public.review_share(uuid,text) from public, anon;
grant execute on function public.create_member_account(uuid,text,text) to authenticated;
grant execute on function public.register_shares(uuid,text,integer) to authenticated;
grant execute on function public.review_share(uuid,text) to authenticated;
