-- Credit requests of the app: the window names the people of the branch who can decide. When a branch has nobody, the Super
-- Admins get the message at once. While all rights are open (org_settings.super_admin_alone), one approval of a Super Admin
-- is both steps and pays the credit. With the rules on, it stays two steps by two people.
-- The staff of the branch only. A Super Admin has every right, but belongs to the second step.
create or replace function public.credit_deciders(p_branch uuid)
returns uuid[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(id), '{}') from public.profiles where account_status = 'active' and role not in ('customer', 'super_admin')
    and branch_id = p_branch and (role = 'branch_manager' or public.staff_base_permission(id, 'loans.process_branch'));
$$;

CREATE OR REPLACE FUNCTION public.decide_instant_credit(p_loan uuid, p_yes boolean, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare l public.loans%rowtype; m public.members%rowtype; a public.accounts%rowtype; c jsonb; v_super boolean := public.is_super_admin(); v_branch boolean; v_note text := btrim(coalesce(p_note, '')); v_no text; v_amt text; v_tx uuid; v_ref text; v_one boolean;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into l from public.loans where id = p_loan and product_type = 'Instant Credit' and from_app for update;
  if not found or not (v_super or public.decides_for_branch(l.branch_id)) then raise exception 'You cannot decide on this request. The loan officer or the manager of the branch approves first, then a Super Admin' using errcode = '42501'; end if;
  if l.status <> 'Pending' then raise exception 'This request was already decided' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse the request' using errcode = '22023'; end if;
  v_branch := l.branch_approved_at is null;
  if not v_branch and not v_super then raise exception 'The branch has approved this request. A Super Admin decides now' using errcode = '42501'; end if;
  select * into m from public.members where id = l.member_id for update;
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id) then raise exception 'This is your own request, so another person must decide' using errcode = '42501'; end if;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); v_amt := to_char(l.principal, 'FM999,999,999,990.00');

  if not p_yes then
    if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.loans set status = 'Rejected', decision_note = v_note where id = l.id;
    perform public.tell_member(m.user_id, 'loan', 'Credit request not approved', 'ETB ' || v_amt || ' (' || v_no || '). ' || v_note, l.id);
    return jsonb_build_object('status', 'Rejected');
  end if;

  if not v_branch and l.branch_approved_by = public.second_person() then raise exception 'You gave the approval of the branch, so another Super Admin must give the second one' using errcode = '42501'; end if;
  if m.kyc_status <> 'verified' or m.app_opened_at is not null then raise exception 'Check the ID of this member first' using errcode = '22023'; end if;
  c := public.instant_limit(m.id);
  if c is null then raise exception 'Instant credit is switched off in Admin, Transactions' using errcode = '22023'; end if;
  if c->>'reason' is not null then raise exception '%', case c->>'reason' when 'late' then 'This member has a late loan' else 'This member has no open savings account' end using errcode = '22023'; end if;
  if l.principal > (c->>'limit')::numeric then raise exception 'The limit of this member is ETB % now, so this request cannot be approved', to_char((c->>'limit')::numeric, 'FM999,999,999,990') using errcode = '22023'; end if;

  -- While all rights are open, one approval of a Super Admin is both steps.
  v_one := v_branch and v_super and public.second_person() is null;
  if v_branch then
    update public.loans set branch_approved_by = auth.uid(), branch_approved_at = now() where id = l.id;
  end if;
  if v_branch and not v_one then
    perform public.tell_member(m.user_id, 'loan', 'Your branch approved your credit', 'ETB ' || v_amt || ' (' || v_no || '). Head Office gives the last approval.', l.id);
    perform public.notify_users(array(select id from public.profiles where role = 'super_admin' and account_status = 'active'), 'waiting_loan', 'Instant credit to approve', m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). The branch has approved it.', l.id);
    return jsonb_build_object('status', 'Pending', 'stage', 'office');
  end if;

  select * into a from public.accounts where id = l.account_id for update;
  if a.status <> 'Verified' then raise exception 'The savings account of this member is not open (%)', a.status using errcode = '22023'; end if;
  perform set_config('vertex.app_service', m.id::text, true);
  update public.accounts set balance = a.balance + l.principal, updated_at = now() where id = a.id;
  update public.loans set status = 'Approved', approved_by = auth.uid(), policy_notes = jsonb_build_array(case when v_one then 'Approved by a Super Admin for both steps. Step ' else 'Approved by the branch and by a Super Admin. Step ' end || (c->>'step') || ' of ' || (c->>'steps') || ', limit ETB ' || to_char((c->>'top')::numeric, 'FM999,999,999,990')) where id = l.id;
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
  perform public.tell_member(m.user_id, 'loan', 'Credit request sent', 'ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' (' || v_no || '). Your branch looks at it first, then Head Office. You get a message about every step.', l.id);
  perform public.notify_users(case when cardinality(public.credit_deciders(m.branch_id)) > 0 then public.credit_deciders(m.branch_id)
    else array(select id from public.profiles where role = 'super_admin' and account_status = 'active') end, 'waiting_loan', 'Instant credit to approve', m.full_name || ', ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' for ' || v_months || case when v_months = 1 then ' month' else ' months' end || ' (' || v_no || '). ' || case when cardinality(public.credit_deciders(m.branch_id)) > 0 then 'The branch approves first.' else 'Nobody in the branch can decide, so a Super Admin must.' end, l.id);
  return jsonb_build_object('id', l.id, 'status', 'Pending', 'amount', v_amount, 'loan', v_no);
end; $function$;

CREATE OR REPLACE FUNCTION public.instant_requests()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_super boolean := public.is_super_admin(); me record;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' or not (v_super or public.decides_for_branch(me.branch_id)) then raise exception 'The loan officers and the manager of the branch and the Super Admins see these requests' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(x.j order by x.open desc, x.created_at desc) from (
    select l.created_at, l.status = 'Pending' as open, jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member_id', m.id, 'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'branch', b.name,
      'amount', l.principal, 'months', l.term_months, 'rate', l.interest_rate, 'at', l.created_at, 'to', l.payout_note, 'status', l.status, 'note', l.decision_note,
      'stage', case when l.status = 'Pending' then case when l.branch_approved_at is null then 'branch' else 'office' end end, 'id_ok', m.kyc_status = 'verified' and m.app_opened_at is null,
      'branch_by', p.full_name, 'branch_at', l.branch_approved_at, 'office_by', q.full_name, 'credit', case when l.status = 'Pending' then public.instant_limit(m.id) end, 'points', case when l.status = 'Pending' then (select r.points from public.credit_rows(null, m.id) r) end,
      'one_step', v_super and l.status = 'Pending' and l.branch_approved_at is null and public.second_person() is null,
      'people', case when l.status = 'Pending' and l.branch_approved_at is null then (select coalesce(jsonb_agg(jsonb_build_object('name', s.full_name, 'role', s.role) order by s.role <> 'branch_manager', s.full_name), '[]') from public.profiles s where s.id = any(public.credit_deciders(l.branch_id))) end,
      'can', l.status = 'Pending' and case when l.branch_approved_at is null then true else v_super and l.branch_approved_by is distinct from public.second_person() end) as j
    from public.loans l join public.members m on m.id = l.member_id left join public.branches b on b.id = l.branch_id left join public.profiles p on p.id = l.branch_approved_by left join public.profiles q on q.id = l.approved_by
    where l.product_type = 'Instant Credit' and l.from_app and (v_super or l.branch_id = me.branch_id) order by l.status = 'Pending' desc, l.created_at desc limit 200) x), '[]'::jsonb);
end; $function$;
