-- Real figures for every staff screen: menu counters, dashboard, ledger, reports and ticket audit,
-- plus storage for the lists that staff type in (loan products, collateral, groups, charges, assets).
-- Every function limits the answer to the person's own branch; a Super Admin sees all branches.
-- Idempotent: safe to re-run.

/* ---------- who may see what ---------- */
-- The branch a person may read. Null means every branch (Super Admin only).
create or replace function public.report_scope(p_branch uuid)
returns uuid language plpgsql stable security definer set search_path = public as $$
declare me record;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  if public.is_super_admin() then return p_branch; end if;
  if me.branch_id is null or not public.has_permission('members.view_branch') then
    raise exception 'Your access does not include the figures of a branch' using errcode = '42501';
  end if;
  if p_branch is not null and p_branch <> me.branch_id then
    raise exception 'You can only see your own branch' using errcode = '42501';
  end if;
  return me.branch_id;
end; $$;

create or replace function public.balances_visible()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or not (select hide_balances from public.org_settings where id) or public.has_permission('finance.view_balance');
$$;

/* ---------- lists that staff keep ---------- */
create table if not exists public.register_items (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('loan_product', 'loan_category', 'collateral_category', 'collateral', 'loan_group', 'charge', 'asset')),
  branch_id uuid references public.branches(id) on delete restrict,
  code text not null,
  name text not null,
  data jsonb not null default '{}'::jsonb,
  status text not null default 'Active' check (status in ('Active', 'Inactive')),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now(),
  unique (kind, code)
);
alter table public.register_items enable row level security;
revoke all on public.register_items from anon, authenticated;
grant select on public.register_items to authenticated;
grant select, insert, update, delete on public.register_items to service_role;
drop policy if exists register_items_select on public.register_items;
create policy register_items_select on public.register_items for select to authenticated using (
  public.is_super_admin() or exists (select 1 from public.current_active_profile() p
    where p.role <> 'customer' and (register_items.branch_id is null or register_items.branch_id = p.branch_id)));
drop trigger if exists trg_audit on public.register_items;
create trigger trg_audit after insert or update on public.register_items
  for each row execute function public.write_audit_log('List item');

-- The four products the loan form already used, so loans can still be requested.
insert into public.register_items(kind, code, name, data) values
  ('loan_product', 'SALARY', 'Salary Loan', '{"rate": 12}'), ('loan_product', 'SME', 'SME Growth Loan', '{"rate": 14}'),
  ('loan_product', 'HOUSING', 'Housing Micro-Loan', '{"rate": 11}'), ('loan_product', 'EMERGENCY', 'Emergency Loan', '{"rate": 10}')
on conflict (kind, code) do nothing;

create or replace function public.save_register_item(p_id uuid, p_kind text, p_data jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare me record; r public.register_items%rowtype; v_keys text[]; v_need text[] := '{}'; v_extra jsonb := '{}'; k text; x text; v_branch uuid; v_id uuid;
  c_num constant text[] := array['rate', 'max_ltv', 'amount', 'estimated', 'max_members', 'opening', 'depreciation'];
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  if p_id is not null then
    select * into r from public.register_items where id = p_id for update;
    if not found then raise exception 'Not found' using errcode = '22023'; end if;
    p_kind := r.kind;
  end if;
  case p_kind
    when 'loan_product' then v_keys := '{category,rate}'; v_need := '{rate}';
    when 'loan_category' then v_keys := '{description}';
    when 'collateral_category' then v_keys := '{max_ltv}';
    when 'charge' then v_keys := '{applies,type,amount}'; v_need := '{amount}';
    when 'asset' then v_keys := '{opening,depreciation,method,rate}'; v_need := '{opening}';
    when 'collateral' then v_keys := '{category,owner,estimated,insurance}'; v_need := '{owner,estimated}';
    when 'loan_group' then v_keys := '{max_members,guarantee}'; v_need := '{max_members}';
    else raise exception 'Unknown list' using errcode = '22023';
  end case;
  if not public.is_super_admin() then
    if p_kind not in ('collateral', 'loan_group') then raise exception 'Only a Super Admin can change this list' using errcode = '42501'; end if;
    if not public.has_permission('loans.process_branch') then raise exception 'Your access does not include loans' using errcode = '42501'; end if;
    if p_id is not null and r.branch_id is distinct from me.branch_id then raise exception 'This belongs to another branch' using errcode = '42501'; end if;
    v_branch := me.branch_id;
  else
    v_branch := coalesce(nullif(p_data->>'branch_id', '')::uuid, r.branch_id);
  end if;
  if p_kind in ('collateral', 'loan_group', 'asset') and v_branch is null then raise exception 'Choose the branch' using errcode = '22023'; end if;
  if p_kind not in ('collateral', 'loan_group', 'asset') then v_branch := null; end if;

  r.code := upper(btrim(coalesce(p_data->>'code', r.code, ''))); r.name := btrim(coalesce(p_data->>'name', r.name, ''));
  if r.code !~ '^[A-Z0-9][A-Z0-9 ./_-]{0,29}$' then raise exception 'The code needs 1 to 30 letters or numbers' using errcode = '22023'; end if;
  if r.name = '' or length(r.name) > 100 then raise exception 'The name is required (up to 100 characters)' using errcode = '22023'; end if;
  if p_kind = 'loan_product' and r.name ~ '[()%]' then raise exception 'The product name cannot contain brackets or a percent sign' using errcode = '22023'; end if;
  foreach k in array v_keys loop
    x := btrim(coalesce(p_data->>k, r.data->>k, ''));
    if x = '' then
      if k = any(v_need) then raise exception 'Fill in: %', replace(k, '_', ' ') using errcode = '22023'; end if;
      continue;
    end if;
    if length(x) > 100 then raise exception 'Text is too long (up to 100 characters)' using errcode = '22023'; end if;
    if k = any(c_num) then
      if x !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception '% must be a number of 0 or more', initcap(replace(k, '_', ' ')) using errcode = '22023'; end if;
      if k in ('rate', 'max_ltv') and x::numeric > 100 then raise exception 'A percentage cannot be above 100' using errcode = '22023'; end if;
      v_extra := v_extra || jsonb_build_object(k, x::numeric);
    else v_extra := v_extra || jsonb_build_object(k, x); end if;
  end loop;
  if v_extra->>'type' = 'Percentage' and (v_extra->>'amount')::numeric > 100 then raise exception 'A percentage cannot be above 100' using errcode = '22023'; end if;
  r.status := coalesce(p_data->>'status', r.status, 'Active');
  if exists (select 1 from public.register_items i where i.kind = p_kind and i.code = r.code and i.id is distinct from p_id) then
    raise exception 'The code % is already used', r.code using errcode = '22023';
  end if;
  if p_id is null then
    insert into public.register_items(kind, branch_id, code, name, data, status, created_by, updated_by)
    values (p_kind, v_branch, r.code, r.name, v_extra, r.status, auth.uid(), auth.uid()) returning id into v_id;
  else
    update public.register_items set branch_id = v_branch, code = r.code, name = r.name, data = v_extra, status = r.status,
      updated_by = auth.uid(), updated_at = now() where id = p_id returning id into v_id;
  end if;
  return v_id;
end; $$;

/* ---------- loans keep their purpose and collateral ---------- */
alter table public.loans add column if not exists purpose text check (length(purpose) <= 300);
alter table public.loans add column if not exists collateral_id uuid references public.register_items(id) on delete restrict;
drop function if exists public.create_loan_application(uuid, text, numeric, integer, numeric);
create or replace function public.create_loan_application(
  p_account_id uuid, p_product_type text, p_principal numeric, p_term_months integer,
  p_interest_rate numeric default 9.5, p_purpose text default null, p_collateral uuid default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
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
  if length(p_purpose) > 300 then raise exception 'The purpose can have up to 300 characters' using errcode = '22023'; end if;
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
  if p_collateral is not null and not exists (select 1 from public.register_items i
      where i.id = p_collateral and i.kind = 'collateral' and i.status = 'Active' and i.branch_id = a.branch_id) then
    raise exception 'This collateral is not registered in the branch of the account' using errcode = '22023';
  end if;
  insert into public.loans(member_id, account_id, branch_id, product_type, principal, interest_rate, term_months, outstanding_balance, status, purpose, collateral_id)
  values (a.member_id, a.id, a.branch_id, btrim(p_product_type), p_principal, p_interest_rate, p_term_months, p_principal, 'Pending',
    nullif(btrim(p_purpose), ''), p_collateral)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'Pending');
end; $$;

/* ---------- ledger worked out from posted transactions ---------- */
-- Two lines per completed transaction, so debits always equal credits. Not readable from the browser.
create or replace view public.ledger_lines as
select t.id as tx_id, t.created_at, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, t.tx_ref, t.tx_type,
  t.branch_id, t.member_id, t.account_id, l.head, l.class, l.side, t.amount
from public.transactions t
join public.accounts a on a.id = t.account_id
cross join lateral (values
  (case t.tx_type when 'deposit' then coalesce(t.payment_gateway, 'Cash') when 'withdrawal' then coalesce(t.payment_gateway, 'Cash')
     when 'transfer' then 'Transfers between accounts' when 'share_purchase' then 'Share capital' when 'fee' then 'Fee income' else 'Loans to members' end,
   case t.tx_type when 'share_purchase' then 'Capital' when 'fee' then 'Income' when 'transfer' then 'Transfers' else 'Asset' end,
   case when t.tx_type in ('deposit', 'loan_disbursement') or (t.tx_type = 'transfer' and t.balance_after > t.balance_before) then 'Debit' else 'Credit' end),
  ('Savings: ' || a.category, 'Liability',
   case when t.tx_type in ('deposit', 'loan_disbursement') or (t.tx_type = 'transfer' and t.balance_after > t.balance_before) then 'Credit' else 'Debit' end)
) as l(head, class, side)
where t.status = 'Completed';
revoke all on public.ledger_lines from public, anon, authenticated;

/* ---------- balances now come with money in and out ---------- */
create or replace function public.account_balances(p_ids uuid[] default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; v_super boolean := public.is_super_admin(); v_staff boolean;
begin
  select * into me from public.current_active_profile();
  if not found then raise exception 'Inactive or unauthorized user' using errcode = '42501'; end if;
  v_staff := public.has_permission('members.view_branch') and public.balances_visible();
  return coalesce((with a as (select x.* from public.accounts x
      where (p_ids is null or x.id = any(p_ids))
        and (v_super or (v_staff and x.branch_id = me.branch_id)
             or exists (select 1 from public.members m where m.id = x.member_id and m.user_id = auth.uid()))),
    s as (select t.account_id, sum(t.amount) filter (where t.balance_after > t.balance_before) as money_in,
        sum(t.amount) filter (where t.balance_after < t.balance_before) as money_out
      from public.transactions t join a on a.id = t.account_id where t.status = 'Completed' group by 1)
    select jsonb_object_agg(a.id, jsonb_build_object('balance', a.balance, 'reserved', a.reserved_fund,
      'in', coalesce(s.money_in, 0), 'out', coalesce(s.money_out, 0)))
    from a left join s on s.account_id = a.id), '{}'::jsonb);
end; $$;

/* ---------- menu counters ---------- */
create or replace function public.work_waiting()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return '{}'::jsonb; end if;
  b := public.report_scope(null);
  return jsonb_build_object(
    'transactions', (select count(*) from public.transactions where status = 'Pending' and (b is null or branch_id = b)),
    'members', (select count(*) from public.members where kyc_status in ('pending', 'kyc_waiting') and (b is null or branch_id = b)),
    'accounts', (select count(*) from public.accounts where status in ('New', 'Pending') and (b is null or branch_id = b)),
    'shares', (select count(*) from public.shares where status = 'Pending' and (b is null or branch_id = b)),
    'loans_committee', (select count(*) from public.loans where status = 'Pending' and (b is null or branch_id = b)),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and (b is null or branch_id = b)));
end; $$;

-- Names of colleagues, to show who registered or approved something.
create or replace function public.staff_names()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  return coalesce((select jsonb_object_agg(id, full_name) from public.profiles
    where role <> 'customer' and (public.is_super_admin() or branch_id = me.branch_id or role = 'super_admin')), '{}'::jsonb);
end; $$;

/* ---------- dashboard and module overviews ---------- */
create or replace function public.live_summary(p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); v_bal boolean := public.balances_visible(); d date := public.business_today(); m0 date := date_trunc('month', d)::date;
begin
  return jsonb_build_object('today', d, 'balances', v_bal, 'waiting', public.work_waiting(),
    'members', (select jsonb_build_object('total', count(*), 'verified', count(*) filter (where kyc_status = 'verified'),
        'pending', count(*) filter (where kyc_status = 'pending'), 'kyc_waiting', count(*) filter (where kyc_status = 'kyc_waiting'),
        'rejected', count(*) filter (where kyc_status = 'rejected'),
        'today', count(*) filter (where x.day = d), 'today_fayda', count(*) filter (where x.day = d and channel = 'fayda'),
        'today_phone', count(*) filter (where x.day = d and channel = 'phone'), 'today_manual', count(*) filter (where x.day = d and channel = 'manual'),
        'fayda', count(*) filter (where channel = 'fayda'), 'phone', count(*) filter (where channel = 'phone'), 'manual', count(*) filter (where channel = 'manual'),
        'login', count(user_id),
        'no_photo', count(*) filter (where not exists (select 1 from public.kyc_documents k where k.member_id = x.id and k.doc_type = 'photo')),
        'no_signature', count(*) filter (where not exists (select 1 from public.kyc_documents k where k.member_id = x.id and k.doc_type = 'signature')))
      from (select mm.*, (mm.created_at at time zone 'Africa/Addis_Ababa')::date as day from public.members mm where b is null or mm.branch_id = b) x),
    'accounts', coalesce((select jsonb_agg(to_jsonb(q) order by q.category, q.status) from (select category, status, count(*) as n,
        case when v_bal then sum(balance) end as balance from public.accounts where b is null or branch_id = b group by 1, 2) q), '[]'),
    'shares', coalesce((select jsonb_agg(to_jsonb(q) order by q.category, q.status) from (select category, status, count(*) as n, sum(shares_count) as shares,
        sum(total_amount) as amount, coalesce(sum(total_amount) filter (where created_at >= m0::timestamp at time zone 'Africa/Addis_Ababa'), 0) as this_month
        from public.shares where b is null or branch_id = b group by 1, 2) q), '[]'),
    'loans', coalesce((select jsonb_agg(to_jsonb(q) order by q.product, q.status) from (select product_type as product, status, count(*) as n,
        sum(principal) as principal, sum(outstanding_balance) as outstanding from public.loans where b is null or branch_id = b group by 1, 2) q), '[]'),
    -- A transfer has two ledger rows; it is counted once, on the sending side.
    'transactions', coalesce((select jsonb_agg(to_jsonb(q) order by q.type, q.status, q.channel) from (select tx_type as type, status, coalesce(payment_gateway, 'Internal') as channel,
        count(*) as n, sum(amount) as amount, count(*) filter (where day = d) as n_today, coalesce(sum(amount) filter (where day = d), 0) as today
        from (select t.*, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day from public.transactions t
          where (b is null or t.branch_id = b) and not (t.tx_type = 'transfer' and t.balance_after > t.balance_before)) t group by 1, 2, 3) q), '[]'),
    'days', (select jsonb_agg(to_jsonb(q) order by q.at) from (select g::date as at,
        (select count(*) from public.members m where (b is null or m.branch_id = b) and (m.created_at at time zone 'Africa/Addis_Ababa')::date = g::date) as members, t.dep, t.wd
        from generate_series(d - 6, d, interval '1 day') g cross join lateral (select coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as dep,
          coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as wd from public.transactions x where status = 'Completed' and (b is null or branch_id = b)
          and created_at >= g::timestamp at time zone 'Africa/Addis_Ababa' and created_at < (g + interval '1 day')::timestamp at time zone 'Africa/Addis_Ababa') t) q),
    'months', (select jsonb_agg(to_jsonb(q) order by q.at) from (select g::date as at,
        (select count(*) from public.members m where (b is null or m.branch_id = b) and m.created_at >= g::timestamp at time zone 'Africa/Addis_Ababa'
          and m.created_at < (g + interval '1 month')::timestamp at time zone 'Africa/Addis_Ababa') as members, t.dep, t.wd
        from generate_series(m0 - interval '11 months', m0, interval '1 month') g cross join lateral (select coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as dep,
          coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as wd from public.transactions x where status = 'Completed' and (b is null or branch_id = b)
          and created_at >= g::timestamp at time zone 'Africa/Addis_Ababa' and created_at < (g + interval '1 month')::timestamp at time zone 'Africa/Addis_Ababa') t) q),
    'branches', coalesce((select jsonb_agg(to_jsonb(q) order by q.members desc, q.name) from (select br.name, br.code,
        (select count(*) from public.members m where m.branch_id = br.id) as members,
        (select count(*) from public.members m where m.branch_id = br.id and m.kyc_status = 'verified') as verified
        from public.branches br where br.is_active and (b is null or br.id = b)) q), '[]'),
    'recent', coalesce((select jsonb_agg(to_jsonb(q) order by q.created_at desc) from (select m.member_number as number, m.full_name as name, m.phone, m.channel, m.kyc_status as status,
        m.created_at, br.name as branch from public.members m join public.branches br on br.id = m.branch_id where b is null or m.branch_id = b order by m.created_at desc limit 10) q), '[]'),
    'committee', jsonb_build_object('quorum', coalesce((select required_quorum from public.approval_policies where policy_key = 'default_high_value'), 2),
      'people', coalesce((select jsonb_agg(p.full_name order by p.full_name) from public.committee_members c join public.profiles p on p.id = c.user_id
        where c.is_active and (b is null or c.branch_id is null or c.branch_id = b)), '[]')));
end; $$;

/* ---------- ticket audit ---------- */
create table if not exists public.transaction_checks (
  transaction_id uuid primary key references public.transactions(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  tx_ref text not null,
  result text not null check (result in ('Audited', 'Discrepant')),
  note text check (length(note) <= 300),
  checked_by uuid references public.profiles(id) on delete set null,
  checked_at timestamptz not null default now()
);
alter table public.transaction_checks enable row level security;
revoke all on public.transaction_checks from anon, authenticated;
grant select, insert, update, delete on public.transaction_checks to service_role;
drop trigger if exists trg_audit on public.transaction_checks;
create trigger trg_audit after insert or update on public.transaction_checks
  for each row execute function public.write_audit_log('Ticket check');

create or replace function public.audit_overview(p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch);
begin
  if not (public.is_super_admin() or public.has_permission('audit.read_only')) then raise exception 'Your access does not include auditing' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(q) order by q.type) from (select t.tx_type as type, count(*) as total,
      count(*) filter (where c.result = 'Audited') as exact, count(*) filter (where c.result = 'Discrepant') as discrepant
    from public.transactions t left join public.transaction_checks c on c.transaction_id = t.id
    where t.status = 'Completed' and (b is null or t.branch_id = b) group by 1) q), '[]');
end; $$;

create or replace function public.audit_list(p_state text, p_type text, p_branch uuid default null, p_search text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); v_bal boolean := public.balances_visible(); q text := '%' || replace(replace(replace(coalesce(btrim(p_search), ''), '\', '\\'), '%', '\%'), '_', '\_') || '%';
begin
  if not (public.is_super_admin() or public.has_permission('audit.read_only')) then raise exception 'Your access does not include auditing' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.at desc) from (select t.id, t.tx_ref as ref, t.created_at as at, m.full_name as member, a.account_number as account, t.amount,
      t.balance_after >= t.balance_before as money_in, case when v_bal then t.balance_before end as before, case when v_bal then t.balance_after end as after,
      mk.full_name as maker, ck.full_name as checker, c.result, c.note, au.full_name as auditor,
      auth.uid() is not distinct from t.maker_id or auth.uid() is not distinct from t.checker_id as own
    from public.transactions t join public.members m on m.id = t.member_id join public.accounts a on a.id = t.account_id
    left join public.profiles mk on mk.id = t.maker_id left join public.profiles ck on ck.id = t.checker_id
    left join public.transaction_checks c on c.transaction_id = t.id left join public.profiles au on au.id = c.checked_by
    where t.status = 'Completed' and t.tx_type = p_type and coalesce(c.result, 'Unaudited') = p_state and (b is null or t.branch_id = b)
      and (t.tx_ref || ' ' || m.full_name || ' ' || a.account_number) ilike q
    order by t.created_at desc limit 200) x), '[]');
end; $$;

create or replace function public.check_transaction(p_tx uuid, p_result text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare t public.transactions%rowtype; v_note text := nullif(btrim(p_note), '');
begin
  if not (public.is_super_admin() or public.has_permission('audit.read_only')) then raise exception 'Your access does not include auditing' using errcode = '42501'; end if;
  if p_result is null or p_result not in ('Audited', 'Discrepant') then raise exception 'Unknown result' using errcode = '22023'; end if;
  select * into t from public.transactions where id = p_tx;
  if not found or t.status <> 'Completed' then raise exception 'Only completed transactions can be audited' using errcode = '22023'; end if;
  perform public.report_scope(t.branch_id);
  if auth.uid() in (t.maker_id, t.checker_id) then raise exception 'You posted or approved this transaction, so another person must audit it' using errcode = '42501'; end if;
  if p_result = 'Discrepant' and v_note is null then raise exception 'Say what is different from the ticket' using errcode = '22023'; end if;
  insert into public.transaction_checks(transaction_id, branch_id, tx_ref, result, note, checked_by) values (t.id, t.branch_id, t.tx_ref, p_result, v_note, auth.uid())
  on conflict (transaction_id) do update set result = excluded.result, note = excluded.note, checked_by = excluded.checked_by, checked_at = now();
end; $$;

/* ---------- reports ---------- */
-- {"columns": [["Name","text"],["Amount","money"]], "rows": [[...]], "total": [...], "cut": false}
create or replace function public.run_report(p_id text, p_branch uuid default null, p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); v_to date := coalesce(p_to, public.business_today()); v_from date := coalesce(p_from, date_trunc('month', coalesce(p_to, public.business_today()))::date);
  a timestamptz; z timestamptz; c jsonb; r jsonb; tot jsonb; v_full boolean := public.is_super_admin() or public.has_permission('branch.reports') or public.has_permission('audit.read_only'); v_max constant integer := 1000;
begin
  if not v_full and not (p_id = 'cash_officer' and (public.has_permission('finance.deposit') or public.has_permission('finance.withdrawal'))) then
    raise exception 'Your access does not include reports' using errcode = '42501';
  end if;
  if v_from > v_to then raise exception 'The first date must be before the last date' using errcode = '22023'; end if;
  if p_id in ('trial', 'savings', 'top_savers', 'branches') and not public.balances_visible() then
    raise exception 'Balances are hidden for your access' using errcode = '42501';
  end if;
  a := v_from::timestamp at time zone 'Africa/Addis_Ababa'; z := (v_to + 1)::timestamp at time zone 'Africa/Addis_Ababa';

  if p_id = 'trial' then
    c := '[["Account","text"],["Group","text"],["Debit (ETB)","money"],["Credit (ETB)","money"]]';
    with q as (select head, class, sum(case side when 'Debit' then amount else -amount end) as net from public.ledger_lines
      where created_at < z and (b is null or branch_id = b) group by 1, 2)
    select jsonb_agg(jsonb_build_array(head, class, greatest(net, 0), greatest(-net, 0)) order by class, head), jsonb_build_array('Total', '', sum(greatest(net, 0)), sum(greatest(-net, 0)))
      into r, tot from q where net <> 0;
  elsif p_id = 'movement' then
    c := '[["Date","date"],["Account","text"],["Group","text"],["Debit (ETB)","money"],["Credit (ETB)","money"]]';
    with q as (select day, head, class, coalesce(sum(amount) filter (where side = 'Debit'), 0) as dr, coalesce(sum(amount) filter (where side = 'Credit'), 0) as cr
      from public.ledger_lines where created_at >= a and created_at < z and (b is null or branch_id = b) group by 1, 2, 3)
    select (select jsonb_agg(jsonb_build_array(day, head, class, dr, cr) order by day desc, class, head) from (select * from q order by day desc, class, head limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', coalesce(sum(dr), 0), coalesce(sum(cr), 0)) from q) into r, tot;
  elsif p_id = 'journal' then
    c := '[["Time","time"],["Reference","text"],["Account","text"],["Member","text"],["Branch","text"],["Debit (ETB)","money"],["Credit (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(created_at, tx_ref, head, full_name, name, dr, cr) order by created_at desc, tx_ref, dr desc nulls last) into r from (
      select l.created_at, l.tx_ref, l.head, m.full_name, br.name, case side when 'Debit' then amount end as dr, case side when 'Credit' then amount end as cr
      from public.ledger_lines l join public.members m on m.id = l.member_id join public.branches br on br.id = l.branch_id
      where l.created_at >= a and l.created_at < z and (b is null or l.branch_id = b) order by l.created_at desc, l.tx_ref limit v_max + 1) q;
  elsif p_id = 'cash_channel' then
    c := '[["Channel","text"],["Before (ETB)","money"],["Money in (ETB)","money"],["Money out (ETB)","money"],["Now (ETB)","money"]]';
    with q as (select head, coalesce(sum(case side when 'Debit' then amount else -amount end) filter (where created_at < a), 0) as o,
        coalesce(sum(amount) filter (where created_at >= a and side = 'Debit'), 0) as i, coalesce(sum(amount) filter (where created_at >= a and side = 'Credit'), 0) as w
      from public.ledger_lines where tx_type in ('deposit', 'withdrawal') and class = 'Asset' and created_at < z and (b is null or branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(head, o, i, w, o + i - w) order by head), jsonb_build_array('Total', sum(o), sum(i), sum(w), sum(o + i - w)) into r, tot from q;
  elsif p_id = 'cash_officer' then
    c := '[["Officer","text"],["Branch","text"],["Cash deposits","num"],["Cash in (ETB)","money"],["Cash withdrawals","num"],["Cash out (ETB)","money"],["Net cash (ETB)","money"]]';
    with q as (select coalesce(p.full_name, 'Not recorded') as who, br.name, count(*) filter (where tx_type = 'deposit') as dn, coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as d,
        count(*) filter (where tx_type = 'withdrawal') as wn, coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as w
      from public.transactions t left join public.profiles p on p.id = t.maker_id join public.branches br on br.id = t.branch_id
      where t.status = 'Completed' and t.payment_gateway = 'Cash' and t.tx_type in ('deposit', 'withdrawal') and t.created_at >= a and t.created_at < z
        and (b is null or t.branch_id = b) and (v_full or t.maker_id = auth.uid()) group by t.maker_id, 1, 2)
    select jsonb_agg(jsonb_build_array(who, name, dn, d, wn, w, d - w) order by who), jsonb_build_array('Total', '', sum(dn), sum(d), sum(wn), sum(w), sum(d - w)) into r, tot from q;
  elsif p_id = 'income' then
    c := '[["Month","month"],["Income","text"],["Entries","num"],["Amount (ETB)","money"]]';
    with q as (select date_trunc('month', day)::date as mon, head, count(*) as n, sum(amount) as amt from public.ledger_lines
      where class = 'Income' and created_at >= a and created_at < z and (b is null or branch_id = b) group by 1, 2)
    select jsonb_agg(jsonb_build_array(mon, head, n, amt) order by mon desc, head), jsonb_build_array('Total', '', sum(n), sum(amt)) into r, tot from q;
  elsif p_id = 'savings' then
    c := '[["Account category","text"],["Accounts","num"],["Active","num"],["Balance (ETB)","money"]]';
    with q as (select category, count(*) as n, count(*) filter (where status = 'Verified') as v, sum(balance) as bal from public.accounts where b is null or branch_id = b group by 1)
    select jsonb_agg(jsonb_build_array(category, n, v, bal) order by category), jsonb_build_array('Total', sum(n), sum(v), sum(bal)) into r, tot from q;
  elsif p_id = 'top_savers' then
    c := '[["Account","text"],["Member","text"],["Member number","text"],["Category","text"],["Status","text"],["Reserved (ETB)","money"],["Balance (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(account_number, full_name, member_number, category, status, reserved_fund, balance) order by balance desc) into r from (
      select x.account_number, m.full_name, m.member_number, x.category, x.status, x.reserved_fund, x.balance from public.accounts x join public.members m on m.id = x.member_id
      where b is null or x.branch_id = b order by x.balance desc limit v_max + 1) q;
  elsif p_id = 'branches' then
    c := '[["Branch","text"],["Members","num"],["Verified","num"],["Accounts","num"],["Savings (ETB)","money"],["Share capital (ETB)","money"],["Loans outstanding (ETB)","money"]]';
    with q as (select br.name, (select count(*) from public.members m where m.branch_id = br.id) as m, (select count(*) from public.members m where m.branch_id = br.id and m.kyc_status = 'verified') as v,
        x.n, x.s, (select coalesce(sum(total_amount), 0) from public.shares s where s.branch_id = br.id and s.status = 'Verified') as sh,
        (select coalesce(sum(outstanding_balance), 0) from public.loans l where l.branch_id = br.id and l.status = 'Active') as l
      from public.branches br cross join lateral (select count(*) as n, coalesce(sum(balance), 0) as s from public.accounts y where y.branch_id = br.id) x where b is null or br.id = b)
    select jsonb_agg(jsonb_build_array(name, m, v, n, s, sh, l) order by name), jsonb_build_array('Total', sum(m), sum(v), sum(n), sum(s), sum(sh), sum(l)) into r, tot from q;
  elsif p_id in ('loan_status', 'loan_product', 'loan_gender') then
    c := jsonb_build_array(jsonb_build_array(case p_id when 'loan_status' then 'Status' when 'loan_product' then 'Product' else 'Gender' end, 'text'),
      '["Loans","num"]'::jsonb, '["Requested (ETB)","money"]'::jsonb, '["Paid out (ETB)","money"]'::jsonb, '["Outstanding (ETB)","money"]'::jsonb);
    with q as (select case p_id when 'loan_status' then l.status when 'loan_product' then l.product_type else coalesce(m.gender, 'Not recorded') end as k, count(*) as n, sum(l.principal) as p,
        coalesce(sum(l.principal) filter (where l.status in ('Active', 'Closed')), 0) as d, coalesce(sum(l.outstanding_balance) filter (where l.status = 'Active'), 0) as o
      from public.loans l join public.members m on m.id = l.member_id where l.created_at < z and (b is null or l.branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(k, n, p, d, o) order by k), jsonb_build_array('Total', sum(n), sum(p), sum(d), sum(o)) into r, tot from q;
  elsif p_id in ('loans_active', 'loans_closed', 'loans_past_term') then
    c := '[["Loan","text"],["Member","text"],["Product","text"],["Applied","date"],["Term (months)","num"],["End of term","date"],["Amount (ETB)","money"],["Repaid (ETB)","money"],["Outstanding (ETB)","money"]]';
    with q as (select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, (l.created_at at time zone 'Africa/Addis_Ababa')::date as d, l.term_months as t,
        ((l.created_at at time zone 'Africa/Addis_Ababa')::date + make_interval(months => l.term_months))::date as e, l.principal as p, l.outstanding_balance as o
      from public.loans l join public.members m on m.id = l.member_id where (b is null or l.branch_id = b) and l.status = case p_id when 'loans_closed' then 'Closed' else 'Active' end)
    select (select jsonb_agg(jsonb_build_array(no, full_name, product_type, d, t, e, p, p - o, o) order by e) from (select * from q where p_id <> 'loans_past_term' or e < v_to order by e limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(p), 0), coalesce(sum(p - o), 0), coalesce(sum(o), 0)) from q where p_id <> 'loans_past_term' or e < v_to) into r, tot;
  elsif p_id = 'top_borrowers' then
    c := '[["Member","text"],["Member number","text"],["Active loans","num"],["Borrowed (ETB)","money"],["Outstanding (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(full_name, member_number, n, p, o) order by o desc) into r from (select m.full_name, m.member_number, count(*) as n, sum(principal) as p, sum(outstanding_balance) as o
      from public.loans l join public.members m on m.id = l.member_id where l.status = 'Active' and (b is null or l.branch_id = b) group by m.id order by 5 desc limit 50) q;
  elsif p_id in ('tx_deposit', 'tx_withdrawal', 'tx_transfer', 'tx_loan_disbursement', 'tx_loan_repayment', 'tx_share_purchase', 'tx_fee', 'tx_not_posted', 'large_cash') then
    c := '[["Time","time"],["Reference","text"],["Member","text"],["Account","text"],["Branch","text"],["Channel","text"],["Status","text"],["Amount (ETB)","money"]]';
    with q as (select t.created_at, t.tx_ref, m.full_name, x.account_number, br.name, t.payment_gateway, t.status, t.amount
      from public.transactions t join public.members m on m.id = t.member_id join public.accounts x on x.id = t.account_id join public.branches br on br.id = t.branch_id
      where t.created_at >= a and t.created_at < z and (b is null or t.branch_id = b) and not (t.tx_type = 'transfer' and t.balance_after > t.balance_before)
        and case p_id when 'tx_not_posted' then t.status <> 'Completed' when 'large_cash' then t.status = 'Completed' and t.payment_gateway = 'Cash' and t.amount >= 100000
          else t.status = 'Completed' and t.tx_type = substr(p_id, 4) end)
    select (select jsonb_agg(jsonb_build_array(created_at, tx_ref, full_name, account_number, name, payment_gateway, status, amount) order by created_at desc) from (select * from q order by created_at desc limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', count(*), coalesce(sum(amount), 0)) from q) into r, tot;
  elsif p_id = 'many_cash' then
    c := '[["Date","date"],["Member","text"],["Member number","text"],["Cash deposits","num"],["Together (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(day, full_name, member_number, n, s) order by day desc, s desc) into r from (select (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, m.full_name, m.member_number, count(*) as n, sum(amount) as s
      from public.transactions t join public.members m on m.id = t.member_id where t.status = 'Completed' and t.tx_type = 'deposit' and t.payment_gateway = 'Cash' and t.created_at >= a and t.created_at < z
        and (b is null or t.branch_id = b) group by 1, m.id having count(*) >= 3 order by 1 desc limit v_max + 1) q;
  elsif p_id = 'tx_member' then
    c := '[["Member","text"],["Member number","text"],["Deposits (ETB)","money"],["Withdrawals (ETB)","money"],["Loan repayments (ETB)","money"],["Entries","num"]]';
    select jsonb_agg(jsonb_build_array(full_name, member_number, d, w, l, n) order by d desc, full_name) into r from (select m.full_name, m.member_number, coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as d,
        coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as w, coalesce(sum(amount) filter (where tx_type = 'loan_repayment'), 0) as l, count(*) as n
      from public.transactions t join public.members m on m.id = t.member_id where t.status = 'Completed' and t.created_at >= a and t.created_at < z and (b is null or t.branch_id = b) group by m.id order by 3 desc limit v_max + 1) q;
  elsif p_id = 'tx_day' then
    c := '[["Date","date"],["Deposits","num"],["Deposited (ETB)","money"],["Average deposit (ETB)","money"],["Withdrawals","num"],["Withdrawn (ETB)","money"],["Average withdrawal (ETB)","money"]]';
    with q as (select (created_at at time zone 'Africa/Addis_Ababa')::date as day, count(*) filter (where tx_type = 'deposit') as dn, coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as d,
        count(*) filter (where tx_type = 'withdrawal') as wn, coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as w from public.transactions
      where status = 'Completed' and tx_type in ('deposit', 'withdrawal') and created_at >= a and created_at < z and (b is null or branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(day, dn, d, round(d / nullif(dn, 0), 2), wn, w, round(w / nullif(wn, 0), 2)) order by day desc),
      jsonb_build_array('Total', sum(dn), sum(d), round(sum(d) / nullif(sum(dn), 0), 2), sum(wn), sum(w), round(sum(w) / nullif(sum(wn), 0), 2)) into r, tot from q;
  elsif p_id in ('member_gender', 'member_month', 'member_channel') then
    c := jsonb_build_array(case p_id when 'member_gender' then '["Gender","text"]'::jsonb when 'member_month' then '["Month","month"]'::jsonb else '["Registered through","text"]'::jsonb end,
      '["Members","num"]'::jsonb, '["Verified","num"]'::jsonb, '["Waiting for KYC","num"]'::jsonb, '["With mobile login","num"]'::jsonb);
    with q as (select case p_id when 'member_gender' then coalesce(gender, 'Not recorded') when 'member_month' then to_char(created_at at time zone 'Africa/Addis_Ababa', 'YYYY-MM') || '-01'
          else case channel when 'fayda' then 'Fayda ID' when 'phone' then 'Mobile app' else 'Branch, manual documents' end end as k,
        count(*) as n, count(*) filter (where kyc_status = 'verified') as v, count(*) filter (where kyc_status in ('pending', 'kyc_waiting')) as w, count(user_id) as u
      from public.members where b is null or branch_id = b group by 1)
    select jsonb_agg(jsonb_build_array(k, n, v, w, u) order by k desc), jsonb_build_array('Total', sum(n), sum(v), sum(w), sum(u)) into r, tot from q;
  elsif p_id = 'shareholders' then
    c := '[["Member","text"],["Member number","text"],["Shares","num"],["Share capital (ETB)","money"],["Dividend recorded (ETB)","money"]]';
    with q as (select m.full_name, m.member_number, sum(s.shares_count) as n, sum(s.total_amount) as t, sum(s.dividend_earned) as d
      from public.shares s join public.members m on m.id = s.member_id where s.status = 'Verified' and (b is null or s.branch_id = b) group by m.id)
    select (select jsonb_agg(jsonb_build_array(full_name, member_number, n, t, d) order by t desc) from (select * from q order by t desc limit v_max + 1) l),
      (select jsonb_build_array('Total', '', sum(n), sum(t), sum(d)) from q) into r, tot;
  else
    raise exception 'Unknown report' using errcode = '22023';
  end if;
  r := coalesce(r, '[]');
  return jsonb_build_object('columns', c, 'rows', case when jsonb_array_length(r) > v_max then r - v_max else r end, 'total', case when jsonb_array_length(r) > 0 then tot end,
    'cut', jsonb_array_length(r) > v_max, 'from', v_from, 'to', v_to);
end; $$;

revoke execute on function public.report_scope(uuid), public.balances_visible() from public, anon, authenticated;
revoke execute on function public.save_register_item(uuid, text, jsonb), public.create_loan_application(uuid, text, numeric, integer, numeric, text, uuid),
  public.account_balances(uuid[]), public.work_waiting(), public.staff_names(), public.live_summary(uuid), public.audit_overview(uuid),
  public.audit_list(text, text, uuid, text), public.check_transaction(uuid, text, text), public.run_report(text, uuid, date, date) from public, anon;
grant execute on function public.save_register_item(uuid, text, jsonb), public.create_loan_application(uuid, text, numeric, integer, numeric, text, uuid),
  public.account_balances(uuid[]), public.work_waiting(), public.staff_names(), public.live_summary(uuid), public.audit_overview(uuid),
  public.audit_list(text, text, uuid, text), public.check_transaction(uuid, text, text), public.run_report(text, uuid, date, date) to authenticated;
