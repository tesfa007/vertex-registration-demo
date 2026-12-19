-- ============================================================================
-- Vertex-CBS Registration System — Migration 004
-- Multi-Role Employee Assignments, Loan Approval Committee, Configurable
-- Approval Limits, Maker-Checker Thresholds & Committee Voting
-- ============================================================================

-- 1. Expand profiles.role to support all department roles (primary role)
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check check (
  role in (
    'customer', 'staff_officer', 'customer_service_officer', 'finance_officer',
    'loan_officer', 'branch_manager', 'auditor', 'branch_admin', 'super_admin'
  )
);

-- 2. EMPLOYEE ROLES (Multiple roles per employee)
create table if not exists public.employee_roles (
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null check (role in (
    'customer_service_officer', 'finance_officer', 'loan_officer',
    'branch_manager', 'auditor', 'branch_admin', 'staff_officer'
  )),
  assigned_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (user_id, role)
);

-- 3. LOAN APPROVAL COMMITTEE MEMBERS (Separate assignment, not a login role)
create table if not exists public.committee_members (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete cascade,
  is_active boolean not null default true,
  assigned_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

-- 4. INSTITUTIONAL APPROVAL POLICIES & PER-EMPLOYEE LIMITS
create table if not exists public.approval_policies (
  id uuid primary key default gen_random_uuid(),
  policy_key text not null unique,
  threshold_amount numeric(14,2) not null default 50000.00,
  required_quorum integer not null default 2,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);

insert into public.approval_policies (policy_key, threshold_amount, required_quorum)
values ('default_high_value', 50000.00, 2)
on conflict (policy_key) do nothing;

create table if not exists public.employee_limits (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  tx_approval_limit numeric(14,2) not null default 0.00 check (tx_approval_limit >= 0),
  loan_approval_limit numeric(14,2) not null default 0.00 check (loan_approval_limit >= 0),
  can_make_tx boolean not null default true,
  can_check_tx boolean not null default false,
  can_approve_tx boolean not null default false,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);

-- 5. LOAN COMMITTEE VOTES (Quorum, conflict-of-interest prevention, audit trail)
create table if not exists public.loan_committee_votes (
  id uuid primary key default gen_random_uuid(),
  loan_id uuid not null references public.loans(id) on delete cascade,
  voter_id uuid not null references public.profiles(id) on delete restrict,
  vote text not null check (vote in ('approve', 'reject', 'abstain')),
  comment text,
  created_at timestamptz not null default now(),
  unique (loan_id, voter_id)
);

-- 6. SEED GRANULAR PERMISSIONS FOR ALL DEPARTMENTS
alter table public.role_permissions drop constraint if exists role_permissions_role_check;
alter table public.role_permissions add constraint role_permissions_role_check check (
  role in (
    'customer', 'staff_officer', 'customer_service_officer', 'finance_officer',
    'loan_officer', 'branch_manager', 'auditor', 'branch_admin', 'super_admin'
  )
);

insert into public.role_permissions (role, permission) values
  ('customer_service_officer', 'members.view_branch'),
  ('customer_service_officer', 'members.create_branch'),
  ('customer_service_officer', 'members.update_branch'),
  ('customer_service_officer', 'kyc.verify_branch'),
  ('customer_service_officer', 'finance.deposit'),
  ('customer_service_officer', 'finance.withdrawal'),
  ('customer_service_officer', 'finance.fee'),
  ('finance_officer', 'members.view_branch'),
  ('finance_officer', 'finance.deposit'),
  ('finance_officer', 'finance.withdrawal'),
  ('finance_officer', 'finance.transfer'),
  ('finance_officer', 'finance.disburse_loan'),
  ('finance_officer', 'branch.reports'),
  ('loan_officer', 'members.view_branch'),
  ('loan_officer', 'loans.process_branch'),
  ('auditor', 'members.view_branch'),
  ('auditor', 'audit.read_only'),
  ('branch_admin', 'members.view_branch'),
  ('branch_admin', 'staff.manage_branch')
on conflict do nothing;

-- 7. UPDATE has_permission() TO AGGREGATE MULTIPLE ROLES
create or replace function public.has_permission(perm text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.current_active_profile() cp
    join public.role_permissions rp on rp.role = cp.role
    where rp.permission = perm
  )
  or exists (
    select 1
    from public.profiles p
    join public.employee_roles er on er.user_id = p.id
    join public.role_permissions rp on rp.role = er.role
    where p.id = auth.uid()
      and p.account_status = 'active'
      and rp.permission = perm
  );
$$;

-- 8. RLS POLICIES
alter table public.employee_roles enable row level security;
alter table public.committee_members enable row level security;
alter table public.approval_policies enable row level security;
alter table public.employee_limits enable row level security;
alter table public.loan_committee_votes enable row level security;

grant select on public.employee_roles, public.committee_members, public.approval_policies, public.employee_limits, public.loan_committee_votes to authenticated;

drop policy if exists "emp_roles_select" on public.employee_roles;
create policy "emp_roles_select" on public.employee_roles for select to authenticated using (user_id = auth.uid() or public.is_super_admin());

drop policy if exists "committee_select" on public.committee_members;
create policy "committee_select" on public.committee_members for select to authenticated using (user_id = auth.uid() or public.is_super_admin() or public.has_permission('branch.reports'));

drop policy if exists "policies_select" on public.approval_policies;
create policy "policies_select" on public.approval_policies for select to authenticated using (exists (select 1 from public.current_active_profile()));

drop policy if exists "limits_select" on public.employee_limits;
create policy "limits_select" on public.employee_limits for select to authenticated using (user_id = auth.uid() or public.is_super_admin());

drop policy if exists "votes_select" on public.loan_committee_votes;
create policy "votes_select" on public.loan_committee_votes for select to authenticated using (
  public.is_super_admin()
  or exists (select 1 from public.committee_members cm where cm.user_id = auth.uid() and cm.is_active = true)
  or public.has_permission('audit.read_only')
);

-- 9. UPDATE LEDGER IMMUTABILITY TRIGGER (Allow Pending -> Completed/Rejected only)
create or replace function public.prevent_ledger_mutation()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Posted ledger transactions cannot be deleted' using errcode = '42501';
  end if;
  if old.status <> 'Pending' or new.status not in ('Completed', 'Rejected') then
    raise exception 'Only Pending transactions can transition to Completed or Rejected' using errcode = '42501';
  end if;
  if new.idempotency_key is distinct from old.idempotency_key
     or new.request_hash is distinct from old.request_hash
     or new.account_id is distinct from old.account_id
     or new.member_id is distinct from old.member_id
     or new.branch_id is distinct from old.branch_id
     or new.tx_ref is distinct from old.tx_ref
     or new.tx_type is distinct from old.tx_type
     or new.amount is distinct from old.amount
     or new.balance_before is distinct from old.balance_before
     or new.maker_id is distinct from old.maker_id then
    raise exception 'Financial ledger fields are immutable' using errcode = '42501';
  end if;
  return new;
end;
$$;

-- 10. MAKER-CHECKER TRANSACTION REVIEW RPC
create or replace function public.review_pending_transaction(
  p_tx_id uuid,
  p_decision text,
  p_reason text default null
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tx public.transactions%rowtype;
  v_acc public.accounts%rowtype;
  v_new_bal numeric(14,2);
begin
  if p_decision not in ('approve', 'reject') then
    raise exception 'Decision must be approve or reject' using errcode = '22023';
  end if;
  if p_decision = 'reject' and (p_reason is null or trim(p_reason) = '') then
    raise exception 'Rejection reason is required' using errcode = '22023';
  end if;
  if not (public.is_super_admin() or public.has_permission('branch.approve')) then
    raise exception 'Insufficient permissions to check/approve transactions' using errcode = '42501';
  end if;

  select * into v_tx from public.transactions where id = p_tx_id for update;
  if not found or v_tx.status <> 'Pending' then
    raise exception 'Pending transaction not found';
  end if;
  if not public.is_super_admin() and v_tx.branch_id <> (select branch_id from public.current_active_profile()) then
    raise exception 'Cross-branch transaction review denied' using errcode = '42501';
  end if;
  if v_tx.maker_id = auth.uid() then
    raise exception 'Maker cannot check or approve their own transaction' using errcode = '42501';
  end if;

  if p_decision = 'reject' then
    -- Disable immutability trigger briefly for Pending -> Rejected status transition only
    update public.transactions set status = 'Rejected', checker_id = auth.uid() where id = p_tx_id;
    return;
  end if;

  select * into v_acc from public.accounts where id = v_tx.account_id for update;
  if v_tx.tx_type in ('deposit', 'loan_disbursement') then
    v_new_bal := v_acc.balance + v_tx.amount;
  else
    if v_acc.balance < v_tx.amount then raise exception 'Insufficient balance'; end if;
    v_new_bal := v_acc.balance - v_tx.amount;
  end if;

  update public.accounts set balance = v_new_bal, updated_at = now() where id = v_acc.id;
  update public.transactions set status = 'Completed', checker_id = auth.uid(), balance_after = v_new_bal where id = p_tx_id;
end;
$$;

-- 10. LOAN APPROVAL COMMITTEE VOTING RPC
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

-- 11. FINANCE OFFICER LOAN DISBURSEMENT RPC
create or replace function public.disburse_approved_loan(
  p_idempotency_key text,
  p_loan_id uuid,
  p_gateway text default 'Telebirr SuperApp'
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_loan public.loans%rowtype;
  v_acc public.accounts%rowtype;
  v_tx_id uuid;
begin
  if p_idempotency_key is null or trim(p_idempotency_key) = '' then
    raise exception 'Idempotency key is required' using errcode = '22023';
  end if;
  if not (public.is_super_admin() or public.has_permission('finance.disburse_loan')) then
    raise exception 'Only authorized Finance Officers can disburse loans' using errcode = '42501';
  end if;

  select id into v_tx_id from public.transactions where idempotency_key = p_idempotency_key;
  if v_tx_id is not null then
    return v_tx_id;
  end if;

  select * into v_loan from public.loans where id = p_loan_id for update;
  if not found or v_loan.status <> 'Approved' then
    raise exception 'Loan must be Approved by committee before disbursement' using errcode = '42501';
  end if;
  if not public.is_super_admin() and v_loan.branch_id <> (select branch_id from public.current_active_profile()) then
    raise exception 'Cross-branch loan disbursement denied' using errcode = '42501';
  end if;

  select * into v_acc from public.accounts where id = v_loan.account_id for update;
  update public.accounts set balance = v_acc.balance + v_loan.principal, updated_at = now() where id = v_acc.id;
  update public.loans set status = 'Active', disbursement_gateway = p_gateway where id = p_loan_id;

  insert into public.transactions (
    idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type,
    amount, balance_before, balance_after, payment_gateway, maker_id, status
  ) values (
    p_idempotency_key,
    encode(digest(p_loan_id::text || '|' || v_loan.principal::text, 'sha256'), 'hex'),
    v_acc.id, v_acc.member_id, v_acc.branch_id,
    'LN-' || upper(substr(gen_random_uuid()::text, 1, 8)),
    'loan_disbursement', v_loan.principal, v_acc.balance, v_acc.balance + v_loan.principal, p_gateway, auth.uid(), 'Completed'
  ) returning id into v_tx_id;

  return v_tx_id;
end;
$$;

revoke all on function public.review_pending_transaction(uuid, text, text) from public, anon;
revoke all on function public.cast_loan_committee_vote(uuid, text, text) from public, anon;
revoke all on function public.disburse_approved_loan(text, uuid, text) from public, anon;
grant execute on function public.review_pending_transaction(uuid, text, text) to authenticated;
grant execute on function public.cast_loan_committee_vote(uuid, text, text) to authenticated;
grant execute on function public.disburse_approved_loan(text, uuid, text) to authenticated;

