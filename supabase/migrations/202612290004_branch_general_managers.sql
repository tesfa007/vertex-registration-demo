-- One General Manager per branch, and instant credit that the branch manager decides alone up to an amount.
-- The person in org_settings.general_manager stays: that person takes the branches without a General Manager of their own.
create table if not exists public.branch_general_managers (
  branch_id uuid primary key references public.branches(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  updated_by uuid references public.profiles(id) on delete set null, updated_at timestamptz not null default now()
);
alter table public.branch_general_managers enable row level security;
revoke all on public.branch_general_managers from public, anon, authenticated;
grant all on public.branch_general_managers to service_role;
-- Instant credit above this amount also needs the General Manager. 0: always.
alter table public.org_settings add column if not exists instant_gm_above numeric(14,2) not null default 10000 check (instant_gm_above >= 0);
-- False: the branch decided alone, because the amount was small enough on that day.
alter table public.loans add column if not exists gm_needed boolean not null default true;

create or replace function public.general_manager_of(p_branch uuid) returns uuid language sql stable security definer set search_path = public as $$
  select coalesce((select p.id from public.branch_general_managers g join public.profiles p on p.id = g.user_id where g.branch_id = p_branch and p.account_status = 'active' and p.role not in ('customer', 'super_admin')), public.active_general_manager());
$$;
-- The branches whose loans the signed-in person decides as General Manager.
create or replace function public.my_gm_branches() returns uuid[] language plpgsql stable security definer set search_path = public as $$
declare v uuid[];
begin
  if auth.uid() is null or not (exists (select 1 from public.branch_general_managers where user_id = auth.uid()) or public.active_general_manager() = auth.uid()) then return '{}'; end if;
  if (select mode from public.staff_access_state(auth.uid())) is distinct from 'normal' then return '{}'; end if;
  select coalesce(array_agg(id), '{}') into v from public.branches where public.general_manager_of(id) = auth.uid();
  return v;
end $$;
create or replace function public.is_general_manager() returns boolean language sql stable security definer set search_path = public as $$ select cardinality(public.my_gm_branches()) > 0; $$;

-- Instant credit belongs to the branch manager. Loan officers decide only where no branch manager is active.
create or replace function public.credit_deciders(p_branch uuid) returns uuid[] language sql stable security definer set search_path = public as $$
  with s as (select p.id, p.role = 'branch_manager' or exists (select 1 from public.employee_roles r where r.user_id = p.id and r.role = 'branch_manager') as head
    from public.profiles p where p.account_status = 'active' and p.role not in ('customer', 'super_admin') and p.branch_id = p_branch)
  select coalesce(array_agg(id), '{}') from s where head or (not exists (select 1 from s x where x.head) and public.staff_base_permission(id, 'loans.process_branch'));
$$;
create or replace function public.decides_for_branch(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.current_active_profile() p where p.branch_id = p_branch and p.role not in ('customer', 'super_admin')
    and (p.role = 'branch_manager' or public.has_permission('loans.process_branch')) and auth.uid() = any(public.credit_deciders(p_branch)));
$$;
-- Loan officers still see the requests of their branch.
create or replace function public.sees_branch_credit(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.current_active_profile() p where p.role not in ('customer', 'super_admin') and p.branch_id = p_branch and (p.role = 'branch_manager' or public.has_permission('loans.process_branch')));
$$;

create or replace function public.tell_general_manager(p_text text, p_ref uuid) returns void language plpgsql security definer set search_path = public as $$
declare v_gm uuid := public.general_manager_of((select branch_id from public.loans where id = p_ref));
begin
  perform public.notify_users(case when v_gm is null then public.super_admins() else array[v_gm] end, 'waiting_loan', 'Loan for the General Manager',
    p_text || case when v_gm is null then ' No General Manager is chosen for this branch yet (Admin, Transactions).' else '' end, p_ref);
end $$;

-- Only one branch, from the form of a user. Null takes the person away.
create or replace function public.save_branch_general_manager(p_branch uuid, p_user uuid) returns void language plpgsql security definer set search_path = public as $$
declare v_old uuid; v_name text;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  select name into v_name from public.branches where id = p_branch; if not found then raise exception 'Choose the branch' using errcode = '22023'; end if;
  if p_user is not null and not exists (select 1 from public.profiles where id = p_user and account_status = 'active' and role not in ('customer', 'super_admin')) then
    raise exception 'Choose an active staff member who is not a Super Admin' using errcode = '22023'; end if;
  select user_id into v_old from public.branch_general_managers where branch_id = p_branch;
  if v_old is not distinct from p_user then return; end if;
  if p_user is null then delete from public.branch_general_managers where branch_id = p_branch;
  else
    insert into public.branch_general_managers(branch_id, user_id, updated_by) values (p_branch, p_user, auth.uid()) on conflict (branch_id) do update set user_id = excluded.user_id, updated_by = excluded.updated_by, updated_at = now();
    perform public.notify_users(array[p_user], 'result', 'You are the General Manager of ' || v_name, 'Loans of this branch come to you after the credit committee. Open Loan, Manager and Finance.', null);
  end if;
  insert into public.audit_logs(actor_id, actor_name, actor_role, action, entity, record_id, reference, branch_id, changes)
    select p.id, p.full_name, p.role, 'General Manager changed', 'Branch', p_branch::text, v_name, p_branch, jsonb_build_object('general_manager', jsonb_build_array((select full_name from public.profiles where id = v_old), (select full_name from public.profiles where id = p_user)))
    from public.profiles p where p.id = auth.uid();
end $$;
-- All at once: {branches: {branch: person or null}, other: person or null, above: amount}.
create or replace function public.save_general_managers(p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare k text; v text; v_other uuid := nullif(p->>'other', '')::uuid;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'above', '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then raise exception 'Enter the amount of instant credit, 0 or more' using errcode = '22023'; end if;
  for k, v in select key, value from jsonb_each_text(coalesce(p->'branches', '{}')) loop perform public.save_branch_general_manager(k::uuid, nullif(v, '')::uuid); end loop;
  if v_other is distinct from (select general_manager from public.org_settings where id) then perform public.save_general_manager(v_other); end if;
  update public.org_settings set instant_gm_above = (p->>'above')::numeric, updated_by = auth.uid(), updated_at = now() where id;
end $$;

CREATE OR REPLACE FUNCTION public.save_general_manager(p_user uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if p_user is not null and not exists (select 1 from public.profiles where id = p_user and account_status = 'active' and role not in ('customer', 'super_admin')) then
    raise exception 'Choose an active staff member who is not a Super Admin' using errcode = '22023';
  end if;
  update public.org_settings set general_manager = p_user, updated_by = auth.uid(), updated_at = now() where id;
  if p_user is not null then perform public.notify_users(array[p_user], 'result', 'You are the General Manager', 'Loans of the branches without a General Manager of their own come to you after the credit committee. Open Loan, Manager and Finance.', null); end if;
end; $function$;

CREATE OR REPLACE FUNCTION public.decide_loan_manager(p_loan uuid, p_yes boolean, p_note text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare l public.loans%rowtype; m public.members%rowtype; v_note text := btrim(coalesce(p_note, '')); v_no text; v_amt text;
begin
  select * into l from public.loans where id = p_loan for update;
  if not (coalesce(l.branch_id = any(public.my_gm_branches()), false) or public.super_stands_in()) then raise exception 'Only the General Manager of this branch can decide on this step' using errcode = '42501'; end if;
  if not found or l.status <> 'Approved' then raise exception 'The credit committee must approve this loan first' using errcode = '22023'; end if;
  if l.gm_approved_at is not null then raise exception 'This loan was already approved. Finance pays it out now' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse the loan' using errcode = '22023'; end if;
  select * into m from public.members where id = l.member_id;
  if l.requested_by = public.second_person() then raise exception 'You entered this loan application, so another person must decide' using errcode = '42501'; end if;
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id) then raise exception 'This is your own loan, so another person must decide' using errcode = '42501'; end if;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); v_amt := to_char(l.principal, 'FM999,999,999,990.00');
  if not p_yes then
    if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.loans set status = 'Rejected', decision_note = v_note where id = l.id;
    perform public.notify_users(array[l.requested_by], 'result', 'Loan refused by the General Manager', m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). ' || v_note, l.id);
    perform public.notify_users(array[m.user_id], 'loan', 'Your loan was not approved', 'Request ' || v_no || ' of ETB ' || v_amt || '. ' || v_note, l.id);
    perform public.queue_event_sms('loan.request.rejected', l.member_id, l.branch_id, l.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', to_char(now() at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI')));
    return 'Rejected';
  end if;
  update public.loans set gm_approved_by = auth.uid(), gm_approved_at = now() where id = l.id;
  perform public.tell_loan_payers(l.branch_id, m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). The General Manager approved it.', l.id);
  perform public.notify_users(array[l.requested_by], 'result', 'Loan approved', m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). Finance pays it out now.', l.id);
  perform public.notify_users(array[m.user_id], 'loan', 'Your loan is approved', 'Vertex SACCO approved your request ' || v_no || ' of ETB ' || v_amt || '. The money comes to your account next.', l.id);
  perform public.queue_event_sms('loan.request.approved', l.member_id, l.branch_id, l.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', to_char(now() at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI')));
  return 'Approved';
end; $function$;

CREATE OR REPLACE FUNCTION public.decide_instant_credit(p_loan uuid, p_yes boolean, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare l public.loans%rowtype; m public.members%rowtype; a public.accounts%rowtype; c jsonb; v_super boolean := public.is_super_admin(); v_branch boolean; v_note text := btrim(coalesce(p_note, '')); v_no text; v_amt text; v_tx uuid; v_ref text; v_one boolean; v_stage text; v_gm boolean; v_small boolean;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into l from public.loans where id = p_loan and product_type = 'Instant Credit' and from_app for update;
  v_gm := coalesce(l.branch_id = any(public.my_gm_branches()), false);
  if l.id is null or not (v_super or public.sees_branch_credit(l.branch_id) or v_gm or public.may_pay_loan(l.branch_id)) then raise exception 'You cannot decide on this request. The branch manager approves first, the General Manager approves large amounts, then Finance pays' using errcode = '42501'; end if;
  if l.status <> 'Pending' then raise exception 'This request was already decided' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse the request' using errcode = '22023'; end if;
  v_branch := l.branch_approved_at is null;
  v_stage := case when v_branch then 'branch' when l.gm_needed and l.gm_approved_at is null then 'manager' else 'finance' end;
  if v_stage = 'branch' and not (v_super or public.decides_for_branch(l.branch_id)) then raise exception 'The branch manager approves this request first' using errcode = '42501'; end if;
  if v_stage = 'manager' and not (v_gm or public.super_stands_in()) then raise exception 'The branch has approved this request. The General Manager decides now' using errcode = '42501'; end if;
  if v_stage = 'finance' and not public.may_pay_loan(l.branch_id) then raise exception 'This request is approved. Finance pays it out now' using errcode = '42501'; end if;
  select * into m from public.members where id = l.member_id for update;
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id) then raise exception 'This is your own request, so another person must decide' using errcode = '42501'; end if;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); v_amt := to_char(l.principal, 'FM999,999,999,990.00');

  if not p_yes then
    if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.loans set status = 'Rejected', decision_note = v_note where id = l.id;
    perform public.tell_member(m.user_id, 'loan', 'Credit request not approved', 'ETB ' || v_amt || ' (' || v_no || '). ' || v_note, l.id);
    return jsonb_build_object('status', 'Rejected');
  end if;

  if v_stage = 'manager' and l.branch_approved_by = public.second_person() then raise exception 'You gave the approval of the branch, so another person must give the next one' using errcode = '42501'; end if;
  if v_stage = 'finance' and public.second_person() in (l.branch_approved_by, l.gm_approved_by) then raise exception 'You approved this request, so another person must pay it out' using errcode = '42501'; end if;
  if m.kyc_status <> 'verified' or m.app_opened_at is not null then raise exception 'Check the ID of this member first' using errcode = '22023'; end if;
  c := public.instant_limit(m.id);
  if c is null then raise exception 'Instant credit is switched off in Admin, Transactions' using errcode = '22023'; end if;
  if c->>'reason' is not null then raise exception '%', case c->>'reason' when 'late' then 'This member has a late loan' else 'This member has no open savings account' end using errcode = '22023'; end if;
  if l.principal > (c->>'limit')::numeric then raise exception 'The limit of this member is ETB % now, so this request cannot be approved', to_char((c->>'limit')::numeric, 'FM999,999,999,990') using errcode = '22023'; end if;

  -- While all rights are open, one approval of a Super Admin is the step of the branch and of the General Manager. Paying stays a step of its own.
  v_one := v_stage = 'branch' and public.super_stands_in();
  v_small := l.principal <= (select instant_gm_above from public.org_settings where id);
  if v_stage = 'branch' then
    update public.loans set branch_approved_by = auth.uid(), branch_approved_at = now(), gm_needed = not v_small where id = l.id;
    if not v_one and not v_small then
      perform public.tell_general_manager('Instant credit of ' || m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). The branch approved it.', l.id);
      return jsonb_build_object('status', 'Pending', 'stage', 'manager');
    end if;
  end if;
  if v_stage = 'manager' or v_one or (v_stage = 'branch' and v_small) then
    if v_small and v_stage = 'branch' then update public.loans set approved_by = auth.uid() where id = l.id;
    else update public.loans set gm_approved_by = auth.uid(), gm_approved_at = now(), approved_by = auth.uid() where id = l.id; end if;
    perform public.tell_member(m.user_id, 'loan', 'Your credit is approved', 'ETB ' || v_amt || ' (' || v_no || '). Vertex SACCO approved your request. The money comes to your savings account next.', l.id);
    perform public.tell_loan_payers(l.branch_id, 'Instant credit of ' || m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). ' || case when v_small and v_stage = 'branch' then 'The branch approved it.' else 'The General Manager approved it.' end, l.id);
    return jsonb_build_object('status', 'Pending', 'stage', 'finance');
  end if;

  select * into a from public.accounts where id = l.account_id for update;
  if a.status <> 'Verified' then raise exception 'The savings account of this member is not open (%)', a.status using errcode = '22023'; end if;
  perform set_config('vertex.app_service', m.id::text, true);
  update public.accounts set balance = a.balance + l.principal, updated_at = now() where id = a.id;
  update public.loans set status = 'Approved', policy_notes = jsonb_build_array('Approved by the branch' || case when l.gm_needed then ' and the General Manager' else '' end || '. Step ' || (c->>'step') || ' of ' || (c->>'steps') || ', limit ETB ' || to_char((c->>'top')::numeric, 'FM999,999,999,990')) where id = l.id;
  update public.loans set status = 'Active', disbursement_gateway = 'Internal', paid_out = l.principal where id = l.id;
  v_ref := 'LN-' || upper(substr(gen_random_uuid()::text, 1, 8));
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
  values ('instant:' || l.id, encode(digest(l.id::text || '|' || l.principal::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, v_ref, 'loan_disbursement', l.principal, a.balance, a.balance + l.principal, 'Internal', auth.uid(), 'Completed',
    'Instant credit' || coalesce('. ' || l.payout_note || ' of the member', '')) returning id into v_tx;
  insert into public.loan_payouts(loan_id, tx_id, part_no, amount, paid_on, month_no, paid_by) values (l.id, v_tx, 1, l.principal, public.business_today(), 0, auth.uid());
  perform set_config('vertex.app_service', '', true);
  perform public.tell_member(m.user_id, 'loan', 'Instant credit received', 'ETB ' || v_amt || ' is in account ****' || right(a.account_number, 4) || '. Loan ' || v_no || ', ' || l.term_months || case when l.term_months = 1 then ' month' else ' months' end
    || '. First payment on ' || to_char(public.business_today() + make_interval(months => 1), 'FMDD Mon YYYY') || case when l.term_months > 1 then ', then every month' else '' end || '. Ref ' || v_ref || '.', l.id);
  perform public.notify_users(public.credit_deciders(l.branch_id), 'waiting_loan', 'Instant credit paid out', m.full_name || ', ETB ' || v_amt || ' (' || v_no || ').', l.id);
  return jsonb_build_object('status', 'Active', 'tx', v_tx, 'tx_ref', v_ref);
end; $function$;

CREATE OR REPLACE FUNCTION public.instant_requests()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_super boolean := public.is_super_admin(); v_mine uuid[] := public.my_gm_branches(); me record;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' or not (v_super or public.sees_branch_credit(me.branch_id) or cardinality(v_mine) > 0 or public.has_permission('finance.disburse_loan')) then raise exception 'The loan officers and the manager of the branch, the General Manager and Finance see these requests' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(x.j order by x.open desc, x.created_at desc) from (
    select l.created_at, l.status = 'Pending' as open, jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member_id', m.id, 'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'branch', b.name,
      'amount', l.principal, 'months', l.term_months, 'rate', l.interest_rate, 'at', l.created_at, 'to', l.payout_note, 'status', l.status, 'note', l.decision_note,
      'stage', case when l.status = 'Pending' then case when l.branch_approved_at is null then 'branch' when l.gm_needed and l.gm_approved_at is null then 'manager' else 'finance' end end, 'id_ok', m.kyc_status = 'verified' and m.app_opened_at is null,
      'branch_by', p.full_name, 'branch_at', l.branch_approved_at, 'manager_by', q.full_name, 'paid_by', (select f.full_name from public.loan_payouts y join public.profiles f on f.id = y.paid_by where y.loan_id = l.id order by y.part_no limit 1), 'credit', case when l.status = 'Pending' then public.instant_limit(m.id) end, 'points', case when l.status = 'Pending' then (select r.points from public.credit_rows(null, m.id) r) end,
      'gm_needed', case when l.status = 'Pending' and l.branch_approved_at is null then l.principal > (select instant_gm_above from public.org_settings where id) else l.gm_needed end, 'one_step', v_super and l.status = 'Pending' and l.branch_approved_at is null and public.second_person() is null,
      'people', case when l.status = 'Pending' then (select coalesce(jsonb_agg(jsonb_build_object('name', s.full_name, 'role', s.role) order by s.role <> 'branch_manager', s.full_name), '[]') from public.profiles s
        where s.id = any(case when l.branch_approved_at is null then public.credit_deciders(l.branch_id) when l.gm_needed and l.gm_approved_at is null then array[public.general_manager_of(l.branch_id)] else public.loan_payers(l.branch_id) end)) end,
      'can', l.status = 'Pending' and case when l.branch_approved_at is null then v_super or public.decides_for_branch(l.branch_id) when l.gm_needed and l.gm_approved_at is null then l.branch_id = any(v_mine) or public.super_stands_in() else public.may_pay_loan(l.branch_id) end) as j
    from public.loans l join public.members m on m.id = l.member_id left join public.branches b on b.id = l.branch_id left join public.profiles p on p.id = l.branch_approved_by left join public.profiles q on q.id = case when l.gm_needed then coalesce(l.gm_approved_by, l.approved_by) end
    where l.product_type = 'Instant Credit' and l.from_app and (v_super or l.branch_id = any(v_mine) or (l.branch_id = me.branch_id and (public.sees_branch_credit(l.branch_id) or public.has_permission('finance.disburse_loan'))) or public.may_pay_loan(l.branch_id)) order by l.status = 'Pending' desc, l.created_at desc limit 200) x), '[]'::jsonb);
end; $function$;

CREATE OR REPLACE FUNCTION public.loan_desk()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_mine uuid[] := public.my_gm_branches(); v_in boolean := public.super_stands_in(); v_super boolean := public.is_super_admin();
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  return jsonb_build_object('managers', coalesce((select jsonb_agg(jsonb_build_object('branch', b.name, 'name', p.full_name) order by b.name) from public.branches b left join public.profiles p on p.id = public.general_manager_of(b.id) where b.is_active and (v_super or b.id = any(v_mine) or b.id = (select branch_id from public.current_active_profile()))), '[]'), 'is_manager', cardinality(v_mine) > 0, 'list', coalesce((select jsonb_agg(x.j order by x.at) from (
    select l.created_at as at, jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'branch', b.name, 'product', l.product_type,
      'amount', l.principal, 'rate', l.interest_rate, 'months', l.term_months, 'purpose', l.purpose, 'at', l.created_at, 'notes', coalesce(l.policy_notes, '[]'), 'entered_by', e.full_name,
      'votes', (select coalesce(jsonb_agg(jsonb_build_object('name', v.full_name, 'vote', c.vote, 'comment', c.comment) order by v.full_name), '[]') from public.loan_committee_votes c join public.profiles v on v.id = c.voter_id where c.loan_id = l.id),
      'stage', case when l.gm_approved_at is null then 'manager' else 'finance' end, 'manager_by', g.full_name, 'manager', (select p.full_name from public.profiles p where p.id = public.general_manager_of(l.branch_id)), 'manager_at', l.gm_approved_at,
      'payers', (select coalesce(jsonb_agg(p.full_name order by p.full_name), '[]') from public.profiles p where p.id = any(public.loan_payers(l.branch_id))),
      'can', case when l.gm_approved_at is null then l.branch_id = any(v_mine) or v_in else public.may_pay_loan(l.branch_id) end) as j
    from public.loans l join public.members m on m.id = l.member_id left join public.branches b on b.id = l.branch_id left join public.profiles e on e.id = l.requested_by left join public.profiles g on g.id = l.gm_approved_by
    where l.status = 'Approved' and (v_super or l.branch_id = any(v_mine) or public.may_pay_loan(l.branch_id) or (public.has_permission('members.view_branch') and l.branch_id = (select branch_id from public.current_active_profile())))
    limit 300) x), '[]'));
end; $function$;

CREATE OR REPLACE FUNCTION public.loan_panel()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me record; v_super boolean := public.is_super_admin(); v_mine uuid[] := public.my_gm_branches(); v_in boolean := public.super_stands_in(); v_seat boolean; v_branch boolean; v_pay boolean; v_quorum integer;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  v_seat := exists (select 1 from public.committee_members where user_id = auth.uid() and is_active);
  v_branch := public.sees_branch_credit(me.branch_id); v_pay := public.has_permission('finance.disburse_loan');
  if not (v_super or cardinality(v_mine) > 0 or v_seat or v_branch or v_pay) then return jsonb_build_object('on', false, 'list', '[]'::jsonb); end if;
  select required_quorum into v_quorum from public.approval_policies where policy_key = 'default_high_value';
  return jsonb_build_object('on', true, 'quorum', coalesce(v_quorum, 2), 'list', coalesce((select jsonb_agg(to_jsonb(y) order by y.can desc, y.at) from (
    select x.id, coalesce(x.loan_number, 'LN-' || upper(left(x.id::text, 8))) as number, m.full_name as member, m.member_number, b.name as branch, x.product_type as product, x.principal as amount, x.term_months as months, x.created_at as at, x.from_app, x.instant, case when x.instant and x.branch_approved_at is null then x.principal > (select instant_gm_above from public.org_settings where id) else x.gm_needed end as gm_needed, x.stage,
      (select count(*) from public.loan_committee_votes v where v.loan_id = x.id and v.vote = 'approve') as votes,
      (select coalesce(jsonb_agg(s.full_name order by s.full_name), '[]') from public.profiles s where s.account_status = 'active' and s.id = any(case x.stage when 'branch' then public.credit_deciders(x.branch_id)
        when 'committee' then array(select c.user_id from public.committee_members c where c.is_active and c.branch_id = x.branch_id and not exists (select 1 from public.loan_committee_votes v where v.loan_id = x.id and v.voter_id = c.user_id))
        when 'manager' then array[public.general_manager_of(x.branch_id)] else public.loan_payers(x.branch_id) end)) as people,
      case when m.user_id = public.second_person() or exists (select 1 from public.staff_settings z where z.user_id = public.second_person() and z.member_id = m.id) then false
        else case x.stage when 'branch' then v_super or public.decides_for_branch(x.branch_id)
        when 'committee' then (v_super or (v_seat and x.branch_id = me.branch_id)) and x.requested_by is distinct from coalesce(public.second_person(), '00000000-0000-0000-0000-000000000000') and not exists (select 1 from public.loan_committee_votes v where v.loan_id = x.id and v.voter_id = auth.uid())
        when 'manager' then x.branch_id = any(v_mine) or v_in else public.may_pay_loan(x.branch_id) end end as can
    from (select l.*, l.product_type = 'Instant Credit' and l.from_app as instant, case when l.status = 'Pending' and not (l.product_type = 'Instant Credit' and l.from_app) then 'committee'
        when l.status = 'Pending' and l.branch_approved_at is null then 'branch' when l.gm_needed and l.gm_approved_at is null then 'manager' else 'finance' end as stage
      from public.loans l where l.status in ('Pending', 'Approved')) x join public.members m on m.id = x.member_id left join public.branches b on b.id = x.branch_id
    where v_super or x.branch_id = any(v_mine) or (x.branch_id = me.branch_id and (v_seat or v_branch or v_pay)) or public.may_pay_loan(x.branch_id)
    order by x.created_at limit 200) y), '[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION public.loan_schedule(p_loan uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare l public.loans%rowtype; m numeric; v_pay numeric[] := '{}'; v_bal numeric[] := '{}'; v_on date[] := '{}'; v_k integer[] := '{}'; v_left numeric; v_i numeric; v_p numeric; v_isum numeric; v_psum numeric;
  v_rows jsonb := '[]'; v_from date; v_due date; v_prev date; x record;
begin
  select * into l from public.loans where id = p_loan;
  if not found or not (public.is_super_admin() or l.branch_id = any(public.my_gm_branches()) or public.may_pay_loan(l.branch_id) or public.app_serves(l.member_id) or (public.has_permission('members.view_branch') and l.branch_id = (select branch_id from public.current_active_profile()))) then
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
end; $function$;

CREATE OR REPLACE FUNCTION public.may_review_loan(p_branch uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select public.is_super_admin() or coalesce(p_branch = any(public.my_gm_branches()), false) or exists (select 1 from public.current_active_profile() p where p.role <> 'customer' and p.branch_id = p_branch
    and (public.has_permission('members.view_branch') or public.has_permission('loans.process_branch') or exists (select 1 from public.committee_members c where c.user_id = auth.uid() and c.is_active)));
$function$;

CREATE OR REPLACE FUNCTION public.my_account()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.profiles%rowtype; m public.members%rowtype;
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'This sign-in is not active. Please contact your branch' using errcode = '42501'; end if;
  select * into me from public.profiles where id = auth.uid();
  if me.role <> 'customer' then return jsonb_build_object('role', 'staff'); end if;
  select * into m from public.members where user_id = me.id;
  if not found then return jsonb_build_object('role', 'customer', 'name', me.full_name, 'member', null); end if;
  return jsonb_build_object('role', 'customer', 'name', m.full_name,
    'member', jsonb_build_object('number', m.member_number, 'phone', m.phone, 'kyc', m.kyc_status, 'id_waiting', m.app_opened_at is not null, 'id_sent', m.app_opened_at is not null and coalesce(cardinality(public.member_missing(m)), 0) = 0, 'since', m.created_at, 'city', m.city, 'subcity', m.subcity,
      'nominee', m.nominee_name, 'nominee_relationship', case when m.kind = 'individual' then m.nominee_relationship else m.institution->>'contact_role' end, 'kind', m.kind, 'gender', m.gender, 'dob', m.date_of_birth, 'occupation', m.occupation, 'nominee_phone', m.nominee_phone, 'fan', m.fan is not null,
      'application', case when m.kyc_status in ('pending', 'kyc_waiting') then jsonb_build_object('shares', m.application->'purchased', 'monthly', m.application->'monthly') end, 'branch', (select name from public.branches where id = m.branch_id)),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category, 'balance', a.balance, 'reserved', a.reserved_fund,
        'rate', a.interest_rate, 'matures', a.matures_on, 'status', a.status) order by a.created_at) from public.accounts a where a.member_id = m.id), '[]'::jsonb),
    'saving', (select jsonb_build_object('monthly', s.monthly, 'behind', s.behind, 'months', s.months_behind) from public.saving_status(null, m.id) s where s.monthly > 0 or s.behind > 0),
    'shares', coalesce((select jsonb_agg(jsonb_build_object('count', s.shares_count, 'total', s.total_amount, 'status', s.status, 'at', s.created_at) order by s.created_at) from public.shares s where s.member_id = m.id), '[]'::jsonb),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'purpose', l.purpose, 'paid_out', l.disbursed_on,
        'next_due', case when l.status = 'Active' and l.disbursed_on is not null and l.outstanding_balance > 0 then (l.disbursed_on + make_interval(months => least(public.loan_months_due(l) + 1, l.term_months)))::date end, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 
        -- Of a loan paid out in parts, the app counts only the money the member already has.
        'principal', case when l.status in ('Active', 'Closed', 'Written off') then coalesce(l.paid_out, l.principal) else l.principal end, 'approved', l.principal, 'stage', case when l.status = 'Pending' and l.product_type = 'Instant Credit' then case when l.branch_approved_at is null then 'branch' when l.gm_needed and l.gm_approved_at is null then 'manager' else 'finance' end when l.status = 'Approved' then case when l.gm_approved_at is null then 'manager' else 'finance' end end, 'note', case when l.status = 'Rejected' then l.decision_note end, 'to_come', case when l.status = 'Active' then public.loan_to_come(l) else 0 end, 'rate', l.interest_rate,
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'overdue', case when l.status = 'Written off' then to_jsonb(l.outstanding_balance + l.interest_owed + l.penalty_owed) else public.loan_late(l)->'overdue' end,
        -- The member still owes a written-off loan, so the app shows it as an open, late loan.
        'status', case l.status when 'Written off' then 'Active' else l.status end, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'notices', coalesce((select jsonb_agg(n.j order by n.created_at desc) from (select x.created_at, jsonb_build_object('purpose', x.purpose, 'amount', x.amount, 'provider', x.provider, 'reference', x.reference,
        'status', x.status, 'reason', x.reason, 'at', x.created_at) j from public.payment_notices x where x.member_id = m.id order by x.created_at desc limit 20) n), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
end; $function$;

CREATE OR REPLACE FUNCTION public.work_waiting()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid; v_mine uuid[] := public.my_gm_branches(); v_steps jsonb;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  v_steps := jsonb_build_object(
    'loans_manager', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is null and (branch_id = any(v_mine) or public.super_stands_in())),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is not null and public.may_pay_loan(branch_id)),
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when branch_approved_at is null then public.super_stands_in() or public.decides_for_branch(branch_id)
      when gm_needed and gm_approved_at is null then branch_id = any(v_mine) or public.super_stands_in() else public.may_pay_loan(branch_id) end));
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return case when cardinality(v_mine) > 0 then v_steps else '{}'::jsonb end; end if;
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

CREATE OR REPLACE FUNCTION public.org_profile()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  return (select to_jsonb(o) - 'id' - 'device_approval' - 'updated_by' - 'updated_at' from public.org_settings o)
    || jsonb_build_object('images', coalesce((select jsonb_object_agg(kind, data) from public.org_images), '{}'::jsonb),
      'general_managers', coalesce((select jsonb_object_agg(branch_id, user_id) from public.branch_general_managers), '{}'::jsonb),
      'tx_rules', (select jsonb_object_agg(code, to_jsonb(t) - 'code' - 'updated_by' - 'updated_at') from public.tx_rules t));
end; $function$;

CREATE OR REPLACE FUNCTION public.take_instant_credit(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m public.members%rowtype; a public.accounts%rowtype; l public.loans%rowtype; c jsonb; v_amount numeric; v_months integer; v_key text; v_to text := coalesce(p->>'payout', ''); v_no text;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if not found then raise exception 'Your sign-in is not linked to a member record yet. Please contact your branch' using errcode = '42501'; end if;
  if coalesce(p->>'key', '') !~ '^[A-Za-z0-9-]{8,40}$' then raise exception 'Please try again' using errcode = '22023'; end if;
  v_key := 'instant:' || m.id || ':' || (p->>'key');
  select * into l from public.loans where request_key = v_key;
  if found then return jsonb_build_object('id', l.id, 'status', l.status, 'amount', l.principal); end if;  -- the app asks again after a lost connection
  c := public.instant_limit(m.id);
  if c is null then raise exception 'Instant credit is switched off at the moment. Apply for a loan instead' using errcode = '22023'; end if;
  if c->>'reason' is not null then raise exception '%', case c->>'reason' when 'late' then 'Pay the late loan first' when 'id' then 'Your membership is not open yet' when 'check' then 'Finish your ID check first' else 'Open your savings account first' end using errcode = '22023'; end if;
  if (c->>'waiting')::boolean then raise exception 'Your last request is still waiting for a decision' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,9}$' or (p->>'amount')::numeric < (c->>'smallest')::numeric then raise exception 'The smallest instant credit is ETB %', to_char((c->>'smallest')::numeric, 'FM999,999,990') using errcode = '22023'; end if;
  v_amount := (p->>'amount')::numeric;
  if v_amount > (c->>'limit')::numeric then raise exception 'You can take up to ETB % now', to_char((c->>'limit')::numeric, 'FM999,999,999,990') using errcode = '22023'; end if;
  if coalesce(p->>'months', '') not in ('1', '3', '6', '12') then raise exception 'Choose 1, 3, 6 or 12 months' using errcode = '22023'; end if;
  v_months := (p->>'months')::integer;
  if p->>'provider' not in ('TB', 'CBE', 'CB') or p->>'provider' is null or v_to !~ (case p->>'provider' when 'CB' then '^[0-9]{13}$' else '^0[79][0-9]{8}$' end) then raise exception 'Check the phone or account number' using errcode = '22023'; end if;
  select * into a from public.accounts where member_id = m.id and status = 'Verified' and category <> 'Time Deposit' order by category <> 'Compulsory Saving', created_at limit 1;
  if not found then raise exception 'You have no open savings account. Please contact your branch' using errcode = '22023'; end if;
  insert into public.loans(member_id, account_id, branch_id, product_type, principal, interest_rate, term_months, outstanding_balance, status, purpose, policy_notes, requested_by, from_app, request_key, payout_note)
  values (m.id, a.id, m.branch_id, 'Instant Credit', v_amount, (c->>'rate')::numeric, v_months, v_amount, 'Pending', 'Instant credit from the app', '[]', null, true, v_key, public.payment_channel(p->>'provider') || ' ****' || right(v_to, 4)) returning * into l;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8)));
  perform public.tell_member(m.user_id, 'loan', 'Credit request sent', 'ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' (' || v_no || '). We are checking your request and send you the answer here.', l.id);
  perform public.notify_users(case when cardinality(public.credit_deciders(m.branch_id)) > 0 then public.credit_deciders(m.branch_id)
    else array(select id from public.profiles where role = 'super_admin' and account_status = 'active') end, 'waiting_loan', 'Instant credit to approve', m.full_name || ', ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' for ' || v_months || case when v_months = 1 then ' month' else ' months' end || ' (' || v_no || '). ' || case when cardinality(public.credit_deciders(m.branch_id)) > 0 then 'The branch manager decides.' else 'Nobody in the branch can decide, so a Super Admin must.' end, l.id);
  return jsonb_build_object('id', l.id, 'status', 'Pending', 'amount', v_amount, 'loan', v_no);
end; $function$;

revoke all on function public.general_manager_of(uuid), public.my_gm_branches(), public.is_general_manager(), public.credit_deciders(uuid), public.decides_for_branch(uuid), public.sees_branch_credit(uuid), public.tell_general_manager(text, uuid),
  public.save_branch_general_manager(uuid, uuid), public.save_general_managers(jsonb) from public, anon, authenticated;
grant execute on function public.is_general_manager(), public.save_branch_general_manager(uuid, uuid), public.save_general_managers(jsonb) to authenticated;
