-- Loan payout in parts. The committee approves the full amount, finance pays it out at once or in parts.
-- Interest and the monthly payments count only the money already paid out.
-- Idempotent: safe to re-run.
alter table public.loans add column if not exists paid_out numeric(14, 2);
alter table public.loans add column if not exists payout_ended_on date;

create table if not exists public.loan_payouts (
  id uuid primary key default gen_random_uuid(),
  loan_id uuid not null references public.loans(id) on delete restrict,
  tx_id uuid unique references public.transactions(id) on delete restrict,
  part_no integer not null check (part_no > 0),
  amount numeric(14, 2) not null check (amount > 0),
  paid_on date not null,
  -- The number of due dates that pass before this part is in the monthly payment. 0 for the first part.
  month_no integer not null default 0 check (month_no >= 0),
  paid_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  unique (loan_id, part_no)
);
alter table public.loan_payouts enable row level security;
revoke all on public.loan_payouts from public, anon, authenticated;
grant select, insert, update, delete on public.loan_payouts to service_role;
drop trigger if exists trg_audit on public.loan_payouts;

-- Loans paid out before this change were paid in one part.
update public.loans set paid_out = principal where status in ('Active', 'Closed', 'Written off') and paid_out is null;
insert into public.loan_payouts(loan_id, tx_id, part_no, amount, paid_on, paid_by, created_at)
select l.id, t.id, 1, l.principal, coalesce(l.disbursed_on, (coalesce(t.created_at, l.created_at) at time zone 'Africa/Addis_Ababa')::date), t.maker_id, coalesce(t.created_at, l.created_at)
from public.loans l left join lateral (select x.* from public.transactions x where x.account_id = l.account_id and x.tx_type = 'loan_disbursement' and x.status = 'Completed'
  and x.request_hash in (encode(extensions.digest(l.id::text || '|' || l.principal::text, 'sha256'), 'hex'), encode(extensions.digest(l.id::text || '|' || trim_scale(l.principal)::text, 'sha256'), 'hex'))
  and not exists (select 1 from public.loan_payouts p where p.tx_id = x.id) order by x.created_at limit 1) t on true
where l.status in ('Active', 'Closed', 'Written off') and l.principal > 0 and not exists (select 1 from public.loan_payouts p where p.loan_id = l.id);
create trigger trg_audit after insert on public.loan_payouts for each row execute function public.write_audit_log('Loan payout');

create or replace function public.keep_loan_paid_out()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.status in ('Active', 'Closed', 'Written off') and new.paid_out is null then new.paid_out := new.principal; end if;
  -- Nothing more is paid out on a loan that is closed or written off.
  if new.status in ('Closed', 'Written off') and new.paid_out < new.principal and new.payout_ended_on is null then new.payout_ended_on := public.business_today(); end if;
  return new;
end; $$;
drop trigger if exists trg_loan_paid_out on public.loans;
create trigger trg_loan_paid_out before insert or update of status on public.loans for each row execute function public.keep_loan_paid_out();

-- Approved money that is still to be paid out.
create or replace function public.loan_to_come(l public.loans)
returns numeric language sql stable set search_path = public as $$
  select case when l.status = 'Approved' then l.principal when l.status = 'Active' and l.payout_ended_on is null then greatest(l.principal - coalesce(l.paid_out, l.principal), 0) else 0 end;
$$;

-- The planned balance after n due dates: the sum of the plans of all parts.
create or replace function public.loan_plan(l public.loans, n integer, out payment numeric, out left_over numeric)
language plpgsql stable security definer set search_path = public as $$
declare m numeric := case when (select loan_interest from public.org_settings where id) then l.interest_rate / 1200 else 0 end; x record; t integer; k integer; v_pay numeric;
begin
  payment := 0; left_over := 0;
  for x in select p.amount, p.month_no from public.loan_payouts p where p.loan_id = l.id
    union all select coalesce(l.paid_out, l.principal), 0 where not exists (select 1 from public.loan_payouts p where p.loan_id = l.id) loop
    t := l.term_months - x.month_no; k := n - x.month_no;
    v_pay := case when m = 0 then x.amount / t else x.amount * m / (1 - power(1 + m, -t)) end;
    if x.month_no < greatest(n, 1) then payment := payment + v_pay; end if;
    left_over := left_over + case when n >= l.term_months then 0 when k <= 0 then x.amount when m = 0 then greatest(x.amount - v_pay * k, 0)
      else greatest(x.amount * power(1 + m, k) - v_pay * (power(1 + m, k) - 1) / m, 0) end;
  end loop;
end; $$;

create or replace function public.loan_schedule(p_loan uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype; m numeric; v_pay numeric[] := '{}'; v_bal numeric[] := '{}'; v_on date[] := '{}'; v_k integer[] := '{}'; v_left numeric; v_i numeric; v_p numeric; v_isum numeric; v_psum numeric;
  v_rows jsonb := '[]'; v_from date; v_due date; v_prev date; x record;
begin
  select * into l from public.loans where id = p_loan;
  if not found or not (public.is_super_admin() or (public.has_permission('members.view_branch') and l.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'Loan not found' using errcode = '42501';
  end if;
  m := case when (select loan_interest from public.org_settings where id) then l.interest_rate / 1200 else 0 end;
  v_from := coalesce(l.disbursed_on, public.business_today());
  for x in select p.amount, p.month_no, case when p.part_no = 1 then v_from else p.paid_on end as paid_on from public.loan_payouts p where p.loan_id = l.id order by p.part_no loop
    v_bal := v_bal || x.amount; v_on := v_on || x.paid_on; v_k := v_k || x.month_no;
  end loop;
  -- Not paid out yet: the plan of the whole approved amount.
  if cardinality(v_bal) = 0 then v_bal := array[coalesce(l.paid_out, l.principal)]; v_on := array[v_from]; v_k := array[0]; end if;
  for j in 1..cardinality(v_bal) loop
    v_pay := v_pay || round(case when m = 0 then v_bal[j] / (l.term_months - v_k[j]) else v_bal[j] * m / (1 - power(1 + m, -(l.term_months - v_k[j]))) end, 2);
  end loop;
  for n in 1..l.term_months loop
    v_due := (v_from + make_interval(months => n))::date; v_prev := (v_from + make_interval(months => n - 1))::date; v_isum := 0; v_psum := 0; v_left := 0;
    for j in 1..cardinality(v_bal) loop
      continue when v_on[j] > v_due;
      v_i := round(case when v_on[j] <= v_prev or m = 0 then v_bal[j] * m else v_bal[j] * l.interest_rate / 100 * (v_due - v_on[j]) / 365 end, 2);
      v_p := case when n = l.term_months then v_bal[j] when n <= v_k[j] then 0 else least(greatest(v_pay[j] - v_i, 0), v_bal[j]) end;
      v_bal[j] := v_bal[j] - v_p; v_isum := v_isum + v_i; v_psum := v_psum + v_p; v_left := v_left + v_bal[j];
    end loop;
    v_rows := v_rows || jsonb_build_array(jsonb_build_array(n, v_due, v_psum, v_isum, v_psum + v_isum, v_left));
  end loop;
  return jsonb_build_object('rows', v_rows, 'payment', (select sum(p) from unnest(v_pay) p), 'rate', l.interest_rate, 'interest_on', m > 0, 'started', l.disbursed_on, 'status', l.status,
    'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'late', public.loan_late(l),
    'approved', l.principal, 'paid_out', coalesce(l.paid_out, 0), 'to_come', public.loan_to_come(l), 'payout_ended_on', l.payout_ended_on,
    'parts', coalesce((select jsonb_agg(jsonb_build_object('no', p.part_no, 'on', p.paid_on, 'amount', p.amount, 'ref', t.tx_ref, 'by', q.full_name) order by p.part_no)
      from public.loan_payouts p left join public.transactions t on t.id = p.tx_id left join public.profiles q on q.id = p.paid_by where p.loan_id = l.id), '[]'));
end; $$;

-- Pays out one part. Without an amount: everything that is left. p_paid_before is what the screen showed as paid out,
-- so two people (or two clicks) cannot pay the same part twice.
create or replace function public.pay_loan_part(p_idempotency_key text, p_loan_id uuid, p_amount numeric, p_paid_before numeric, p_gateway text default 'Internal')
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare l public.loans%rowtype; a public.accounts%rowtype; t public.transactions%rowtype; v_tx uuid; v_before numeric(14,2); v_left numeric(14,2); v_amount numeric(14,2) := round(p_amount, 2);
  v_fee numeric(14,2); v_bal numeric(14,2); v_no integer; v_month integer := 0; f record;
begin
  if p_idempotency_key is null or btrim(p_idempotency_key) = '' then raise exception 'Idempotency key is required' using errcode = '22023'; end if;
  if not (public.is_super_admin() or public.has_permission('finance.disburse_loan')) then
    raise exception 'Only authorized Finance Officers can disburse loans' using errcode = '42501';
  end if;
  select * into l from public.loans where id = p_loan_id for update;
  if l.id is not null and not public.is_super_admin() and l.branch_id is distinct from (select branch_id from public.current_active_profile()) then
    raise exception 'Cross-branch loan disbursement denied' using errcode = '42501';
  end if;
  select * into t from public.transactions where idempotency_key = p_idempotency_key;
  if found then
    if t.tx_type <> 'loan_disbursement' or t.account_id is distinct from l.account_id or t.amount <> coalesce(v_amount, t.amount) then raise exception 'This payout number was already used for another payment' using errcode = '22023'; end if;
    return t.id;
  end if;
  if l.id is null or l.status not in ('Approved', 'Active') then raise exception 'Loan must be Approved by committee before disbursement' using errcode = '42501'; end if;
  v_left := public.loan_to_come(l); v_before := case when l.status = 'Approved' then 0 else coalesce(l.paid_out, l.principal) end;
  if v_left <= 0 then raise exception '%', case when l.payout_ended_on is null then 'This loan is already paid out in full' else 'The payout of this loan was ended' end using errcode = '22023'; end if;
  if p_paid_before is null or p_paid_before <> v_before then raise exception 'A part of this loan was paid out in the meantime. Open the payout again' using errcode = '22023'; end if;
  v_amount := coalesce(v_amount, v_left);
  if v_amount <= 0 then raise exception 'Enter the amount to pay out' using errcode = '22023'; end if;
  if v_amount > v_left then raise exception 'Only ETB % of this loan is left to pay out', to_char(v_left, 'FM999,999,999,990.00') using errcode = '22023'; end if;

  if l.status = 'Active' then
    if (public.loan_late(l)->>'days')::integer > 0 then raise exception 'This member is late with the loan. The next part can be paid out after the late payment' using errcode = '22023'; end if;
    if exists (select 1 from public.loan_write_offs where loan_id = l.id and status = 'Pending') then raise exception 'A write-off of this loan is waiting for a decision' using errcode = '22023'; end if;
    if exists (select 1 from public.loans where member_id = l.member_id and status = 'Written off') then raise exception 'Another loan of this member was written off and is not paid back, so no further part can be paid out' using errcode = '22023'; end if;
    if public.business_today() >= (l.disbursed_on + make_interval(months => l.term_months))::date then raise exception 'The term of this loan is over, so no further part can be paid out' using errcode = '22023'; end if;
    select min(n) into v_month from generate_series(0, l.term_months) n where (l.disbursed_on + make_interval(months => n))::date >= public.business_today();
    v_month := least(v_month, l.term_months - 1);
    -- Interest up to today counts only the money paid out before.
    perform public.accrue_loan(l.id);
  end if;

  select * into a from public.accounts where id = l.account_id for update;
  update public.accounts set balance = a.balance + v_amount, updated_at = now() where id = a.id;
  if l.status = 'Approved' then
    update public.loans set status = 'Active', disbursement_gateway = p_gateway, paid_out = v_amount, outstanding_balance = v_amount where id = l.id;
  else
    update public.loans set paid_out = v_before + v_amount, outstanding_balance = outstanding_balance + v_amount where id = l.id;
  end if;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status)
  values (p_idempotency_key, encode(digest(l.id::text || '|' || v_amount::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'LN-' || upper(substr(gen_random_uuid()::text, 1, 8)),
    'loan_disbursement', v_amount, a.balance, a.balance + v_amount, p_gateway, auth.uid(), 'Completed') returning id into v_tx;
  select coalesce(max(part_no), 0) + 1 into v_no from public.loan_payouts where loan_id = l.id;
  insert into public.loan_payouts(loan_id, tx_id, part_no, amount, paid_on, month_no) values (l.id, v_tx, v_no, v_amount, public.business_today(), v_month);

  -- Charges marked for loan payout are taken once, from the first part. They are counted on the whole approved loan.
  v_bal := a.balance + v_amount;
  if l.status = 'Approved' then
    for f in select code, name, data from public.register_items where kind = 'charge' and status = 'Active' and data->>'at_payout' = 'Yes'
      union all (select 'COMMISSION', 'Loan commission', jsonb_build_object('type', 'Percentage', 'amount', data->'commission') from public.register_items
        where kind = 'loan_product' and name = l.product_type and data->>'commission_at_payout' = 'Yes' and data ? 'commission' order by status, code limit 1)
      order by 1 loop
      v_fee := case when f.data->>'type' = 'Percentage' then l.principal * (f.data->>'amount')::numeric / 100 else (f.data->>'amount')::numeric end;
      continue when v_fee <= 0;
      v_bal := v_bal - v_fee;
      if v_bal < a.balance then raise exception '%', case when v_amount < l.principal then 'The charges are higher than the first part. Pay out more now' else 'The charges are higher than the loan' end using errcode = '22023'; end if;
      update public.accounts set balance = v_bal, updated_at = now() where id = a.id;
      insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
      values (p_idempotency_key || ':' || f.code, encode(digest(l.id::text || '|' || f.code || '|' || v_fee::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'FEE-' || upper(substr(gen_random_uuid()::text, 1, 8)),
        'fee', v_fee, v_bal + v_fee, v_bal, 'Internal', auth.uid(), 'Completed', f.name);
    end loop;
  end if;
  return v_tx;
end; $$;

-- The payout at once, as before.
create or replace function public.disburse_approved_loan(p_idempotency_key text, p_loan_id uuid, p_gateway text default 'Telebirr SuperApp')
returns uuid language sql security definer set search_path = public as $$
  select public.pay_loan_part(p_idempotency_key, p_loan_id, null, 0, p_gateway);
$$;

-- The member does not need the rest, or it must not be paid any more.
create or replace function public.end_loan_payout(p_loan uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; v_rest numeric; v_no text;
begin
  select * into l from public.loans where id = p_loan for update;
  if l.id is null or not (public.is_super_admin() or ((public.has_permission('finance.disburse_loan') or public.has_permission('loans.extend')) and l.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'Your access does not include ending the payout of this loan' using errcode = '42501';
  end if;
  v_rest := public.loan_to_come(l);
  if l.status <> 'Active' or v_rest <= 0 then raise exception 'Nothing is left to pay out on this loan' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) not between 5 and 200 then raise exception 'Write the reason (5 to 200 characters)' using errcode = '22023'; end if;
  perform public.accrue_loan(l.id);
  update public.loans set payout_ended_on = public.business_today(), status = case when outstanding_balance + interest_owed + penalty_owed = 0 then 'Closed' else status end where id = l.id;
  insert into public.loan_steps(loan_id, step, note) values (l.id, 'No more parts paid out', btrim(p_reason));
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8)));
  perform public.notify_users(array[(select user_id from public.members where id = l.member_id)], 'loan', 'The payout of your loan has ended',
    'Loan ' || v_no || ': ETB ' || to_char(l.paid_out, 'FM999,999,999,990.00') || ' was paid out. The remaining ETB ' || to_char(v_rest, 'FM999,999,999,990.00') || ' will not be paid out, and you do not owe it.', l.id);
end; $$;

revoke all on function public.keep_loan_paid_out(), public.loan_to_come(public.loans), public.loan_plan(public.loans, integer) from public, anon, authenticated;
revoke all on function public.pay_loan_part(text, uuid, numeric, numeric, text), public.end_loan_payout(uuid, text), public.disburse_approved_loan(text, uuid, text), public.loan_schedule(uuid) from public, anon;
grant execute on function public.pay_loan_part(text, uuid, numeric, numeric, text), public.end_loan_payout(uuid, text), public.disburse_approved_loan(text, uuid, text), public.loan_schedule(uuid) to authenticated;

/* ---------- existing parts, extended ---------- */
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
  if not found or l.status not in ('Active', 'Written off') then raise exception 'Only Active loans can be repaid' using errcode = '22023'; end if;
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
  -- After a write-off the lost loan is paid back first, then interest and penalty.
  if l.status = 'Written off' then v_main := least(p_amount, l.outstanding_balance); v_int := least(p_amount - v_main, l.interest_owed); v_pen := p_amount - v_main - v_int; end if;
  update public.accounts set balance = a.balance - p_amount, updated_at = now() where id = a.id;
  update public.loans set outstanding_balance = l.outstanding_balance - v_main, interest_owed = l.interest_owed - v_int, penalty_owed = l.penalty_owed - v_pen,
    status = case when l.outstanding_balance - v_main + l.interest_owed - v_int + l.penalty_owed - v_pen = 0 and public.loan_to_come(l) = 0 then 'Closed' else l.status end where id = l.id;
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
      case l.status when 'Written off' then 'LNW-' else 'LNR-' end || upper(substr(gen_random_uuid()::text, 1, 8)), 'loan_repayment', v_main, v_bal, v_bal - v_main, 'Internal', auth.uid(), 'Completed') returning id into v_tx;
  end if;
  return v_tx;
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
      'nominee', m.nominee_name, 'nominee_relationship', case when m.kind = 'individual' then m.nominee_relationship else m.institution->>'contact_role' end, 'kind', m.kind, 'gender', m.gender, 'dob', m.date_of_birth, 'occupation', m.occupation, 'nominee_phone', m.nominee_phone, 'fan', m.fan is not null,
      'application', case when m.kyc_status in ('pending', 'kyc_waiting') then jsonb_build_object('shares', m.application->'purchased', 'monthly', m.application->'monthly') end, 'branch', (select name from public.branches where id = m.branch_id)),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category, 'balance', a.balance, 'reserved', a.reserved_fund,
        'rate', a.interest_rate, 'matures', a.matures_on, 'status', a.status) order by a.created_at) from public.accounts a where a.member_id = m.id), '[]'::jsonb),
    'saving', (select jsonb_build_object('monthly', s.monthly, 'behind', s.behind, 'months', s.months_behind) from public.saving_status(null, m.id) s where s.monthly > 0 or s.behind > 0),
    'shares', coalesce((select jsonb_agg(jsonb_build_object('count', s.shares_count, 'total', s.total_amount, 'status', s.status, 'at', s.created_at) order by s.created_at) from public.shares s where s.member_id = m.id), '[]'::jsonb),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'purpose', l.purpose, 'paid_out', l.disbursed_on,
        'next_due', case when l.status = 'Active' and l.disbursed_on is not null and l.outstanding_balance > 0 then (l.disbursed_on + make_interval(months => least(public.loan_months_due(l) + 1, l.term_months)))::date end, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 
        -- Of a loan paid out in parts, the app counts only the money the member already has.
        'principal', case when l.status in ('Active', 'Closed', 'Written off') then coalesce(l.paid_out, l.principal) else l.principal end, 'approved', l.principal, 'to_come', case when l.status = 'Active' then public.loan_to_come(l) else 0 end, 'rate', l.interest_rate,
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'overdue', case when l.status = 'Written off' then to_jsonb(l.outstanding_balance + l.interest_owed + l.penalty_owed) else public.loan_late(l)->'overdue' end,
        -- The member still owes a written-off loan, so the app shows it as an open, late loan.
        'status', case l.status when 'Written off' then 'Active' else l.status end, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'notices', coalesce((select jsonb_agg(n.j order by n.created_at desc) from (select x.created_at, jsonb_build_object('purpose', x.purpose, 'amount', x.amount, 'provider', x.provider, 'reference', x.reference,
        'status', x.status, 'reason', x.reason, 'at', x.created_at) j from public.payment_notices x where x.member_id = m.id order by x.created_at desc limit 20) n), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
end; $$;

create or replace function public.credit_rows(p_branch uuid, p_member uuid)
returns table (member_id uuid, points integer, level text, times numeric, months integer, savings numeric, owed numeric, credit_limit numeric, reason text, parts jsonb)
language sql stable security definer set search_path = public as $$
  with r as (select credit_rules c, greatest(min_shares, 1) as min_shares, date_trunc('month', public.business_today()::timestamp) as m0 from public.org_settings where id),
    who as (select m.id, m.kyc_status from public.members m where (p_branch is null or m.branch_id = p_branch) and (p_member is null or m.id = p_member)
      and exists (select 1 from public.accounts a where a.member_id = m.id and a.status not in ('New', 'Pending', 'Closed'))),
    sav as (select a.member_id, sum(a.balance) as balance from public.accounts a join who on who.id = a.member_id where a.status not in ('New', 'Pending', 'Closed') group by 1),
    shr as (select s.member_id, sum(s.shares_count) as n from public.shares s join who on who.id = s.member_id where s.status = 'Verified' group by 1),
    dep as (select x.member_id, min(x.mon) as first, count(distinct x.mon) filter (where x.mon >= r.m0 - interval '11 months') as saved, bool_or(x.mon = r.m0) as this_month
      from r cross join (select t.member_id, date_trunc('month', t.created_at at time zone 'Africa/Addis_Ababa') as mon from public.counted_transactions t join who on who.id = t.member_id
        where t.tx_type = 'deposit' and t.status = 'Completed') x group by 1),
    lo as (select l.member_id, sum(l.outstanding_balance) filter (where l.status in ('Active', 'Written off')) as owed,
        coalesce(sum(case when l.status = 'Written off' then l.outstanding_balance + l.interest_owed + l.penalty_owed else (k.late->>'overdue')::numeric end), 0) as overdue,
        sum(l.paid_out) as lent, sum(l.paid_out - l.outstanding_balance) as paid
      from public.loans l join who on who.id = l.member_id left join lateral (select public.loan_late(l) as late where l.status = 'Active') k on true where l.status in ('Active', 'Closed', 'Written off') and l.principal > 0 group by 1),
    f as (select who.id, who.kyc_status, r.c, coalesce(sav.balance, 0) as savings, coalesce(lo.owed, 0) as owed, coalesce(lo.overdue, 0) as overdue,
        coalesce((extract(year from age(r.m0, dep.first)) * 12 + extract(month from age(r.m0, dep.first)))::integer, 0) as months, dep.first is not null as started,
        coalesce(dep.saved, 0) as saved, coalesce(dep.this_month, false) as this_month, least(1, coalesce(shr.n, 0)::numeric / r.min_shares) as shares, lo.lent, lo.paid
      from who cross join r left join sav on sav.member_id = who.id left join shr on shr.member_id = who.id left join dep on dep.member_id = who.id left join lo on lo.member_id = who.id),
    -- The current month counts as soon as the member saved in it. Fewer than six months of saving cannot give the full part.
    g as (select f.*, least(11, f.months) + f.this_month::integer as due from f),
    p as (select g.*, jsonb_build_object(
        'start', round(10 * (c->>'start')::numeric * started::integer),
        'shares', round(10 * (c->>'shares')::numeric * shares),
        'time', round(10 * (c->>'time')::numeric * least(1, months / (c->>'full_months')::numeric)),
        'regular', round(10 * (c->>'regular')::numeric * case when due > 0 then least(1, saved::numeric / due) * least(1, due / 6.0) else 0 end),
        'balance', round(10 * (c->>'balance')::numeric * greatest(0, least(1, savings / (c->>'full_balance')::numeric))),
        -- Without a loan so far: half of the part. A late payment takes all of it away.
        'repay', round(10 * (c->>'repay')::numeric * case when overdue > 0 then 0 when lent > 0 then 0.5 + 0.5 * greatest(0, least(1, paid / lent)) else 0.5 end)) as parts from g),
    s as (select p.*, least(1000, (select sum(v::numeric) from jsonb_each_text(p.parts) e(k, v)))::integer as points from p),
    l as (select s.*, case when points >= (c->>'gold_from')::integer then 'Gold' when points >= (c->>'silver_from')::integer then 'Silver' else 'Bronze' end as level from s),
    t as (select l.*, (c->>(lower(level) || '_times'))::numeric as times,
        case when kyc_status <> 'verified' then 'id' when overdue > 0 then 'late' when months < (c->>'min_months')::integer then 'months' end as reason from l)
  select id, points, level, times, months, savings, owed,
    case when reason is null then greatest(0, floor((least(savings * times, coalesce((c->>'max_limit')::numeric, savings * times)) - owed
      -- An approved loan that is still to be paid out uses the limit too.
      - coalesce((select sum(public.loan_to_come(x)) from public.loans x where x.member_id = t.id and x.status in ('Approved', 'Active')), 0)) / 100) * 100) else 0 end, reason, parts from t;
$$;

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
    'shares', (select count(*) from public.shares where status = 'Pending' and (b is null or branch_id = b))
      + (select count(*) from public.share_requests where status = 'Pending' and pay_from <= public.business_today() and (b is null or branch_id = b)),
    'notices', (select count(*) from public.payment_notices where status = 'waiting' and (b is null or branch_id = b)),
    'loans_committee', (select count(*) from public.loans where status = 'Pending' and (b is null or branch_id = b)),
    'write_offs', (select count(*) from public.loan_write_offs where status = 'Pending' and (b is null or branch_id = b)),
    -- Not a task of today, so it is shown but does not light the menu.
    'loans_parts', (select count(*) from public.loans l where l.status = 'Active' and public.loan_to_come(l) > 0 and (b is null or l.branch_id = b)),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and (b is null or branch_id = b)));
end; $$;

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
        sum(principal) as principal, sum(outstanding_balance) as outstanding, sum(public.loan_to_come(l)) as to_come from public.loans l where b is null or branch_id = b group by 1, 2) q), '[]'),
    -- A transfer has two ledger rows; it is counted once, on the sending side.
    'transactions', coalesce((select jsonb_agg(to_jsonb(q) order by q.type, q.status, q.channel) from (select tx_type as type, status, coalesce(payment_gateway, 'Internal') as channel,
        count(*) as n, sum(amount) as amount, count(*) filter (where day = d) as n_today, coalesce(sum(amount) filter (where day = d), 0) as today
        from (select t.*, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day from public.counted_transactions t
          where (b is null or t.branch_id = b) and not (t.tx_type = 'transfer' and t.balance_after > t.balance_before) and t.idempotency_key not like 'REV:%:dr') t group by 1, 2, 3) q), '[]'),
    'days', (select jsonb_agg(to_jsonb(q) order by q.at) from (select g::date as at,
        (select count(*) from public.members m where (b is null or m.branch_id = b) and (m.created_at at time zone 'Africa/Addis_Ababa')::date = g::date) as members, t.dep, t.wd
        from generate_series(d - 6, d, interval '1 day') g cross join lateral (select coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as dep,
          coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as wd from public.counted_transactions x where status = 'Completed' and (b is null or branch_id = b)
          and created_at >= g::timestamp at time zone 'Africa/Addis_Ababa' and created_at < (g + interval '1 day')::timestamp at time zone 'Africa/Addis_Ababa') t) q),
    'months', (select jsonb_agg(to_jsonb(q) order by q.at) from (select g::date as at,
        (select count(*) from public.members m where (b is null or m.branch_id = b) and m.created_at >= g::timestamp at time zone 'Africa/Addis_Ababa'
          and m.created_at < (g + interval '1 month')::timestamp at time zone 'Africa/Addis_Ababa') as members, t.dep, t.wd
        from generate_series(m0 - interval '11 months', m0, interval '1 month') g cross join lateral (select coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as dep,
          coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as wd from public.counted_transactions x where status = 'Completed' and (b is null or branch_id = b)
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

create or replace function public.payment_receipt(p_ref text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare t public.transactions%rowtype; o public.org_settings%rowtype; me record; x public.transactions%rowtype; v_member public.members%rowtype; v_other jsonb; v_lines jsonb := '[]'; v_total numeric; v_kind text;
  v_loan text; v_reversed boolean; v_staff boolean; v_label text; v_payout jsonb;
begin
  select * into me from public.current_active_profile();
  if not found then raise exception 'Sign in first' using errcode = '42501'; end if;
  v_staff := me.role <> 'customer';
  if p_ref ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then select * into t from public.transactions where id = p_ref::uuid;
  else select * into t from public.transactions where tx_ref = btrim(p_ref); end if;
  -- The same rule as the list of transactions. The answer is the same when it does not exist.
  if t.id is null or not (public.is_super_admin()
      or (not v_staff and exists (select 1 from public.members where id = t.member_id and user_id = auth.uid()))
      or (v_staff and public.has_permission('members.view_branch') and t.branch_id = me.branch_id)) then
    raise exception 'Payment not found' using errcode = 'P0002';
  end if;
  if t.status <> 'Completed' then raise exception 'There is no receipt yet, because this payment is not completed' using errcode = '22023'; end if;

  v_kind := t.tx_type; v_total := t.amount;
  if t.tx_type in ('loan_repayment', 'loan_interest') or (t.tx_type = 'fee' and t.tx_ref like 'PEN-%') then
    -- One repayment is written in up to three lines at the same moment. The member gets one receipt for all of it.
    v_kind := 'loan_repayment';
    select jsonb_agg(jsonb_build_object('label', case q.tx_type when 'loan_repayment' then 'Loan' when 'loan_interest' then 'Interest' else 'Late payment penalty' end, 'amount', q.amount, 'ref', q.tx_ref)
        order by array_position(array['loan_repayment', 'loan_interest', 'fee'], q.tx_type)), sum(q.amount)
      into v_lines, v_total from public.transactions q
      where q.account_id = t.account_id and q.created_at = t.created_at and q.status = 'Completed'
        and (q.tx_type in ('loan_repayment', 'loan_interest') or (q.tx_type = 'fee' and q.tx_ref like 'PEN-%'));
    for x in select * from public.transactions q where q.account_id = t.account_id and q.created_at = t.created_at and q.tx_type in ('loan_repayment', 'loan_interest') order by q.tx_type desc loop
      t := case when x.tx_type = 'loan_repayment' or t.tx_type = 'fee' then x else t end;
      select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) into v_loan from public.loans l where l.id = public.repaid_loan(x);
      exit when v_loan is not null;
    end loop;
  elsif t.tx_type = 'loan_disbursement' then
    select coalesce(jsonb_agg(jsonb_build_object('label', coalesce(q.narration, 'Fee'), 'amount', -q.amount, 'ref', q.tx_ref) order by q.tx_ref), '[]'), t.amount - coalesce(sum(q.amount), 0)
      into v_lines, v_total from public.transactions q
      where q.account_id = t.account_id and q.created_at = t.created_at and q.status = 'Completed' and q.tx_type = 'fee' and q.tx_ref like 'FEE-%';
    select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), case when p.amount < l.principal then jsonb_build_object('no', p.part_no, 'approved', l.principal, 'so_far', s.v, 'left', l.principal - s.v) end into v_loan, v_payout
      from public.loan_payouts p join public.loans l on l.id = p.loan_id cross join lateral (select sum(pp.amount) as v from public.loan_payouts pp where pp.loan_id = p.loan_id and pp.part_no <= p.part_no) s where p.tx_id = t.id;
  elsif t.tx_type = 'transfer' then
    -- The other person of a transfer: the name and the last four digits of the account, nothing else.
    select jsonb_build_object('name', m.full_name, 'account', '****' || right(a.account_number, 4)) into v_other
      from public.transactions q join public.members m on m.id = q.member_id join public.accounts a on a.id = q.account_id
      where q.id <> t.id and q.request_hash = t.request_hash
        and q.idempotency_key in (regexp_replace(t.idempotency_key, ':cr$', ':dr'), regexp_replace(t.idempotency_key, ':dr$', ':cr'), regexp_replace(t.idempotency_key, ':cr$', ''), t.idempotency_key || ':cr') limit 1;
  end if;

  v_reversed := exists (select 1 from public.transactions r where r.status = 'Completed' and r.reverses in
    (select q.id from public.transactions q where q.id = t.id or (v_kind = 'loan_repayment' and q.account_id = t.account_id and q.created_at = t.created_at)));
  select * into o from public.org_settings where id;
  select * into v_member from public.members where id = t.member_id;
  select case t.payment_gateway when 'Cash' then 'Branch cash desk' when 'Internal' then 'Vertex account' else coalesce(t.payment_gateway, 'Vertex account') end into v_label;
  return jsonb_build_object(
    'ref', t.tx_ref, 'kind', v_kind, 'in', t.balance_after > t.balance_before, 'at', t.created_at, 'amount', t.amount, 'total', v_total, 'lines', v_lines, 'other', v_other,
    'loan', v_loan, 'payout', v_payout, 'channel', v_label, 'channel_ref', nullif(btrim(t.gateway_ref), ''), 'note', nullif(btrim(t.narration), ''), 'reversed', v_reversed,
    'account', (select account_number from public.accounts where id = t.account_id), 'account_type', (select category from public.accounts where id = t.account_id),
    'member', v_member.full_name, 'number', v_member.member_number, 'branch', (select name from public.branches where id = t.branch_id),
    'served_by', case when v_staff then (select full_name from public.profiles where id = t.maker_id) end,
    'approved_by', case when v_staff then (select full_name from public.profiles where id = t.checker_id) end,
    'org', jsonb_build_object('name', o.name, 'short_name', o.short_name, 'slogan', o.slogan, 'city', o.city, 'address', nullif(concat_ws(', ', nullif(btrim(o.subtown), ''), nullif(btrim(o.kebele), '')), ''),
      'pobox', o.pobox, 'phones', o.phones, 'email', o.email, 'tin', o.tin, 'vat', o.vat, 'color', o.primary_color,
      'logo', (select data from public.org_images where kind in ('slip_logo', 'logo') order by kind = 'slip_logo' desc limit 1), 'stamp', (select data from public.org_images where kind = 'stamp')));
end; $$;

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
      from public.ledger_lines l left join public.members m on m.id = l.member_id join public.branches br on br.id = l.branch_id
      where l.created_at >= a and l.created_at < z and (b is null or l.branch_id = b) order by l.created_at desc, l.tx_ref limit v_max + 1) q;
  elsif p_id = 'cash_channel' then
    c := '[["Channel","text"],["Before (ETB)","money"],["Money in (ETB)","money"],["Money out (ETB)","money"],["Now (ETB)","money"]]';
    with q as (select head, coalesce(sum(case side when 'Debit' then amount else -amount end) filter (where created_at < a), 0) as o,
        coalesce(sum(amount) filter (where created_at >= a and side = 'Debit'), 0) as i, coalesce(sum(amount) filter (where created_at >= a and side = 'Credit'), 0) as w
      from public.ledger_lines where kind in ('deposit', 'withdrawal', 'settlement') and class = 'Asset' and created_at < z and (b is null or branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(head, o, i, w, o + i - w) order by head), jsonb_build_array('Total', sum(o), sum(i), sum(w), sum(o + i - w)) into r, tot from q;
  elsif p_id = 'cash_officer' then
    c := '[["Officer","text"],["Branch","text"],["Cash deposits","num"],["Cash in (ETB)","money"],["Cash withdrawals","num"],["Cash out (ETB)","money"],["Corrections (ETB)","money"],["Net cash (ETB)","money"]]';
    with q as (select coalesce(p.full_name, 'Not recorded') as who, br.name, count(*) filter (where tx_type = 'deposit') as dn, coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as d,
        count(*) filter (where tx_type = 'withdrawal') as wn, coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as w,
        coalesce(sum(case when t.balance_after > t.balance_before then amount else -amount end) filter (where tx_type = 'reversal'), 0) as v
      from public.transactions t left join public.profiles p on p.id = t.maker_id join public.branches br on br.id = t.branch_id
      where t.status = 'Completed' and t.payment_gateway = 'Cash' and t.tx_type in ('deposit', 'withdrawal', 'reversal') and t.created_at >= a and t.created_at < z
        and (b is null or t.branch_id = b) and (v_full or t.maker_id = auth.uid()) group by t.maker_id, 1, 2)
    select jsonb_agg(jsonb_build_array(who, name, dn, d, wn, w, v, d - w + v) order by who), jsonb_build_array('Total', '', sum(dn), sum(d), sum(wn), sum(w), sum(v), sum(d - w + v)) into r, tot from q;
  elsif p_id = 'income' then
    c := '[["Month","month"],["Income","text"],["Entries","num"],["Amount (ETB)","money"]]';
    with q as (select date_trunc('month', day)::date as mon, head, count(*) as n, sum(case side when 'Credit' then amount else -amount end) as amt from public.ledger_lines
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
    with q as (select case p_id when 'loan_status' then l.status when 'loan_product' then l.product_type else coalesce(m.gender, case when m.kind = 'individual' then 'Not recorded' else 'Institution' end) end as k, count(*) as n, sum(l.principal) as p,
        coalesce(sum(l.paid_out) filter (where l.status in ('Active', 'Closed', 'Written off')), 0) as d, coalesce(sum(l.outstanding_balance) filter (where l.status = 'Active'), 0) as o
      from public.loans l join public.members m on m.id = l.member_id where l.created_at < z and (b is null or l.branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(k, n, p, d, o) order by k), jsonb_build_array('Total', sum(n), sum(p), sum(d), sum(o)) into r, tot from q;
  elsif p_id in ('loans_active', 'loans_closed', 'loans_past_term') then
    c := '[["Loan","text"],["Member","text"],["Product","text"],["Applied","date"],["Term (months)","num"],["End of term","date"],["Amount (ETB)","money"],["Repaid (ETB)","money"],["Outstanding (ETB)","money"]]';
    with q as (select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, (l.created_at at time zone 'Africa/Addis_Ababa')::date as d, l.term_months as t,
        ((l.created_at at time zone 'Africa/Addis_Ababa')::date + make_interval(months => l.term_months))::date as e, l.paid_out as p, l.outstanding_balance as o
      from public.loans l join public.members m on m.id = l.member_id where (b is null or l.branch_id = b) and l.status = case p_id when 'loans_closed' then 'Closed' else 'Active' end)
    select (select jsonb_agg(jsonb_build_array(no, full_name, product_type, d, t, e, p, p - o, o) order by e) from (select * from q where p_id <> 'loans_past_term' or e < v_to order by e limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(p), 0), coalesce(sum(p - o), 0), coalesce(sum(o), 0)) from q where p_id <> 'loans_past_term' or e < v_to) into r, tot;
  elsif p_id = 'loans_parts' then
    c := '[["Loan","text"],["Member","text"],["Product","text"],["First part","date"],["Last part","date"],["Parts","num"],["Approved (ETB)","money"],["Paid out (ETB)","money"],["Still to pay out (ETB)","money"]]';
    with q as (select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, min(p.paid_on) as f, max(p.paid_on) as u, count(p.id) as n, l.principal as x, l.paid_out as y, public.loan_to_come(l) as o
      from public.loans l join public.members m on m.id = l.member_id left join public.loan_payouts p on p.loan_id = l.id
      where l.status = 'Active' and public.loan_to_come(l) > 0 and (b is null or l.branch_id = b) group by l.id, m.full_name)
    select (select jsonb_agg(jsonb_build_array(no, full_name, product_type, f, u, n, x, y, o) order by u, no) from (select * from q order by u, no limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', coalesce(sum(n), 0), coalesce(sum(x), 0), coalesce(sum(y), 0), coalesce(sum(o), 0)) from q) into r, tot;
  elsif p_id = 'loans_written_off' then
    c := '[["Written off on","date"],["Loan","text"],["Member","text"],["Product","text"],["Reason","text"],["Approved by","text"],["Written off (ETB)","money"],["Recovered (ETB)","money"],["Still owed (ETB)","money"]]';
    with q as (select (w.reviewed_at at time zone 'Africa/Addis_Ababa')::date as d, coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, w.reason, p.full_name as who, w.amount as x, w.amount - l.outstanding_balance as y, l.outstanding_balance as o
      from public.loan_write_offs w join public.loans l on l.id = w.loan_id join public.members m on m.id = w.member_id left join public.profiles p on p.id = w.reviewed_by
      where w.status = 'Completed' and w.reviewed_at >= a and w.reviewed_at < z and (b is null or w.branch_id = b))
    select (select jsonb_agg(jsonb_build_array(d, no, full_name, product_type, reason, who, x, y, o) order by d desc, no) from (select * from q order by d desc, no limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(x), 0), coalesce(sum(y), 0), coalesce(sum(o), 0)) from q) into r, tot;
  elsif p_id = 'top_borrowers' then
    c := '[["Member","text"],["Member number","text"],["Active loans","num"],["Borrowed (ETB)","money"],["Outstanding (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(full_name, member_number, n, p, o) order by o desc) into r from (select m.full_name, m.member_number, count(*) as n, sum(paid_out) as p, sum(outstanding_balance) as o
      from public.loans l join public.members m on m.id = l.member_id where l.status = 'Active' and (b is null or l.branch_id = b) group by m.id order by 5 desc limit 50) q;
  elsif p_id in ('tx_deposit', 'tx_withdrawal', 'tx_transfer', 'tx_loan_disbursement', 'tx_loan_repayment', 'tx_share_purchase', 'tx_share_refund', 'tx_fee', 'tx_loan_interest', 'tx_savings_interest', 'tx_dividend', 'tx_reversal', 'tx_not_posted', 'large_cash') then
    c := '[["Time","time"],["Reference","text"],["Member","text"],["Account","text"],["Branch","text"],["Channel","text"],["Status","text"],["Amount (ETB)","money"]]';
    with q as (select t.created_at, t.tx_ref, m.full_name, x.account_number, br.name, t.payment_gateway,
        case when exists (select 1 from public.transactions v where v.reverses = t.id and v.status = 'Completed') then 'Reversed' else t.status end as status, t.amount
      from public.transactions t join public.members m on m.id = t.member_id join public.accounts x on x.id = t.account_id join public.branches br on br.id = t.branch_id
      where t.created_at >= a and t.created_at < z and (b is null or t.branch_id = b) and not (t.tx_type = 'transfer' and t.balance_after > t.balance_before)
        and case p_id when 'tx_not_posted' then t.status <> 'Completed' when 'large_cash' then t.status = 'Completed' and t.payment_gateway = 'Cash' and t.amount >= 100000
          else t.status = 'Completed' and t.tx_type = substr(p_id, 4) end)
    select (select jsonb_agg(jsonb_build_array(created_at, tx_ref, full_name, account_number, name, payment_gateway, status, amount) order by created_at desc) from (select * from q order by created_at desc limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', count(*) filter (where status <> 'Reversed'), coalesce(sum(amount) filter (where status <> 'Reversed'), 0)) from q) into r, tot;
  elsif p_id = 'many_cash' then
    c := '[["Date","date"],["Member","text"],["Member number","text"],["Cash deposits","num"],["Together (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(day, full_name, member_number, n, s) order by day desc, s desc) into r from (select (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, m.full_name, m.member_number, count(*) as n, sum(amount) as s
      from public.counted_transactions t join public.members m on m.id = t.member_id where t.status = 'Completed' and t.tx_type = 'deposit' and t.payment_gateway = 'Cash' and t.created_at >= a and t.created_at < z
        and (b is null or t.branch_id = b) group by 1, m.id having count(*) >= 3 order by 1 desc limit v_max + 1) q;
  elsif p_id = 'tx_member' then
    c := '[["Member","text"],["Member number","text"],["Deposits (ETB)","money"],["Withdrawals (ETB)","money"],["Loan repayments (ETB)","money"],["Entries","num"]]';
    select jsonb_agg(jsonb_build_array(full_name, member_number, d, w, l, n) order by d desc, full_name) into r from (select m.full_name, m.member_number, coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as d,
        coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as w, coalesce(sum(amount) filter (where tx_type = 'loan_repayment'), 0) as l, count(*) as n
      from public.counted_transactions t join public.members m on m.id = t.member_id where t.status = 'Completed' and t.tx_type <> 'reversal' and t.created_at >= a and t.created_at < z and (b is null or t.branch_id = b) group by m.id order by 3 desc limit v_max + 1) q;
  elsif p_id = 'tx_day' then
    c := '[["Date","date"],["Deposits","num"],["Deposited (ETB)","money"],["Average deposit (ETB)","money"],["Withdrawals","num"],["Withdrawn (ETB)","money"],["Average withdrawal (ETB)","money"]]';
    with q as (select (created_at at time zone 'Africa/Addis_Ababa')::date as day, count(*) filter (where tx_type = 'deposit') as dn, coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as d,
        count(*) filter (where tx_type = 'withdrawal') as wn, coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as w from public.counted_transactions
      where status = 'Completed' and tx_type in ('deposit', 'withdrawal') and created_at >= a and created_at < z and (b is null or branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(day, dn, d, round(d / nullif(dn, 0), 2), wn, w, round(w / nullif(wn, 0), 2)) order by day desc),
      jsonb_build_array('Total', sum(dn), sum(d), round(sum(d) / nullif(sum(dn), 0), 2), sum(wn), sum(w), round(sum(w) / nullif(sum(wn), 0), 2)) into r, tot from q;
  elsif p_id in ('member_gender', 'member_kind', 'member_month', 'member_channel') then
    c := jsonb_build_array(case p_id when 'member_gender' then '["Gender","text"]'::jsonb when 'member_kind' then '["Kind of member","text"]'::jsonb when 'member_month' then '["Month","month"]'::jsonb else '["Registered through","text"]'::jsonb end,
      '["Members","num"]'::jsonb, '["Verified","num"]'::jsonb, '["Waiting for KYC","num"]'::jsonb, '["With mobile login","num"]'::jsonb);
    with q as (select case p_id when 'member_gender' then coalesce(gender, case when kind = 'individual' then 'Not recorded' else 'Institution' end) when 'member_kind' then case kind when 'individual' then case when employer_id is null then 'Person' else 'Person, worker of a member institution' end when 'institution' then 'Institution' else 'Mini-SACCO' end when 'member_month' then to_char(created_at at time zone 'Africa/Addis_Ababa', 'YYYY-MM') || '-01'
          else case channel when 'fayda' then 'Fayda ID' when 'phone' then 'Mobile app' else 'Branch, manual documents' end end as k,
        count(*) as n, count(*) filter (where kyc_status = 'verified') as v, count(*) filter (where kyc_status in ('pending', 'kyc_waiting')) as w, count(user_id) as u
      from public.members where b is null or branch_id = b group by 1)
    select jsonb_agg(jsonb_build_array(k, n, v, w, u) order by k desc), jsonb_build_array('Total', sum(n), sum(v), sum(w), sum(u)) into r, tot from q;
  elsif p_id = 'shareholders' then
    c := '[["Member","text"],["Member number","text"],["Shares","num"],["Share capital (ETB)","money"],["Dividend recorded (ETB)","money"]]';
    with q as (select m.full_name, m.member_number, sum(s.shares_count) as n, sum(s.total_amount) as t, sum(s.dividend_earned) as d
      from public.shares s join public.members m on m.id = s.member_id where s.status = 'Verified' and (b is null or s.branch_id = b) group by m.id having sum(s.shares_count) <> 0)
    select (select jsonb_agg(jsonb_build_array(full_name, member_number, n, t, d) order by t desc) from (select * from q order by t desc limit v_max + 1) l),
      (select jsonb_build_array('Total', '', sum(n), sum(t), sum(d)) from q) into r, tot;
  elsif p_id = 'unchecked_accounts' then
    c := '[["Member","text"],["Member number","text"],["Branch","text"],["ID check","text"],["Account","text"],["Account status","text"],["Opened","time"]]';
    select jsonb_agg(jsonb_build_array(full_name, member_number, name, kyc, account_number, status, created_at) order by created_at) into r from (
      select m.full_name, m.member_number, br.name, case m.kyc_status when 'pending' then 'Waiting' when 'kyc_waiting' then 'Waiting' when 'rejected' then 'Rejected' else coalesce(m.kyc_status, 'None') end as kyc, x.account_number, x.status, x.created_at
      from public.accounts x join public.members m on m.id = x.member_id join public.branches br on br.id = x.branch_id
      where m.kyc_status is distinct from 'verified' and x.status <> 'Closed' and (b is null or x.branch_id = b) order by x.created_at limit v_max + 1) q;
  else
    raise exception 'Unknown report' using errcode = '22023';
  end if;
  r := coalesce(r, '[]');
  return jsonb_build_object('columns', c, 'rows', case when jsonb_array_length(r) > v_max then r - v_max else r end, 'total', case when jsonb_array_length(r) > 0 then tot end,
    'cut', jsonb_array_length(r) > v_max, 'from', v_from, 'to', v_to);
end; $$;

