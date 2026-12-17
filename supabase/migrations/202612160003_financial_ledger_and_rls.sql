-- ============================================================================
-- Vertex-CBS Registration System — Migration 003
-- Financial Modules: accounts, shares, transactions (immutable ledger), loans
-- Server-side RLS & atomic RPC operations (no client-authoritative balances)
-- ============================================================================
-- 0. EXPLICIT FINANCIAL PERMISSIONS (Separated from members.update_branch)
insert into public.role_permissions (role, permission)
values ('staff_officer', 'finance.deposit'),
  ('staff_officer', 'finance.withdrawal'),
  ('branch_manager', 'finance.deposit'),
  ('branch_manager', 'finance.withdrawal'),
  ('branch_manager', 'finance.fee'),
  ('branch_manager', 'finance.transfer'),
  ('super_admin', 'finance.deposit'),
  ('super_admin', 'finance.withdrawal'),
  ('super_admin', 'finance.fee'),
  ('super_admin', 'finance.transfer') on conflict do nothing;
-- 1. ACCOUNTS
create table if not exists public.accounts (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  account_number text not null unique,
  category text not null check (
    category in (
      'Compulsory Saving',
      'Voluntary Saving',
      'Regular Saving',
      'Kids Saving',
      'Time Deposit'
    )
  ),
  account_type text not null default 'Personal' check (account_type in ('Personal', 'Group', 'Company')),
  balance numeric(14, 2) not null default 0.00 check (balance >= 0),
  reserved_fund numeric(14, 2) not null default 0.00 check (reserved_fund >= 0),
  interest_rate numeric(5, 2) not null default 8.50,
  status text not null default 'Pending' check (
    status in (
      'New',
      'Pending',
      'Verified',
      'Suspended',
      'Credit Suspension',
      'Debit Suspension',
      'Under Suspension',
      'Inactive',
      'Dormant',
      'Closed'
    )
  ),
  approved_by uuid references public.profiles(id) on delete
  set null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);
create index if not exists idx_accounts_member_id on public.accounts(member_id);
create index if not exists idx_accounts_branch_id on public.accounts(branch_id);
create index if not exists idx_accounts_status on public.accounts(status);
-- 2. SHARES & DIVIDENDS
create table if not exists public.shares (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members(id) on delete restrict,
  account_id uuid not null references public.accounts(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  category text not null default 'MEMBERS SHARE',
  shares_count integer not null check (shares_count > 0),
  unit_price numeric(12, 2) not null default 1000.00,
  total_amount numeric(14, 2) generated always as (shares_count * unit_price) stored,
  dividend_earned numeric(14, 2) not null default 0.00,
  status text not null default 'Pending' check (
    status in (
      'Pending',
      'Verified',
      'Upgrade',
      'Downgrade',
      'NewDividend',
      'DivHistory',
      'Rejected'
    )
  ),
  registered_by uuid references public.profiles(id) on delete
  set null,
    created_at timestamptz not null default now()
);
create index if not exists idx_shares_member_id on public.shares(member_id);
create index if not exists idx_shares_branch_id on public.shares(branch_id);
-- 3. TRANSACTIONS (Immutable Financial Ledger with Idempotency)
create table if not exists public.transactions (
  id uuid primary key default gen_random_uuid(),
  idempotency_key text not null unique,
  request_hash text not null,
  account_id uuid not null references public.accounts(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  tx_ref text not null unique,
  tx_type text not null check (
    tx_type in (
      'deposit',
      'withdrawal',
      'transfer',
      'share_purchase',
      'fee',
      'loan_disbursement',
      'loan_repayment'
    )
  ),
  amount numeric(14, 2) not null check (amount > 0),
  balance_before numeric(14, 2) not null,
  balance_after numeric(14, 2) not null,
  payment_gateway text check (
    payment_gateway in (
      'Telebirr SuperApp',
      'CBE Birr',
      'AwashBirr',
      'Dashen Amole',
      'Chapa Gateway',
      'Cash',
      'Internal'
    )
  ),
  gateway_ref text,
  maker_id uuid references public.profiles(id) on delete
  set null,
    checker_id uuid references public.profiles(id) on delete
  set null,
    status text not null default 'Completed' check (status in ('Pending', 'Completed', 'Rejected')),
    created_at timestamptz not null default now()
);
create index if not exists idx_transactions_account_id on public.transactions(account_id);
create index if not exists idx_transactions_member_id on public.transactions(member_id);
create index if not exists idx_transactions_created_at on public.transactions(created_at desc);
-- 4. LOANS
create table if not exists public.loans (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members(id) on delete restrict,
  account_id uuid not null references public.accounts(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  product_type text not null default 'Instant Credit',
  principal numeric(14, 2) not null check (principal > 0),
  interest_rate numeric(5, 2) not null default 9.50,
  term_months integer not null check (term_months > 0),
  outstanding_balance numeric(14, 2) not null check (outstanding_balance >= 0),
  disbursement_gateway text,
  status text not null default 'Pending' check (
    status in (
      'Pending',
      'Approved',
      'Active',
      'Closed',
      'Rejected'
    )
  ),
  approved_by uuid references public.profiles(id) on delete
  set null,
    created_at timestamptz not null default now()
);
create index if not exists idx_loans_member_id on public.loans(member_id);
create index if not exists idx_loans_branch_id on public.loans(branch_id);
-- ============================================================================
-- ROW LEVEL SECURITY (Financial Tables)
-- ============================================================================
alter table public.accounts enable row level security;
alter table public.shares enable row level security;
alter table public.transactions enable row level security;
alter table public.loans enable row level security;
grant select on public.accounts,
  public.shares,
  public.transactions,
  public.loans to authenticated;
-- Customers read own; Staff/Manager read branch; Super Admin reads all
drop policy if exists "accounts_select_scoped" on public.accounts;
create policy "accounts_select_scoped" on public.accounts for
select to authenticated using (
    public.is_super_admin()
    or exists (
      select 1
      from public.members m
      where m.id = member_id
        and m.user_id = auth.uid()
        and exists (
          select 1
          from public.current_active_profile()
        )
    )
    or (
      public.has_permission('members.view_branch')
      and branch_id = (
        select branch_id
        from public.current_active_profile()
      )
    )
  );
drop policy if exists "shares_select_scoped" on public.shares;
create policy "shares_select_scoped" on public.shares for
select to authenticated using (
    public.is_super_admin()
    or exists (
      select 1
      from public.members m
      where m.id = member_id
        and m.user_id = auth.uid()
        and exists (
          select 1
          from public.current_active_profile()
        )
    )
    or (
      public.has_permission('members.view_branch')
      and branch_id = (
        select branch_id
        from public.current_active_profile()
      )
    )
  );
drop policy if exists "transactions_select_scoped" on public.transactions;
create policy "transactions_select_scoped" on public.transactions for
select to authenticated using (
    public.is_super_admin()
    or exists (
      select 1
      from public.members m
      where m.id = member_id
        and m.user_id = auth.uid()
        and exists (
          select 1
          from public.current_active_profile()
        )
    )
    or (
      public.has_permission('members.view_branch')
      and branch_id = (
        select branch_id
        from public.current_active_profile()
      )
    )
  );
drop policy if exists "loans_select_scoped" on public.loans;
create policy "loans_select_scoped" on public.loans for
select to authenticated using (
    public.is_super_admin()
    or exists (
      select 1
      from public.members m
      where m.id = member_id
        and m.user_id = auth.uid()
        and exists (
          select 1
          from public.current_active_profile()
        )
    )
    or (
      public.has_permission('members.view_branch')
      and branch_id = (
        select branch_id
        from public.current_active_profile()
      )
    )
  );
-- Posted-ledger immutability: block UPDATE and DELETE on transactions
create or replace function public.prevent_ledger_mutation() returns trigger language plpgsql security definer
set search_path = public as $$ begin raise exception 'Posted ledger transactions are immutable and cannot be modified or deleted' using errcode = '42501';
end;
$$;
drop trigger if exists trg_prevent_ledger_mutation on public.transactions;
create trigger trg_prevent_ledger_mutation before
update
  or delete on public.transactions for each row execute function public.prevent_ledger_mutation();
-- ============================================================================
-- ATOMIC SERVER-SIDE FINANCIAL RPCs (Prevent client balance tampering)
-- ============================================================================
create or replace function public.post_financial_transaction(
    p_idempotency_key text,
    p_account_id uuid,
    p_tx_type text,
    p_amount numeric,
    p_gateway text,
    p_gateway_ref text
  ) returns uuid language plpgsql security definer
set search_path = public as $$
declare v_acc public.accounts %rowtype;
v_mem_branch uuid;
v_new_bal numeric(14, 2);
v_tx_id uuid;
v_req_hash text;
v_existing_hash text;
v_perm text;
begin if p_idempotency_key is null
or trim(p_idempotency_key) = ''
or p_account_id is null
or p_amount is null
or p_amount <= 0 then raise exception 'Invalid or null transaction parameters' using errcode = '22023';
end if;
if not exists (
  select 1
  from public.current_active_profile()
) then raise exception 'Inactive or unauthorized user' using errcode = '42501';
end if;
if p_tx_type not in ('deposit', 'withdrawal', 'fee') then raise exception 'Transaction type (%) requires a dedicated operation',
p_tx_type using errcode = '22023';
end if;
v_req_hash := encode(
  digest(
    p_account_id::text || '|' || p_tx_type || '|' || p_amount::text || '|' || coalesce(p_gateway, '') || '|' || coalesce(p_gateway_ref, ''),
    'sha256'
  ),
  'hex'
);
select id,
  request_hash into v_tx_id,
  v_existing_hash
from public.transactions
where idempotency_key = p_idempotency_key;
if v_tx_id is not null then if v_existing_hash <> v_req_hash then raise exception 'Idempotency key reused with different parameters' using errcode = '22023';
end if;
return v_tx_id;
end if;
select * into v_acc
from public.accounts
where id = p_account_id for
update;
if not found then raise exception 'Account not found';
end if;
select branch_id into v_mem_branch
from public.members
where id = v_acc.member_id;
if v_mem_branch is distinct
from v_acc.branch_id then raise exception 'Account/member/branch relationship mismatch' using errcode = '22023';
end if;
-- Enforce account status restrictions
if v_acc.status in (
  'Closed',
  'Dormant',
  'Inactive',
  'Pending',
  'New',
  'Suspended',
  'Under Suspension'
) then raise exception 'Account status (%) does not allow transactions',
v_acc.status using errcode = '42501';
end if;
if v_acc.status = 'Credit Suspension'
and p_tx_type in ('deposit', 'loan_disbursement') then raise exception 'Account is under Credit Suspension' using errcode = '42501';
end if;
if v_acc.status = 'Debit Suspension'
and p_tx_type in (
  'withdrawal',
  'transfer',
  'share_purchase',
  'fee',
  'loan_repayment'
) then raise exception 'Account is under Debit Suspension' using errcode = '42501';
end if;
-- Enforce explicit branch-scoped staff financial permission (customers cannot directly post ledger entries)
v_perm := 'finance.' || p_tx_type;
if not public.is_super_admin() then if not (
  public.has_permission(v_perm)
  and v_acc.branch_id = (
    select branch_id
    from public.current_active_profile()
  )
) then raise exception 'Unauthorized financial operation (%)',
v_perm using errcode = '42501';
end if;
end if;
if p_tx_type in ('deposit', 'loan_disbursement') then v_new_bal := v_acc.balance + p_amount;
else if v_acc.balance < p_amount then raise exception 'Insufficient balance';
end if;
v_new_bal := v_acc.balance - p_amount;
end if;
update public.accounts
set balance = v_new_bal,
  updated_at = now()
where id = v_acc.id;
insert into public.transactions (
    idempotency_key,
    request_hash,
    account_id,
    member_id,
    branch_id,
    tx_ref,
    tx_type,
    amount,
    balance_before,
    balance_after,
    payment_gateway,
    gateway_ref,
    maker_id,
    status
  )
values (
    p_idempotency_key,
    v_req_hash,
    v_acc.id,
    v_acc.member_id,
    v_acc.branch_id,
    'TXN-' || upper(substr(gen_random_uuid()::text, 1, 8)),
    p_tx_type,
    p_amount,
    v_acc.balance,
    v_new_bal,
    p_gateway,
    p_gateway_ref,
    auth.uid(),
    'Completed'
  )
returning id into v_tx_id;
return v_tx_id;
end;
$$;
revoke all on function public.post_financial_transaction(text, uuid, text, numeric, text, text)
from public,
  anon;
grant execute on function public.post_financial_transaction(text, uuid, text, numeric, text, text) to authenticated;
-- Account Status Management (Maker-Checker & Branch-Scoped)
create or replace function public.manage_account_status(p_account_id uuid, p_new_status text) returns void language plpgsql security definer
set search_path = public as $$
declare v_acc public.accounts %rowtype;
begin if not (
  public.is_super_admin()
  or public.has_permission('branch.approve')
) then raise exception 'Insufficient permissions to change account status' using errcode = '42501';
end if;
select * into v_acc
from public.accounts
where id = p_account_id for
update;
if not found then raise exception 'Account not found';
end if;
if not public.is_super_admin()
and v_acc.branch_id <> (
  select branch_id
  from public.current_active_profile()
) then raise exception 'Cross-branch account modification denied' using errcode = '42501';
end if;
if v_acc.status = 'Closed'
and p_new_status <> 'Closed' then raise exception 'Closed accounts cannot be reopened' using errcode = '22023';
end if;
update public.accounts
set status = p_new_status,
  approved_by = case
    when p_new_status = 'Verified' then auth.uid()
    else approved_by
  end,
  updated_at = now()
where id = p_account_id;
end;
$$;
revoke all on function public.manage_account_status(uuid, text)
from public,
  anon;
grant execute on function public.manage_account_status(uuid, text) to authenticated;
-- Atomic Transfer Between Two Accounts (Deadlock-safe UUID ordering)
create or replace function public.transfer_between_accounts(
    p_idempotency_key text,
    p_from_account_id uuid,
    p_to_account_id uuid,
    p_amount numeric
  ) returns uuid language plpgsql security definer
set search_path = public as $$
declare v_from public.accounts %rowtype;
v_to public.accounts %rowtype;
v_from_mem_branch uuid;
v_to_mem_branch uuid;
v_tx_id uuid;
v_req_hash text;
v_existing_hash text;
begin if p_idempotency_key is null
or trim(p_idempotency_key) = ''
or p_from_account_id is null
or p_to_account_id is null
or p_amount is null
or p_amount <= 0 then raise exception 'Invalid or null transfer parameters' using errcode = '22023';
end if;
if not exists (
  select 1
  from public.current_active_profile()
) then raise exception 'Inactive or unauthorized user' using errcode = '42501';
end if;
if p_from_account_id = p_to_account_id then raise exception 'Source and destination accounts must differ' using errcode = '22023';
end if;
v_req_hash := encode(
  digest(
    p_from_account_id::text || '|' || p_to_account_id::text || '|' || p_amount::text,
    'sha256'
  ),
  'hex'
);
select id,
  request_hash into v_tx_id,
  v_existing_hash
from public.transactions
where idempotency_key = p_idempotency_key || ':dr';
if v_tx_id is not null then if v_existing_hash <> v_req_hash
or not exists (
  select 1
  from public.transactions
  where idempotency_key = p_idempotency_key || ':cr'
    and request_hash = v_req_hash
) then raise exception 'Idempotency key reused with different or incomplete transfer parameters' using errcode = '22023';
end if;
return v_tx_id;
end if;
-- Lock in consistent order to prevent deadlocks
if p_from_account_id < p_to_account_id then
select * into v_from
from public.accounts
where id = p_from_account_id for
update;
select * into v_to
from public.accounts
where id = p_to_account_id for
update;
else
select * into v_to
from public.accounts
where id = p_to_account_id for
update;
select * into v_from
from public.accounts
where id = p_from_account_id for
update;
end if;
if v_from.id is null
or v_to.id is null then raise exception 'Account not found';
end if;
select branch_id into v_from_mem_branch
from public.members
where id = v_from.member_id;
select branch_id into v_to_mem_branch
from public.members
where id = v_to.member_id;
if v_from_mem_branch is distinct
from v_from.branch_id
  or v_to_mem_branch is distinct
from v_to.branch_id then raise exception 'Account/member/branch relationship mismatch' using errcode = '22023';
end if;
-- Source ownership or explicit branch-scoped finance.transfer permission
if not public.is_super_admin() then if not (
  exists (
    select 1
    from public.members m
    where m.id = v_from.member_id
      and m.user_id = auth.uid()
  )
  or (
    public.has_permission('finance.transfer')
    and v_from.branch_id = (
      select branch_id
      from public.current_active_profile()
    )
  )
) then raise exception 'Unauthorized source account transfer' using errcode = '42501';
end if;
end if;
-- Validate source and destination account statuses
if v_from.status not in ('Verified', 'Credit Suspension') then raise exception 'Source account status (%) cannot send transfers',
v_from.status using errcode = '42501';
end if;
if v_to.status not in ('Verified', 'Debit Suspension') then raise exception 'Destination account status (%) cannot receive transfers',
v_to.status using errcode = '42501';
end if;
if v_from.balance < p_amount then raise exception 'Insufficient balance';
end if;
update public.accounts
set balance = v_from.balance - p_amount,
  updated_at = now()
where id = v_from.id;
update public.accounts
set balance = v_to.balance + p_amount,
  updated_at = now()
where id = v_to.id;
-- Record both sides of the transfer in the immutable ledger
insert into public.transactions (
    idempotency_key,
    request_hash,
    account_id,
    member_id,
    branch_id,
    tx_ref,
    tx_type,
    amount,
    balance_before,
    balance_after,
    payment_gateway,
    maker_id,
    status
  )
values (
    p_idempotency_key || ':dr',
    encode(
      digest(
        p_from_account_id::text || '|' || p_to_account_id::text || '|' || p_amount::text,
        'sha256'
      ),
      'hex'
    ),
    v_from.id,
    v_from.member_id,
    v_from.branch_id,
    'TRF-DR-' || upper(substr(gen_random_uuid()::text, 1, 8)),
    'transfer',
    p_amount,
    v_from.balance,
    v_from.balance - p_amount,
    'Internal',
    auth.uid(),
    'Completed'
  )
returning id into v_tx_id;
insert into public.transactions (
    idempotency_key,
    request_hash,
    account_id,
    member_id,
    branch_id,
    tx_ref,
    tx_type,
    amount,
    balance_before,
    balance_after,
    payment_gateway,
    maker_id,
    status
  )
values (
    p_idempotency_key || ':cr',
    encode(
      digest(
        p_from_account_id::text || '|' || p_to_account_id::text || '|' || p_amount::text,
        'sha256'
      ),
      'hex'
    ),
    v_to.id,
    v_to.member_id,
    v_to.branch_id,
    'TRF-CR-' || upper(substr(gen_random_uuid()::text, 1, 8)),
    'transfer',
    p_amount,
    v_to.balance,
    v_to.balance + p_amount,
    'Internal',
    auth.uid(),
    'Completed'
  );
return v_tx_id;
end;
$$;
revoke all on function public.transfer_between_accounts(text, uuid, uuid, numeric)
from public,
  anon,
  authenticated;