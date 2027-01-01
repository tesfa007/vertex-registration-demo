-- Collateral with its own papers, and a choice of papers that can be added to a member.
-- Every type of collateral has a list of papers (Loan, Collateral Categories). Papers are kept in member_files.
-- The one form for collateral (save_collateral) also keeps the valuation, the insured amount and the end dates.

/* ---------- papers ---------- */
alter table public.member_files add column if not exists item_id uuid references public.register_items(id) on delete restrict;
alter table public.member_files add column if not exists paper text;
alter table public.member_files drop constraint if exists member_files_kind_check;
alter table public.member_files add constraint member_files_kind_check check (kind in ('Contract', 'Letter', 'Certificate', 'Salary letter', 'Court or family paper', 'Tax paper', 'Property paper', 'Other', 'Loan application', 'Employment letter', 'Proof of income', 'Guarantor ID, front', 'Guarantor ID, back', 'Guarantor letter', 'Marriage certificate', 'Photo of house or business', 'Collateral paper'));
alter table public.member_files drop constraint if exists member_files_item_check;
alter table public.member_files add constraint member_files_item_check check ((kind = 'Collateral paper') = (item_id is not null) and (item_id is null) = (paper is null));
create index if not exists idx_member_files_item on public.member_files(item_id) where removed_at is null and item_id is not null;

-- Sample lists. They can be changed like the other texts of a type.
update public.register_items i set data = i.data || jsonb_build_object('papers', x.d) from (values
  ('GT02', E'Salary letter\nEmployment letter\nAgreement of the husband or wife'),
  ('GT03', E'Ownership book (libre)\nTechnical inspection\nInsurance\nProof that it is free of debt\nValue estimate\nPhoto of the vehicle'),
  ('GT04', E'Title deed (carta)\nBuilding plan agreement\nProof that it is free of debt\nValue estimate\nPhoto of the house'),
  ('GT05', E'Certificate\nLetter that the shares are blocked')) x(code, d)
where i.kind = 'collateral_category' and i.code = x.code and not i.data ? 'papers';

-- The papers of a type, and then the ones that every collateral needs.
create or replace function public.collateral_papers(p_category text) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce((select jsonb_agg(btrim(x) order by n) from public.register_items c, regexp_split_to_table(c.data->>'papers', '\n') with ordinality t(x, n) where c.kind = 'collateral_category' and c.name = p_category and btrim(x) <> ''), '[]')
    || '["ID of the owner, front", "ID of the owner, back", "Letter of the owner"]'::jsonb;
$$;
create or replace function public.collateral_files(p_item uuid) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'paper', f.paper, 'title', f.title, 'path', f.storage_path, 'at', f.added_at, 'by', p.full_name) order by f.added_at), '[]')
  from public.member_files f left join public.profiles p on p.id = f.added_by where f.item_id = p_item and f.removed_at is null;
$$;
-- Valuation, insurance and end date. Everything here is optional.
create or replace function public.collateral_extras(p jsonb) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare k text; v text; d jsonb := '{}'; v_day date;
begin
  foreach k in array array['valued_on', 'valued_by', 'insured_amount', 'insured_until', 'valid_until', 'note'] loop
    v := btrim(coalesce(p->>k, '')); if v = '' then continue; end if;
    if k in ('valued_on', 'insured_until', 'valid_until') then
      begin v_day := v::date; exception when others then raise exception 'Choose a real date' using errcode = '22023'; end;
      if v_day not between '1990-01-01' and '2100-01-01' then raise exception 'Choose a real date' using errcode = '22023'; end if;
      if k = 'valued_on' and v_day > public.business_today() then raise exception 'The value cannot be estimated on a later day than today' using errcode = '22023'; end if;
      v := v_day::text;
    elsif k = 'insured_amount' then
      if v !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception 'Enter the insured amount in ETB' using errcode = '22023'; end if;
    elsif length(v) > (case when k = 'note' then 300 else 100 end) then raise exception 'This text is too long' using errcode = '22023';
    end if;
    d := d || jsonb_build_object(k, v);
  end loop;
  return d;
end $$;

/* ---------- adding and removing ---------- */
create or replace function public.is_collateral_of(i public.register_items, p_member uuid) returns boolean language sql stable security definer set search_path = public as $$
  select i.kind = 'collateral' and (coalesce(i.data->>'member_id' = p_member::text, false) or exists (select 1 from public.member_collateral c where c.item_id = i.id and c.member_id = p_member)
    or exists (select 1 from public.loan_guarantees g where g.item_id = i.id and g.member_id = p_member) or exists (select 1 from public.loans l where l.collateral_id = i.id and l.member_id = p_member));
$$;
create or replace function public.collateral_in_use(p_item uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.item_id = p_item and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off'));
$$;
create or replace function public.member_file_start(p_member uuid, p_ext text) returns text language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_path text;
begin
  select * into m from public.members where id = p_member;
  if not public.may_see_member(m) or not ((public.member_rights(m)->>'docs')::boolean or (public.member_rights(m)->>'collateral')::boolean) then raise exception 'Your access does not include adding files to this member' using errcode = '42501'; end if;
  if coalesce(p_ext, '') not in ('jpg', 'pdf') then raise exception 'Choose a picture or a PDF file' using errcode = '22023'; end if;
  if (select count(*) from public.member_files where member_id = m.id and removed_at is null) >= 300 then raise exception 'This member already has 300 files. Remove one first' using errcode = '22023'; end if;
  v_path := m.id || '/file-' || (extract(epoch from clock_timestamp()) * 1000)::bigint || '-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8) || '.' || p_ext;
  insert into public.member_doc_tickets(path, member_id, user_id, doc_type) values (v_path, m.id, auth.uid(), 'file');
  return v_path;
end $$;

drop function if exists public.member_file_save(text, text, text);
create or replace function public.member_file_save(p_path text, p_kind text, p_title text, p_item uuid default null, p_paper text default null) returns uuid language plpgsql security definer set search_path = public as $$
declare t public.member_doc_tickets%rowtype; m public.members%rowtype; i public.register_items%rowtype; v_id uuid;
begin
  if p_item is null and (p_kind is null or p_kind not in ('Contract', 'Letter', 'Certificate', 'Salary letter', 'Court or family paper', 'Tax paper', 'Property paper', 'Other', 'Loan application', 'Employment letter', 'Proof of income', 'Guarantor ID, front', 'Guarantor ID, back', 'Guarantor letter', 'Marriage certificate', 'Photo of house or business')) then raise exception 'Choose the kind of file' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_title, ''))) not between 3 and 80 then raise exception 'Write what the file is, 3 to 80 characters' using errcode = '22023'; end if;
  if not exists (select 1 from storage.objects where bucket_id = 'member-docs' and name = p_path) then raise exception 'The file did not arrive. Choose it again' using errcode = '22023'; end if;
  delete from public.member_doc_tickets where path = p_path and doc_type = 'file' and user_id = auth.uid() and created_at > now() - interval '15 minutes' returning * into t;
  if t.path is null then raise exception 'This took too long. Choose the file again' using errcode = '22023'; end if;
  select * into m from public.members where id = t.member_id;
  if not public.may_see_member(m) or not (public.member_rights(m)->>case when p_item is null then 'docs' else 'collateral' end)::boolean then raise exception 'Your access does not include this kind of file' using errcode = '42501'; end if;
  if p_item is not null then
    select * into i from public.register_items where id = p_item and kind = 'collateral';
    if not found or not public.is_collateral_of(i, m.id) then raise exception 'This collateral belongs to another member' using errcode = '22023'; end if;
    if p_paper is null or not (public.collateral_papers(i.data->>'category') || '["Other paper"]'::jsonb) ? p_paper then raise exception 'Choose which paper this is' using errcode = '22023'; end if;
  end if;
  insert into public.member_files(member_id, kind, title, storage_path, added_by, item_id, paper)
  values (t.member_id, case when p_item is null then p_kind else 'Collateral paper' end, btrim(p_title), t.path, auth.uid(), p_item, case when p_item is not null then p_paper end) returning id into v_id;
  return v_id;
end $$;
create or replace function public.member_file_remove(p_id uuid, p_why text) returns void language plpgsql security definer set search_path = public as $$
declare f public.member_files%rowtype; m public.members%rowtype;
begin
  select * into f from public.member_files where id = p_id for update; select * into m from public.members where id = f.member_id;
  if not public.may_see_member(m) or not ((public.member_rights(m)->>'remove_file')::boolean or (f.item_id is not null and (public.member_rights(m)->>'collateral')::boolean)) then raise exception 'Your access does not include removing this file' using errcode = '42501'; end if;
  if f.removed_at is not null then raise exception 'This file is already removed' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_why, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  update public.member_files set removed_by = auth.uid(), removed_at = now(), removed_why = btrim(p_why) where id = f.id;
end $$;

/* ---------- types, the form and the loan page ---------- */
create or replace function public.guarantee_kinds() returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('name', name, 'documents', data->>'documents', 'details', coalesce((select jsonb_agg(btrim(x)) from regexp_split_to_table(data->>'details', '\n') x where btrim(x) <> ''), '[]'),
    'papers', public.collateral_papers(name), 'percent', coalesce((data->>'max_ltv')::numeric, 100), 'most', (data->>'max_loan')::numeric) order by code), '[]') from public.register_items where kind = 'collateral_category' and status = 'Active' and code <> 'GT01';
$$;
CREATE OR REPLACE FUNCTION public.save_register_item(p_id uuid, p_kind text, p_data jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me record; r public.register_items%rowtype; v_keys text[]; v_need text[] := '{}'; v_extra jsonb := '{}'; k text; x text; v_branch uuid; v_id uuid;
  c_num constant text[] := array['rate', 'max_ltv', 'amount', 'estimated', 'max_members', 'opening', 'depreciation', 'rate_women', 'commission', 'max_loan'];
  c_long constant text[] := array['documents', 'used_for', 'details', 'papers']; l jsonb; i integer;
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
    when 'cost_type' then v_keys := '{description,asset}';
    when 'collateral_category' then v_keys := '{max_ltv,max_loan,documents,details,papers}';
    when 'charge' then v_keys := '{applies,type,amount,at_payout}'; v_need := '{amount}';
    when 'asset' then v_keys := '{opening,depreciation,method,rate,from}'; v_need := '{opening}';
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
  -- Details and pictures of collateral come from save_collateral and stay.
  if p_kind = 'collateral' and p_id is not null then v_extra := (r.data - v_keys) || v_extra; end if;
  if p_kind = 'asset' then
    if v_extra ? 'from' and (v_extra->>'from' !~ '^\d{4}-\d\d-\d\d$' or (v_extra->>'from')::date not between '1990-01-01' and public.business_today()) then raise exception 'Choose the day from which it loses value, not later than today' using errcode = '22023'; end if;
    if coalesce((v_extra->>'depreciation')::numeric, 0) > (v_extra->>'opening')::numeric then raise exception 'It cannot have lost more than its price' using errcode = '22023'; end if;
    if p_id is not null then
      v_extra := (r.data - v_keys) || v_extra;
      -- What is in the books stays as it was approved.
      if (r.data ? 'cost' or public.equipment_used(p_id)) and (v_branch is distinct from r.branch_id or (v_extra->>'opening')::numeric <> (r.data->>'opening')::numeric or coalesce((v_extra->>'depreciation')::numeric, 0) <> coalesce((r.data->>'depreciation')::numeric, 0) or v_extra->>'from' is distinct from r.data->>'from') then
        raise exception 'This equipment is in the books, so the branch, the price, the day and the value lost before stay as they are' using errcode = '22023';
      end if;
    end if;
  end if;
  r.status := coalesce(p_data->>'status', r.status, 'Active');
  if p_kind = 'collateral' and r.status = 'Inactive' and exists (select 1 from public.loan_guarantees g join public.loans o on o.id = g.loan_id where g.item_id = p_id and g.status = 'Accepted' and o.status in ('Pending', 'Approved', 'Active', 'Written off')) then
    raise exception 'This collateral covers an open loan, so it stays on' using errcode = '22023';
  end if;
  if p_kind = 'cost_type' and lower(r.name) in ('cash', 'bank transfer', 'loan losses', 'interest paid on savings', 'equipment', 'loss of value of equipment', 'cost of bad loans') then raise exception 'Choose another name, because the ledger already uses this one' using errcode = '22023'; end if;
  if p_kind in ('loan_product', 'cost_type') and r.status = 'Active' and exists (select 1 from public.register_items i2 where i2.kind = p_kind
      and i2.status = 'Active' and lower(i2.name) = lower(r.name) and i2.id is distinct from p_id) then
    raise exception 'Another active item has this name' using errcode = '22023';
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
end; $function$;

create or replace function public.save_collateral(p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare o public.loan_guarantees%rowtype; r public.register_items%rowtype; l public.loans%rowtype; m public.members%rowtype; d jsonb; v_branch uuid; v_member uuid := nullif(p->>'member', '')::uuid; v_docs jsonb; v_id uuid; v_ins text := btrim(coalesce(p->>'insurance', ''));
begin
  perform public.require_staff();
  if nullif(p->>'guarantee', '') is not null then
    select * into o from public.loan_guarantees where id = (p->>'guarantee')::uuid and kind = 'collateral';
    if not found then raise exception 'This offer was not found' using errcode = '22023'; end if;
    p := p || jsonb_build_object('loan', o.loan_id); v_member := o.member_id;
  end if;
  if nullif(p->>'id', '') is not null then
    select * into r from public.register_items where id = (p->>'id')::uuid and kind = 'collateral' for update;
    if not found then raise exception 'This collateral was not found' using errcode = '22023'; end if;
    v_member := coalesce(nullif(r.data->>'member_id', '')::uuid, v_member);
  end if;
  if nullif(p->>'loan', '') is not null then select * into l from public.loans where id = (p->>'loan')::uuid; if not found then raise exception 'This loan request was not found' using errcode = '22023'; end if; v_member := l.member_id; end if;
  if v_member is not null then select * into m from public.members where id = v_member; end if;
  v_branch := coalesce(r.branch_id, l.branch_id, m.branch_id, nullif(p->>'branch', '')::uuid, (select branch_id from public.current_active_profile()));
  if v_branch is null then raise exception 'Choose the member or the branch' using errcode = '22023'; end if;
  if not public.may_enter_guarantee(v_branch) then raise exception 'Your access does not include collateral of this branch' using errcode = '42501'; end if;
  if v_member is not null then perform public.not_my_guarantee(array[v_member]); end if;
  if l.id is not null then l := public.loan_for_guarantee(l.id); end if;
  if o.id is not null then select * into o from public.loan_guarantees where id = o.id for update; if o.status <> 'Offered' then raise exception 'This offer is already decided' using errcode = '22023'; end if; end if;
  -- Older records may lack the details; they can be completed later.
  d := public.guarantee_facts(p, r.id is null);
  if length(v_ins) > 100 then raise exception 'Insurance: up to 100 characters' using errcode = '22023'; end if;
  if jsonb_array_length(coalesce(p->'docs', '[]')) > 0 and v_member is null then raise exception 'Choose the member first. The pictures are kept with the member' using errcode = '22023'; end if;
  v_docs := public.take_guarantee_docs(p->'docs', v_member, coalesce(r.data->'docs', o.data->'docs'));
  d := jsonb_strip_nulls(jsonb_build_object('category', d->'category', 'owner', d->'owner', 'estimated', d->'value', 'insurance', nullif(v_ins, ''), 'details', d->'details', 'docs', v_docs, 'member_id', v_member, 'extras', case when p ? 'extras' then public.collateral_extras(p->'extras') else r.data->'extras' end)) || jsonb_build_object('n', btrim(d->>'name'));
  if r.id is null then
    perform pg_advisory_xact_lock(hashtext('collateral_code'));
    insert into public.register_items(kind, branch_id, code, name, data, status, created_by, updated_by)
    values ('collateral', v_branch, 'COL-' || lpad((coalesce((select max(substr(code, 5)::integer) from public.register_items where kind = 'collateral' and code ~ '^COL-[0-9]{1,8}$'), 0) + 1)::text, 5, '0'), d->>'n', d - 'n', 'Active', auth.uid(), auth.uid()) returning id into v_id;
  else
    update public.register_items set name = d->>'n', data = d - 'n', updated_by = auth.uid(), updated_at = now() where id = r.id returning id into v_id;
  end if;
  if o.id is not null then
    update public.loan_guarantees set status = 'Accepted', item_id = v_id, decided_by = auth.uid(), decided_at = now() where id = o.id;
    perform public.tell_member(m.user_id, 'loan', 'Your guarantee is accepted', (d->>'n') || ' is accepted for your loan ' || coalesce(l.loan_number, '') || '.', l.id);
  elsif l.id is not null and not exists (select 1 from public.loan_guarantees where loan_id = l.id and item_id = v_id and status = 'Accepted') then
    insert into public.loan_guarantees(loan_id, branch_id, member_id, kind, item_id, status, created_by, decided_by, decided_at) values (l.id, l.branch_id, l.member_id, 'collateral', v_id, 'Accepted', auth.uid(), auth.uid(), now());
  end if;
  return v_id;
end $$;

create or replace function public.save_member_collateral(p_member uuid, p_item uuid, p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_id uuid; d jsonb;
begin
  select * into m from public.members where id = p_member;
  if not public.may_see_member(m) or not (public.member_rights(m)->>'collateral')::boolean then raise exception 'Your access does not include collateral of this member' using errcode = '42501'; end if;
  if p_item is not null and not exists (select 1 from public.register_items i where i.id = p_item and public.is_collateral_of(i, m.id)) then raise exception 'Change this collateral under Loan, Collateral Management' using errcode = '22023'; end if;
  if nullif(p->>'loan', '') is not null and not exists (select 1 from public.loans where id = (p->>'loan')::uuid and member_id = m.id) then raise exception 'This loan request belongs to another member' using errcode = '22023'; end if;
  -- The full form goes through the one function for collateral. What follows after it is the short form.
  if p ? 'value' then
    if p_item is not null and public.collateral_in_use(p_item) and p->>'value' ~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' and (p->>'value')::numeric < (select (data->>'estimated')::numeric from public.register_items where id = p_item) then
      raise exception 'This collateral covers an open loan, so its value cannot be lowered here' using errcode = '22023'; end if;
    v_id := public.save_collateral((p - 'guarantee' - 'branch') || jsonb_build_object('id', p_item, 'member', m.id));
    insert into public.member_collateral(item_id, member_id) values (v_id, m.id) on conflict (item_id) do nothing;
    return v_id;
  end if;
  if not exists (select 1 from public.register_items where kind = 'collateral_category' and status = 'Active' and code <> 'GT01' and name = p->>'category') then raise exception 'Choose the kind of collateral' using errcode = '22023'; end if;
  if p_item is not null and exists (select 1 from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.item_id = p_item and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off')) and (p->>'estimated')::numeric < (select (data->>'estimated')::numeric from public.register_items where id = p_item) then
    raise exception 'This collateral covers an open loan, so its value cannot be lowered here' using errcode = '22023'; end if;
  d := jsonb_build_object('name', p->>'name', 'category', p->>'category', 'owner', p->>'owner', 'estimated', p->>'estimated', 'insurance', p->>'insurance', 'branch_id', m.branch_id);
  if p_item is null then d := d || jsonb_build_object('code', 'COL-' || upper(substr(gen_random_uuid()::text, 1, 8))); end if;
  v_id := public.save_register_item(p_item, 'collateral', d);
  insert into public.member_collateral(item_id, member_id) values (v_id, m.id) on conflict (item_id) do nothing;
  return v_id;
end $$;

-- Uses collateral that is already recorded for a loan request of the same member.
create or replace function public.link_member_collateral(p_item uuid, p_loan uuid) returns void language plpgsql security definer set search_path = public as $$
declare i public.register_items%rowtype; l public.loans%rowtype; m public.members%rowtype;
begin
  perform public.require_staff();
  select * into i from public.register_items where id = p_item and kind = 'collateral' for update;
  select * into m from public.members where id = (select member_id from public.loans where id = p_loan);
  if i.id is null or not public.may_see_member(m) or not (public.member_rights(m)->>'collateral')::boolean then raise exception 'Your access does not include collateral of this member' using errcode = '42501'; end if;
  if not public.is_collateral_of(i, m.id) then raise exception 'This collateral belongs to another member' using errcode = '22023'; end if;
  if i.status <> 'Active' then raise exception 'This collateral is switched off' using errcode = '22023'; end if;
  perform public.not_my_guarantee(array[m.id]); l := public.loan_for_guarantee(p_loan);
  if exists (select 1 from public.loan_guarantees where loan_id = l.id and item_id = i.id and status = 'Accepted') then raise exception 'This collateral is already used for this loan' using errcode = '22023'; end if;
  insert into public.loan_guarantees(loan_id, branch_id, member_id, kind, item_id, status, created_by, decided_by, decided_at) values (l.id, l.branch_id, l.member_id, 'collateral', i.id, 'Accepted', auth.uid(), auth.uid(), now());
end $$;

create or replace function public.member_profile(p_member uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; v_bal boolean := public.balances_visible(); r jsonb; a jsonb;
begin
  perform public.require_staff();
  select * into m from public.members where id = p_member;
  if not public.may_see_member(m) then raise exception 'Your access does not include this member' using errcode = '42501'; end if;
  r := public.member_rights(m); a := coalesce(m.application, '{}');
  return jsonb_build_object('id', m.id, 'rights', r, 'own', public.is_own_member(m.id), 'balances', v_bal, 'name', m.full_name, 'number', m.member_number, 'kind', m.kind, 'status', m.kyc_status, 'to_check', m.app_opened_at is not null, 'left_at', m.left_at, 'left_how', m.left_how,
    'branch', (select name from public.branches where id = m.branch_id), 'channel', m.channel, 'joined', m.created_at, 'app', m.user_id is not null, 'by', (select full_name from public.profiles where id = m.registered_by),
    'phone', m.phone, 'gender', m.gender, 'born', m.date_of_birth, 'id_type', m.id_type, 'id_number', coalesce(m.fan, m.fin, m.id_number), 'occupation', m.occupation, 'city', m.city, 'subcity', m.subcity, 'woreda', m.woreda,
    'employer', (select i.full_name from public.members i where i.id = m.employer_id), 'institution', case when m.kind <> 'individual' then m.institution end,
    'more', jsonb_strip_nulls(jsonb_build_object('work', a->>'work', 'edu', a->>'edu', 'mar', a->>'mar', 'mother', a->>'mother', 'income', a->>'income', 'income_src', a->>'income_src', 'disability', a->>'disability', 'kebele', a->>'kebele', 'house', a->>'house', 'email', a->>'email', 'pobox', a->>'pobox', 'issue', a->>'issue', 'expiry', a->>'expiry',
      'sos', nullif(concat_ws(' ', a->>'efn', a->>'efa', a->>'egf'), ''), 'sos_phone', a->>'ephone', 'sos_city', a->>'ecity')),
    'heirs', case when jsonb_typeof(a->'heirs') = 'array' and jsonb_array_length(a->'heirs') > 0 then a->'heirs' when coalesce(m.nominee_name, 'Not given') <> 'Not given' then jsonb_build_array(jsonb_build_object('name', m.nominee_name, 'rel', m.nominee_relationship, 'phone', nullif(m.nominee_phone, 'Not given'))) else '[]' end,
    'accounts', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'number', c.account_number, 'category', c.category, 'type', c.account_type, 'status', c.status, 'rate', c.interest_rate, 'opened', c.created_at, 'matures', c.matures_on,
        'balance', case when v_bal then c.balance end, 'reserved', case when v_bal then c.reserved_fund end) order by c.status = 'Closed', c.created_at), '[]') from public.accounts c where c.member_id = m.id),
    'shares', (select coalesce(jsonb_agg(jsonb_build_object('count', s.shares_count, 'price', s.unit_price, 'total', s.total_amount, 'category', s.category, 'status', s.status, 'at', s.created_at) order by s.created_at desc), '[]') from public.shares s where s.member_id = m.id),
    'loans', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'number', public.loan_no(l), 'product', l.product_type, 'amount', l.principal, 'owed', case when l.status in ('Active', 'Written off') then l.outstanding_balance + public.loan_interest_due(l) + public.loan_penalty_due(l) else 0 end, 'status', l.status, 'at', l.created_at, 'months', l.term_months,
        'late', case when l.status = 'Active' then (public.loan_late(l)->>'days')::integer else 0 end) order by l.created_at desc), '[]') from public.loans l where l.member_id = m.id),
    'kinds', public.guarantee_kinds(), 'collateral', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'code', i.code, 'name', i.name, 'category', i.data->>'category', 'owner', i.data->>'owner', 'value', (i.data->>'estimated')::numeric, 'insurance', i.data->>'insurance', 'status', i.status, 'data', i.data, 'cover', round(public.collateral_cover(i.data->>'category', (i.data->>'estimated')::numeric), 2), 'papers', public.collateral_papers(i.data->>'category'), 'files', public.collateral_files(i.id),
        'loans', (select coalesce(jsonb_agg(distinct public.loan_no(l)), '[]') from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.item_id = i.id and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off'))) order by i.created_at desc), '[]')
      from public.register_items i where public.is_collateral_of(i, m.id)),
    'guarantees', (select coalesce(jsonb_agg(jsonb_build_object('mine', g.member_id = m.id, 'kind', g.kind, 'loan_id', l.id, 'loan', public.loan_no(l), 'loan_status', l.status, 'who', case when g.kind = 'collateral' then coalesce(i.name, g.data->>'name', 'Collateral') when g.kind = 'own' then 'Own savings and shares' when g.member_id = m.id then q.full_name else b.full_name end, 'amount', g.amount, 'status', g.status, 'at', g.created_at) order by g.created_at desc), '[]')
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members b on b.id = g.member_id left join public.members q on q.id = g.guarantor_id left join public.register_items i on i.id = g.item_id where g.member_id = m.id or (g.guarantor_id = m.id and g.kind = 'member')),
    'docs', (select coalesce(jsonb_agg(jsonb_build_object('type', k.doc_type, 'path', k.storage_path, 'status', k.status, 'at', k.created_at) order by k.created_at desc), '[]') from public.kyc_documents k where k.member_id = m.id),
    'files', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'kind', f.kind, 'title', f.title, 'path', f.storage_path, 'at', f.added_at, 'by', p.full_name) order by f.added_at desc), '[]') from public.member_files f left join public.profiles p on p.id = f.added_by where f.member_id = m.id and f.item_id is null and f.removed_at is null),
    'changes', case when (r->>'changes')::boolean then (select coalesce(jsonb_agg(jsonb_build_object('at', q.at, 'who', q.actor_name, 'what', q.action, 'fields', (select coalesce(jsonb_agg(f), '[]') from (select f from jsonb_object_keys(q.changes) f order by 1 limit 12) y)) order by q.at desc), '[]')
      from (select * from public.audit_logs g where g.record_id = m.id::text or g.record_id in (select c.id::text from public.accounts c where c.member_id = m.id) or g.record_id in (select f.id::text from public.member_files f where f.member_id = m.id) order by g.at desc limit 60) q) end);
end $$;

create or replace function public.collateral_desk() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; v_super boolean := public.is_super_admin(); v_edit boolean;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' or not (v_super or public.has_permission('members.view_branch') or public.has_permission('loans.process_branch')) then raise exception 'Your access does not include loans' using errcode = '42501'; end if;
  v_edit := v_super or public.has_permission('loans.process_branch');
  return jsonb_build_object('edit', v_edit, 'kinds', public.guarantee_kinds(),
    'offers', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'at', g.created_at, 'data', g.data, 'loan', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'amount', l.principal, 'member_id', m.id, 'member', m.full_name || ' (' || m.member_number || ')', 'branch', b.name) order by g.created_at)
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members m on m.id = g.member_id left join public.branches b on b.id = g.branch_id where g.status = 'Offered' and l.status = 'Pending' and (v_super or g.branch_id = me.branch_id)), '[]'),
    'items', coalesce((select jsonb_agg(x.j order by x.on_top desc, x.at desc) from (select i.status = 'Active' as on_top, i.created_at as at, jsonb_build_object('id', i.id, 'code', i.code, 'name', i.name, 'status', i.status, 'sold', exists (select 1 from public.collateral_recoveries c where c.item_id = i.id and c.status = 'Done'), 'data', i.data, 'files', public.collateral_files(i.id), 'branch', b.name, 'branch_id', i.branch_id,
        'member', (select full_name || ' (' || member_number || ')' from public.members where id = nullif(i.data->>'member_id', '')::uuid), 'cover', round(public.collateral_cover(i.data->>'category', (i.data->>'estimated')::numeric), 2),
        'loans', coalesce((select jsonb_agg(jsonb_build_object('number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', m.full_name, 'status', l.status, 'owed', public.loan_owed(l)) order by l.created_at) from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members m on m.id = l.member_id
          where g.item_id = i.id and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off')), '[]')) as j
      from public.register_items i left join public.branches b on b.id = i.branch_id where i.kind = 'collateral' and (v_super or i.branch_id = me.branch_id) order by i.status, i.created_at desc limit 500) x), '[]'),
    'loans', case when v_edit then coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', m.full_name, 'member_id', m.id, 'amount', l.principal, 'cover', least(l.principal, public.loan_cover(l.id))) order by l.created_at)
      from public.loans l join public.members m on m.id = l.member_id where l.status = 'Pending' and l.product_type <> 'Instant Credit' and (v_super or l.branch_id = me.branch_id)), '[]') else '[]'::jsonb end);
end $$;

CREATE OR REPLACE FUNCTION public.loan_policy_state(p_loan uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare l public.loans%rowtype; i public.register_items%rowtype; v_savings numeric; v_shares numeric; v_saves_since date; v_fit numeric; v_months integer; v_edit boolean;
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
  v_edit := l.status = 'Pending' and l.product_type <> 'Instant Credit' and public.may_enter_guarantee(l.branch_id);
  return jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'status', l.status, 'product', l.product_type, 'amount', l.principal, 'months', l.term_months, 'branch_id', l.branch_id,
    'member', (select full_name || ' (' || member_number || ')' from public.members where id = l.member_id), 'member_name', (select full_name from public.members where id = l.member_id),
    'notes', case when l.status = 'Pending' then public.loan_policy_now(l) else coalesce(l.policy_notes, '[]') end, 'asked', coalesce(l.policy_notes, '[]'),
    'limit', public.my_approval_limit('loan'), 'fits', floor(coalesce(v_fit, 0)), 'saves_since', v_saves_since, 'levels', coalesce(i.data->'levels', '[]'),
    'can_link', v_edit, 'can_release', public.is_super_admin(), 'strict', (select loan_policy_strict from public.org_settings where id), 'member_id', l.member_id, 'cover', public.loan_cover(l.id), 'percent', public.member_guarantee_percent(), 'kinds', public.guarantee_kinds(),
    'guarantees', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'kind', g.kind, 'status', g.status, 'from_app', g.from_app, 'name', case when g.kind = 'collateral' then coalesce(r.name, g.data->>'name') else x.full_name || ' (' || x.member_number || ')' end, 'type', coalesce(r.data->>'category', g.data->>'category'), 'code', r.code,
        'owner', coalesce(r.data->>'owner', g.data->>'owner'), 'value', case when g.kind = 'collateral' then coalesce((r.data->>'estimated')::numeric, (g.data->>'value')::numeric) else g.amount end, 'details', coalesce(r.data->'details', g.data->'details', '{}'), 'docs', coalesce(r.data->'docs', g.data->'docs', '[]'), 'extras', coalesce(r.data->'extras', '{}'), 'files', case when r.id is null then '[]'::jsonb else public.collateral_files(r.id) end,
        'cover', public.guarantee_cover(g), 'note', g.note, 'by', w.full_name, 'by_member', w.role = 'customer', 'at', coalesce(g.decided_at, g.created_at)) order by g.status in ('Refused', 'Withdrawn'), g.created_at)
      from public.loan_guarantees g left join public.register_items r on r.id = g.item_id left join public.members x on x.id = g.guarantor_id left join public.profiles w on w.id = coalesce(g.decided_by, g.created_by) where g.loan_id = l.id), '[]'),
    'registered', case when v_edit then coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'code', g.code, 'name', g.name, 'owner', g.data->>'owner', 'value', (g.data->>'estimated')::numeric) order by g.created_at desc)
      from public.register_items g where g.kind = 'collateral' and g.status = 'Active' and g.branch_id = l.branch_id and not exists (select 1 from public.loan_guarantees o where o.loan_id = l.id and o.item_id = g.id and o.status = 'Accepted')), '[]') else '[]'::jsonb end);
end $function$;

CREATE OR REPLACE FUNCTION public.can_access_member_doc(p_path text, p_write boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_member uuid;
  m record;
  cp record;
begin
  begin
    v_member := (split_part(p_path, '/', 1))::uuid;
  exception when others then
    return false;
  end;
  select branch_id, user_id into m from public.members where id = v_member;
  if not found then return false; end if;
  if public.is_super_admin() then return true; end if;
  if m.user_id is not null and m.user_id = auth.uid() then return true; end if;
  -- Pictures of a guarantee: everybody who decides on the loan.
  if not p_write and p_path like '%/guarantee-%' and exists (select 1 from public.loan_guarantees g left join public.register_items i on i.id = g.item_id
      where g.member_id = v_member and (g.data->'docs' ? p_path or i.data->'docs' ? p_path) and public.may_review_loan(g.branch_id)) then return true; end if;
  if not p_write and exists (select 1 from public.member_files f join public.loan_guarantees g on g.item_id = f.item_id where f.storage_path = p_path and f.removed_at is null and public.may_review_loan(g.branch_id)) then return true; end if;
  select branch_id into cp from public.current_active_profile();
  if cp.branch_id is not null and cp.branch_id = m.branch_id then
    if p_write then
      return public.has_permission('members.create_branch');
    else
      return public.has_permission('members.view_branch')
          or public.has_permission('members.create_branch');
    end if;
  end if;
  return false;
end;
$function$;

-- Older records of the member page get the member, like those of the loan page.
update public.register_items i set data = i.data || jsonb_build_object('member_id', c.member_id) from public.member_collateral c where c.item_id = i.id and not i.data ? 'member_id';

revoke all on function public.collateral_papers(text), public.collateral_files(uuid), public.collateral_extras(jsonb), public.collateral_in_use(uuid), public.is_collateral_of(public.register_items, uuid), public.link_member_collateral(uuid, uuid), public.member_file_save(text, text, text, uuid, text) from public, anon, authenticated;
grant execute on function public.link_member_collateral(uuid, uuid), public.member_file_save(text, text, text, uuid, text) to authenticated;
