-- Joint accounts, group loans, staff targets, opening balances from a file, risk overview and vouchers.
-- Safe to run twice.

alter table public.org_settings add column if not exists group_rules jsonb not null default '{"min": 3, "late": "stop"}'::jsonb;
alter table public.org_settings add column if not exists opening_on boolean not null default true;
alter table public.org_settings add column if not exists risk_limits jsonb not null default '{"late30": [5, 10], "late90": [3, 5], "ten": [25, 40], "covered": [100, 80], "liquidity": [20, 15], "capital": [12, 8], "costs": [80, 100]}'::jsonb;

/* ---------- tables ---------- */
-- A joint account belongs to its member, and other members own it together with them.
alter table public.accounts add column if not exists joint_rule text;
alter table public.accounts drop constraint if exists accounts_joint_rule_check;
alter table public.accounts add constraint accounts_joint_rule_check check (joint_rule in ('any', 'all'));
-- Both tables below have a key of their own. A key of two links would read as a second way from one table to the other, and the sign-in could not choose.
create table if not exists public.account_holders (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.accounts(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete restrict,
  since timestamptz not null default now(),
  unique (account_id, member_id)
);
create index if not exists idx_account_holders_member on public.account_holders(member_id);
create table if not exists public.joint_requests (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'JNT-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  account_id uuid not null references public.accounts(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  ends boolean not null default false,
  rule text check (rule in ('any', 'all')),
  holders uuid[] not null default '{}',
  file_id uuid not null references public.member_files(id) on delete restrict,
  reason text not null,
  status text not null default 'Pending' check (status in ('Pending', 'Approved', 'Refused')),
  asked_by uuid references public.profiles(id) on delete set null,
  asked_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  check (ends or (rule is not null and cardinality(holders) between 1 and 3))
);
create unique index if not exists joint_requests_waiting on public.joint_requests(account_id) where status = 'Pending';
create table if not exists public.joint_payments (
  tx_id uuid primary key references public.transactions(id) on delete restrict,
  account_id uuid not null references public.accounts(id) on delete restrict,
  signers uuid[] not null,
  by_id uuid references public.profiles(id) on delete set null,
  at timestamptz not null default now()
);

create table if not exists public.loan_group_members (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.register_items(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  leader boolean not null default false,
  paper text not null,
  added_by uuid references public.profiles(id) on delete set null,
  added_at timestamptz not null default now(),
  left_at timestamptz,
  left_by uuid references public.profiles(id) on delete set null,
  left_note text
);
-- One group for each member, and one leader for each group.
create unique index if not exists loan_group_members_one on public.loan_group_members(member_id) where left_at is null;
create unique index if not exists loan_group_members_leader on public.loan_group_members(group_id) where left_at is null and leader;
create index if not exists idx_loan_group_members_group on public.loan_group_members(group_id);
alter table public.loans add column if not exists group_id uuid references public.register_items(id) on delete restrict;
create index if not exists idx_loans_group on public.loans(group_id) where group_id is not null;

create table if not exists public.staff_targets (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  branch_id uuid not null references public.branches(id) on delete restrict,
  month date not null check (extract(day from month) = 1),
  kind text not null check (kind in ('members', 'savings', 'loans', 'collected', 'late')),
  target numeric(14,2) not null check (target >= 0),
  set_by uuid references public.profiles(id) on delete set null,
  set_at timestamptz not null default now(),
  unique (user_id, branch_id, month, kind)
);
create index if not exists idx_staff_targets_branch on public.staff_targets(branch_id, month);

create table if not exists public.opening_files (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'OPN-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  branch_id uuid not null references public.branches(id) on delete restrict,
  file_name text not null,
  rows jsonb not null,
  lines integer not null,
  savings numeric(14,2) not null default 0,
  shares numeric(14,2) not null default 0,
  loans numeric(14,2) not null default 0,
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  prepared_by uuid references public.profiles(id) on delete set null,
  prepared_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text
);
-- What was booked, one line for every row of the file.
create table if not exists public.opening_lines (
  id uuid primary key default gen_random_uuid(),
  file_id uuid not null references public.opening_files(id) on delete restrict,
  line integer not null,
  kind text not null check (kind in ('Savings', 'Shares', 'Loan')),
  branch_id uuid not null references public.branches(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  account_id uuid not null references public.accounts(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  tx_id uuid references public.transactions(id) on delete restrict,
  share_id uuid references public.shares(id) on delete restrict,
  loan_id uuid references public.loans(id) on delete restrict,
  booked_at timestamptz not null default now(),
  unique (file_id, line)
);

create table if not exists public.vouchers (
  id uuid primary key default gen_random_uuid(),
  number text not null unique,
  kind text not null check (kind in ('Payment', 'Receipt')),
  source text not null check (source in ('cost', 'entry', 'settlement')),
  source_id uuid not null,
  branch_id uuid not null references public.branches(id) on delete restrict,
  year integer not null,
  seq integer not null,
  printed integer not null default 1,
  made_by uuid references public.profiles(id) on delete set null,
  made_at timestamptz not null default now(),
  unique (source, source_id, branch_id),
  unique (branch_id, kind, year, seq)
);

do $$ declare x text[]; begin
  foreach x slice 1 in array array[['account_holders', ''], ['joint_requests', 'Joint account'], ['joint_payments', ''], ['loan_group_members', 'Group member'], ['staff_targets', 'Staff target'], ['opening_files', 'Opening balances'], ['opening_lines', ''], ['vouchers', 'Voucher']] loop
    execute format('alter table public.%I enable row level security', x[1]);
    execute format('revoke all on public.%I from public, anon, authenticated', x[1]);
    execute format('grant select, insert, update, delete on public.%I to service_role', x[1]);
    execute format('drop trigger if exists trg_audit on public.%I', x[1]);
    if x[1] = 'opening_files' then create trigger trg_audit after update on public.opening_files for each row execute function public.write_audit_log('Opening balances');
    elsif x[2] <> '' then execute format('create trigger trg_audit after insert or update on public.%I for each row execute function public.write_audit_log(%L)', x[1], x[2]); end if;
  end loop;
end $$;

/* ---------- joint accounts ---------- */
-- Somebody who can still sign: the membership runs and no death is recorded.
create or replace function public.can_sign(p_member uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members where id = p_member and left_at is null and kyc_status = 'verified')
    and not exists (select 1 from public.member_exits where member_id = p_member and kind = 'died' and status in ('Waiting', 'Approved', 'Paying', 'Done'));
$$;
create or replace function public.joint_people(p_account uuid) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.full_name, 'number', m.member_number, 'phone', m.phone, 'id_number', m.id_number, 'first', q.first, 'ok', public.can_sign(m.id)) order by q.first desc, m.full_name), '[]')
  from (select member_id, true as first from public.accounts where id = p_account union all select member_id, false from public.account_holders where account_id = p_account) q join public.members m on m.id = q.member_id;
$$;

create or replace function public.ask_joint(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.accounts%rowtype; m public.members%rowtype; j public.joint_requests%rowtype; h public.members%rowtype; x text; v_ids uuid[] := '{}'; v_ends boolean := coalesce((p->>'ends')::boolean, false);
begin
  perform public.require_staff();
  select * into a from public.accounts where id = nullif(p->>'account', '')::uuid for update;
  select * into m from public.members where id = a.member_id;
  if a.id is null or not public.may_ask_wakeup(a.branch_id) then raise exception 'Your access does not include this account' using errcode = '42501'; end if;
  if public.own_loan(a.member_id) then raise exception 'This is your own account, so another person must do it' using errcode = '42501'; end if;
  if a.status <> 'Verified' then raise exception 'This account is not open' using errcode = '22023'; end if;
  if m.kind <> 'individual' or a.category = 'Kids Saving' then raise exception 'Only an account of a person can be a joint account, and not Kids Saving' using errcode = '22023'; end if;
  if not public.can_sign(m.id) then raise exception 'The ID check of this member must be approved first' using errcode = '22023'; end if;
  if exists (select 1 from public.joint_requests where account_id = a.id and status = 'Pending') then raise exception 'A change of this joint account already waits for approval' using errcode = '22023'; end if;
  if v_ends and a.joint_rule is null then raise exception 'This is not a joint account' using errcode = '22023'; end if;
  if not v_ends then
    for x in select distinct lower(btrim(v)) from jsonb_array_elements_text(coalesce(p->'members', '[]')) v where btrim(v) <> '' loop
      select * into h from public.members where lower(member_number) = x;
      if h.id is null then raise exception 'There is no member with the number %', upper(x) using errcode = '22023'; end if;
      if h.id = m.id then raise exception 'Write the numbers of the other holders, not of the member' using errcode = '22023'; end if;
      if h.kind <> 'individual' or not public.can_sign(h.id) then raise exception 'The ID check of % must be approved first', h.full_name using errcode = '22023'; end if;
      if public.own_loan(h.id) then raise exception 'You would own this account too, so another person must do it' using errcode = '42501'; end if;
      v_ids := v_ids || h.id;
    end loop;
    if cardinality(v_ids) not between 1 and 3 then raise exception 'Enter 1 to 3 other members' using errcode = '22023'; end if;
    if coalesce(p->>'rule', '') not in ('any', 'all') then raise exception 'Choose who must sign' using errcode = '22023'; end if;
  end if;
  if length(btrim(coalesce(p->>'reason', ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  if not exists (select 1 from public.member_files where id = nullif(p->>'file', '')::uuid and member_id = m.id and removed_at is null) then raise exception 'Add the paper that all holders signed under Files first, and choose it here' using errcode = '22023'; end if;
  insert into public.joint_requests(account_id, member_id, branch_id, ends, rule, holders, file_id, reason, asked_by)
  values (a.id, m.id, a.branch_id, v_ends, case when v_ends then null else p->>'rule' end, v_ids, (p->>'file')::uuid, btrim(p->>'reason'), auth.uid()) returning * into j;
  perform public.notify_users(public.staff_who_can('branch.approve', a.branch_id) || public.general_manager_of(a.branch_id), 'waiting_account', 'Joint account to approve', m.full_name || ', account ' || a.account_number || ' (' || j.number || '). Open Member Management, Account.', j.id);
  return jsonb_build_object('id', j.id, 'number', j.number);
end $$;

create or replace function public.review_joint(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare j public.joint_requests%rowtype; a public.accounts%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_old uuid[]; v_who uuid; v_user uuid;
begin
  perform public.require_staff();
  select * into j from public.joint_requests where id = p_id for update;
  if j.id is null or j.status <> 'Pending' then raise exception 'This is not waiting for a decision' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse' using errcode = '22023'; end if;
  if not public.may_approve_wakeup(j.branch_id) and (p_yes or j.asked_by is distinct from auth.uid()) then raise exception 'The branch manager or the General Manager decides' using errcode = '42501'; end if;
  if not p_yes then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  else
    if j.asked_by = public.second_person() then raise exception 'You asked for this, so another person must approve it' using errcode = '42501'; end if;
    if public.own_loan(j.member_id) or exists (select 1 from unnest(j.holders) h where public.own_loan(h)) then raise exception 'This is your own account, so another person must decide' using errcode = '42501'; end if;
    select * into a from public.accounts where id = j.account_id for update;
    if a.status <> 'Verified' then raise exception 'This account is not open' using errcode = '22023'; end if;
    if exists (select 1 from unnest(j.holders) h where not public.can_sign(h)) then raise exception 'One of the holders is not a checked member any more' using errcode = '22023'; end if;
    select coalesce(array_agg(member_id), '{}') into v_old from public.account_holders where account_id = a.id;
    delete from public.account_holders where account_id = a.id;
    insert into public.account_holders(account_id, member_id) select a.id, h from unnest(j.holders) h;
    update public.accounts set joint_rule = j.rule, updated_at = now() where id = a.id;
    for v_who in select distinct u from unnest(v_old || j.holders || j.member_id) u loop
      select user_id into v_user from public.members where id = v_who;
      perform public.tell_member(v_user, 'account', case when v_who <> all(j.holders || j.member_id) or j.ends then 'A joint account has changed' else 'Your joint account is ready' end,
        'Account ' || a.account_number || case when j.ends then ' is not a joint account any more.' when v_who <> all(j.holders || j.member_id) then ' does not belong to you any more.' when j.rule = 'all' then ' belongs to you together. All of you must sign for every payment out.' else ' belongs to you together. Each of you can take money out alone.' end || ' If you did not sign this, please call your branch at once.', j.id);
    end loop;
  end if;
  update public.joint_requests set status = case when p_yes then 'Approved' else 'Refused' end, reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = j.id;
  perform public.notify_users(array[j.asked_by], 'result', case when p_yes then 'Joint account approved' else 'Joint account refused' end, j.number || coalesce(': ' || v_note, '.'), j.id);
  return jsonb_build_object('status', case when p_yes then 'Approved' else 'Refused' end);
end $$;

-- The joint accounts in the profile of a member, those of others too.
create or replace function public.joint_page(p_member uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; v_own boolean; v_me uuid := public.second_person();
begin
  perform public.require_staff();
  select * into m from public.members where id = p_member;
  if not public.may_see_member(m) then raise exception 'Your access does not include this member' using errcode = '42501'; end if;
  v_own := public.own_loan(m.id);
  return jsonb_build_object('ask', public.may_ask_wakeup(m.branch_id) and not v_own and m.left_at is null and m.kind = 'individual' and m.kyc_status = 'verified',
    'mine', (select coalesce(jsonb_agg(jsonb_build_object('account_id', a.id, 'account', a.account_number, 'category', a.category, 'rule', a.joint_rule, 'people', public.joint_people(a.id)) order by a.account_number), '[]') from public.accounts a where a.member_id = m.id and a.joint_rule is not null and a.status <> 'Closed'),
    'others', (select coalesce(jsonb_agg(jsonb_build_object('account', a.account_number, 'category', a.category, 'rule', a.joint_rule, 'member_id', o.id, 'owner', o.full_name) order by a.account_number), '[]') from public.account_holders h join public.accounts a on a.id = h.account_id join public.members o on o.id = a.member_id where h.member_id = m.id and a.status <> 'Closed'),
    'requests', (select coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'number', j.number, 'account', a.account_number, 'ends', j.ends, 'rule', j.rule, 'holders', (select coalesce(jsonb_agg(h.full_name || ', ' || h.member_number order by h.full_name), '[]') from public.members h where h.id = any(j.holders)), 'reason', j.reason, 'status', j.status, 'note', j.review_note, 'file', f.title, 'path', f.storage_path,
        'by', p.full_name, 'at', j.asked_at, 'reviewer', r.full_name, 'can', j.status = 'Pending' and public.may_approve_wakeup(j.branch_id) and not v_own and j.asked_by is distinct from v_me, 'own', j.status = 'Pending' and coalesce(j.asked_by = auth.uid(), false)) order by j.status <> 'Pending', j.asked_at desc), '[]')
      from public.joint_requests j join public.accounts a on a.id = j.account_id join public.member_files f on f.id = j.file_id left join public.profiles p on p.id = j.asked_by left join public.profiles r on r.id = j.reviewed_by where j.member_id = m.id));
end $$;
-- Who must sign at the counter. Null for a normal account.
create or replace function public.joint_now(p_account uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare a public.accounts%rowtype; m public.members%rowtype;
begin
  perform public.require_staff();
  select * into a from public.accounts where id = p_account; select * into m from public.members where id = a.member_id;
  if a.id is null or a.joint_rule is null or not public.may_see_member(m) then return null; end if;
  return jsonb_build_object('rule', a.joint_rule, 'people', public.joint_people(a.id));
end $$;
-- The normal payment with all its checks, tied to the people who signed.
create or replace function public.pay_joint(p_signers uuid[], p_checked boolean, p_type text, p_key text, p_account_id uuid, p_amount numeric, p_to_account_id uuid default null, p_gateway text default null, p_gateway_ref text default null, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.accounts%rowtype; v_all uuid[]; v_sign uuid[]; v_names text; v_out jsonb;
begin
  perform public.require_staff();
  select * into a from public.accounts where id = p_account_id for update;
  if a.id is null or a.joint_rule is null then raise exception 'This is not a joint account' using errcode = '22023'; end if;
  if coalesce(p_type, '') not in ('withdrawal', 'transfer') then raise exception 'Only money out needs a signature' using errcode = '22023'; end if;
  select array_agg(member_id) || a.member_id into v_all from public.account_holders where account_id = a.id;
  select coalesce(array_agg(distinct s), '{}') into v_sign from unnest(p_signers) s where s is not null;
  if cardinality(v_sign) = 0 then raise exception 'Choose who signs' using errcode = '22023'; end if;
  if not v_sign <@ v_all then raise exception 'This person is not a holder of the account' using errcode = '42501'; end if;
  if a.joint_rule = 'all' and not v_all <@ v_sign then raise exception 'All holders of this account must sign' using errcode = '42501'; end if;
  if exists (select 1 from unnest(v_sign) s where not public.can_sign(s)) then raise exception 'One of the holders cannot sign any more. Change the joint account first' using errcode = '42501'; end if;
  if exists (select 1 from unnest(v_all) s where public.own_loan(s)) then raise exception 'This is your own account, so another officer must do it' using errcode = '42501'; end if;
  if not coalesce(p_checked, false) then raise exception 'Check the ID of everybody who signs first' using errcode = '22023'; end if;
  select string_agg(full_name, ' and ' order by full_name) into v_names from public.members where id = any(v_sign);
  perform set_config('vertex.joint', a.id::text, true);
  v_out := public.record_transaction(p_type, p_key, p_account_id, p_amount, p_to_account_id, p_gateway, p_gateway_ref, left('Signed by ' || v_names || coalesce('. ' || nullif(btrim(p_note), ''), ''), 200));
  perform set_config('vertex.joint', '', true);
  insert into public.joint_payments(tx_id, account_id, signers, by_id) values ((v_out->>'id')::uuid, a.id, v_sign, auth.uid()) on conflict (tx_id) do nothing;
  return v_out;
end $$;
-- Money out of a joint account never goes the normal way. Standing orders and loan payments were agreed on paper before.
create or replace function public.guard_joint() returns trigger language plpgsql security definer set search_path = public as $$
declare v_rule text;
begin
  if auth.uid() is null or new.status = 'Rejected' or not (new.tx_type in ('withdrawal', 'share_purchase') or (new.tx_type = 'transfer' and new.balance_after < new.balance_before)) then return new; end if;
  select joint_rule into v_rule from public.accounts where id = new.account_id;
  if new.tx_type = 'share_purchase' then
    if v_rule = 'all' then raise exception 'All holders of this account must sign, so shares cannot be paid from it. Use another account' using errcode = '42501'; end if;
    return new;
  end if;
  if v_rule is null or new.account_id::text = coalesce(current_setting('vertex.joint', true), '') or coalesce(current_setting('vertex.collect', true), '') <> '' or coalesce(current_setting('vertex.exit', true), '') = new.member_id::text then return new; end if;
  if public.app_serves(new.member_id) then
    if v_rule = 'any' then return new; end if;
    raise exception 'All holders of this account must sign, so please come to the branch together' using errcode = '42501';
  end if;
  raise exception 'This is a joint account. Use the payment form and choose who signs' using errcode = '42501';
end $$;
drop trigger if exists trg_joint on public.transactions;
create trigger trg_joint before insert on public.transactions for each row execute function public.guard_joint();
-- A member cannot leave while an account is shared. After a death the account is settled with the heirs.
create or replace function public.guard_joint_exit() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.kind <> 'died' and (exists (select 1 from public.accounts where member_id = new.member_id and joint_rule is not null and status <> 'Closed') or exists (select 1 from public.account_holders h join public.accounts a on a.id = h.account_id where h.member_id = new.member_id and a.status <> 'Closed')) then
    raise exception 'This member shares a joint account. End that first' using errcode = '22023'; end if;
  if exists (select 1 from public.loan_group_members where member_id = new.member_id and left_at is null) and new.kind <> 'died' then raise exception 'This member is in a loan group. Take the member out of it first' using errcode = '22023'; end if;
  return new;
end $$;
drop trigger if exists trg_joint_exit on public.member_exits;
create trigger trg_joint_exit before insert on public.member_exits for each row execute function public.guard_joint_exit();
create or replace function public.end_joint_of_account() returns trigger language plpgsql security definer set search_path = public as $$
begin
  delete from public.account_holders where account_id = new.id;
  update public.joint_requests set status = 'Refused', reviewed_at = now(), review_note = 'The account was closed' where account_id = new.id and status = 'Pending';
  return null;
end $$;
drop trigger if exists trg_joint_end on public.accounts;
create trigger trg_joint_end after update of status on public.accounts for each row when (new.status = 'Closed' and old.status is distinct from 'Closed') execute function public.end_joint_of_account();

/* ---------- group loans ---------- */
create or replace function public.may_use_groups(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = public.my_branch() and public.has_permission('loans.process_branch'), false);
$$;
create or replace function public.may_see_groups(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.may_use_groups(p_branch) or coalesce(p_branch = any(public.my_gm_branches()), false) or coalesce(p_branch = public.my_branch() and (public.has_permission('branch.approve') or public.has_permission('branch.reports') or public.has_permission('audit.read_only')), false);
$$;
-- The members of a group who are late now, with any of their loans.
create or replace function public.group_late(p_group uuid, p_except uuid default null) returns text[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(distinct m.full_name), '{}') from public.loan_group_members g join public.members m on m.id = g.member_id join public.loans l on l.member_id = m.id and l.status in ('Active', 'Written off')
  where g.group_id = p_group and g.left_at is null and m.id is distinct from p_except and (l.status = 'Written off' or (public.loan_late(l)->>'days')::integer > 0);
$$;
create or replace function public.group_list(p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_in uuid[];
begin
  perform public.require_staff();
  select coalesce(array_agg(id), '{}') into v_in from public.branches where public.may_see_groups(id) and (p_branch is null or id = p_branch);
  if cardinality(v_in) = 0 then raise exception 'Your access does not include loan groups' using errcode = '42501'; end if;
  return jsonb_build_object('rules', (select group_rules from public.org_settings where id), 'sectors', (select loan_sectors from public.org_settings where id),
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'code', i.code, 'name', i.name, 'status', i.status, 'branch_id', i.branch_id, 'branch', b.name, 'max', nullif(i.data->>'max_members', '')::integer, 'members', g.n, 'leader', g.leader, 'loans', coalesce(o.n, 0), 'owed', coalesce(o.owed, 0), 'waiting', coalesce(o.w, 0), 'late', cardinality(public.group_late(i.id)), 'edit', public.may_use_groups(i.branch_id)) order by i.status, i.name), '[]')
      from public.register_items i join public.branches b on b.id = i.branch_id
      cross join lateral (select count(*) as n, max(m.full_name) filter (where x.leader) as leader from public.loan_group_members x join public.members m on m.id = x.member_id where x.group_id = i.id and x.left_at is null) g
      left join lateral (select count(*) filter (where l.status = 'Active') as n, sum(public.loan_all_owed(l)) as owed, count(*) filter (where l.status in ('Pending', 'Approved')) as w from public.loans l where l.group_id = i.id) o on true
      where i.kind = 'loan_group' and i.branch_id = any(v_in)));
end $$;
create or replace function public.group_page(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare i public.register_items%rowtype;
begin
  perform public.require_staff();
  select * into i from public.register_items where id = p_id and kind = 'loan_group';
  if i.id is null or not public.may_see_groups(i.branch_id) then raise exception 'Your access does not include this group' using errcode = '42501'; end if;
  return jsonb_build_object('id', i.id, 'name', i.name, 'code', i.code, 'max', nullif(i.data->>'max_members', '')::integer, 'active', i.status = 'Active', 'edit', public.may_use_groups(i.branch_id), 'today', public.business_today(), 'late', public.group_late(i.id),
    'products', (select coalesce(jsonb_agg(jsonb_build_object('name', p.name, 'agreed', coalesce(p.data->>'agreed', '') = 'Yes', 'rate', p.data->>'rate') order by p.name), '[]') from public.register_items p where p.kind = 'loan_product' and p.status = 'Active' and p.name <> 'Instant Credit'),
    'members', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.full_name, 'number', m.member_number, 'phone', m.phone, 'leader', g.leader, 'paper', g.paper, 'since', g.added_at,
        'accounts', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category) order by a.account_number), '[]') from public.accounts a where a.member_id = m.id and a.status = 'Verified' and a.category <> 'Time Deposit'),
        'late', (select coalesce(max((public.loan_late(l)->>'days')::integer), 0) from public.loans l where l.member_id = m.id and l.status = 'Active')) order by g.leader desc, m.full_name), '[]')
      from public.loan_group_members g join public.members m on m.id = g.member_id where g.group_id = i.id and g.left_at is null),
    'loans', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'number', public.loan_no(l), 'member_id', m.id, 'member', m.full_name, 'phone', m.phone, 'product', l.product_type, 'amount', l.principal, 'status', l.status, 'owed', public.loan_all_owed(l), 'due', case when l.status = 'Active' then public.loan_due_today(l) else 0 end, 'late', (public.loan_late(l)->>'days')::integer, 'at', l.created_at) order by l.created_at desc, m.full_name), '[]')
      from public.loans l join public.members m on m.id = l.member_id where l.group_id = i.id));
end $$;
create or replace function public.group_join(p_group uuid, p_member text, p_leader boolean, p_paper text) returns void language plpgsql security definer set search_path = public as $$
declare i public.register_items%rowtype; m public.members%rowtype; v_other text;
begin
  perform public.require_staff();
  select * into i from public.register_items where id = p_group and kind = 'loan_group' for update;
  if i.id is null or not public.may_use_groups(i.branch_id) then raise exception 'Your access does not include this group' using errcode = '42501'; end if;
  if i.status <> 'Active' then raise exception 'This group is switched off' using errcode = '22023'; end if;
  select * into m from public.members where lower(member_number) = lower(btrim(coalesce(p_member, '')));
  if m.id is null or m.branch_id <> i.branch_id then raise exception 'There is no member with this number in the branch of the group' using errcode = '22023'; end if;
  if m.kind <> 'individual' or not public.can_sign(m.id) or m.app_opened_at is not null then raise exception 'The ID check of this member must be approved first' using errcode = '22023'; end if;
  select r.name into v_other from public.loan_group_members g join public.register_items r on r.id = g.group_id where g.member_id = m.id and g.left_at is null;
  if v_other is not null then raise exception 'This member is already in the group %', v_other using errcode = '22023'; end if;
  if (select count(*) from public.loan_group_members where group_id = i.id and left_at is null) >= coalesce(nullif(i.data->>'max_members', '')::integer, 30) then raise exception 'This group is full' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_paper, ''))) not between 2 and 60 then raise exception 'Enter the number of the paper the member signed for the group' using errcode = '22023'; end if;
  if coalesce(p_leader, false) then update public.loan_group_members set leader = false where group_id = i.id and left_at is null and leader; end if;
  insert into public.loan_group_members(group_id, member_id, leader, paper, added_by) values (i.id, m.id, coalesce(p_leader, false), btrim(p_paper), auth.uid());
  perform public.tell_member(m.user_id, 'loan', 'You are in a loan group', 'You joined the group ' || i.name || '. The members of a group stand in for the loans of each other. If you did not sign this, please call your branch at once.', i.id);
end $$;
create or replace function public.group_leave(p_group uuid, p_member uuid, p_note text) returns void language plpgsql security definer set search_path = public as $$
declare i public.register_items%rowtype; g public.loan_group_members%rowtype;
begin
  perform public.require_staff();
  select * into i from public.register_items where id = p_group and kind = 'loan_group' for update;
  if i.id is null or not public.may_use_groups(i.branch_id) then raise exception 'Your access does not include this group' using errcode = '42501'; end if;
  select * into g from public.loan_group_members where group_id = i.id and member_id = p_member and left_at is null for update;
  if g.id is null then raise exception 'This member is not in the group' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_note, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  if exists (select 1 from public.loans where group_id = i.id and status in ('Pending', 'Approved', 'Active', 'Written off')) then raise exception 'The group still has open loans, and its members stand in for each other. Nobody can leave now' using errcode = '22023'; end if;
  update public.loan_group_members set left_at = now(), left_by = auth.uid(), left_note = btrim(p_note), leader = false where id = g.id;
end $$;
create or replace function public.group_lead(p_group uuid, p_member uuid) returns void language plpgsql security definer set search_path = public as $$
declare i public.register_items%rowtype;
begin
  perform public.require_staff();
  select * into i from public.register_items where id = p_group and kind = 'loan_group' for update;
  if i.id is null or not public.may_use_groups(i.branch_id) then raise exception 'Your access does not include this group' using errcode = '42501'; end if;
  if not exists (select 1 from public.loan_group_members where group_id = i.id and member_id = p_member and left_at is null) then raise exception 'This member is not in the group' using errcode = '22023'; end if;
  update public.loan_group_members set leader = false where group_id = i.id and left_at is null and leader;
  update public.loan_group_members set leader = true where group_id = i.id and member_id = p_member and left_at is null;
end $$;
-- One application for the whole group: a loan for every member, all of them or none. Each one goes the normal way.
create or replace function public.group_apply(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare i public.register_items%rowtype; r jsonb := (select group_rules from public.org_settings where id); x jsonb; a public.accounts%rowtype; v_made jsonb; v_late text[]; v_n integer; v_out jsonb := '[]'; v_sum numeric := 0; v_name text; v_seen uuid[] := '{}';
begin
  perform public.require_staff();
  select * into i from public.register_items where id = nullif(p->>'group', '')::uuid and kind = 'loan_group' for update;
  if i.id is null or not public.may_use_groups(i.branch_id) then raise exception 'Your access does not include this group' using errcode = '42501'; end if;
  if i.status <> 'Active' then raise exception 'This group is switched off' using errcode = '22023'; end if;
  select count(*) into v_n from public.loan_group_members where group_id = i.id and left_at is null;
  if v_n < (r->>'min')::integer then raise exception 'A group needs at least % members for a loan. This one has %', r->>'min', v_n using errcode = '22023'; end if;
  if not exists (select 1 from public.loan_group_members where group_id = i.id and left_at is null and leader) then raise exception 'Choose the leader of the group first' using errcode = '22023'; end if;
  v_late := public.group_late(i.id);
  if r->>'late' = 'stop' and cardinality(v_late) > 0 then raise exception 'The group cannot get a new loan while a member is late: %', array_to_string(v_late, ', ') using errcode = '22023'; end if;
  if p->>'product' = 'Instant Credit' then raise exception 'Instant credit is for single members' using errcode = '22023'; end if;
  if coalesce(p->>'months', '') !~ '^[0-9]{1,3}$' then raise exception 'Enter the months' using errcode = '22023'; end if;
  if coalesce(p->>'rate', '') !~ '^([0-9]{1,2}(\.[0-9]{1,2})?)?$' then raise exception 'Check the agreed interest' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'purpose', ''))) not between 3 and 200 then raise exception 'Write what the money is used for, 3 to 200 characters' using errcode = '22023'; end if;
  if jsonb_typeof(p->'rows') is distinct from 'array' or jsonb_array_length(p->'rows') not between 1 and 60 then raise exception 'Enter the amount of at least one member' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p->'rows') loop
    select * into a from public.accounts where id = nullif(x->>'account', '')::uuid;
    select m.full_name into v_name from public.loan_group_members g join public.members m on m.id = g.member_id where g.group_id = i.id and g.left_at is null and g.member_id = a.member_id;
    if v_name is null then raise exception 'One of the accounts does not belong to a member of the group' using errcode = '22023'; end if;
    if a.member_id = any(v_seen) then raise exception '% is there twice', v_name using errcode = '22023'; end if;
    v_seen := v_seen || a.member_id;
    if coalesce(x->>'amount', '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' or (x->>'amount')::numeric <= 0 then raise exception 'Enter the amount for %', v_name using errcode = '22023'; end if;
    if exists (select 1 from public.loans where group_id = i.id and member_id = a.member_id and status in ('Pending', 'Approved', 'Active')) then raise exception '% still has a loan of this group', v_name using errcode = '22023'; end if;
    begin
      v_made := public.create_loan_application(a.id, p->>'product', (x->>'amount')::numeric, (p->>'months')::integer, coalesce(nullif(p->>'rate', '')::numeric, 9.5), left('Group ' || i.name || ': ' || btrim(p->>'purpose'), 300), null);
    exception when sqlstate '22023' then raise exception '%: %', v_name, sqlerrm using errcode = '22023'; end;
    perform public.set_loan_sector((v_made->>'id')::uuid, p->>'sector');
    update public.loans set group_id = i.id, policy_notes = policy_notes - 'No guarantee is linked' where id = (v_made->>'id')::uuid;
    v_sum := v_sum + (x->>'amount')::numeric; v_out := v_out || jsonb_build_object('id', v_made->>'id', 'member', v_name, 'notes', v_made->'notes');
  end loop;
  return jsonb_build_object('loans', v_out, 'sum', v_sum);
end $$;
-- While somebody in the group is late, no loan of the group goes one step further.
create or replace function public.guard_group_loan() returns trigger language plpgsql security definer set search_path = public as $$
declare v_late text[];
begin
  if (select group_rules->>'late' from public.org_settings where id) <> 'stop' then return new; end if;
  if not ((new.status = 'Approved' and old.status = 'Pending') or (new.gm_approved_at is not null and old.gm_approved_at is null) or (new.status = 'Active' and old.status = 'Approved')) then return new; end if;
  v_late := public.group_late(new.group_id);
  if cardinality(v_late) > 0 then raise exception 'This is a group loan, and a member of the group is late: %', array_to_string(v_late, ', ') using errcode = '22023'; end if;
  return new;
end $$;
drop trigger if exists trg_group_loan on public.loans;
create trigger trg_group_loan before update on public.loans for each row when (new.group_id is not null) execute function public.guard_group_loan();
create or replace function public.save_group_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'min', '') !~ '^[0-9]{1,2}$' or (p->>'min')::integer not between 2 and 30 then raise exception 'A group needs 2 to 30 members' using errcode = '22023'; end if;
  if coalesce(p->>'late', '') not in ('stop', 'show') then raise exception 'Choose what happens when a member is late' using errcode = '22023'; end if;
  update public.org_settings set group_rules = jsonb_build_object('min', (p->>'min')::integer, 'late', p->>'late'), updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- staff targets ---------- */
-- What each person did in one month. Loans count for the officer who looks after them.
create or replace function public.staff_results(p_branch uuid, p_month date) returns table(user_id uuid, kind text, done numeric) language plpgsql stable security definer set search_path = public as $$
declare v_last date := least((p_month + interval '1 month')::date - 1, public.business_today()); a timestamptz := p_month::timestamp at time zone 'Africa/Addis_Ababa'; z timestamptz := (p_month + interval '1 month') at time zone 'Africa/Addis_Ababa';
begin
  return query select m.registered_by, 'members'::text, count(*)::numeric from public.members m where m.branch_id = p_branch and m.registered_by is not null and m.created_at >= a and m.created_at < z and m.kyc_status <> 'rejected' group by 1;
  return query select coalesce(o.maker_id, t.maker_id), 'savings'::text, sum(case when t.tx_type = 'reversal' then -t.amount else t.amount end) from public.transactions t left join public.transactions o on o.id = t.reverses
    where t.branch_id = p_branch and t.status = 'Completed' and t.created_at >= a and t.created_at < z and coalesce(o.tx_type, t.tx_type) = 'deposit' and coalesce(o.maker_id, t.maker_id) is not null group by 1;
  return query select coalesce(l.officer_id, l.requested_by), 'loans'::text, sum(x.amount) from public.loans l join lateral (select p.amount, p.paid_on from public.loan_payouts p where p.loan_id = l.id
      union all select coalesce(l.paid_out, l.principal), l.disbursed_on where l.disbursed_on is not null and not exists (select 1 from public.loan_payouts p where p.loan_id = l.id) and not exists (select 1 from public.opening_lines q where q.loan_id = l.id)) x on true
    where l.branch_id = p_branch and x.paid_on between p_month and v_last and coalesce(l.officer_id, l.requested_by) is not null group by 1;
  return query select coalesce(l.officer_id, l.requested_by), 'collected'::text, sum(case when t.tx_type = 'reversal' then -t.amount else t.amount end) from public.transactions t left join public.transactions o on o.id = t.reverses
      join public.loans l on l.id = public.repaid_loan(case when o.id is null then t else o end)
    where t.branch_id = p_branch and t.status = 'Completed' and t.created_at >= a and t.created_at < z and coalesce(o.tx_type, t.tx_type) in ('loan_repayment', 'loan_interest') and coalesce(l.officer_id, l.requested_by) is not null group by 1;
  return query select coalesce(l.officer_id, l.requested_by), 'late'::text, round(coalesce(sum(x.owed) filter (where x.days >= 30), 0) * 100 / nullif(sum(x.owed), 0), 1) from public.loans_on(v_last, array[p_branch]) x join public.loans l on l.id = x.loan_id where coalesce(l.officer_id, l.requested_by) is not null group by 1;
end $$;
create or replace function public.target_page(p_branch uuid default null, p_month date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := coalesce(p_branch, public.my_branch()); v_month date := date_trunc('month', coalesce(p_month, public.business_today()))::date; v_set boolean; v_all boolean;
begin
  perform public.require_staff();
  if b is null then select id into b from public.branches where is_active order by name limit 1; end if;
  v_set := public.may_give_loans(b); v_all := v_set or (b = public.my_branch() and (public.has_permission('branch.reports') or public.has_permission('audit.read_only')));
  if not v_all and b is distinct from public.my_branch() then raise exception 'You can only see your own branch' using errcode = '42501'; end if;
  if v_month > date_trunc('month', public.business_today() + 31)::date or v_month < date '2020-01-01' then raise exception 'Choose a month up to the next one' using errcode = '22023'; end if;
  return jsonb_build_object('branch', b, 'branch_name', (select name from public.branches where id = b), 'month', v_month, 'today', public.business_today(), 'set', v_set, 'all', v_all, 'me', auth.uid(),
    'rows', (with r as materialized (select * from public.staff_results(b, v_month)),
      s as (select p.id, p.full_name, p.role from public.profiles p where p.branch_id = b and p.role not in ('customer', 'super_admin') and p.account_status = 'active'
        union select p.id, p.full_name, p.role from public.profiles p where p.id in (select t.user_id from public.staff_targets t where t.branch_id = b and t.month = v_month))
      select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.full_name, 'role', s.role, 'own', s.id = public.second_person(),
        'done', (select coalesce(jsonb_object_agg(r.kind, r.done), '{}') from r where r.user_id = s.id and r.done is not null),
        'target', (select coalesce(jsonb_object_agg(t.kind, t.target), '{}') from public.staff_targets t where t.user_id = s.id and t.branch_id = b and t.month = v_month),
        'before', (select coalesce(jsonb_object_agg(t.kind, t.target), '{}') from public.staff_targets t where t.user_id = s.id and t.branch_id = b and t.month = (v_month - interval '1 month')::date)) order by s.full_name), '[]')
      from s where v_all or s.id = auth.uid()));
end $$;
create or replace function public.save_targets(p_user uuid, p_branch uuid, p_month date, p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare k text; v text; v_month date := date_trunc('month', p_month)::date; u public.profiles%rowtype; n integer := 0;
begin
  perform public.require_staff();
  if p_branch is null or not public.may_give_loans(p_branch) then raise exception 'The branch manager or the General Manager sets the targets' using errcode = '42501'; end if;
  select * into u from public.profiles where id = p_user;
  if u.id is null or u.role in ('customer', 'super_admin') or u.branch_id is distinct from p_branch then raise exception 'This person does not work in the branch' using errcode = '22023'; end if;
  if u.id = public.second_person() then raise exception 'Another manager sets your own targets' using errcode = '42501'; end if;
  if v_month is null or v_month < date_trunc('month', public.business_today())::date or v_month > (date_trunc('month', public.business_today()) + interval '1 month')::date then raise exception 'Targets can be set for this month and the next one' using errcode = '22023'; end if;
  foreach k in array array['members', 'savings', 'loans', 'collected', 'late'] loop
    v := btrim(coalesce(p->>k, ''));
    if v = '' then delete from public.staff_targets where user_id = u.id and branch_id = p_branch and month = v_month and kind = k; continue; end if;
    if v !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' or (k = 'late' and v::numeric > 100) or (k = 'members' and v ~ '\.') then raise exception 'Check the target for %', case k when 'members' then 'new members' when 'savings' then 'deposits' when 'loans' then 'loans paid out' when 'collected' then 'loan payments' else 'late loans, 0 to 100 percent' end using errcode = '22023'; end if;
    insert into public.staff_targets(user_id, branch_id, month, kind, target, set_by) values (u.id, p_branch, v_month, k, v::numeric, auth.uid())
      on conflict (user_id, branch_id, month, kind) do update set target = excluded.target, set_by = excluded.set_by, set_at = now() where public.staff_targets.target <> excluded.target;
    n := n + 1;
  end loop;
  if n > 0 then perform public.notify_users(array[u.id], 'result', 'Your targets', 'Your targets for ' || to_char(v_month, 'FMMonth YYYY') || ' are set. Open Reports, Staff Targets.', null); end if;
end $$;

/* ---------- opening balances from a file ---------- */
alter table public.transactions drop constraint if exists transactions_payment_gateway_check;
alter table public.transactions add constraint transactions_payment_gateway_check check (payment_gateway in
  ('Telebirr SuperApp', 'CBE Birr', 'AwashBirr', 'Dashen Amole', 'Chapa Gateway', 'Cash', 'Internal', 'Bank Transfer', 'Opening balance'));
insert into public.ledger_accounts(name, class, created_by) select 'Opening balances', 'Capital', null where not exists (select 1 from public.ledger_accounts where lower(name) = 'opening balances');

create or replace view public.ledger_lines as
select t.id as tx_id, t.created_at, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, t.tx_ref, t.tx_type,
  t.branch_id, t.member_id, t.account_id, l.head, l.class, l.side, t.amount, k.kind
from public.transactions t
join public.accounts a on a.id = t.account_id
left join public.transactions o on o.id = t.reverses
cross join lateral (select case when coalesce(o.payment_gateway, t.payment_gateway) = 'Opening balance' then 'opening' when coalesce(o.tx_ref, t.tx_ref) like 'LNW-%' then 'recovery' else coalesce(o.tx_type, t.tx_type) end as kind,
  t.tx_type in ('deposit', 'loan_disbursement', 'savings_interest', 'dividend', 'share_refund') or (t.tx_type in ('transfer', 'reversal') and t.balance_after > t.balance_before) as money_in) k
cross join lateral (values
  (case k.kind when 'opening' then 'Opening balances' when 'deposit' then coalesce(t.payment_gateway, 'Cash') when 'withdrawal' then coalesce(t.payment_gateway, 'Cash')
     when 'transfer' then 'Transfers between accounts' when 'share_purchase' then 'Share capital' when 'share_refund' then 'Share capital' when 'fee' then 'Fee income'
     when 'loan_interest' then 'Loan interest income' when 'savings_interest' then 'Interest paid on savings' when 'dividend' then 'Dividends paid' when 'recovery' then 'Written-off loans recovered' else 'Loans to members' end,
   case k.kind when 'opening' then 'Capital' when 'share_purchase' then 'Capital' when 'share_refund' then 'Capital' when 'dividend' then 'Capital' when 'fee' then 'Income' when 'loan_interest' then 'Income' when 'recovery' then 'Income'
     when 'savings_interest' then 'Expense' when 'transfer' then 'Transfers' else 'Asset' end,
   case when k.money_in then 'Debit' else 'Credit' end),
  ('Savings: ' || a.category, 'Liability', case when k.money_in then 'Credit' else 'Debit' end)
) as l(head, class, side)
where t.status = 'Completed'
union all
-- Shares given without payment: no account changes, but the capital moves to the other member (and branch).
select r.id, r.reviewed_at, (r.reviewed_at at time zone 'Africa/Addis_Ababa')::date, r.number, 'share_gift', x.branch_id, x.member_id, x.account_id, l.head, l.class, l.side, r.amount, 'share_gift'
from public.share_requests r
cross join lateral (values (r.branch_id, r.member_id, r.account_id, true), (r.to_branch_id, r.to_member_id, r.to_account_id, false)) as x(branch_id, member_id, account_id, gives)
cross join lateral (values ('Share capital', 'Capital', case when x.gives then 'Debit' else 'Credit' end), ('Transfers between accounts', 'Transfers', case when x.gives then 'Credit' else 'Debit' end)) as l(head, class, side)
where r.status = 'Completed' and r.kind = 'transfer' and not r.paid
union all
-- Money one branch paid to another to settle what it owes.
select s.id, s.reviewed_at, (s.reviewed_at at time zone 'Africa/Addis_Ababa')::date, s.number, 'settlement', x.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, s.amount, 'settlement'
from public.branch_settlements s
cross join lateral (values (s.from_branch, true), (s.to_branch, false)) as x(branch_id, pays)
cross join lateral (values (s.method, 'Asset', case when x.pays then 'Credit' else 'Debit' end), ('Transfers between accounts', 'Transfers', case when x.pays then 'Debit' else 'Credit' end)) as l(head, class, side)
where s.status = 'Completed'
union all
-- A loan that cannot be collected: what is still owed of the loan itself becomes a loss.
select w.id, w.reviewed_at, (w.reviewed_at at time zone 'Africa/Addis_Ababa')::date, w.number, 'write_off', w.branch_id, w.member_id, w.account_id, l.head, l.class, l.side, w.amount, 'write_off'
from public.loan_write_offs w cross join lateral (values ('Loan losses', 'Expense', 'Debit'), ('Loans to members', 'Asset', 'Credit')) as l(head, class, side)
where w.status = 'Completed' and w.amount > 0
union all
-- Running costs, on the day they were paid. A cancelled cost gets the opposite entry on the day it was cancelled.
select c.id, x.at, (x.at at time zone 'Africa/Addis_Ababa')::date, c.number, 'cost', c.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, c.amount, l.kind
from public.branch_costs c
cross join lateral (values (case when c.paid_on = (c.reviewed_at at time zone 'Africa/Addis_Ababa')::date then c.reviewed_at else (c.paid_on + time '12:00') at time zone 'Africa/Addis_Ababa' end, true), (c.cancelled_at, false)) as x(at, pays)
cross join lateral (values (case when c.is_asset then 'Equipment' else c.type_name end, case when c.is_asset then 'Asset' else 'Expense' end, case when x.pays then 'Debit' else 'Credit' end, case when c.is_asset then 'equipment' else 'cost' end), (c.method, 'Asset', case when x.pays then 'Credit' else 'Debit' end, 'cost')) as l(head, class, side, kind)
where c.status in ('Completed', 'Cancelled') and x.at is not null
union all
-- The part of the profit of a finished year that is kept as legal reserve.
select y.id, y.reviewed_at, (y.reviewed_at at time zone 'Africa/Addis_Ababa')::date, y.number, 'reserve', y.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, y.amount, 'reserve'
from public.year_reserves y cross join lateral (values ('Profit set aside', 'Capital', 'Debit'), ('Legal reserve', 'Capital', 'Credit')) as l(head, class, side)
where y.status = 'Completed'
union all
-- Money set aside for loans that may not be paid back. A smaller need gives a part back, with the opposite entry.
select p.id, x.at, (x.at at time zone 'Africa/Addis_Ababa')::date, p.number, 'provision', p.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, abs(p.amount)::numeric(14,2), 'provision'
from public.loan_provisions p
cross join lateral (select case when p.as_of = (p.reviewed_at at time zone 'Africa/Addis_Ababa')::date then p.reviewed_at else (p.as_of + time '12:00') at time zone 'Africa/Addis_Ababa' end as at) x
cross join lateral (values ('Cost of bad loans', 'Expense', case when p.amount > 0 then 'Debit' else 'Credit' end), ('Set aside for bad loans', 'Asset', case when p.amount > 0 then 'Credit' else 'Debit' end)) as l(head, class, side)
where p.status = 'Completed'
union all
-- The yearly loss of value of equipment, on the last day of the year. Old equipment comes into the books with its first loss.
select e.id, (e.ends_on + time '12:00') at time zone 'Africa/Addis_Ababa', e.ends_on, e.number, 'equipment', e.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, l.amount::numeric(14,2), 'equipment'
from public.equipment_losses e
cross join lateral (values ('Equipment', 'Asset', 'Debit', e.taken_in), ('Equipment owned before', 'Capital', 'Credit', e.taken_in), ('Loss of value of equipment', 'Expense', 'Debit', e.amount), ('Equipment', 'Asset', 'Credit', e.amount)) as l(head, class, side, amount)
where e.status = 'Completed' and l.amount > 0
union all
-- What was missing or too much when a till was counted. The line of the cash itself counts with the costs, so cash reports include it.
select t.id, t.counted_at, (t.counted_at at time zone 'Africa/Addis_Ababa')::date, t.number, 'till', t.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, abs(t.difference)::numeric(14,2), l.kind
from public.till_sessions t
cross join lateral (values (case when t.difference < 0 then 'Cash missing in tills' else 'Cash found too much in tills' end, case when t.difference < 0 then 'Expense' else 'Income' end, case when t.difference < 0 then 'Debit' else 'Credit' end, 'till'),
  ('Cash', 'Asset', case when t.difference < 0 then 'Credit' else 'Debit' end, 'cost')) as l(head, class, side, kind)
where t.status = 'Closed' and t.difference <> 0
union all
-- Entries by hand, approved by a second person. The line of a bank counts with the costs, so cash reports include it.
select j.id, case when j.day = (j.reviewed_at at time zone 'Africa/Addis_Ababa')::date then j.reviewed_at else (j.day + time '12:00') at time zone 'Africa/Addis_Ababa' end, j.day, j.number, 'journal', j.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, l.amount::numeric(14,2), case when l.bank then 'cost' else 'journal' end
from public.ledger_entries j cross join lateral jsonb_to_recordset(j.lines) as l(head text, class text, side text, amount numeric, bank boolean)
where j.status = 'Completed'
union all
-- Shares and loans from the time before this system. The savings of that time are in the transactions above.
select i.id, i.booked_at, (i.booked_at at time zone 'Africa/Addis_Ababa')::date, f.number, 'opening', i.branch_id, i.member_id, i.account_id, l.head, l.class, l.side, i.amount, 'opening'
from public.opening_lines i join public.opening_files f on f.id = i.file_id
cross join lateral (values (case i.kind when 'Shares' then 'Opening balances' else 'Loans to members' end, case i.kind when 'Shares' then 'Capital' else 'Asset' end, 'Debit'), (case i.kind when 'Shares' then 'Share capital' else 'Opening balances' end, 'Capital', 'Credit')) as l(head, class, side)
where i.kind in ('Shares', 'Loan');
revoke all on public.ledger_lines from public, anon, authenticated;

create or replace function public.may_approve_opening(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = any(public.my_gm_branches()), false);
$$;
-- Every row with the member it belongs to and what is wrong with it. Counted again before the money is booked.
create or replace function public.opening_look(p_branch uuid, p_rows jsonb) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare x jsonb; n integer := 0; a public.accounts%rowtype; m public.members%rowtype; w text; k text; v_amt numeric; v_cnt numeric; v_first numeric; v_rate numeric; v_day date; t date := public.business_today(); v_seen text[] := '{}'; v_key text; v_out jsonb := '[]'; s1 numeric := 0; s2 numeric := 0; s3 numeric := 0; v_bad integer := 0;
begin
  for x in select * from jsonb_array_elements(p_rows) loop
    n := n + 1; w := null; a := null; m := null; v_amt := null;
    k := case lower(btrim(coalesce(x->>'kind', ''))) when 'savings' then 'Savings' when 'saving' then 'Savings' when 'shares' then 'Shares' when 'share' then 'Shares' when 'loan' then 'Loan' when 'loans' then 'Loan' end;
    select * into a from public.accounts where account_number = btrim(coalesce(x->>'account', ''));
    if a.id is not null then select * into m from public.members where id = a.member_id; end if;
    if coalesce(x->>'amount', '') ~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then v_amt := (x->>'amount')::numeric; end if;
    if k is null then w := 'The kind must be Savings, Shares or Loan';
    elsif a.id is null or a.branch_id <> p_branch then w := 'There is no account with this number in the branch';
    elsif m.left_at is not null or exists (select 1 from public.member_exits e where e.member_id = m.id and e.kind = 'died' and e.status in ('Waiting', 'Approved', 'Paying', 'Done')) then w := 'This member has left Vertex';
    elsif a.status <> 'Verified' then w := 'The account is not open';
    elsif coalesce(v_amt, 0) <= 0 then w := 'The amount is missing or not a number';
    elsif public.own_loan(m.id) then w := 'This is your own account, so another person must enter it';
    elsif k = 'Savings' then
      if exists (select 1 from public.counted_transactions c where c.account_id = a.id and c.status <> 'Rejected' and c.tx_type <> 'reversal') or a.balance <> 0 then w := 'This account already has payments'; end if;
      v_key := 'S' || a.id;
    elsif k = 'Shares' then
      if coalesce(x->>'shares', '') !~ '^[0-9]{1,7}$' or (x->>'shares')::integer = 0 then w := 'The number of shares is missing';
      elsif a.category = 'Time Deposit' then w := 'Use a savings account for shares';
      else
        v_cnt := (x->>'shares')::numeric;
        if round(v_amt / v_cnt, 2) * v_cnt <> v_amt then w := 'The amount does not fit the number of shares';
        elsif exists (select 1 from public.shares where member_id = m.id and status <> 'Rejected') then w := 'This member already has shares'; end if;
      end if;
      v_key := 'H' || m.id;
    else
      v_first := case when coalesce(x->>'first', '') ~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then (x->>'first')::numeric end;
      v_rate := case when coalesce(x->>'rate', '') ~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' then (x->>'rate')::numeric end;
      begin v_day := nullif(btrim(coalesce(x->>'day', '')), '')::date; exception when others then v_day := null; end;
      if a.category = 'Time Deposit' then w := 'Use a savings account for loans';
      elsif not exists (select 1 from public.register_items where kind = 'loan_product' and status = 'Active' and lower(name) = lower(btrim(coalesce(x->>'product', '')))) then w := 'This loan product is not offered';
      elsif v_first is null or v_first < v_amt then w := 'The first loan amount is missing or smaller than what is still owed';
      elsif v_rate is null then w := 'The interest per year is missing';
      elsif coalesce(x->>'months', '') !~ '^[0-9]{1,3}$' or (x->>'months')::integer not between 1 and 360 then w := 'The months must be 1 to 360';
      elsif v_day is null or v_day > t or v_day < t - 11000 then w := 'The day the loan was paid out is missing or wrong';
      elsif exists (select 1 from public.loans where member_id = m.id and status = 'Written off') then w := 'A loan of this member was written off';
      elsif exists (select 1 from public.loans where member_id = m.id and status = 'Active' and principal = v_first and disbursed_on = v_day) then w := 'This loan is already in the system'; end if;
      v_key := 'L' || m.id || '|' || lower(btrim(coalesce(x->>'product', ''))) || '|' || coalesce(v_first, 0) || '|' || coalesce(v_day::text, '');
    end if;
    if w is null then
      if v_key = any(v_seen) then w := 'This is in the file twice'; else v_seen := v_seen || v_key; end if;
    end if;
    if w is null then
      if k = 'Savings' then s1 := s1 + v_amt; elsif k = 'Shares' then s2 := s2 + v_amt; else s3 := s3 + v_amt; end if;
    else v_bad := v_bad + 1; end if;
    v_out := v_out || jsonb_build_object('line', n, 'kind', coalesce(k, x->>'kind'), 'account', x->>'account', 'member', case when a.branch_id = p_branch then m.full_name end, 'amount', coalesce(v_amt::text, x->>'amount'), 'shares', x->>'shares', 'product', x->>'product', 'first', x->>'first', 'rate', x->>'rate', 'months', x->>'months', 'day', x->>'day', 'problem', w);
  end loop;
  return jsonb_build_object('rows', v_out, 'bad', v_bad, 'savings', s1, 'shares', s2, 'loans', s3);
end $$;
create or replace function public.check_opening(p_branch uuid, p_rows jsonb) returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_staff();
  if p_branch is null or not public.may_write_books(p_branch) then raise exception 'Your access does not include the books of this branch' using errcode = '42501'; end if;
  if not (select opening_on from public.org_settings where id) then raise exception 'Opening balances are switched off in Admin, Transactions' using errcode = '22023'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) not between 1 and 1000 then raise exception 'The file needs 1 to 1,000 rows' using errcode = '22023'; end if;
  return public.opening_look(p_branch, p_rows);
end $$;
create or replace function public.send_opening(p_branch uuid, p_name text, p_rows jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb := public.check_opening(p_branch, p_rows); f public.opening_files%rowtype;
begin
  if (v->>'bad')::integer > 0 then raise exception '% of the rows have a problem. Correct the file first', v->>'bad' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_name, ''))) not between 1 and 120 then raise exception 'The file needs a name' using errcode = '22023'; end if;
  insert into public.opening_files(branch_id, file_name, rows, lines, savings, shares, loans, prepared_by)
  values (p_branch, btrim(p_name), p_rows, jsonb_array_length(p_rows), (v->>'savings')::numeric, (v->>'shares')::numeric, (v->>'loans')::numeric, auth.uid()) returning * into f;
  perform public.notify_users(public.general_manager_of(p_branch) || array(select id from public.profiles where role = 'super_admin' and account_status = 'active'), 'waiting_cost', 'Opening balances to approve', f.number || ', ' || f.lines || ' rows. Open Finance, Opening Balances.', f.id);
  return jsonb_build_object('id', f.id, 'number', f.number);
end $$;
create or replace function public.opening_list(p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_in uuid[];
begin
  perform public.require_staff();
  select coalesce(array_agg(id), '{}') into v_in from public.branches where (p_branch is null or id = p_branch) and (public.may_read_books(id) or public.may_approve_opening(id));
  if cardinality(v_in) = 0 then raise exception 'Your access does not include the books' using errcode = '42501'; end if;
  return jsonb_build_object('on', (select opening_on from public.org_settings where id), 'branch', public.my_branch(), 'write', exists (select 1 from unnest(v_in) b where public.may_write_books(b)),
    'products', (select coalesce(jsonb_agg(name order by name), '[]') from public.register_items where kind = 'loan_product' and status = 'Active'),
    -- What was booked and is not yet explained by cash, bank or other entries.
    'open', (select coalesce(sum(case side when 'Debit' then amount else -amount end), 0) from public.ledger_lines where head = 'Opening balances' and branch_id = any(v_in)),
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'number', f.number, 'branch', b.name, 'name', f.file_name, 'lines', f.lines, 'savings', f.savings, 'shares', f.shares, 'loans', f.loans, 'status', f.status, 'by', p.full_name, 'at', f.prepared_at, 'reviewer', r.full_name, 'decided', f.reviewed_at, 'note', f.review_note,
        'can', f.status = 'Pending' and public.may_approve_opening(f.branch_id) and f.prepared_by is distinct from public.second_person(), 'mine', f.status = 'Pending' and coalesce(f.prepared_by = auth.uid(), false)) order by f.status <> 'Pending', f.prepared_at desc), '[]')
      from public.opening_files f join public.branches b on b.id = f.branch_id left join public.profiles p on p.id = f.prepared_by left join public.profiles r on r.id = f.reviewed_by where f.branch_id = any(v_in)));
end $$;
create or replace function public.opening_rows(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare f public.opening_files%rowtype;
begin
  perform public.require_staff();
  select * into f from public.opening_files where id = p_id;
  if f.id is null or not (public.may_read_books(f.branch_id) or public.may_approve_opening(f.branch_id)) then raise exception 'Your access does not include this file' using errcode = '42501'; end if;
  -- After the decision the rows are only shown, so nothing is checked any more.
  if f.status = 'Pending' then return public.opening_look(f.branch_id, f.rows); end if;
  return jsonb_build_object('bad', 0, 'rows', (select coalesce(jsonb_agg(v || jsonb_build_object('line', i, 'member', (select m.full_name from public.accounts a join public.members m on m.id = a.member_id where a.account_number = btrim(v->>'account') and a.branch_id = f.branch_id)) order by i), '[]') from jsonb_array_elements(f.rows) with ordinality q(v, i)));
end $$;
create or replace function public.review_opening(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare f public.opening_files%rowtype; v jsonb; x jsonb; a public.accounts%rowtype; l public.loans%rowtype; v_tx uuid; v_share uuid; v_me uuid := auth.uid(); n integer := 0; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_amt numeric; v_name text;
  v_claims text := current_setting('request.jwt.claims', true); v_sub text := current_setting('request.jwt.claim.sub', true);
begin
  perform public.require_staff();
  select * into f from public.opening_files where id = p_id for update;
  if f.id is null or f.status <> 'Pending' then raise exception 'This is not waiting for a decision' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse' using errcode = '22023'; end if;
  if not public.may_approve_opening(f.branch_id) and (p_yes or f.prepared_by is distinct from v_me) then raise exception 'The General Manager or a Super Admin decides' using errcode = '42501'; end if;
  if not p_yes then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.opening_files set status = 'Rejected', reviewed_by = v_me, reviewed_at = now(), review_note = v_note where id = f.id;
    perform public.notify_users(array[f.prepared_by], 'result', 'Opening balances refused', f.number || ': ' || v_note, f.id);
    return jsonb_build_object('status', 'Rejected');
  end if;
  if f.prepared_by = public.second_person() then raise exception 'You prepared this file, so another person must approve it' using errcode = '42501'; end if;
  if not (select opening_on from public.org_settings where id) then raise exception 'Opening balances are switched off in Admin, Transactions' using errcode = '22023'; end if;
  -- Nobody can pay into these accounts while the file is checked and booked.
  perform 1 from public.accounts where branch_id = f.branch_id and account_number in (select btrim(q->>'account') from jsonb_array_elements(f.rows) q) order by id for update;
  v := public.opening_look(f.branch_id, f.rows);
  if (v->>'bad')::integer > 0 then
    raise exception 'Row %: %', (select q->>'line' from jsonb_array_elements(v->'rows') q where q->>'problem' is not null limit 1), (select q->>'problem' from jsonb_array_elements(v->'rows') q where q->>'problem' is not null limit 1) using errcode = '22023';
  end if;
  -- No payment happened today, so the rules and limits for payments at the counter do not count here.
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  for x in select * from jsonb_array_elements(v->'rows') loop
    select * into a from public.accounts where account_number = btrim(x->>'account') and branch_id = f.branch_id; v_amt := (x->>'amount')::numeric; v_tx := null; v_share := null; l := null;
    if x->>'kind' = 'Savings' then
      update public.accounts set balance = balance + v_amt, updated_at = now() where id = a.id;
      insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, checker_id, status, narration)
      values ('OPN:' || f.id || ':' || (x->>'line'), encode(digest(a.id::text || '|' || v_amt::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'OPN-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'deposit', v_amt, a.balance, a.balance + v_amt, 'Opening balance', f.number, null, v_me, 'Completed', 'Opening balance') returning id into v_tx;
    elsif x->>'kind' = 'Shares' then
      insert into public.shares(member_id, account_id, branch_id, shares_count, unit_price, status, registered_by)
      values (a.member_id, a.id, a.branch_id, (x->>'shares')::integer, round(v_amt / (x->>'shares')::numeric, 2), 'Verified', f.prepared_by) returning id into v_share;
    else
      select name into v_name from public.register_items where kind = 'loan_product' and status = 'Active' and lower(name) = lower(btrim(x->>'product')) order by code limit 1;
      insert into public.loans(member_id, account_id, branch_id, product_type, principal, interest_rate, term_months, outstanding_balance, paid_out, status, purpose, disbursed_on, interest_from, requested_by, approved_by, gm_approved_by, gm_approved_at)
      values (a.member_id, a.id, a.branch_id, v_name, (x->>'first')::numeric, (x->>'rate')::numeric, (x->>'months')::integer, v_amt, (x->>'first')::numeric, 'Active', 'Opening balance ' || f.number, (x->>'day')::date, public.business_today(), null, v_me, v_me, now()) returning * into l;
      -- Months that passed before today are not charged a penalty here.
      update public.loans set penalty_through = public.loan_months_due(l) where id = l.id;
    end if;
    insert into public.opening_lines(file_id, line, kind, branch_id, member_id, account_id, amount, tx_id, share_id, loan_id) values (f.id, (x->>'line')::integer, x->>'kind', a.branch_id, a.member_id, a.id, v_amt, v_tx, v_share, l.id);
    n := n + 1;
  end loop;
  perform set_config('request.jwt.claims', coalesce(v_claims, ''), true); perform set_config('request.jwt.claim.sub', coalesce(v_sub, ''), true);
  update public.opening_files set status = 'Completed', reviewed_by = v_me, reviewed_at = now(), review_note = v_note where id = f.id;
  perform public.notify_users(array[f.prepared_by], 'result', 'Opening balances booked', f.number || ', ' || n || ' rows.', f.id);
  return jsonb_build_object('status', 'Completed', 'n', n);
end $$;
create or replace function public.save_opening_on(p_on boolean) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if p_on is null then raise exception 'Choose yes or no' using errcode = '22023'; end if;
  update public.org_settings set opening_on = p_on, updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- risk overview ---------- */
create or replace function public.risk_overview(p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); t date := public.business_today(); v_in uuid[]; v_out jsonb;
begin
  if not (public.is_super_admin() or public.has_permission('branch.reports') or public.has_permission('audit.read_only')) then raise exception 'Your access does not include reports' using errcode = '42501'; end if;
  if not public.balances_visible() then raise exception 'Balances are hidden for your access' using errcode = '42501'; end if;
  select coalesce(array_agg(id), '{}') into v_in from public.branches where b is null or id = b;
  with d as (select (date_trunc('month', t) - make_interval(months => i) - interval '1 day')::date as day from generate_series(0, 11) i union select t),
  q as materialized (select l.day, l.class, l.head, l.class = 'Asset' and l.kind in ('deposit', 'withdrawal', 'settlement', 'cost') as liquid, sum(case l.side when 'Debit' then l.amount else -l.amount end) as v from public.ledger_lines l where l.branch_id = any(v_in) group by 1, 2, 3, 4),
  g as (select d.day, coalesce(sum(q.v) filter (where q.liquid), 0) as cash, -coalesce(sum(q.v) filter (where q.class = 'Liability'), 0) as savings, -coalesce(sum(q.v) filter (where q.head = 'Set aside for bad loans'), 0) as aside,
      coalesce(sum(q.v) filter (where q.class = 'Asset'), 0) + greatest(coalesce(sum(q.v) filter (where q.class = 'Transfers'), 0), 0) as assets, -coalesce(sum(q.v) filter (where q.class in ('Capital', 'Income', 'Expense')), 0) as capital,
      coalesce(sum(q.v) filter (where q.class = 'Expense' and q.day >= public.report_start('year', d.day)), 0) as costs, -coalesce(sum(q.v) filter (where q.class = 'Income' and q.day >= public.report_start('year', d.day)), 0) as income
    from d left join q on q.day <= d.day group by d.day),
  o as materialized (select d.day, l.member_id, x.owed, x.days, round(x.owed * coalesce(c.percent, 0) / 100, 2) as need from d cross join lateral public.loans_on(d.day, v_in) x join public.loans l on l.id = x.loan_id left join lateral public.late_group(x.days) c on true
    where not exists (select 1 from public.opening_lines z where z.loan_id = x.loan_id and (z.booked_at at time zone 'Africa/Addis_Ababa')::date > d.day)),
  n as (select day, count(*) as loans, sum(owed) as owed, coalesce(sum(owed) filter (where days >= 30), 0) as late30, coalesce(sum(owed) filter (where days >= 90), 0) as late90, sum(need) as need from o group by day),
  w as (select day, sum(owed) as ten from (select day, sum(owed) as owed, row_number() over (partition by day order by sum(owed) desc) as i from o group by day, member_id) z where i <= 10 group by day)
  select jsonb_agg(jsonb_build_object('day', g.day, 'loans', coalesce(n.loans, 0), 'owed', coalesce(n.owed, 0), 'cash', g.cash, 'savings', g.savings, 'aside', g.aside, 'need', coalesce(n.need, 0), 'assets', g.assets, 'own', g.capital, 'cost', g.costs, 'income', g.income,
    'late30', round(n.late30 * 100 / nullif(n.owed, 0), 1), 'late90', round(n.late90 * 100 / nullif(n.owed, 0), 1), 'ten', round(w.ten * 100 / nullif(n.owed, 0), 1), 'covered', round(g.aside * 100 / nullif(n.need, 0), 1),
    'liquidity', round(g.cash * 100 / nullif(g.savings, 0), 1), 'capital', round(g.capital * 100 / nullif(g.assets, 0), 1), 'costs', round(g.costs * 100 / nullif(g.income, 0), 1)) order by g.day)
  into v_out from g left join n on n.day = g.day left join w on w.day = g.day;
  return jsonb_build_object('limits', (select risk_limits from public.org_settings where id), 'points', v_out, 'branch', case when b is null then 'All branches' else (select name from public.branches where id = b) end);
end $$;
create or replace function public.save_risk_limits(p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare k text; a numeric; z numeric; r jsonb := '{}';
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  foreach k in array array['late30', 'late90', 'ten', 'covered', 'liquidity', 'capital', 'costs'] loop
    if coalesce(p->k->>0, '') !~ '^[0-9]{1,3}(\.[0-9])?$' or coalesce(p->k->>1, '') !~ '^[0-9]{1,3}(\.[0-9])?$' then raise exception 'Every limit is a percent, 0 to 999' using errcode = '22023'; end if;
    a := (p->k->>0)::numeric; z := (p->k->>1)::numeric;
    if (case when k in ('covered', 'liquidity', 'capital') then a < z else a > z end) then raise exception 'Watch must come before Too much risk. Check the two numbers of each line' using errcode = '22023'; end if;
    r := r || jsonb_build_object(k, jsonb_build_array(a, z));
  end loop;
  update public.org_settings set risk_limits = r, updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- payment and receipt vouchers ---------- */
create or replace function public.may_make_voucher(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.may_write_books(p_branch) or public.may_approve_bank(p_branch) or coalesce(p_branch = public.my_branch() and public.has_permission('finance.costs'), false);
$$;
-- Every approved payment or receipt that is not a payment of a member. Those have their own receipt.
create or replace function public.voucher_sources(p_in uuid[], p_from date, p_to date, p_id uuid default null)
returns table(source text, id uuid, branch_id uuid, kind text, ref text, day date, who text, what text, amount numeric, method text, paper text, lines jsonb, prepared_by uuid, prepared_at timestamptz, approved_by uuid, approved_at timestamptz, cancelled boolean) language sql stable security definer set search_path = public as $$
  select 'cost', c.id, c.branch_id, 'Payment', c.number, c.paid_on, c.payee, c.type_name || coalesce(': ' || nullif(c.detail, ''), ''), c.amount, c.method, c.reference,
    jsonb_build_array(jsonb_build_array(case when c.is_asset then 'Equipment' else c.type_name end, c.amount, null), jsonb_build_array(c.method, null, c.amount)), c.prepared_by, c.prepared_at, c.reviewed_by, c.reviewed_at, c.status = 'Cancelled'
  from public.branch_costs c where c.status in ('Completed', 'Cancelled') and c.branch_id = any(p_in) and (p_id is null or c.id = p_id) and c.paid_on between p_from and p_to
  union all
  select 'entry', e.id, e.branch_id, case when n.v > 0 then 'Receipt' else 'Payment' end, e.number, e.day, null, e.reason, abs(n.v), n.names, e.paper,
    (select jsonb_agg(jsonb_build_array(x.head, case when x.side = 'Debit' then x.amount end, case when x.side = 'Credit' then x.amount end) order by x.side desc) from jsonb_to_recordset(e.lines) x(head text, side text, amount numeric)), e.prepared_by, e.prepared_at, e.reviewed_by, e.reviewed_at, exists (select 1 from public.ledger_entries r where r.reverses = e.id and r.status = 'Completed')
  from public.ledger_entries e cross join lateral (select sum(case x.side when 'Debit' then x.amount else -x.amount end) as v, string_agg(distinct x.head, ', ') as names from jsonb_to_recordset(e.lines) x(head text, side text, amount numeric, bank boolean) where x.bank or x.head = 'Cash') n
  where e.status = 'Completed' and n.v <> 0 and e.branch_id = any(p_in) and (p_id is null or e.id = p_id) and e.day between p_from and p_to
  union all
  select 'settlement', s.id, y.branch, case when y.pays then 'Payment' else 'Receipt' end, s.number, (s.reviewed_at at time zone 'Africa/Addis_Ababa')::date, o.name, 'Settlement between branches', s.amount, s.method, s.reference,
    case when y.pays then jsonb_build_array(jsonb_build_array('Transfers between accounts', s.amount, null), jsonb_build_array(s.method, null, s.amount)) else jsonb_build_array(jsonb_build_array(s.method, s.amount, null), jsonb_build_array('Transfers between accounts', null, s.amount)) end, s.prepared_by, s.prepared_at, s.reviewed_by, s.reviewed_at, false
  from public.branch_settlements s cross join lateral (values (s.from_branch, s.to_branch, true), (s.to_branch, s.from_branch, false)) y(branch, other, pays) join public.branches o on o.id = y.other
  where s.status = 'Completed' and y.branch = any(p_in) and (p_id is null or s.id = p_id) and (s.reviewed_at at time zone 'Africa/Addis_Ababa')::date between p_from and p_to;
$$;
create or replace function public.voucher_list(p_branch uuid default null, p_from date default null, p_to date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_in uuid[]; v_to date := coalesce(p_to, public.business_today()); v_from date := coalesce(p_from, date_trunc('month', coalesce(p_to, public.business_today()))::date);
begin
  perform public.require_staff();
  select coalesce(array_agg(id), '{}') into v_in from public.branches where (p_branch is null or id = p_branch) and (public.may_make_voucher(id) or public.may_read_books(id));
  if cardinality(v_in) = 0 then raise exception 'Your access does not include vouchers' using errcode = '42501'; end if;
  if v_from > v_to or v_to - v_from > 400 then raise exception 'Choose a first and a last day, up to 13 months' using errcode = '22023'; end if;
  return jsonb_build_object('from', v_from, 'to', v_to, 'rows', (select coalesce(jsonb_agg(jsonb_build_object('source', s.source, 'id', s.id, 'branch_id', s.branch_id, 'branch', b.name, 'kind', s.kind, 'ref', s.ref, 'day', s.day, 'who', s.who, 'what', s.what, 'amount', s.amount, 'method', s.method, 'cancelled', s.cancelled, 'number', v.number, 'printed', v.printed, 'can', public.may_make_voucher(s.branch_id)) order by s.day desc, s.approved_at desc, s.kind), '[]')
    from public.voucher_sources(v_in, v_from, v_to) s join public.branches b on b.id = s.branch_id left join public.vouchers v on v.source = s.source and v.source_id = s.id and v.branch_id = s.branch_id));
end $$;
-- Gives the number once. Printing again keeps the number and counts the copy.
create or replace function public.make_voucher(p_source text, p_id uuid, p_branch uuid default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare s record; v public.vouchers%rowtype; br public.branches%rowtype; v_year integer; v_seq integer;
begin
  perform public.require_staff();
  if p_branch is null and p_source = 'cost' then select branch_id into p_branch from public.branch_costs where id = p_id; end if;
  if p_branch is null or not public.may_make_voucher(p_branch) then raise exception 'Your access does not include vouchers of this branch' using errcode = '42501'; end if;
  select * into s from public.voucher_sources(array[p_branch], '-infinity', 'infinity', p_id) q where q.source = p_source;
  if s.id is null then raise exception 'There is no approved payment for this voucher' using errcode = '22023'; end if;
  select * into br from public.branches where id = p_branch for update;
  select * into v from public.vouchers where source = p_source and source_id = p_id and branch_id = p_branch for update;
  if v.id is null then
    if s.cancelled then raise exception 'This payment was cancelled' using errcode = '22023'; end if;
    v_year := extract(year from s.day);
    select coalesce(max(seq), 0) + 1 into v_seq from public.vouchers where branch_id = p_branch and kind = s.kind and year = v_year;
    insert into public.vouchers(number, kind, source, source_id, branch_id, year, seq, made_by) values (case s.kind when 'Payment' then 'PV-' else 'RV-' end || br.code || '-' || v_year || '-' || lpad(v_seq::text, 4, '0'), s.kind, p_source, p_id, p_branch, v_year, v_seq, auth.uid()) returning * into v;
  else update public.vouchers set printed = printed + 1 where id = v.id returning * into v; end if;
  return jsonb_build_object('number', v.number, 'kind', v.kind, 'copy', v.printed, 'branch', br.name, 'day', s.day, 'ref', s.ref, 'who', s.who, 'what', s.what, 'amount', s.amount, 'method', s.method, 'paper', s.paper, 'lines', s.lines, 'cancelled', s.cancelled,
    'prepared', (select full_name from public.profiles where id = s.prepared_by), 'prepared_at', s.prepared_at, 'approved', (select full_name from public.profiles where id = s.approved_by), 'approved_at', s.approved_at);
end $$;

/* ---------- existing parts that know about the new ones ---------- */
-- Opening balances are not a payment of today, so the member gets no message about a deposit.
drop trigger if exists trg_tell_people on public.transactions;
create trigger trg_tell_people after insert or update of status on public.transactions for each row when (new.payment_gateway is distinct from 'Opening balance') execute function public.tell_people();
create or replace function public.aml_remember() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'Completed' and new.payment_gateway is distinct from 'Opening balance' and new.tx_type in ('deposit', 'withdrawal', 'transfer') and (tg_op = 'INSERT' or old.status <> 'Completed') then insert into public.aml_queue(tx_id) values (new.id) on conflict do nothing; end if;
  return null;
exception when others then raise warning 'Money laundering checks: %', sqlerrm; return null;
end $$;
-- The members of a loan group stand in for each other, so a group loan needs no other guarantee.
create or replace function public.loan_policy_now(l public.loans) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare n jsonb; v_cover numeric; v_wait integer; v_any boolean;
begin
  n := ((public.loan_policy_check(l.member_id, l.product_type, l.principal, l.term_months, l.interest_rate, null)->'notes') - 'No guarantee is linked') || public.loan_collateral_notes(l.id, false);
  if l.group_id is not null then return n; end if;
  v_cover := public.loan_cover(l.id);
  if v_cover >= l.principal then return n; end if;
  select count(*) filter (where status in ('Asked', 'Offered')), coalesce(bool_or(status = 'Accepted'), false) into v_wait, v_any from public.loan_guarantees where loan_id = l.id;
  return n || to_jsonb(case when v_any then format('The guarantees cover ETB %s. The loan is ETB %s', to_char(v_cover, 'FM999,999,999,990.00'), to_char(l.principal, 'FM999,999,999,990.00'))
    when v_wait > 0 then format('No guarantee is accepted yet. %s wait%s for an answer', v_wait, case when v_wait = 1 then 's' else '' end) else 'No guarantee is linked' end);
exception when sqlstate '22023' then return coalesce(l.policy_notes, '[]'); end $$;
CREATE OR REPLACE FUNCTION public.work_waiting()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid; v_mine uuid[] := public.my_gm_branches(); v_steps jsonb; v_reports jsonb;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  v_reports := jsonb_build_object(
    'reports_mine', (select count(*) from public.daily_reports where user_id = auth.uid() and status in ('Draft', 'Returned'))
      + (select count(*) from public.unit_reports u where u.status in ('Draft', 'Returned') and (auth.uid() = any(public.unit_leaders(u)) or (public.is_super_admin() and cardinality(public.unit_leaders(u)) = 0))),
    'reports_check', (select count(*) from public.daily_reports r where r.status = 'Submitted' and public.may_check_daily(r))
      + (select count(*) from public.unit_reports u where u.status = 'Submitted' and public.may_check_unit(u)));
  v_steps := v_reports || jsonb_build_object(
    'collections', (select count(*) from public.loan_collections c where c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)),
    'exits', (select count(*) from public.member_exits e where e.status in ('Waiting', 'Approved', 'Paying') and public.exit_step(e) is not null),
    'costs', (select count(*) from public.branch_costs c where (c.status = 'Pending' or (c.status = 'Completed' and c.cancel_at is not null)) and public.may_review_cost(c.branch_id, c.amount)),
    'provisions', (select count(*) from public.loan_provisions p where p.status = 'Pending' and public.may_review_provision(p.branch_id)),
    'equipment', (select count(*) from public.equipment_losses e where e.status = 'Pending' and public.may_review_provision(e.branch_id)),
    'wakeups', (select count(*) from public.account_wakeups w where w.status = 'Pending' and w.asked_by is distinct from public.second_person() and public.may_approve_wakeup(w.branch_id) and not public.own_loan(w.member_id)),
    'holds', (select count(*) from public.account_holds h where (h.status = 'Pending' or (h.status = 'Active' and h.end_asked_at is not null)) and public.may_approve_wakeup(h.branch_id) and case when h.status = 'Pending' then h.asked_by else h.end_asked_by end is distinct from public.second_person() and not public.own_loan(h.member_id)),
    'reps', (select count(*) from public.member_representatives r where r.status = 'Pending' and public.may_approve_wakeup(r.branch_id) and r.asked_by is distinct from public.second_person() and not public.own_loan(r.member_id)),
    'standing', (select count(*) from public.standing_orders o where o.status = 'Pending' and public.may_approve_wakeup(o.branch_id) and o.asked_by is distinct from public.second_person() and not public.own_loan(o.member_id)),
    'joint', (select count(*) from public.joint_requests j where j.status = 'Pending' and public.may_approve_wakeup(j.branch_id) and j.asked_by is distinct from public.second_person() and not public.own_loan(j.member_id)),
    'openings', (select count(*) from public.opening_files f where f.status = 'Pending' and public.may_approve_opening(f.branch_id) and f.prepared_by is distinct from public.second_person()),
    'budgets', (select count(*) from public.year_budgets y where y.status = 'Pending' and public.may_approve_budget(y.branch_id) and y.prepared_by is distinct from public.second_person()),
    'aml', (select count(*) from public.aml_cases c where c.status in ('New', 'Suspicious', 'To report') and public.may_aml(c.branch_id) and not public.is_own_member(c.member_id) and not (c.status = 'Suspicious' and coalesce(c.flagged_by = public.second_person(), false))),
    'entries', (select count(*) from public.ledger_entries e where e.status = 'Pending' and e.prepared_by is distinct from public.second_person() and public.may_review_cost(e.branch_id, e.amount)),
    'banks', (select count(*) from public.bank_statements s where s.status = 'Waiting' and public.may_approve_bank(s.branch_id) and coalesce(public.second_person() not in (s.sent_by, s.created_by), true)),
    'topups', (select count(*) from public.loan_topups t where (t.status = 'Committee' and public.may_vote_topup(t)) or (t.status = 'Manager' and public.may_manage_topup(t))
      or (t.status = 'Approved' and public.may_pay_loan(t.branch_id) and coalesce(public.second_person() not in (t.requested_by, t.gm_by), true))),
    'waivers', (select count(*) from public.loan_waivers w where w.status = 'Pending' and w.requested_by is distinct from public.second_person() and public.may_review_waiver(w) and not public.own_loan(w.member_id)),
    'tills', (select count(*) from public.till_moves m where m.status = 'Pending' and m.asked_by is distinct from public.second_person() and public.may_review_move(m))
      + (select count(*) from public.till_sessions s where s.status = 'Counted' and public.may_keep_vault(s.branch_id) and not coalesce(public.second_person() in (s.officer_id, s.counted_by), false)),
    'reserves', case when public.is_super_admin() then (select count(*) from public.year_reserves where status = 'Pending') else 0 end,
    'postings', case when public.is_super_admin() then (select count(*) from public.posting_runs where status = 'Pending') else 0 end,
    'recoveries', (select count(*) from public.collateral_recoveries c where (c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)) or (c.status = 'Approved' and public.may_pay_loan(c.branch_id))),
    'collaterals', (select count(*) from public.collateral_checks c join public.register_items i on i.id = c.item_id where c.status = 'Waiting' and i.status = 'Active' and public.may_approve_collateral(i.branch_id, coalesce((i.data->>'estimated')::numeric, 0)) and ((public.collateral_state(i))->>'can_review')::boolean and ((public.collateral_state(i))->>'ready')::boolean),
    'guarantees', (select count(*) from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.status = 'Offered' and l.status = 'Pending' and public.may_enter_guarantee(g.branch_id)),
    'loans_manager', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is null and (branch_id = any(v_mine) or public.super_stands_in())),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is not null and public.may_pay_loan(branch_id)),
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when branch_approved_at is null then public.super_stands_in() or public.decides_for_branch(branch_id)
      when gm_needed and gm_approved_at is null then branch_id = any(v_mine) or public.super_stands_in() else public.may_pay_loan(branch_id) end));
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return case when cardinality(v_mine) > 0 or public.has_permission('finance.disburse_loan') or public.has_permission('branch.approve') or public.has_permission('cash.vault') or public.has_permission('finance.deposit') or public.has_permission('finance.withdrawal') or public.has_permission('exit.decide') or public.has_permission('exit.check_savings') or public.has_permission('exit.check_loans') or public.has_permission('exit.check_money') then v_steps else v_reports end; end if;
  b := public.report_scope(null);
  return jsonb_build_object(
    'transactions', (select count(*) from public.transactions where status = 'Pending' and (b is null or branch_id = b)),
    'members', (select count(*) from public.members where (kyc_status in ('pending', 'kyc_waiting') or (kyc_status = 'verified' and app_opened_at is not null)) and (b is null or branch_id = b)),
    'accounts', (select count(*) from public.accounts where status in ('New', 'Pending') and (b is null or branch_id = b)),
    'shares', (select count(*) from public.shares where status = 'Pending' and (b is null or branch_id = b))
      + (select count(*) from public.share_requests where status = 'Pending' and pay_from <= public.business_today() and (b is null or branch_id = b)),
    'notices', (select count(*) from public.payment_notices where status = 'waiting' and (b is null or branch_id = b)),
    'transfers', (select count(*) from public.transfer_files where status = 'Pending' and (b is null or branch_id = b)),
    'loans_committee', (select count(*) from public.loans where status = 'Pending' and not (from_app and product_type = 'Instant Credit') and (b is null or branch_id = b)),
    'write_offs', (select count(*) from public.loan_write_offs where status = 'Pending' and (b is null or branch_id = b)),
    -- Not a task of today, so it is shown but does not light the menu.
    'loans_parts', (select count(*) from public.loans l where l.status = 'Active' and public.loan_to_come(l) > 0 and (b is null or l.branch_id = b))) || v_steps;
end; $function$;
create or replace function public.member_requests_waiting() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me uuid := public.second_person();
begin
  perform public.require_staff();
  return (select coalesce(jsonb_agg(to_jsonb(q) order by q.at), '[]') from (
    select 'hold' as kind, h.id, h.member_id, m.full_name as member, a.account_number || ', ' || public.cost_money(h.amount) as what, case when h.status = 'Pending' then 'Confirm the reserved money' else 'Set reserved money free' end as task, p.full_name as by, coalesce(h.end_asked_at, h.asked_at) as at, public.may_approve_wakeup(h.branch_id) and p.id is distinct from v_me and not public.own_loan(h.member_id) as can
      from public.account_holds h join public.members m on m.id = h.member_id join public.accounts a on a.id = h.account_id left join public.profiles p on p.id = case when h.status = 'Pending' then h.asked_by else h.end_asked_by end
      where (h.status = 'Pending' or (h.status = 'Active' and h.end_asked_at is not null)) and (public.may_ask_wakeup(h.branch_id) or public.may_approve_wakeup(h.branch_id))
    union all select 'rep', r.id, r.member_id, m.full_name, r.full_name || ', ' || r.relation, 'Approve the representative', p.full_name, r.asked_at, public.may_approve_wakeup(r.branch_id) and r.asked_by is distinct from v_me and not public.own_loan(r.member_id)
      from public.member_representatives r join public.members m on m.id = r.member_id left join public.profiles p on p.id = r.asked_by where r.status = 'Pending' and (public.may_ask_wakeup(r.branch_id) or public.may_approve_wakeup(r.branch_id))
    union all select 'joint', j.id, j.member_id, m.full_name, a.account_number || ', ' || case when j.ends then 'end' else cardinality(j.holders) + 1 || ' holders' end, case when j.ends then 'End the joint account' else 'Approve the joint account' end, p.full_name, j.asked_at, public.may_approve_wakeup(j.branch_id) and j.asked_by is distinct from v_me and not public.own_loan(j.member_id)
      from public.joint_requests j join public.members m on m.id = j.member_id join public.accounts a on a.id = j.account_id left join public.profiles p on p.id = j.asked_by where j.status = 'Pending' and (public.may_ask_wakeup(j.branch_id) or public.may_approve_wakeup(j.branch_id))) q);
end $$;

do $$ declare f text; begin
  foreach f in array array['can_sign(uuid)', 'joint_people(uuid)', 'ask_joint(jsonb)', 'review_joint(uuid, boolean, text)', 'joint_page(uuid)', 'joint_now(uuid)', 'pay_joint(uuid[], boolean, text, text, uuid, numeric, uuid, text, text, text)', 'guard_joint()', 'guard_joint_exit()', 'end_joint_of_account()', 'may_use_groups(uuid)', 'may_see_groups(uuid)', 'group_late(uuid, uuid)', 'group_list(uuid)', 'group_page(uuid)', 'group_join(uuid, text, boolean, text)', 'group_leave(uuid, uuid, text)', 'group_lead(uuid, uuid)', 'group_apply(jsonb)', 'guard_group_loan()', 'save_group_rules(jsonb)', 'staff_results(uuid, date)', 'target_page(uuid, date)', 'save_targets(uuid, uuid, date, jsonb)', 'may_approve_opening(uuid)', 'opening_look(uuid, jsonb)', 'check_opening(uuid, jsonb)', 'send_opening(uuid, text, jsonb)', 'opening_list(uuid)', 'opening_rows(uuid)', 'review_opening(uuid, boolean, text)', 'save_opening_on(boolean)', 'risk_overview(uuid)', 'save_risk_limits(jsonb)', 'may_make_voucher(uuid)', 'voucher_sources(uuid[], date, date, uuid)', 'voucher_list(uuid, date, date)', 'make_voucher(text, uuid, uuid)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon, authenticated'; execute 'grant execute on function public.' || f || ' to service_role';
  end loop;
  foreach f in array array['ask_joint(jsonb)', 'review_joint(uuid, boolean, text)', 'joint_page(uuid)', 'joint_now(uuid)', 'pay_joint(uuid[], boolean, text, text, uuid, numeric, uuid, text, text, text)', 'group_list(uuid)', 'group_page(uuid)', 'group_join(uuid, text, boolean, text)', 'group_leave(uuid, uuid, text)', 'group_lead(uuid, uuid)', 'group_apply(jsonb)', 'save_group_rules(jsonb)', 'target_page(uuid, date)', 'save_targets(uuid, uuid, date, jsonb)', 'check_opening(uuid, jsonb)', 'send_opening(uuid, text, jsonb)', 'opening_list(uuid)', 'opening_rows(uuid)', 'review_opening(uuid, boolean, text)', 'save_opening_on(boolean)', 'risk_overview(uuid)', 'save_risk_limits(jsonb)', 'voucher_list(uuid, date, date)', 'make_voucher(text, uuid, uuid)'] loop
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;
notify pgrst, 'reload schema';
