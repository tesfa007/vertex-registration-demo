-- ============================================================================
-- Vertex-CBS Registration System — Migration 001 (Revised)
-- Core Tables: branches, profiles, role_permissions, members, kyc_documents
-- ============================================================================

create extension if not exists "pgcrypto";

-- 1. BRANCHES
create table if not exists public.branches (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  city text not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

-- 2. PROFILES (1:1 with auth.users — authoritative role, branch & single account_status)
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  role text not null default 'customer'
    check (role in ('customer', 'staff_officer', 'branch_manager', 'super_admin')),
  branch_id uuid references public.branches(id) on delete restrict,
  staff_code text unique,
  full_name text not null,
  phone text,
  -- Single authoritative account status (no duplicate boolean flags)
  account_status text not null default 'active'
    check (account_status in ('active', 'suspended', 'disabled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint chk_staff_branch_required
    check (role in ('customer', 'super_admin') or branch_id is not null)
);

create index if not exists idx_profiles_role on public.profiles(role);
create index if not exists idx_profiles_branch on public.profiles(branch_id);
create index if not exists idx_profiles_status on public.profiles(account_status);

-- 3. GRANULAR ROLE PERMISSIONS (Server-side permission matrix)
create table if not exists public.role_permissions (
  role text not null check (role in ('customer', 'staff_officer', 'branch_manager', 'super_admin')),
  permission text not null,
  primary key (role, permission)
);

insert into public.role_permissions (role, permission) values
  -- Customer
  ('customer', 'members.view_own'),
  ('customer', 'members.create_own'),
  ('customer', 'kyc.upload_own'),
  -- Staff Officer (branch-scoped, no financial approval or KYC override)
  ('staff_officer', 'members.view_branch'),
  ('staff_officer', 'members.create_branch'),
  ('staff_officer', 'members.update_branch'),
  ('staff_officer', 'kyc.verify_branch'),
  -- Branch Manager (branch-scoped management & approvals, no system admin)
  ('branch_manager', 'members.view_branch'),
  ('branch_manager', 'members.create_branch'),
  ('branch_manager', 'members.update_branch'),
  ('branch_manager', 'kyc.verify_branch'),
  ('branch_manager', 'kyc.override_branch'),
  ('branch_manager', 'branch.approve'),
  ('branch_manager', 'branch.reports'),
  -- Super Admin (system-wide)
  ('super_admin', 'members.view_all'),
  ('super_admin', 'members.create_all'),
  ('super_admin', 'members.update_all'),
  ('super_admin', 'kyc.verify_all'),
  ('super_admin', 'kyc.override_all'),
  ('super_admin', 'branch.approve'),
  ('super_admin', 'branch.reports'),
  ('super_admin', 'staff.manage'),
  ('super_admin', 'system.admin')
on conflict do nothing;

-- 4. MEMBERS (Customer Registration & Member Profile — no authoritative balances)
create table if not exists public.members (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique references auth.users(id) on delete set null,
  member_number text unique,
  branch_id uuid not null references public.branches(id) on delete restrict,

  channel text not null check (channel in ('fayda', 'phone', 'manual')),
  fan text,
  fin text,
  id_type text,

  full_name text not null,
  gender text check (gender in ('Male', 'Female')),
  date_of_birth date,
  occupation text,
  phone text not null,

  city text not null,
  subcity text not null,
  woreda text,

  nominee_name text not null,
  nominee_relationship text not null check (nominee_relationship in ('Spouse', 'Parent', 'Sibling', 'Child', 'Other')),
  nominee_phone text not null,

  kyc_status text not null default 'pending'
    check (kyc_status in ('pending', 'kyc_waiting', 'verified', 'rejected')),
  verified_by uuid references public.profiles(id) on delete set null,
  verified_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_members_user_id on public.members(user_id);
create index if not exists idx_members_phone on public.members(phone);
create index if not exists idx_members_kyc_status on public.members(kyc_status);
create index if not exists idx_members_branch_id on public.members(branch_id);

-- 5. KYC DOCUMENTS (Private storage paths & verification state)
create table if not exists public.kyc_documents (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members(id) on delete cascade,
  doc_type text not null check (doc_type in ('photo', 'signature', 'national_id', 'kebele_id', 'passport')),
  storage_path text not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_kyc_documents_member_id on public.kyc_documents(member_id);
