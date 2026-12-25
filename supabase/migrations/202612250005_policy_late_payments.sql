-- The loan policy for every loan: 8% savings interest, loan interest on, late payment steps, penalty and extension.
-- The numbers and steps are settings of the Super Admin. Nothing is charged for days before today.

alter table public.org_settings add column if not exists loan_late jsonb;
alter table public.loans add column if not exists penalty_owed numeric(14,2) not null default 0 check (penalty_owed >= 0),
  add column if not exists penalty_through integer, add column if not exists extensions integer not null default 0;

-- Products named in the policy without figures. They are filled in and switched on under Loan Portfolio, Products.
insert into public.register_items(kind, code, name, data, status) values
  ('loan_product', 'LP18', 'Security Forces Loan', '{"category": "Professional", "used_for": "Members of the security forces"}', 'Inactive'),
  ('loan_product', 'LP19', 'Hotel Professionals Loan', '{"category": "Professional", "used_for": "People who work in hotels"}', 'Inactive'),
  ('loan_product', 'LP20', 'Interest-Free Loan', '{"category": "Personal", "rate": 0, "used_for": "Interest-free loan service"}', 'Inactive')
on conflict (kind, code) do nothing;

insert into public.permission_catalog (permission, module, label, sort) values
  ('loans.extend', 'Loan', 'Follow late loans of the branch and extend loans', 45)
on conflict (permission) do update set module = excluded.module, label = excluded.label, sort = excluded.sort;
insert into public.role_permissions (role, permission) values ('branch_manager', 'loans.extend') on conflict do nothing;

create table if not exists public.loan_steps (
  id uuid primary key default gen_random_uuid(),
  loan_id uuid not null references public.loans(id) on delete restrict,
  step text not null check (length(step) between 1 and 60),
  note text check (length(note) <= 300),
  created_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists idx_loan_steps_loan on public.loan_steps(loan_id);
alter table public.loan_steps enable row level security;
revoke all on public.loan_steps from public, anon, authenticated;
grant select, insert, update, delete on public.loan_steps to service_role;
drop trigger if exists trg_audit on public.loan_steps;
create trigger trg_audit after insert on public.loan_steps for each row execute function public.write_audit_log('Late loan step');

/* ---------- what is late ---------- */
-- Monthly payments whose date has passed.
create or replace function public.loan_months_due(l public.loans)
returns integer language sql stable set search_path = public as $$
  select case when l.disbursed_on is null then 0 else coalesce((select max(n) from generate_series(1, l.term_months) n
    where (l.disbursed_on + make_interval(months => n))::date < public.business_today()), 0) end;
$$;
-- The part of the loan that may still be open after n payments, the same plan as loan_schedule.
create or replace function public.loan_plan(l public.loans, n integer, out payment numeric, out left_over numeric)
language plpgsql stable security definer set search_path = public as $$
declare m numeric := case when (select loan_interest from public.org_settings where id) then l.interest_rate / 1200 else 0 end;
begin
  if m = 0 then payment := l.principal / l.term_months; left_over := l.principal - payment * n;
  else
    payment := l.principal * m / (1 - power(1 + m, -l.term_months));
    left_over := l.principal * power(1 + m, n) - payment * (power(1 + m, n) - 1) / m;
  end if;
  left_over := case when n >= l.term_months then 0 else greatest(left_over, 0) end;
end; $$;
-- Payment n is missed when more of the loan is open than planned. A difference under a tenth of one payment is ignored.
create or replace function public.loan_missed(l public.loans, n integer)
returns numeric language sql stable set search_path = public as $$
  select case when l.outstanding_balance - p.left_over > case when n >= l.term_months then 0 else p.payment / 10 end
    then round(l.outstanding_balance - p.left_over, 2) else 0 end from public.loan_plan(l, n) p;
$$;
-- The penalty: a share of the unpaid loan and interest for every missed month, counted once per month.
create or replace function public.loan_penalty_due(l public.loans)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare v numeric := l.penalty_owed; v_rate numeric; v_on boolean; v_miss numeric; v_day date;
begin
  if l.status <> 'Active' then return v; end if;
  select (loan_late->>'penalty')::numeric, loan_interest into v_rate, v_on from public.org_settings where id;
  if coalesce(v_rate, 0) = 0 then return v; end if;
  for n in coalesce(l.penalty_through, 0) + 1 .. public.loan_months_due(l) loop
    v_miss := public.loan_missed(l, n); v_day := (l.disbursed_on + make_interval(months => n))::date;
    if v_miss > 0 then
      v := v + round((v_miss + l.interest_owed + case when v_on and l.interest_from is not null
        then l.outstanding_balance * l.interest_rate / 100 * greatest(v_day - l.interest_from, 0) / 365 else 0 end) * v_rate / 100, 2);
    end if;
  end loop;
  return v;
end; $$;
-- Days since the oldest missed payment, and what must be paid to be on time again.
create or replace function public.loan_late(l public.loans)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_due integer; v_first integer;
begin
  if l.status <> 'Active' then return jsonb_build_object('days', 0, 'months', 0, 'overdue', 0); end if;
  v_due := public.loan_months_due(l);
  if public.loan_missed(l, v_due) = 0 or v_due = 0 then return jsonb_build_object('days', 0, 'months', 0, 'overdue', 0); end if;
  select min(n) into v_first from generate_series(1, v_due) n where public.loan_missed(l, n) > 0;
  return jsonb_build_object('days', public.business_today() - (l.disbursed_on + make_interval(months => v_first))::date, 'months', v_due - v_first + 1,
    'overdue', public.loan_missed(l, v_due) + public.loan_interest_due(l) + public.loan_penalty_due(l));
end; $$;
revoke all on function public.loan_months_due(public.loans), public.loan_plan(public.loans, integer), public.loan_missed(public.loans, integer),
  public.loan_penalty_due(public.loans), public.loan_late(public.loans) from public, anon, authenticated;

create or replace function public.accrue_loan(p_loan uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform 1 from public.loans where id = p_loan for update;
  update public.loans l set penalty_owed = public.loan_penalty_due(l), penalty_through = greatest(l.penalty_through, public.loan_months_due(l)),
    interest_owed = public.loan_interest_due(l), interest_from = public.business_today() where id = p_loan;
end; $$;

/* ---------- first setup, once ---------- */
update public.loans l set penalty_through = case when status = 'Active' then public.loan_months_due(l) else 0 end where penalty_through is null;
alter table public.loans alter column penalty_through set default 0, alter column penalty_through set not null;
do $$ begin
  if (select loan_late is null from public.org_settings where id) then
    update public.loans set interest_from = public.business_today() where status = 'Active' and not (select loan_interest from public.org_settings where id);
    update public.org_settings set loan_interest = true,
      loan_late = '{"penalty": 10, "extend_months": 6, "extend_times": 1, "steps": [[30, "Talk to the member"], [60, "Written warning"], [90, "Offset from savings and shares"]]}',
      savings_rates = (select jsonb_object_agg(key, case when value = '8.5' then '8'::jsonb else value end) from jsonb_each(savings_rates)) where id;
    update public.accounts a set interest_rate = 8 where interest_rate = 8.5 and exists (select 1 from public.org_settings where id and savings_rates->>a.category = '8');
  end if;
end $$;
alter table public.org_settings alter column savings_rates set default '{"Compulsory Saving": 8, "Voluntary Saving": 8, "Regular Saving": 8, "Kids Saving": 8, "Time Deposit": 8}';
alter table public.accounts alter column interest_rate set default 8;

create or replace function public.save_register_item(p_id uuid, p_kind text, p_data jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare me record; r public.register_items%rowtype; v_keys text[]; v_need text[] := '{}'; v_extra jsonb := '{}'; k text; x text; v_branch uuid; v_id uuid;
  c_num constant text[] := array['rate', 'max_ltv', 'amount', 'estimated', 'max_members', 'opening', 'depreciation', 'rate_women', 'commission', 'max_loan'];
  c_long constant text[] := array['documents', 'used_for']; l jsonb; i integer;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  if p_id is not null then
    select * into r from public.register_items where id = p_id for update;
    if not found then raise exception 'Not found' using errcode = '22023'; end if;
    p_kind := r.kind;
  end if;
  case p_kind
    when 'loan_product' then v_keys := '{category,rate,rate_women,commission,commission_at_payout,agreed,staff_only,used_for,documents}'; v_need := '{rate}';
    when 'loan_category' then v_keys := '{description}';
    when 'collateral_category' then v_keys := '{max_ltv,max_loan,documents}';
    when 'charge' then v_keys := '{applies,type,amount,at_payout}'; v_need := '{amount}';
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
    if length(x) > (case when k = any(c_long) then 1500 else 100 end) then
      raise exception 'Text is too long (up to % characters)', case when k = any(c_long) then 1500 else 100 end using errcode = '22023';
    end if;
    if k = any(c_num) then
      if x !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception '% must be a number of 0 or more', initcap(replace(k, '_', ' ')) using errcode = '22023'; end if;
      if k in ('rate', 'max_ltv', 'rate_women', 'commission') and x::numeric > 100 then raise exception 'A percentage cannot be above 100' using errcode = '22023'; end if;
      v_extra := v_extra || jsonb_build_object(k, x::numeric);
    else v_extra := v_extra || jsonb_build_object(k, x); end if;
  end loop;
  if v_extra->>'type' = 'Percentage' and (v_extra->>'amount')::numeric > 100 then raise exception 'A percentage cannot be above 100' using errcode = '22023'; end if;
  if v_extra->>'at_payout' = 'Yes' and v_extra->>'applies' is distinct from 'Loan' then
    raise exception 'Only a charge that applies to loans can be taken at loan payout' using errcode = '22023';
  end if;
  if p_kind = 'loan_product' then
    -- One level: months saved, savings %, shares %, largest loan, longest term (null: set by the board).
    l := coalesce(p_data->'levels', r.data->'levels', '[]');
    if jsonb_typeof(l) <> 'array' or jsonb_array_length(l) > 6 or (l = '[]' and coalesce(p_data->>'status', r.status, 'Active') = 'Active') then raise exception 'Enter the largest loan of at least one level' using errcode = '22023'; end if;
    for i in 0..jsonb_array_length(l) - 1 loop
      if jsonb_typeof(l->i) <> 'array' or jsonb_array_length(l->i) <> 5 or exists (select 1 from jsonb_array_elements(l->i) with ordinality e(v, n)
          where jsonb_typeof(v) <> 'number' and not (n = 5 and v = 'null'::jsonb)) then
        raise exception 'Level %: fill in numbers only', i + 1 using errcode = '22023';
      end if;
      if (l->i->>0)::numeric not between 0 and 600 or (l->i->>1)::numeric not between 0 and 100 or (l->i->>2)::numeric not between 0 and 100
         or (l->i->>3)::numeric not between 1 and 100000000 or coalesce((l->i->>4)::numeric, 1) not between 1 and 360
         or (l->i->>0)::numeric % 1 <> 0 or coalesce((l->i->>4)::numeric, 1) % 1 <> 0 then
        raise exception 'Level %: check the months, percentages and amounts', i + 1 using errcode = '22023';
      end if;
    end loop;
    v_extra := v_extra || jsonb_build_object('levels', l);
  end if;
  r.status := coalesce(p_data->>'status', r.status, 'Active');
  if p_kind = 'loan_product' and r.status = 'Active' and exists (select 1 from public.register_items i2 where i2.kind = p_kind
      and i2.status = 'Active' and lower(i2.name) = lower(r.name) and i2.id is distinct from p_id) then
    raise exception 'Another active product has this name' using errcode = '22023';
  end if;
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

create or replace function public.disburse_approved_loan(
  p_idempotency_key text,
  p_loan_id uuid,
  p_gateway text default 'Telebirr SuperApp'
) returns uuid
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_loan public.loans%rowtype;
  v_acc public.accounts%rowtype;
  v_tx_id uuid; f record; v_fee numeric(14,2); v_bal numeric(14,2);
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

  -- Charges marked for loan payout are taken from the paid amount, each as its own entry.
  v_bal := v_acc.balance + v_loan.principal;
  for f in select code, name, data from public.register_items where kind = 'charge' and status = 'Active' and data->>'at_payout' = 'Yes'
    union all (select 'COMMISSION', 'Loan commission', jsonb_build_object('type', 'Percentage', 'amount', data->'commission') from public.register_items
      where kind = 'loan_product' and name = v_loan.product_type and data->>'commission_at_payout' = 'Yes' and data ? 'commission' order by status, code limit 1)
    order by 1 loop
    v_fee := case when f.data->>'type' = 'Percentage' then v_loan.principal * (f.data->>'amount')::numeric / 100 else (f.data->>'amount')::numeric end;
    continue when v_fee <= 0;
    v_bal := v_bal - v_fee;
    if v_bal < v_acc.balance then raise exception 'The charges are higher than the loan' using errcode = '22023'; end if;
    update public.accounts set balance = v_bal, updated_at = now() where id = v_acc.id;
    insert into public.transactions (
      idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type,
      amount, balance_before, balance_after, payment_gateway, maker_id, status, narration
    ) values (
      p_idempotency_key || ':' || f.code, encode(digest(p_loan_id::text || '|' || f.code || '|' || v_fee::text, 'sha256'), 'hex'),
      v_acc.id, v_acc.member_id, v_acc.branch_id, 'FEE-' || upper(substr(gen_random_uuid()::text, 1, 8)),
      'fee', v_fee, v_bal + v_fee, v_bal, 'Internal', auth.uid(), 'Completed', f.name
    );
  end loop;

  return v_tx_id;
end;
$$;

create or replace function public.save_money_rules(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare o public.org_settings%rowtype; k text; v numeric; v_rates jsonb := '{}'; v_on boolean;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  select * into o from public.org_settings where id for update;
  foreach k in array array['Compulsory Saving', 'Voluntary Saving', 'Regular Saving', 'Kids Saving', 'Time Deposit'] loop
    v := nullif(p->'savings_rates'->>k, '')::numeric(5,2);
    if v is null or v < 0 or v > 30 then raise exception 'The yearly rate for % must be between 0 and 30', k using errcode = '22023'; end if;
    v_rates := v_rates || jsonb_build_object(k, v);
  end loop;
  if coalesce((p->>'share_price')::numeric, 0) <= 0 then raise exception 'Enter the share price' using errcode = '22023'; end if;
  if coalesce((p->>'min_shares')::integer, 0) < 1 then raise exception 'The smallest number of shares is 1' using errcode = '22023'; end if;
  if coalesce((p->>'time_deposit_months')::integer, -1) not between 0 and 120 then raise exception 'Months must be between 0 and 120' using errcode = '22023'; end if;
  v_on := coalesce((p->>'loan_interest')::boolean, false);
  if v_on <> o.loan_interest then perform public.accrue_loan(id) from public.loans where status = 'Active'; end if;
  -- Switched off: keep what is owed until today. Switched on: count from today, never for the past.
  if o.loan_interest and not v_on then
    update public.loans l set interest_owed = public.loan_interest_due(l), interest_from = null where status = 'Active';
  elsif v_on and not o.loan_interest then
    update public.loans set interest_from = public.business_today() where status = 'Active';
  end if;
  update public.org_settings set share_price = (p->>'share_price')::numeric, min_shares = (p->>'min_shares')::integer, loan_interest = v_on, loan_policy_strict = coalesce((p->>'loan_policy_strict')::boolean, o.loan_policy_strict),
    time_deposit_months = (p->>'time_deposit_months')::integer, savings_rates = v_rates, updated_by = auth.uid(), updated_at = now() where id;
  if v_rates is distinct from o.savings_rates then
    update public.accounts set interest_rate = (v_rates->>category)::numeric where interest_rate is distinct from (v_rates->>category)::numeric;
  end if;
end; $$;

create or replace function public.repay_loan(p_idempotency_key text, p_loan_id uuid, p_amount numeric)
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare l public.loans%rowtype; a public.accounts%rowtype; v_branch uuid; v_tx uuid; v_pen numeric(14,2); v_int numeric(14,2); v_main numeric(14,2); v_bal numeric(14,2);
begin
  if p_idempotency_key is null or btrim(p_idempotency_key) = '' or p_loan_id is null or p_amount is null or round(p_amount, 2) <= 0 then
    raise exception 'Invalid repayment request' using errcode = '22023';
  end if;
  p_amount := round(p_amount, 2);
  if not exists (select 1 from public.current_active_profile()) then raise exception 'Inactive or unauthorized user' using errcode = '42501'; end if;
  select id into v_tx from public.transactions where idempotency_key in (p_idempotency_key, p_idempotency_key || ':int', p_idempotency_key || ':pen') order by idempotency_key limit 1;
  if v_tx is not null then return v_tx; end if;
  select * into l from public.loans where id = p_loan_id for update;
  if not found or l.status <> 'Active' then raise exception 'Only Active loans can be repaid' using errcode = '22023'; end if;
  if not public.is_super_admin() then
    select branch_id into v_branch from public.current_active_profile();
    if not ((public.has_permission('loans.process_branch') or public.has_permission('finance.deposit')) and v_branch is not distinct from l.branch_id) then
      raise exception 'Not allowed to record repayments for this loan' using errcode = '42501';
    end if;
  end if;
  perform public.accrue_loan(l.id);
  select * into l from public.loans where id = p_loan_id;
  if p_amount > l.outstanding_balance + l.interest_owed + l.penalty_owed then
    raise exception 'Amount exceeds outstanding balance (%)', l.outstanding_balance + l.interest_owed + l.penalty_owed using errcode = '22023';
  end if;
  select * into a from public.accounts where id = l.account_id for update;
  if a.balance < p_amount then raise exception 'Insufficient balance in the loan account'; end if;
  v_pen := least(p_amount, l.penalty_owed); v_int := least(p_amount - v_pen, l.interest_owed); v_main := p_amount - v_pen - v_int; v_bal := a.balance;
  update public.accounts set balance = a.balance - p_amount, updated_at = now() where id = a.id;
  update public.loans set outstanding_balance = l.outstanding_balance - v_main, interest_owed = l.interest_owed - v_int, penalty_owed = l.penalty_owed - v_pen,
    status = case when l.outstanding_balance - v_main + l.interest_owed - v_int + l.penalty_owed - v_pen = 0 then 'Closed' else 'Active' end where id = l.id;
  if v_pen > 0 then
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
    values (p_idempotency_key || ':pen', encode(digest(l.id::text || '|penalty|' || v_pen::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
      'PEN-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'fee', v_pen, v_bal, v_bal - v_pen, 'Internal', auth.uid(), 'Completed', 'Late payment penalty') returning id into v_tx;
    v_bal := v_bal - v_pen;
  end if;
  if v_int > 0 then
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
    values (p_idempotency_key || ':int', encode(digest(l.id::text || '|' || v_int::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
      'LNI-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'loan_interest', v_int, v_bal, v_bal - v_int, 'Internal', auth.uid(), 'Completed') returning id into v_tx;
    v_bal := v_bal - v_int;
  end if;
  if v_main > 0 then
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
    values (p_idempotency_key, encode(digest(l.id::text || '|' || v_main::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
      'LNR-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'loan_repayment', v_main, v_bal, v_bal - v_main, 'Internal', auth.uid(), 'Completed') returning id into v_tx;
  end if;
  return v_tx;
end; $$;

create or replace function public.enforce_money_safety()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  a record; v_kyc text;
  v_in boolean := new.tx_type in ('deposit', 'loan_disbursement', 'savings_interest', 'dividend') or (new.tx_type = 'transfer' and new.balance_after > new.balance_before);
begin
  -- Refusing a waiting entry must always work. Debts can be collected from a restricted account.
  -- A correction has its own checks in request_reversal and post_reversal.
  if new.status = 'Rejected' or new.tx_type in ('loan_repayment', 'loan_interest', 'reversal')
     or (new.tx_type = 'fee' and new.tx_ref like 'PEN-%') then return new; end if;

  select status, balance, reserved_fund, branch_id, matures_on into a from public.accounts where id = new.account_id;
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

  if not v_in and a.matures_on > public.business_today() then
    raise exception 'This time deposit is locked until %', to_char(a.matures_on, 'DD Mon YYYY') using errcode = '42501';
  end if;

  -- The app has no transfer yet, so owning the account is not enough: staff permission is needed.
  if new.tx_type = 'transfer' and not v_in and auth.uid() is not null and not public.is_super_admin()
     and not (public.has_permission('finance.transfer')
       and a.branch_id is not distinct from (select branch_id from public.current_active_profile())) then
    raise exception 'Transfers are made by authorized staff only' using errcode = '42501';
  end if;
  return new;
end; $$;

create or replace function public.loan_schedule(p_loan uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype; m numeric; v_pay numeric; v_left numeric; v_i numeric; v_p numeric; v_rows jsonb := '[]'; v_from date;
begin
  select * into l from public.loans where id = p_loan;
  if not found or not (public.is_super_admin() or (public.has_permission('members.view_branch') and l.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'Loan not found' using errcode = '42501';
  end if;
  m := case when (select loan_interest from public.org_settings where id) then l.interest_rate / 1200 else 0 end;
  v_from := coalesce(l.disbursed_on, public.business_today()); v_left := l.principal;
  v_pay := round(case when m = 0 then l.principal / l.term_months else l.principal * m / (1 - power(1 + m, -l.term_months)) end, 2);
  for n in 1..l.term_months loop
    v_i := round(v_left * m, 2);
    v_p := case when n = l.term_months then v_left else least(greatest(v_pay - v_i, 0), v_left) end;
    v_left := v_left - v_p;
    v_rows := v_rows || jsonb_build_array(jsonb_build_array(n, (v_from + make_interval(months => n))::date, v_p, v_i, v_p + v_i, v_left));
  end loop;
  return jsonb_build_object('rows', v_rows, 'payment', v_pay, 'rate', l.interest_rate, 'interest_on', m > 0, 'started', l.disbursed_on, 'status', l.status,
    'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'late', public.loan_late(l));
end; $$;

create or replace function public.my_account()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.profiles%rowtype; m public.members%rowtype;
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'This sign-in is not active. Please contact your branch' using errcode = '42501'; end if;
  select * into me from public.profiles where id = auth.uid();
  if me.role <> 'customer' then return jsonb_build_object('role', 'staff'); end if;
  select * into m from public.members where user_id = me.id;
  if not found then return jsonb_build_object('role', 'customer', 'name', me.full_name, 'member', null); end if;
  return jsonb_build_object('role', 'customer', 'name', m.full_name,
    'member', jsonb_build_object('number', m.member_number, 'phone', m.phone, 'kyc', m.kyc_status, 'since', m.created_at, 'city', m.city, 'subcity', m.subcity,
      'nominee', m.nominee_name, 'nominee_relationship', m.nominee_relationship, 'branch', (select name from public.branches where id = m.branch_id)),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category, 'balance', a.balance, 'reserved', a.reserved_fund,
        'rate', a.interest_rate, 'matures', a.matures_on, 'status', a.status) order by a.created_at) from public.accounts a where a.member_id = m.id), '[]'::jsonb),
    'shares', coalesce((select jsonb_agg(jsonb_build_object('count', s.shares_count, 'total', s.total_amount, 'status', s.status, 'at', s.created_at) order by s.created_at) from public.shares s where s.member_id = m.id), '[]'::jsonb),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'principal', l.principal, 'rate', l.interest_rate,
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'overdue', public.loan_late(l)->'overdue', 'status', l.status, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
end; $$;

/* ---------- settings and work on late loans ---------- */
create or replace function public.save_loan_late(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_pen numeric := (p->>'penalty')::numeric(5,2); v_months integer := (p->>'extend_months')::integer; v_times integer := (p->>'extend_times')::integer; s jsonb := p->'steps'; v_out jsonb;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if v_pen is null or v_pen not between 0 and 100 then raise exception 'The penalty must be between 0 and 100 percent' using errcode = '22023'; end if;
  if v_months is null or v_months not between 1 and 60 then raise exception 'An extension can have 1 to 60 months' using errcode = '22023'; end if;
  if v_times is null or v_times not between 0 and 10 then raise exception 'The number of extensions must be between 0 and 10' using errcode = '22023'; end if;
  if s is null or jsonb_typeof(s) <> 'array' or jsonb_array_length(s) > 10 then raise exception 'Enter up to 10 steps' using errcode = '22023'; end if;
  if exists (select 1 from jsonb_array_elements(s) x where jsonb_typeof(x) <> 'array' or coalesce(x->>0, '') !~ '^[0-9]{1,4}$' or length(btrim(coalesce(x->>1, ''))) not between 1 and 60) then
    raise exception 'Every step needs the days late and a name of up to 60 characters' using errcode = '22023';
  end if;
  select coalesce(jsonb_agg(jsonb_build_array((x->>0)::integer, btrim(x->>1)) order by (x->>0)::integer), '[]') into v_out from jsonb_array_elements(s) x;
  -- Months that have passed keep the penalty that was in force.
  perform public.accrue_loan(id) from public.loans where status = 'Active';
  update public.org_settings set loan_late = jsonb_build_object('penalty', v_pen, 'extend_months', v_months, 'extend_times', v_times, 'steps', v_out), updated_by = auth.uid(), updated_at = now() where id;
end; $$;

create or replace function public.can_work_on_loan(p_branch uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or ((public.has_permission('loans.process_branch') or public.has_permission('loans.extend')) and p_branch = (select branch_id from public.current_active_profile()));
$$;
revoke all on function public.can_work_on_loan(uuid) from public, anon, authenticated;

create or replace function public.late_loans()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'member', m.full_name,
      'member_number', m.member_number, 'phone', m.phone, 'outstanding', l.outstanding_balance, 'penalty', public.loan_penalty_due(l), 'extensions', l.extensions, 'late', q.late,
      'steps', coalesce((select jsonb_agg(jsonb_build_object('step', s.step, 'note', s.note, 'at', s.created_at, 'by', p.full_name) order by s.created_at)
        from public.loan_steps s left join public.profiles p on p.id = s.created_by where s.loan_id = l.id), '[]')) order by (q.late->>'days')::integer desc)
    from public.loans l join public.members m on m.id = l.member_id cross join lateral (select public.loan_late(l) late) q
    where l.status = 'Active' and public.can_work_on_loan(l.branch_id) and (q.late->>'days')::integer > 0), '[]');
end; $$;

create or replace function public.add_loan_step(p_loan uuid, p_step text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype;
begin
  select * into l from public.loans where id = p_loan;
  if not found or not public.can_work_on_loan(l.branch_id) then raise exception 'Not allowed to work on this loan' using errcode = '42501'; end if;
  if l.status <> 'Active' then raise exception 'This loan is not open' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_step, ''))) not between 1 and 60 then raise exception 'Choose what was done' using errcode = '22023'; end if;
  if length(p_note) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  insert into public.loan_steps(loan_id, step, note) values (p_loan, btrim(p_step), nullif(btrim(p_note), ''));
end; $$;

create or replace function public.extend_loan(p_loan uuid, p_months integer, p_reason text, p_guarantors boolean)
returns void language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; o jsonb; me record;
begin
  select * into me from public.current_active_profile();
  select * into l from public.loans where id = p_loan for update;
  if not found or not (public.is_super_admin() or (public.has_permission('loans.extend') and me.branch_id = l.branch_id)) then
    raise exception 'Your access does not include extending loans. Ask the branch manager' using errcode = '42501';
  end if;
  select loan_late into o from public.org_settings where id;
  if l.status <> 'Active' then raise exception 'This loan is not open' using errcode = '22023'; end if;
  if l.extensions >= (o->>'extend_times')::integer then raise exception 'This loan was already extended as often as allowed (%)', o->>'extend_times' using errcode = '22023'; end if;
  if p_months is null or p_months < 1 or p_months > (o->>'extend_months')::integer then raise exception 'A loan can be extended by 1 to % months', o->>'extend_months' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) not between 5 and 200 then raise exception 'Write the reason (5 to 200 characters)' using errcode = '22023'; end if;
  if p_guarantors is not true then raise exception 'The guarantors must agree first' using errcode = '22023'; end if;
  perform public.accrue_loan(p_loan);
  update public.loans set term_months = term_months + p_months, extensions = extensions + 1 where id = p_loan;
  insert into public.loan_steps(loan_id, step, note) values (p_loan, 'Extended by ' || p_months || ' months', btrim(p_reason));
end; $$;
revoke all on function public.save_loan_late(jsonb), public.late_loans(), public.add_loan_step(uuid, text, text), public.extend_loan(uuid, integer, text, boolean) from public, anon;
grant execute on function public.save_loan_late(jsonb), public.late_loans(), public.add_loan_step(uuid, text, text), public.extend_loan(uuid, integer, text, boolean) to authenticated;
