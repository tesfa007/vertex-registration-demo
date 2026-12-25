-- Loan policy (July 2026): products, levels, guarantees and charges, and the checks on a loan application.

alter table public.org_settings add column if not exists loan_policy_strict boolean not null default false;
alter table public.loans add column if not exists policy_notes jsonb not null default '[]';

-- The first four products are replaced, unless someone has edited them. Loans keep their product name and rate.
update public.register_items set status = 'Inactive', updated_at = now()
where kind = 'loan_product' and code in ('SALARY', 'SME', 'HOUSING', 'EMERGENCY') and updated_by is null and status = 'Active';

insert into public.register_items(kind, code, name, data) values
  ('loan_product', 'LP01', 'Consumer Loan', '{"category": "Personal", "rate": 13.5, "used_for": "Education, medical costs, household goods, tax payment, social events and travel", "levels": [[2, 20, 10, 2000000, 48], [3, 18, 10, 1500000, 36]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nProof of the loan purpose\nOther documents if asked"}'),
  ('loan_product', 'LP02', 'Business Loan', '{"category": "Business and investment", "rate": 14, "rate_women": 13.5, "used_for": "Urban agriculture, small trade, services, manufacturing and construction", "levels": [[2, 18, 10, 3000000, 36], [3, 17, 10, 2500000, 30], [4, 16, 10, 2000000, 36], [6, 15, 10, 1500000, 48]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nBusiness plan\nBusiness licence\nBank statement\nOther documents if asked"}'),
  ('loan_product', 'LP03', 'Investment Loan, individual', '{"category": "Business and investment", "rate": 14, "rate_women": 13.5, "used_for": "Investment by one member", "levels": [[10, 20, 10, 4000000, 120]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nBusiness plan\nBusiness licence\nBank statement\nOther documents if asked"}'),
  ('loan_product', 'LP04', 'Investment Loan, group', '{"category": "Business and investment", "rate": 14, "rate_women": 13.5, "used_for": "Investment by a group of members", "levels": [[10, 20, 10, 6000000, 120]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nBusiness plan\nBusiness licence\nBank statement\nOther documents if asked"}'),
  ('loan_product', 'LP05', 'Housing Loan', '{"category": "Housing", "rate": 15, "rate_women": 14, "used_for": "Buying, building or renovating a home or a commercial building", "levels": [[2, 20, 10, 4000000, 96], [3, 18, 10, 3000000, 84]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nOther documents if asked"}'),
  ('loan_product', 'LP06', 'Condominium and Housing Programme Loan', '{"category": "Housing", "rate": 14, "rate_women": 13.5, "used_for": "Payments for a condominium or a housing programme", "levels": [[2, 20, 10, 3000000, 60]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nProof from the institution that gave the housing chance"}'),
  ('loan_product', 'LP07', 'Vehicle Loan', '{"category": "Vehicle", "rate": 15, "rate_women": 14, "used_for": "Private, business, taxi, dry cargo, liquid cargo and public transport vehicles", "levels": [[2, 20, 10, 4000000, 108], [3, 18, 10, 3500000, 96], [4, 15, 10, 3500000, 84]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nProforma invoices from 5 places. The price must be above the loan\nOther documents if asked"}'),
  ('loan_product', 'LP08', 'Short-Term Loan', '{"category": "Personal", "rate": 16.5, "commission": 10, "used_for": "Urgent needs for up to 12 months", "levels": [[2, 20, 10, 3000000, 12]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nProof of the loan purpose\nOther documents if asked"}'),
  ('loan_product', 'LP09', 'Lease Finance', '{"category": "Business and investment", "rate": 16, "rate_women": 15, "used_for": "Leasing", "levels": [[2, 20, 10, 3000000, 60], [3, 18, 10, 2500000, 48]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nProof from the institution concerned\nOther documents if asked"}'),
  ('loan_product', 'LP10', 'Salary Loan', '{"category": "Personal", "rate": 14, "rate_women": 13.5, "used_for": "Members with a regular salary", "levels": [[0, 15, 5, 500000, 12]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nProof from the employer\nOther documents if asked"}'),
  ('loan_product', 'LP11', 'Drivers and Assistants Loan', '{"category": "Professional", "rate": 15, "rate_women": 14, "used_for": "Drivers and driver assistants", "levels": [[2, 15, 10, 4000000, null]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nProof of the loan purpose\nProof of more than 1 year of work experience\nBank statement\nOther documents if asked"}'),
  ('loan_product', 'LP12', 'Health Professionals Loan, individual', '{"category": "Professional", "rate": 15, "rate_women": 14, "used_for": "One health professional", "levels": [[3, 15, 10, 4000000, null]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nProof of the loan purpose\nProof of more than 1 year of work experience\nBank statement\nBusiness plan\nBusiness licence\nOther documents if asked"}'),
  ('loan_product', 'LP13', 'Health Professionals Loan, group', '{"category": "Professional", "rate": 15, "rate_women": 14, "used_for": "A group of health professionals", "levels": [[3, 15, 10, 5000000, null]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nProof of the loan purpose\nProof of more than 1 year of work experience\nBank statement\nBusiness plan\nBusiness licence\nOther documents if asked"}'),
  ('loan_product', 'LP14', 'Teachers and School Staff Loan, individual', '{"category": "Professional", "rate": 15, "rate_women": 14, "used_for": "One teacher or school administration employee", "levels": [[3, 20, 10, 3000000, null]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nProof of the loan purpose\nProof of more than 1 year of work experience\nBank statement\nBusiness plan\nBusiness licence\nOther documents if asked"}'),
  ('loan_product', 'LP15', 'Teachers and School Staff Loan, group', '{"category": "Professional", "rate": 15, "rate_women": 14, "used_for": "A group of teachers or school administration employees", "levels": [[3, 20, 10, 4000000, null]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nProof of the loan purpose\nProof of more than 1 year of work experience\nBank statement\nBusiness plan\nBusiness licence\nOther documents if asked"}'),
  ('loan_product', 'LP16', 'Staff Loan', '{"category": "Staff and organizations", "rate": 9, "staff_only": "Yes", "used_for": "Employees of the organization", "levels": [[0, 0, 0, 6000000, 120]], "documents": "Valid ID: Fayda, Kebele ID, driving licence or passport\nMarriage certificate\nGuarantee documents\nOther documents if asked"}'),
  ('loan_product', 'LP17', 'Agreement Loan for Organizations', '{"category": "Staff and organizations", "rate": 8, "agreed": "Yes", "used_for": "Members of an organization that has a loan agreement with us", "levels": [[0, 0, 0, 6000000, 120]], "documents": "The signed agreement\nValid ID: Fayda, Kebele ID, driving licence or passport\nGuarantee documents\nOther documents if asked"}'),
  ('loan_category', 'LC01', 'Personal', '{}'),
  ('loan_category', 'LC02', 'Business and investment', '{}'),
  ('loan_category', 'LC03', 'Housing', '{}'),
  ('loan_category', 'LC04', 'Vehicle', '{}'),
  ('loan_category', 'LC05', 'Professional', '{}'),
  ('loan_category', 'LC06', 'Staff and organizations', '{}'),
  ('collateral_category', 'GT01', 'Savings and shares', '{"max_ltv": 95, "documents": "Savings and shares of the borrower or of a guarantor who is a member\nConfirmation of the balance and the shares"}'),
  ('collateral_category', 'GT02', 'Salary letter', '{"max_loan": 500000, "documents": "Letter from a government office, a known company or an NGO\nPermanent employee\nValue to enter: one third of the net salary times the loan months\nThe husband or wife of the guarantor also signs"}'),
  ('collateral_category', 'GT03', 'Vehicle', '{"max_ltv": 100, "max_loan": 6000000, "documents": "Original ownership book (libre)\nTechnical inspection from a garage\nFull insurance in the names of the organization and the owner\nProof that the vehicle is free of debt\nNot more than 30 years old\nValue: not above the estimate of the insurer or the purchase price"}'),
  ('collateral_category', 'GT04', 'House or building', '{"max_ltv": 100, "documents": "Original title deed (carta)\nBuilding plan agreement\nProof that the property is free of debt"}'),
  ('collateral_category', 'GT05', 'Bonds and company shares', '{"max_ltv": 100, "documents": "Certificate of a bank, microfinance, insurance, real estate, hospital, school or other operating company\nLetter that the shares are blocked in the name of the organization"}'),
  ('charge', 'LN-INS', 'Life insurance on loans', '{"applies": "Loan", "type": "Percentage", "amount": 2, "at_payout": "Yes"}'),
  ('charge', 'LN-SRV', 'Loan service charge', '{"applies": "Loan", "type": "Percentage", "amount": 1, "at_payout": "Yes"}')
on conflict (kind, code) do nothing;

-- A product that was edited before has no levels; its own name wins over the new one.
update public.register_items n set status = 'Inactive'
where n.kind = 'loan_product' and n.code ~ '^LP[0-9]+$' and n.updated_by is null and n.status = 'Active' and exists (
  select 1 from public.register_items o where o.kind = n.kind and o.id <> n.id and o.status = 'Active' and lower(o.name) = lower(n.name));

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
    when 'loan_product' then v_keys := '{category,rate,rate_women,commission,agreed,staff_only,used_for,documents}'; v_need := '{rate}';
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

-- What the policy says about one request: the rate, and the conditions that are not met.
-- The largest loan and the longest term always hold. The notes are shown to the committee, or stop the request
-- when a Super Admin has switched that on.
create or replace function public.loan_policy_check(p_member uuid, p_product text, p_amount numeric, p_term integer, p_rate numeric, p_collateral uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare i public.register_items%rowtype; c record; l jsonb; v_rate numeric; v_gender text; v_months integer; v_savings numeric; v_shares numeric;
  v_max numeric; v_term integer; n text[]; v_best text[]; v_notes text[] := '{}'; v_name text := btrim(p_product);
begin
  select * into i from public.register_items where kind = 'loan_product' and status = 'Active' and name = v_name order by code limit 1;
  if not found then raise exception 'This loan product is not offered' using errcode = '22023'; end if;
  select gender into v_gender from public.members where id = p_member;

  v_rate := (i.data->>'rate')::numeric;
  if i.data->>'agreed' = 'Yes' then
    if p_rate is null or p_rate < v_rate or p_rate > 100 then raise exception 'Enter the agreed interest, % percent or more', v_rate using errcode = '22023'; end if;
    v_rate := round(p_rate, 2);
  elsif i.data ? 'rate_women' then
    v_rate := case v_gender when 'Female' then (i.data->>'rate_women')::numeric when 'Male' then v_rate else greatest(v_rate, (i.data->>'rate_women')::numeric) end;
    if v_gender is null then v_notes := v_notes || 'The gender of the member is not recorded, so the higher rate is used'::text; end if;
  end if;

  if jsonb_array_length(coalesce(i.data->'levels', '[]')) > 0 then
    select max((x->>3)::numeric), case when bool_or(x->>4 is null) then null else max((x->>4)::integer) end into v_max, v_term from jsonb_array_elements(i.data->'levels') x;
    if p_amount > v_max then raise exception 'The largest % is ETB %', i.name, to_char(v_max, 'FM999,999,999,990') using errcode = '22023'; end if;
    if p_term > v_term then raise exception 'The longest term for % is % months', i.name, v_term using errcode = '22023'; end if;

    select coalesce(sum(balance), 0) into v_savings from public.accounts where member_id = p_member and status <> 'Closed';
    select coalesce(sum(total_amount), 0) into v_shares from public.shares where member_id = p_member and status = 'Verified';
    select coalesce(extract(year from a) * 12 + extract(month from a), 0) into v_months from (
      select age(public.business_today()::timestamp, (min(created_at) at time zone 'Africa/Addis_Ababa')::date::timestamp) a
      from public.counted_transactions where member_id = p_member and tx_type = 'deposit' and status = 'Completed') q;

    -- One level that fits is enough. If none does, show the one with the fewest missing conditions.
    for l in select x from jsonb_array_elements(i.data->'levels') x loop
      if p_amount > (l->>3)::numeric or p_term > (l->>4)::integer then continue; end if;
      n := '{}';
      if v_months < (l->>0)::numeric then n := n || format('Saved for %s of the %s months needed', v_months, l->>0); end if;
      if v_savings < p_amount * (l->>1)::numeric / 100 then
        n := n || format('Savings are ETB %s. %s%% of the loan is needed: ETB %s', to_char(v_savings, 'FM999,999,999,990.00'), l->>1, to_char(p_amount * (l->>1)::numeric / 100, 'FM999,999,999,990.00'));
      end if;
      if v_shares < p_amount * (l->>2)::numeric / 100 then
        n := n || format('Shares are ETB %s. %s%% of the loan is needed: ETB %s', to_char(v_shares, 'FM999,999,999,990.00'), l->>2, to_char(p_amount * (l->>2)::numeric / 100, 'FM999,999,999,990.00'));
      end if;
      if v_best is null or cardinality(n) < cardinality(v_best) then v_best := n; end if;
    end loop;
    v_notes := v_notes || coalesce(v_best, array['No level of this product allows this amount for this many months']);
  end if;

  if i.data->>'staff_only' = 'Yes' and not exists (select 1 from public.staff_settings where member_id = p_member) then
    v_notes := v_notes || 'This member is not linked to a staff user, and the product is for staff only'::text;
  end if;

  if p_collateral is null then
    v_notes := v_notes || 'No guarantee is linked'::text;
  else
    select o.data->>'category' cat, (o.data->>'estimated')::numeric est, (g.data->>'max_ltv')::numeric ltv, (g.data->>'max_loan')::numeric top into c
    from public.register_items o left join public.register_items g on g.kind = 'collateral_category' and g.name = o.data->>'category' where o.id = p_collateral;
    if c.ltv is not null and p_amount > c.est * c.ltv / 100 then
      v_notes := v_notes || format('The guarantee covers ETB %s (%s%% of its value)', to_char(c.est * c.ltv / 100, 'FM999,999,999,990.00'), c.ltv);
    elsif c.ltv is null and p_amount > c.est then
      v_notes := v_notes || format('The guarantee is worth ETB %s, less than the loan', to_char(c.est, 'FM999,999,999,990.00'));
    end if;
    if p_amount > c.top then v_notes := v_notes || format('%s covers loans up to ETB %s', c.cat, to_char(c.top, 'FM999,999,999,990')); end if;
  end if;
  return jsonb_build_object('product', i.name, 'rate', v_rate, 'notes', to_jsonb(v_notes));
end; $$;
revoke all on function public.loan_policy_check(uuid, text, numeric, integer, numeric, uuid) from public, anon, authenticated;

create or replace function public.create_loan_application(
  p_account_id uuid, p_product_type text, p_principal numeric, p_term_months integer,
  p_interest_rate numeric default 9.5, p_purpose text default null, p_collateral uuid default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare a public.accounts%rowtype; v_branch uuid; v_id uuid; v_check jsonb;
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
  if p_product_type is null or btrim(p_product_type) = '' then
    raise exception 'Loan product is required' using errcode = '22023';
  end if;
  if length(p_purpose) > 300 then raise exception 'The purpose can have up to 300 characters' using errcode = '22023'; end if;
  select * into a from public.accounts where id = p_account_id;
  if not found then raise exception 'Account not found'; end if;
  if a.status <> 'Verified' then
    raise exception 'Loans can only be linked to a Verified account' using errcode = '22023';
  end if;
  if a.category = 'Time Deposit' then
    raise exception 'A loan cannot be paid into a time deposit. Use a savings account' using errcode = '22023';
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
  v_check := public.loan_policy_check(a.member_id, p_product_type, p_principal, p_term_months, p_interest_rate, p_collateral);
  if jsonb_array_length(v_check->'notes') > 0 and (select loan_policy_strict from public.org_settings where id) then
    raise exception 'The loan policy does not allow this loan. %', (select string_agg(x, '. ') from jsonb_array_elements_text(v_check->'notes') x) using errcode = '22023';
  end if;
  insert into public.loans(member_id, account_id, branch_id, product_type, principal, interest_rate, term_months, outstanding_balance, status, purpose, collateral_id, policy_notes)
  values (a.member_id, a.id, a.branch_id, v_check->>'product', p_principal, (v_check->>'rate')::numeric, p_term_months, p_principal, 'Pending',
    nullif(btrim(p_purpose), ''), p_collateral, v_check->'notes')
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'Pending', 'rate', v_check->'rate', 'notes', v_check->'notes');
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
  for f in select code, name, data from public.register_items where kind = 'charge' and status = 'Active' and data->>'at_payout' = 'Yes' order by code loop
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
