-- Money safety: rules checked when money really moves, whichever function or screen moves it.

-- 1. Every entry, when it is made and again when it is approved.
create or replace function public.enforce_money_safety()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  a record; v_kyc text;
  v_in boolean := new.tx_type in ('deposit', 'loan_disbursement') or (new.tx_type = 'transfer' and new.balance_after > new.balance_before);
begin
  -- Refusing a waiting entry must always work. Debts can be collected from a restricted account.
  if new.status = 'Rejected' or new.tx_type = 'loan_repayment' then return new; end if;

  select status, balance, reserved_fund, branch_id into a from public.accounts where id = new.account_id;
  select kyc_status into v_kyc from public.members where id = new.member_id;

  if v_kyc is distinct from 'verified' then
    raise exception 'The ID check of this member is not approved (%), so money cannot move', coalesce(v_kyc, 'none') using errcode = '42501';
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

  -- The app has no transfer yet, so owning the account is not enough: staff permission is needed.
  if new.tx_type = 'transfer' and not v_in and auth.uid() is not null and not public.is_super_admin()
     and not (public.has_permission('finance.transfer')
       and a.branch_id is not distinct from (select branch_id from public.current_active_profile())) then
    raise exception 'Transfers are made by authorized staff only' using errcode = '42501';
  end if;
  return new;
end; $$;
revoke all on function public.enforce_money_safety() from public, anon, authenticated;

drop trigger if exists trg_money_safety on public.transactions;
create trigger trg_money_safety before insert or update of status on public.transactions
  for each row execute function public.enforce_money_safety();

-- 2. A closed account cannot be reopened, so it must be empty and free of loans first.
create or replace function public.enforce_account_closing()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.balance <> 0 then
    raise exception 'This account still holds ETB %. Pay it out or transfer it before closing', new.balance using errcode = '22023';
  end if;
  if exists (select 1 from public.loans where account_id = new.id and status in ('Approved', 'Active')) then
    raise exception 'This account has an open loan, so it cannot be closed' using errcode = '22023';
  end if;
  return new;
end; $$;
revoke all on function public.enforce_account_closing() from public, anon, authenticated;

drop trigger if exists trg_account_closing on public.accounts;
create trigger trg_account_closing before update of status on public.accounts
  for each row when (new.status = 'Closed' and old.status is distinct from 'Closed') execute function public.enforce_account_closing();
