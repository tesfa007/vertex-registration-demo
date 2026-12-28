-- The loan policy of a request, as it is today: which conditions are missing, how much is missing, and a guarantee that can be added later.
-- Until now the conditions were written down once, at the request, and stayed there after the member had fixed them.

-- The missing conditions of a loan now. A product that is no longer offered keeps what was written at the request.
create or replace function public.loan_policy_now(l public.loans) returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  return public.loan_policy_check(l.member_id, l.product_type, l.principal, l.term_months, l.interest_rate, l.collateral_id)->'notes';
exception when sqlstate '22023' then return coalesce(l.policy_notes, '[]'); end $$;

create or replace function public.may_review_loan(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or public.is_general_manager() or exists (select 1 from public.current_active_profile() p where p.role <> 'customer' and p.branch_id = p_branch
    and (public.has_permission('members.view_branch') or public.has_permission('loans.process_branch') or exists (select 1 from public.committee_members c where c.user_id = auth.uid() and c.is_active)));
$$;

-- For the committee list: the missing conditions today of every request that waits.
create or replace function public.waiting_loan_policy() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_staff();
  return coalesce((select jsonb_object_agg(l.id, public.loan_policy_now(l)) from public.loans l where l.status = 'Pending' and l.product_type <> 'Instant Credit' and public.may_review_loan(l.branch_id)), '{}');
end $$;

-- The approval limit of the person who asks. Null: no limit. The same rule as before, now also readable before the person decides.
create or replace function public.my_approval_limit(p_kind text) returns numeric language plpgsql stable security definer set search_path = public as $$
declare v_limit numeric(14,2);
begin
  if auth.uid() is null or public.is_super_admin() then return null; end if;
  select nullif(case when p_kind = 'loan' then loan_approval_limit else tx_approval_limit end, 0) into v_limit from public.employee_limits where user_id = auth.uid();
  if v_limit is null then
    select case when p_kind = 'loan' then g.loan_approval_limit else g.tx_approval_limit end into v_limit from public.staff_settings s join public.user_groups g on g.id = s.group_id where s.user_id = auth.uid();
  end if;
  return coalesce(v_limit, (select threshold_amount from public.approval_policies where policy_key = 'default_high_value'), 50000);
end $$;
create or replace function public.assert_within_approval_limit(p_kind text, p_amount numeric) returns void language plpgsql stable security definer set search_path = public as $$
declare v_limit numeric(14,2) := public.my_approval_limit(p_kind);
begin
  if p_amount > v_limit then raise exception 'ETB % is above your approval limit of ETB %. A Super Admin can raise it in Admin, Users', p_amount, v_limit using errcode = '42501'; end if;
end $$;

create or replace function public.loan_policy_state(p_loan uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype; i public.register_items%rowtype; v_savings numeric; v_shares numeric; v_saves_since date; v_fit numeric; v_months integer;
begin
  select * into l from public.loans where id = p_loan;
  if not found or not public.may_review_loan(l.branch_id) then raise exception 'This loan is not in your branch' using errcode = '42501'; end if;
  select * into i from public.register_items where kind = 'loan_product' and status = 'Active' and name = l.product_type order by code limit 1;
  select coalesce(sum(balance), 0) into v_savings from public.accounts where member_id = l.member_id and status <> 'Closed';
  select coalesce(sum(total_amount), 0) into v_shares from public.shares where member_id = l.member_id and status = 'Verified';
  select (min(created_at) at time zone 'Africa/Addis_Ababa')::date into v_saves_since from public.counted_transactions where member_id = l.member_id and tx_type = 'deposit' and status = 'Completed';
  select coalesce(extract(year from a) * 12 + extract(month from a), 0) into v_months from (select age(public.business_today()::timestamp, v_saves_since::timestamp) a) q;
  -- The largest loan of this product and time that the savings and shares of today allow, without looking at the guarantee.
  select max(least((x->>3)::numeric, case when (x->>1)::numeric > 0 then v_savings * 100 / (x->>1)::numeric end, case when (x->>2)::numeric > 0 then v_shares * 100 / (x->>2)::numeric end)) into v_fit
    from jsonb_array_elements(coalesce(i.data->'levels', '[]')) x where v_months >= (x->>0)::numeric and (x->>4 is null or l.term_months <= (x->>4)::integer);
  return jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'status', l.status, 'product', l.product_type, 'amount', l.principal, 'months', l.term_months, 'branch_id', l.branch_id,
    'member', (select full_name || ' (' || member_number || ')' from public.members where id = l.member_id), 'member_name', (select full_name from public.members where id = l.member_id),
    'notes', case when l.status = 'Pending' then public.loan_policy_now(l) else coalesce(l.policy_notes, '[]') end, 'asked', coalesce(l.policy_notes, '[]'),
    'limit', public.my_approval_limit('loan'), 'fits', floor(coalesce(v_fit, 0)), 'saves_since', v_saves_since, 'levels', coalesce(i.data->'levels', '[]'),
    'can_link', l.status = 'Pending' and l.product_type <> 'Instant Credit' and (public.is_super_admin() or (public.has_permission('loans.process_branch') and l.branch_id = (select branch_id from public.current_active_profile()))),
    'guarantee', (select jsonb_build_object('id', g.id, 'code', g.code, 'name', g.name, 'category', g.data->>'category', 'owner', g.data->>'owner', 'value', (g.data->>'estimated')::numeric) from public.register_items g where g.id = l.collateral_id),
    'guarantees', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'code', g.code, 'name', g.name, 'owner', g.data->>'owner', 'value', (g.data->>'estimated')::numeric,
        'loans', (select count(*) from public.loans o where o.collateral_id = g.id and o.id <> l.id and o.status in ('Pending', 'Approved', 'Active'))) order by g.created_at desc)
      from public.register_items g where g.kind = 'collateral' and g.status = 'Active' and g.branch_id = l.branch_id), '[]'),
    'kinds', coalesce((select jsonb_agg(jsonb_build_object('name', c.name, 'documents', c.data->>'documents', 'max_ltv', (c.data->>'max_ltv')::numeric, 'max_loan', (c.data->>'max_loan')::numeric) order by c.code) from public.register_items c where c.kind = 'collateral_category' and c.status = 'Active'), '[]'));
end $$;

-- Adds, changes or takes away the guarantee of a request that still waits for the committee.
create or replace function public.set_loan_guarantee(p_loan uuid, p_guarantee uuid) returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; v_old uuid;
begin
  perform public.require_staff();
  select * into l from public.loans where id = p_loan for update;
  if not found or not (public.is_super_admin() or (public.has_permission('loans.process_branch') and l.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'Your access does not include the guarantee of this loan' using errcode = '42501'; end if;
  if l.status <> 'Pending' or l.product_type = 'Instant Credit' then raise exception 'The committee has decided this loan. Its guarantee cannot change any more' using errcode = '22023'; end if;
  if p_guarantee is not null and not exists (select 1 from public.register_items g where g.id = p_guarantee and g.kind = 'collateral' and g.status = 'Active' and g.branch_id = l.branch_id) then
    raise exception 'This guarantee is not registered in the branch of the loan' using errcode = '22023'; end if;
  v_old := l.collateral_id; l.collateral_id := p_guarantee;
  if v_old is distinct from p_guarantee then
    update public.loans set collateral_id = p_guarantee, policy_notes = public.loan_policy_now(l) where id = l.id;
    insert into public.audit_logs(actor_id, actor_name, actor_role, action, entity, record_id, reference, branch_id, changes)
      select p.id, p.full_name, p.role, case when p_guarantee is null then 'Loan guarantee removed' else 'Loan guarantee linked' end, 'Loan', l.id::text, coalesce(l.loan_number, l.id::text), l.branch_id,
        jsonb_build_object('guarantee', jsonb_build_array((select code || ', ' || name from public.register_items where id = v_old), (select code || ', ' || name from public.register_items where id = p_guarantee)))
      from public.profiles p where p.id = auth.uid();
  end if;
  return public.loan_policy_state(p_loan);
end $$;

-- What was missing on the day the committee decided stays with the loan, for the General Manager and the files.
create or replace function public.keep_policy_at_decision() returns trigger language plpgsql security definer set search_path = public as $$
begin new.policy_notes := public.loan_policy_now(old); return new; end $$;
drop trigger if exists trg_policy_at_decision on public.loans;
create trigger trg_policy_at_decision before update of status on public.loans for each row
  when (old.status = 'Pending' and new.status in ('Approved', 'Rejected') and old.product_type <> 'Instant Credit') execute function public.keep_policy_at_decision();

revoke all on function public.my_approval_limit(text), public.assert_within_approval_limit(text, numeric), public.loan_policy_now(public.loans), public.may_review_loan(uuid), public.keep_policy_at_decision(), public.waiting_loan_policy(), public.loan_policy_state(uuid), public.set_loan_guarantee(uuid, uuid) from public, anon, authenticated;
grant execute on function public.waiting_loan_policy(), public.loan_policy_state(uuid), public.set_loan_guarantee(uuid, uuid) to authenticated;
