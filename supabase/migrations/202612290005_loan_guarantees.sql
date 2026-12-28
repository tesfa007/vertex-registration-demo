-- Guarantees of a loan: property or papers (collateral), another member, or the member's own savings and shares. A loan can have several.
-- The borrower offers them in the app or the branch adds them. A member who guarantees answers in the app, or signs on paper in the branch.
create table if not exists public.loan_guarantees (
  id uuid primary key default gen_random_uuid(),
  loan_id uuid not null references public.loans(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete set null,
  member_id uuid not null references public.members(id) on delete cascade,
  kind text not null check (kind in ('collateral', 'member', 'own')),
  item_id uuid references public.register_items(id) on delete restrict,
  guarantor_id uuid references public.members(id) on delete restrict,
  amount numeric(14,2) check (amount > 0),
  data jsonb not null default '{}'::jsonb,
  -- Asked: the other member has not answered. Offered: the branch has not checked the collateral.
  status text not null check (status in ('Asked', 'Offered', 'Accepted', 'Refused', 'Withdrawn')),
  note text,
  from_app boolean not null default false,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  check (kind = 'collateral' or (guarantor_id is not null and amount is not null)),
  check (kind <> 'collateral' or status <> 'Accepted' or item_id is not null)
);
create index if not exists loan_guarantees_loan on public.loan_guarantees(loan_id);
create index if not exists loan_guarantees_guarantor on public.loan_guarantees(guarantor_id) where guarantor_id is not null;
create unique index if not exists loan_guarantees_item_once on public.loan_guarantees(loan_id, item_id) where status = 'Accepted' and item_id is not null;
create unique index if not exists loan_guarantees_member_once on public.loan_guarantees(loan_id, guarantor_id) where status in ('Asked', 'Accepted') and guarantor_id is not null;
alter table public.loan_guarantees enable row level security;
revoke all on public.loan_guarantees from public, anon, authenticated;
grant all on public.loan_guarantees to service_role;
drop trigger if exists trg_audit on public.loan_guarantees;
create trigger trg_audit after insert or update on public.loan_guarantees for each row execute function public.write_audit_log('Loan guarantee');

-- Which details the form asks for each type. A Super Admin changes them in Loan, Collateral Management, Collateral Categories.
update public.register_items i set data = i.data || jsonb_build_object('details', x.d) from (values
  ('GT02', E'Employer\nPosition\nNet salary each month (ETB)\nDate of the letter'),
  ('GT03', E'Plate number\nMake, model and year\nChassis number\nInsurance valid until'),
  ('GT04', E'Title deed number\nSubcity, woreda and house number\nSize in square metres'),
  ('GT05', E'Company or bank\nCertificate number\nNumber of shares or bonds')) x(code, d)
where i.kind = 'collateral_category' and i.code = x.code and not i.data ? 'details';

/* ---------- how much a guarantee covers ---------- */
-- What is still owed, or will be owed, on a loan.
create or replace function public.loan_owed(l public.loans) returns numeric language sql immutable as $$
  select case when l.status in ('Pending', 'Approved') then l.principal when l.status in ('Active', 'Written off') then l.outstanding_balance else 0 end;
$$;
-- Members can guarantee with this share of their savings and shares (type GT01). Null: switched off.
create or replace function public.member_guarantee_percent() returns numeric language sql stable security definer set search_path = public as $$
  select least(100, coalesce((data->>'max_ltv')::numeric, 100)) from public.register_items where kind = 'collateral_category' and code = 'GT01' and status = 'Active';
$$;
create or replace function public.member_funds(p_member uuid) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((select sum(balance) from public.accounts where member_id = p_member and status <> 'Closed'), 0) + coalesce((select sum(total_amount) from public.shares where member_id = p_member and status = 'Verified'), 0);
$$;
-- How much this member can still guarantee: the share of savings and shares, less own debts, less what is already guaranteed.
create or replace function public.guarantee_room(p_member uuid, p_except uuid default null) returns numeric language sql stable security definer set search_path = public as $$
  with g as (select x.kind, x.loan_id, least(x.amount, public.loan_owed(l)) as v from public.loan_guarantees x join public.loans l on l.id = x.loan_id where x.guarantor_id = p_member and x.status = 'Accepted' and x.id is distinct from p_except)
  select greatest(0, floor(coalesce(public.member_funds(p_member) * public.member_guarantee_percent() / 100, 0)
    - coalesce((select sum(greatest(0, public.loan_owed(l) - coalesce((select sum(v) from g where g.loan_id = l.id and g.kind = 'own'), 0))) from public.loans l where l.member_id = p_member and l.status in ('Approved', 'Active', 'Written off')), 0)
    - coalesce((select sum(v) from g), 0)));
$$;
-- What this member stands for today: only loans that the committee approved and that are not repaid.
create or replace function public.guarantee_hold(p_member uuid) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(least(x.amount, public.loan_owed(l))), 0) from public.loan_guarantees x join public.loans l on l.id = x.loan_id
  where x.guarantor_id = p_member and x.status = 'Accepted' and l.status in ('Approved', 'Active', 'Written off');
$$;
-- The cover of a value of this type, before other loans are looked at.
create or replace function public.collateral_cover(p_category text, p_value numeric) returns numeric language sql stable security definer set search_path = public as $$
  select least(p_value * coalesce((c.data->>'max_ltv')::numeric, 100) / 100, (c.data->>'max_loan')::numeric)
  from (select 1) o left join public.register_items c on c.kind = 'collateral_category' and c.name = p_category;
$$;
create or replace function public.guarantee_cover(g public.loan_guarantees) returns numeric language plpgsql stable security definer set search_path = public as $$
declare v_status text; i public.register_items%rowtype; v numeric;
begin
  if g.status <> 'Accepted' then return 0; end if;
  select status into v_status from public.loans where id = g.loan_id;
  if g.kind <> 'collateral' then return case when v_status = 'Pending' then least(g.amount, public.guarantee_room(g.guarantor_id, g.id)) else g.amount end; end if;
  select * into i from public.register_items where id = g.item_id;
  if i.status <> 'Active' then return 0; end if;
  v := public.collateral_cover(i.data->>'category', (i.data->>'estimated')::numeric);
  -- The same property covers another loan only with what the open loans leave free.
  return round(greatest(0, v - coalesce((select sum(least(v, public.loan_owed(l))) from public.loan_guarantees o join public.loans l on l.id = o.loan_id
    where o.item_id = g.item_id and o.status = 'Accepted' and o.loan_id <> g.loan_id and l.status in ('Approved', 'Active', 'Written off')), 0)), 2);
end $$;
create or replace function public.loan_cover(p_loan uuid) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(public.guarantee_cover(g)), 0) from public.loan_guarantees g where g.loan_id = p_loan and g.status = 'Accepted';
$$;

-- The missing conditions of a loan now, with all its guarantees together.
create or replace function public.loan_policy_now(l public.loans) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare n jsonb; v_cover numeric; v_wait integer; v_any boolean;
begin
  n := (public.loan_policy_check(l.member_id, l.product_type, l.principal, l.term_months, l.interest_rate, null)->'notes') - 'No guarantee is linked';
  v_cover := public.loan_cover(l.id);
  if v_cover >= l.principal then return n; end if;
  select count(*) filter (where status in ('Asked', 'Offered')), coalesce(bool_or(status = 'Accepted'), false) into v_wait, v_any from public.loan_guarantees where loan_id = l.id;
  return n || to_jsonb(case when v_any then format('The guarantees cover ETB %s. The loan is ETB %s', to_char(v_cover, 'FM999,999,999,990.00'), to_char(l.principal, 'FM999,999,999,990.00'))
    when v_wait > 0 then format('No guarantee is accepted yet. %s wait%s for an answer', v_wait, case when v_wait = 1 then 's' else '' end) else 'No guarantee is linked' end);
exception when sqlstate '22023' then return coalesce(l.policy_notes, '[]'); end $$;

/* ---------- pictures ---------- */
-- They are kept in the private folder of the borrower. Only the borrower and the staff who decide on the loan can open them.
create or replace function public.guarantee_doc_start(p_member uuid, p_ext text) returns text language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_path text;
begin
  select * into m from public.members where id = p_member;
  if m.id is null or not exists (select 1 from public.current_active_profile() p where (p.role = 'customer' and m.user_id = auth.uid())
      or (p.role <> 'customer' and (public.is_super_admin() or (public.has_permission('loans.process_branch') and p.branch_id = m.branch_id)))) then
    raise exception 'You cannot add pictures for this member' using errcode = '42501'; end if;
  if coalesce(p_ext, '') not in ('jpg', 'png', 'webp') then raise exception 'Choose a JPG, PNG or WEBP picture' using errcode = '22023'; end if;
  delete from public.member_doc_tickets where created_at < now() - interval '1 day';
  if (select count(*) from public.member_doc_tickets where user_id = auth.uid() and doc_type = 'guarantee' and created_at > now() - interval '1 hour') >= 40 then raise exception 'Too many pictures. Please try again later' using errcode = '22023'; end if;
  v_path := m.id || '/guarantee-' || (extract(epoch from clock_timestamp()) * 1000)::bigint || '-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 6) || '.' || p_ext;
  insert into public.member_doc_tickets(path, member_id, user_id, doc_type) values (v_path, m.id, auth.uid(), 'guarantee');
  return v_path;
end $$;
-- Takes over pictures that this person has just uploaded for this member. Pictures that were there before stay.
create or replace function public.take_guarantee_docs(p_docs jsonb, p_member uuid, p_old jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare x text; v jsonb := '[]';
begin
  if jsonb_typeof(coalesce(p_docs, '[]')) <> 'array' or jsonb_array_length(coalesce(p_docs, '[]')) > 8 then raise exception 'Up to 8 pictures are possible' using errcode = '22023'; end if;
  for x in select jsonb_array_elements_text(coalesce(p_docs, '[]')) loop
    if not coalesce(p_old, '[]') ? x then
      delete from public.member_doc_tickets where path = x and user_id = auth.uid() and doc_type = 'guarantee' and member_id = p_member;
      if not found or not exists (select 1 from storage.objects where bucket_id = 'member-docs' and name = x) then raise exception 'A picture was not saved. Choose it again' using errcode = '22023'; end if;
    end if;
    v := v || to_jsonb(x);
  end loop;
  return v;
end $$;

/* ---------- checks both sides use ---------- */
create or replace function public.guarantee_facts(p jsonb, p_need boolean) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare c public.register_items%rowtype; k text; v text; d jsonb := '{}'; v_name text := btrim(coalesce(p->>'name', '')); v_owner text := btrim(coalesce(p->>'owner', ''));
begin
  select * into c from public.register_items where kind = 'collateral_category' and name = p->>'category' and code <> 'GT01' and (status = 'Active' or not p_need);
  if not found then raise exception 'Choose the type' using errcode = '22023'; end if;
  if length(v_name) not between 3 and 100 then raise exception 'Write what it is, 3 to 100 characters' using errcode = '22023'; end if;
  if length(v_owner) not between 3 and 100 then raise exception 'Write the name of the owner' using errcode = '22023'; end if;
  if coalesce(p->>'value', '') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' or (p->>'value')::numeric <= 0 then raise exception 'Enter the value in ETB' using errcode = '22023'; end if;
  for k in select distinct btrim(x) from regexp_split_to_table(coalesce(c.data->>'details', ''), '\n') x where btrim(x) <> '' loop
    v := btrim(coalesce(p->'details'->>k, ''));
    if v = '' and p_need then raise exception 'Fill in: %', k using errcode = '22023'; end if;
    if length(v) > 100 then raise exception '%: up to 100 characters', k using errcode = '22023'; end if;
    if v <> '' then d := d || jsonb_build_object(k, v); end if;
  end loop;
  return jsonb_build_object('category', c.name, 'name', v_name, 'owner', v_owner, 'value', (p->>'value')::numeric, 'details', d);
end $$;
create or replace function public.loan_for_guarantee(p_loan uuid) returns public.loans language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype;
begin
  select * into l from public.loans where id = p_loan for update;
  if not found or l.product_type = 'Instant Credit' then raise exception 'This loan request was not found' using errcode = '22023'; end if;
  if l.status <> 'Pending' then raise exception 'This loan is decided. Its guarantees cannot change any more' using errcode = '22023'; end if;
  if (select count(*) from public.loan_guarantees where loan_id = l.id) >= 30 then raise exception 'This loan has too many guarantees' using errcode = '22023'; end if;
  return l;
end $$;
create or replace function public.guarantee_amount(p text, l public.loans) returns numeric language plpgsql immutable as $$
begin
  if coalesce(p, '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' or p::numeric < 100 then raise exception 'Enter the amount, ETB 100 or more' using errcode = '22023'; end if;
  if p::numeric > l.principal then raise exception 'The loan is ETB %. The guarantee cannot be more', to_char(l.principal, 'FM999,999,999,990') using errcode = '22023'; end if;
  return p::numeric;
end $$;

/* ---------- the app ---------- */
create or replace function public.offer_guarantee(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; g public.members%rowtype; l public.loans%rowtype; v numeric; d jsonb; v_room numeric; v_id uuid; v_no text;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if not found then raise exception 'Member not found' using errcode = '42501'; end if;
  l := public.loan_for_guarantee((p->>'loan')::uuid);
  if l.member_id <> m.id then raise exception 'This loan request was not found' using errcode = '22023'; end if;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8)));
  if (select count(*) from public.loan_guarantees where loan_id = l.id and status in ('Asked', 'Offered', 'Accepted')) >= 10 then raise exception 'This loan already has 10 guarantees' using errcode = '22023'; end if;
  if p->>'kind' = 'collateral' then
    d := public.guarantee_facts(p, true); d := d || jsonb_build_object('docs', public.take_guarantee_docs(p->'docs', m.id, null));
    if jsonb_array_length(d->'docs') = 0 then raise exception 'Add at least one picture of the document' using errcode = '22023'; end if;
    insert into public.loan_guarantees(loan_id, branch_id, member_id, kind, data, status, from_app, created_by) values (l.id, l.branch_id, m.id, 'collateral', d, 'Offered', true, auth.uid()) returning id into v_id;
    perform public.notify_users(public.staff_who_can('loans.process_branch', l.branch_id), 'waiting_loan', 'Collateral to check', m.full_name || ' offers ' || (d->>'name') || ' for loan ' || v_no || '. Open Loan, Collateral Management.', v_id);
    return jsonb_build_object('id', v_id, 'status', 'Offered');
  end if;
  if public.member_guarantee_percent() is null then raise exception 'Members cannot guarantee loans at the moment' using errcode = '22023'; end if;
  v := public.guarantee_amount(p->>'amount', l);
  if p->>'kind' = 'own' then
    if exists (select 1 from public.loan_guarantees where loan_id = l.id and guarantor_id = m.id and status = 'Accepted') then raise exception 'Your savings are already a guarantee for this loan. Take it back first to change the amount' using errcode = '22023'; end if;
    v_room := public.guarantee_room(m.id);
    if v > v_room then raise exception 'With your savings and shares you can guarantee up to ETB %', to_char(v_room, 'FM999,999,999,990') using errcode = '22023'; end if;
    insert into public.loan_guarantees(loan_id, branch_id, member_id, kind, guarantor_id, amount, status, from_app, created_by, decided_by, decided_at) values (l.id, l.branch_id, m.id, 'own', m.id, v, 'Accepted', true, auth.uid(), auth.uid(), now()) returning id into v_id;
    return jsonb_build_object('id', v_id, 'status', 'Accepted');
  elsif p->>'kind' = 'member' then
    select x.* into g from public.members x join public.accounts a on a.member_id = x.id where a.id = (p->>'to')::uuid and x.kyc_status = 'verified';
    if not found or g.id = m.id then raise exception 'Choose the other member' using errcode = '22023'; end if;
    if g.user_id is null then raise exception '% does not use the app yet. You can both go to the branch and sign there', g.full_name using errcode = '22023'; end if;
    if exists (select 1 from public.loan_guarantees where loan_id = l.id and guarantor_id = g.id and status in ('Asked', 'Accepted')) then raise exception 'You have already asked this member' using errcode = '22023'; end if;
    -- A member who said no is left in peace for this loan.
    if exists (select 1 from public.loan_guarantees where loan_id = l.id and guarantor_id = g.id and status = 'Refused') then raise exception 'This member has already said no for this loan' using errcode = '22023'; end if;
    insert into public.loan_guarantees(loan_id, branch_id, member_id, kind, guarantor_id, amount, status, from_app, created_by) values (l.id, l.branch_id, m.id, 'member', g.id, v, 'Asked', true, auth.uid()) returning id into v_id;
    perform public.tell_member(g.user_id, 'loan', 'Can you guarantee a loan?', m.full_name || ' asks you to guarantee ETB ' || to_char(v, 'FM999,999,999,990.00') || ' of a loan. Open Guarantor on the home page to say yes or no.', v_id);
    return jsonb_build_object('id', v_id, 'status', 'Asked');
  end if;
  raise exception 'Choose the kind of guarantee' using errcode = '22023';
end $$;

create or replace function public.answer_guarantee(p_id uuid, p_yes boolean) returns void language plpgsql security definer set search_path = public as $$
declare g public.loan_guarantees%rowtype; m public.members%rowtype; l public.loans%rowtype; v_room numeric; v_to uuid;
begin
  perform public.require_customer();
  if p_yes is null then raise exception 'Say yes or no' using errcode = '22023'; end if;
  select * into m from public.members where user_id = auth.uid() for update;
  select * into g from public.loan_guarantees where id = p_id and guarantor_id = m.id and kind = 'member';
  if not found then raise exception 'This question was not found' using errcode = '22023'; end if;
  l := public.loan_for_guarantee(g.loan_id);
  select * into g from public.loan_guarantees where id = p_id for update;
  if g.status <> 'Asked' then raise exception 'This question is already answered' using errcode = '22023'; end if;
  if p_yes then
    if m.kyc_status <> 'verified' or m.app_opened_at is not null then raise exception 'Finish your ID check first. Then you can guarantee a loan' using errcode = '22023'; end if;
    v_room := public.guarantee_room(m.id);
    if g.amount > v_room then raise exception 'With your savings and shares you can guarantee up to ETB % now', to_char(v_room, 'FM999,999,999,990') using errcode = '22023'; end if;
  end if;
  update public.loan_guarantees set status = case when p_yes then 'Accepted' else 'Refused' end, decided_by = auth.uid(), decided_at = now() where id = g.id;
  select user_id into v_to from public.members where id = g.member_id;
  perform public.tell_member(v_to, 'loan', case when p_yes then 'Your guarantor said yes' else 'Your guarantor said no' end,
    m.full_name || case when p_yes then ' guarantees ETB ' || to_char(g.amount, 'FM999,999,999,990.00') || ' of your loan.' else ' does not guarantee your loan. You can ask another member.' end, g.loan_id);
end $$;

-- The borrower takes back an offer, or the guarantor takes back a yes. Only until the committee has decided.
create or replace function public.withdraw_guarantee(p_id uuid) returns void language plpgsql security definer set search_path = public as $$
declare g public.loan_guarantees%rowtype; m public.members%rowtype; v_to uuid;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid();
  select * into g from public.loan_guarantees where id = p_id and (member_id = m.id or (guarantor_id = m.id and status = 'Accepted'));
  if not found then raise exception 'This guarantee was not found' using errcode = '22023'; end if;
  perform public.loan_for_guarantee(g.loan_id);
  update public.loan_guarantees set status = 'Withdrawn', decided_by = auth.uid(), decided_at = now() where id = p_id and status in ('Asked', 'Offered', 'Accepted');
  if not found then raise exception 'This guarantee has already ended' using errcode = '22023'; end if;
  if g.kind = 'member' then
    select user_id into v_to from public.members where id = case when g.member_id = m.id then g.guarantor_id else g.member_id end;
    perform public.tell_member(v_to, 'loan', case when g.member_id = m.id then 'Guarantee no longer needed' else 'Your guarantor stepped back' end, m.full_name || case when g.member_id = m.id then ' no longer asks you to guarantee a loan.' else ' no longer guarantees your loan. You can ask another member.' end, g.loan_id);
  end if;
end $$;

create or replace function public.guarantee_kinds() returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('name', name, 'documents', data->>'documents', 'details', coalesce((select jsonb_agg(btrim(x)) from regexp_split_to_table(data->>'details', '\n') x where btrim(x) <> ''), '[]'),
    'percent', coalesce((data->>'max_ltv')::numeric, 100), 'most', (data->>'max_loan')::numeric) order by code), '[]') from public.register_items where kind = 'collateral_category' and status = 'Active' and code <> 'GT01';
$$;
create or replace function public.my_guarantees() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; v_pct numeric := public.member_guarantee_percent();
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid();
  if not found then return null; end if;
  return jsonb_build_object('on', v_pct is not null, 'percent', v_pct, 'room', public.guarantee_room(m.id), 'held', public.guarantee_hold(m.id), 'member_id', m.id, 'name', m.full_name, 'kinds', public.guarantee_kinds(),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'amount', l.principal, 'months', l.term_months, 'open', l.status = 'Pending', 'cover', least(l.principal, public.loan_cover(l.id)),
        'list', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'kind', g.kind, 'name', case g.kind when 'collateral' then coalesce(i.name, g.data->>'name') when 'own' then 'My savings and shares' else x.full_name end, 'type', coalesce(i.data->>'category', g.data->>'category'),
            'amount', case g.kind when 'collateral' then coalesce((i.data->>'estimated')::numeric, (g.data->>'value')::numeric) else g.amount end, 'cover', public.guarantee_cover(g), 'status', g.status, 'note', case when g.status = 'Refused' then g.note end) order by g.created_at)
          from public.loan_guarantees g left join public.register_items i on i.id = g.item_id left join public.members x on x.id = g.guarantor_id where g.loan_id = l.id and g.status <> 'Withdrawn'), '[]')) order by l.status <> 'Pending', l.created_at desc)
      from public.loans l where l.member_id = m.id and l.product_type <> 'Instant Credit' and l.status in ('Pending', 'Approved', 'Active')), '[]'),
    'asked', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'from', b.full_name, 'number', b.member_number, 'amount', g.amount, 'product', l.product_type, 'loan', l.principal, 'months', l.term_months, 'purpose', l.purpose) order by g.created_at)
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members b on b.id = g.member_id where g.guarantor_id = m.id and g.kind = 'member' and g.status = 'Asked' and l.status = 'Pending'), '[]'),
    'given', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'from', b.full_name, 'amount', g.amount, 'left', least(g.amount, public.loan_owed(l)), 'back', l.status = 'Pending', 'started', l.status <> 'Pending') order by g.created_at)
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members b on b.id = g.member_id where g.guarantor_id = m.id and g.kind = 'member' and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off')), '[]'));
end $$;

/* ---------- the branch ---------- */
create or replace function public.may_enter_guarantee(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or (public.has_permission('loans.process_branch') and p_branch = (select branch_id from public.current_active_profile()));
$$;
-- Nobody works on a guarantee of their own loan, or on one that they give themselves.
create or replace function public.not_my_guarantee(p_members uuid[]) returns void language plpgsql stable security definer set search_path = public as $$
begin
  if exists (select 1 from public.members where user_id = public.second_person() and id = any(p_members)) or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = any(p_members)) then
    raise exception 'This is about your own member account, so another officer must do it' using errcode = '42501'; end if;
end $$;

-- Links collateral of the register to a request that waits. It is added to the guarantees that are there.
create or replace function public.set_loan_guarantee(p_loan uuid, p_guarantee uuid) returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype;
begin
  perform public.require_staff();
  if not public.may_enter_guarantee((select branch_id from public.loans where id = p_loan)) then raise exception 'Your access does not include the guarantee of this loan' using errcode = '42501'; end if;
  l := public.loan_for_guarantee(p_loan); perform public.not_my_guarantee(array[l.member_id]);
  if not exists (select 1 from public.register_items g where g.id = p_guarantee and g.kind = 'collateral' and g.status = 'Active' and g.branch_id = l.branch_id) then
    raise exception 'This collateral is not registered in the branch of the loan' using errcode = '22023'; end if;
  if exists (select 1 from public.loan_guarantees where loan_id = l.id and item_id = p_guarantee and status = 'Accepted') then raise exception 'This collateral is already linked to the loan' using errcode = '22023'; end if;
  insert into public.loan_guarantees(loan_id, branch_id, member_id, kind, item_id, status, created_by, decided_by, decided_at) values (l.id, l.branch_id, l.member_id, 'collateral', p_guarantee, 'Accepted', auth.uid(), auth.uid(), now());
  return public.loan_policy_state(p_loan);
end $$;

-- One form for all collateral: a new one, a change, or what a member offered in the app. {id, guarantee, loan, member, category, name, owner, value, insurance, details, docs, branch}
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
  d := jsonb_strip_nulls(jsonb_build_object('category', d->'category', 'owner', d->'owner', 'estimated', d->'value', 'insurance', nullif(v_ins, ''), 'details', d->'details', 'docs', v_docs, 'member_id', v_member)) || jsonb_build_object('n', btrim(d->>'name'));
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

-- A member who can guarantee, for the form in the branch.
create or replace function public.guarantor_lookup(p_q text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare q text := lower(replace(btrim(coalesce(p_q, '')), ' ', ''));
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') or not (public.is_super_admin() or public.has_permission('loans.process_branch')) then raise exception 'Your access does not include loans' using errcode = '42501'; end if;
  return (select jsonb_build_object('id', x.id, 'name', x.full_name, 'number', x.member_number, 'branch', b.name, 'app', x.user_id is not null, 'room', public.guarantee_room(x.id)) from public.members x left join public.branches b on b.id = x.branch_id
    where x.kyc_status = 'verified' and q <> '' and (lower(x.member_number) = q or (q ~ '^(\+?251|0)?[79][0-9]{8}$' and right(public.digits(x.phone), 9) = right(public.digits(q), 9)) or exists (select 1 from public.accounts a where a.member_id = x.id and a.account_number = q)) order by x.created_at limit 1);
end $$;
-- {loan, guarantor, amount, docs}: with the app the member answers there; without it, the picture of the signed form is the yes.
create or replace function public.add_guarantor(p jsonb) returns text language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; g public.members%rowtype; b public.members%rowtype; v numeric; v_docs jsonb := '[]'; v_room numeric; v_status text; v_id uuid;
begin
  perform public.require_staff();
  if not public.may_enter_guarantee((select branch_id from public.loans where id = (p->>'loan')::uuid)) then raise exception 'Your access does not include the guarantee of this loan' using errcode = '42501'; end if;
  if public.member_guarantee_percent() is null then raise exception 'Guarantees with savings and shares are switched off in Collateral Categories' using errcode = '22023'; end if;
  select * into g from public.members where id = (p->>'guarantor')::uuid and kyc_status = 'verified' for update;
  if not found then raise exception 'Choose the member who guarantees' using errcode = '22023'; end if;
  l := public.loan_for_guarantee((p->>'loan')::uuid); perform public.not_my_guarantee(array[l.member_id, g.id]);
  select * into b from public.members where id = l.member_id;
  if exists (select 1 from public.loan_guarantees where loan_id = l.id and guarantor_id = g.id and status in ('Asked', 'Accepted')) then raise exception 'This member is already a guarantor of the loan' using errcode = '22023'; end if;
  v := public.guarantee_amount(p->>'amount', l); v_room := public.guarantee_room(g.id);
  if v > v_room then raise exception '% can guarantee up to ETB % now', g.full_name, to_char(v_room, 'FM999,999,999,990') using errcode = '22023'; end if;
  v_status := case when g.user_id is null then 'Accepted' else 'Asked' end;
  if v_status = 'Accepted' then
    v_docs := public.take_guarantee_docs(p->'docs', l.member_id, null);
    if jsonb_array_length(v_docs) = 0 then raise exception '% does not use the app. Add a picture of the signed form', g.full_name using errcode = '22023'; end if;
  end if;
  insert into public.loan_guarantees(loan_id, branch_id, member_id, kind, guarantor_id, amount, data, status, created_by, decided_by, decided_at)
  values (l.id, l.branch_id, l.member_id, case when g.id = l.member_id then 'own' else 'member' end, g.id, v, jsonb_build_object('docs', v_docs), v_status, auth.uid(), case when v_status = 'Accepted' then auth.uid() end, case when v_status = 'Accepted' then now() end) returning id into v_id;
  if v_status = 'Asked' then perform public.tell_member(g.user_id, 'loan', 'Can you guarantee a loan?', case when g.id = l.member_id then 'Your branch asks you to use your own savings and shares as a guarantee' else b.full_name || ' asks you to guarantee' end || ': ETB ' || to_char(v, 'FM999,999,999,990.00') || '. Open Guarantor on the home page to say yes or no.', v_id); end if;
  return v_status;
end $$;

-- Refuses an offer from the app, or takes a guarantee away. After the committee only a Super Admin can release one.
create or replace function public.end_guarantee(p_id uuid, p_note text) returns void language plpgsql security definer set search_path = public as $$
declare g public.loan_guarantees%rowtype; l public.loans%rowtype; v_note text := btrim(coalesce(p_note, '')); v_name text; v_offer boolean;
begin
  perform public.require_staff();
  select * into g from public.loan_guarantees where id = p_id;
  if not found or not public.may_enter_guarantee(g.branch_id) then raise exception 'This guarantee is not in your branch' using errcode = '42501'; end if;
  select * into l from public.loans where id = g.loan_id for update; select * into g from public.loan_guarantees where id = p_id for update;
  if g.status not in ('Asked', 'Offered', 'Accepted') then raise exception 'This guarantee has already ended' using errcode = '22023'; end if;
  if l.status <> 'Pending' and not public.is_super_admin() then raise exception 'The loan is approved. Only a Super Admin can release a guarantee now' using errcode = '42501'; end if;
  perform public.not_my_guarantee(array[g.member_id, g.guarantor_id]);
  if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
  v_offer := g.status = 'Offered';
  update public.loan_guarantees set status = case when v_offer then 'Refused' else 'Withdrawn' end, note = v_note, decided_by = auth.uid(), decided_at = now() where id = g.id;
  v_name := coalesce((select name from public.register_items where id = g.item_id), g.data->>'name', (select full_name from public.members where id = g.guarantor_id));
  perform public.tell_member((select user_id from public.members where id = g.member_id), 'loan', case when v_offer then 'Your guarantee is not accepted' else 'A guarantee was removed' end, v_name || '. ' || v_note, l.id);
  if g.kind = 'member' and g.status = 'Accepted' then perform public.tell_member((select user_id from public.members where id = g.guarantor_id), 'loan', 'Your guarantee has ended', 'You no longer guarantee a loan of ' || (select full_name from public.members where id = g.member_id) || '.', l.id); end if;
end $$;

-- The page Collateral Management: offers to check, the register with what is free, and the requests that wait.
create or replace function public.collateral_desk() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; v_super boolean := public.is_super_admin(); v_edit boolean;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' or not (v_super or public.has_permission('members.view_branch') or public.has_permission('loans.process_branch')) then raise exception 'Your access does not include loans' using errcode = '42501'; end if;
  v_edit := v_super or public.has_permission('loans.process_branch');
  return jsonb_build_object('edit', v_edit, 'kinds', public.guarantee_kinds(),
    'offers', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'at', g.created_at, 'data', g.data, 'loan', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'amount', l.principal, 'member_id', m.id, 'member', m.full_name || ' (' || m.member_number || ')', 'branch', b.name) order by g.created_at)
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members m on m.id = g.member_id left join public.branches b on b.id = g.branch_id where g.status = 'Offered' and l.status = 'Pending' and (v_super or g.branch_id = me.branch_id)), '[]'),
    'items', coalesce((select jsonb_agg(x.j order by x.on_top desc, x.at desc) from (select i.status = 'Active' as on_top, i.created_at as at, jsonb_build_object('id', i.id, 'code', i.code, 'name', i.name, 'status', i.status, 'data', i.data, 'branch', b.name, 'branch_id', i.branch_id,
        'member', (select full_name || ' (' || member_number || ')' from public.members where id = nullif(i.data->>'member_id', '')::uuid), 'cover', round(public.collateral_cover(i.data->>'category', (i.data->>'estimated')::numeric), 2),
        'loans', coalesce((select jsonb_agg(jsonb_build_object('number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', m.full_name, 'status', l.status, 'owed', public.loan_owed(l)) order by l.created_at) from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members m on m.id = l.member_id
          where g.item_id = i.id and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off')), '[]')) as j
      from public.register_items i left join public.branches b on b.id = i.branch_id where i.kind = 'collateral' and (v_super or i.branch_id = me.branch_id) order by i.status, i.created_at desc limit 500) x), '[]'),
    'loans', case when v_edit then coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', m.full_name, 'member_id', m.id, 'amount', l.principal, 'cover', least(l.principal, public.loan_cover(l.id))) order by l.created_at)
      from public.loans l join public.members m on m.id = l.member_id where l.status = 'Pending' and l.product_type <> 'Instant Credit' and (v_super or l.branch_id = me.branch_id)), '[]') else '[]'::jsonb end);
end $$;

/* ---------- with the loan ---------- */
create or replace function public.guarantees_follow_loan() returns trigger language plpgsql security definer set search_path = public as $$
declare g record; v_name text;
begin
  if tg_op = 'INSERT' then
    if new.collateral_id is not null then
      insert into public.loan_guarantees(loan_id, branch_id, member_id, kind, item_id, status, created_by, decided_by, decided_at) values (new.id, new.branch_id, new.member_id, 'collateral', new.collateral_id, 'Accepted', auth.uid(), auth.uid(), now()) on conflict do nothing;
    end if;
    return null;
  end if;
  select full_name into v_name from public.members where id = new.member_id;
  if old.status = 'Pending' and new.status in ('Approved', 'Rejected') then
    update public.loan_guarantees set status = 'Withdrawn', note = 'The loan was decided first', decided_at = now() where loan_id = new.id and status in ('Asked', 'Offered');
  end if;
  for g in select x.amount, m.user_id from public.loan_guarantees x join public.members m on m.id = x.guarantor_id where x.loan_id = new.id and x.kind = 'member' and x.status = 'Accepted' loop
    if new.status = 'Approved' and old.status = 'Pending' then
      perform public.tell_member(g.user_id, 'loan', 'Your guarantee has started', 'The loan of ' || v_name || ' is approved. You guarantee ETB ' || to_char(g.amount, 'FM999,999,999,990.00') || '. This part of your savings and shares stays with Vertex SACCO until the loan is repaid.', new.id);
    elsif new.status in ('Rejected', 'Closed') then
      perform public.tell_member(g.user_id, 'loan', 'Your guarantee has ended', case when new.status = 'Closed' then 'The loan of ' || v_name || ' is repaid.' else 'The loan of ' || v_name || ' was not approved.' end || ' You can use your savings freely again.', new.id);
    end if;
  end loop;
  return null;
end $$;
drop trigger if exists trg_guarantees_new on public.loans;
create trigger trg_guarantees_new after insert on public.loans for each row execute function public.guarantees_follow_loan();
drop trigger if exists trg_guarantees_status on public.loans;
create trigger trg_guarantees_status after update of status on public.loans for each row when (old.status is distinct from new.status) execute function public.guarantees_follow_loan();
-- Collateral that is linked to loans today.
insert into public.loan_guarantees(loan_id, branch_id, member_id, kind, item_id, status, created_at)
  select l.id, l.branch_id, l.member_id, 'collateral', l.collateral_id, 'Accepted', l.created_at from public.loans l where l.collateral_id is not null and not exists (select 1 from public.loan_guarantees g where g.loan_id = l.id and g.item_id = l.collateral_id);

-- What was missing on the day of the decision stays with the loan. With strict rules nothing may be missing.
create or replace function public.keep_policy_at_decision() returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.policy_notes := public.loan_policy_now(old);
  if new.status = 'Approved' and jsonb_array_length(new.policy_notes) > 0 and (select loan_policy_strict from public.org_settings where id) then
    raise exception 'The loan policy does not allow this loan. %', (select string_agg(x, '. ') from jsonb_array_elements_text(new.policy_notes) x) using errcode = '22023'; end if;
  return new;
end $$;

CREATE OR REPLACE FUNCTION public.customer_loan_request(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m public.members%rowtype; a public.accounts%rowtype; i public.register_items%rowtype; v_amount numeric; v_months integer; v_why text := btrim(coalesce(p->>'purpose', '')); c jsonb; v_id uuid;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if not found or m.kyc_status is distinct from 'verified' then raise exception 'You can ask for a loan after your branch verified your membership' using errcode = '42501'; end if;
  if m.app_opened_at is not null then raise exception 'Finish your ID check first. Then you can ask for a loan' using errcode = '42501'; end if;
  select * into a from public.accounts where member_id = m.id and status = 'Verified' and category <> 'Time Deposit' order by created_at limit 1;
  if not found then raise exception 'You need an open savings account to ask for a loan. Please contact your branch' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' or (p->>'amount')::numeric <= 0 then raise exception 'Enter the amount of the loan' using errcode = '22023'; end if;
  if coalesce(p->>'months', '') !~ '^[0-9]{1,3}$' or (p->>'months')::integer not between 1 and 360 then raise exception 'Enter the number of months' using errcode = '22023'; end if;
  v_amount := (p->>'amount')::numeric; v_months := (p->>'months')::integer;
  if length(v_why) not between 5 and 300 then raise exception 'Write what the loan is for' using errcode = '22023'; end if;
  select * into i from public.register_items where kind = 'loan_product' and status = 'Active' and name = btrim(p->>'product') and data->>'staff_only' is distinct from 'Yes' order by code limit 1;
  if not found then raise exception 'This loan product is not offered in the app' using errcode = '22023'; end if;
  if (select count(*) from public.loans where member_id = m.id and status = 'Pending') >= 3 then raise exception 'Three of your loan requests are still waiting for a decision' using errcode = '22023'; end if;
  c := public.loan_policy_check(m.id, i.name, v_amount, v_months, (i.data->>'rate')::numeric, null);
  if jsonb_array_length((c->'notes') - 'No guarantee is linked') > 0 and (select loan_policy_strict from public.org_settings where id) then
    raise exception 'This loan cannot be asked for in the app. %. Please visit your branch', (select string_agg(x, '. ') from jsonb_array_elements_text((c->'notes') - 'No guarantee is linked') x) using errcode = '22023';
  end if;
  -- requested_by stays empty: no member of staff entered it, so the whole committee can vote.
  insert into public.loans(member_id, account_id, branch_id, product_type, principal, interest_rate, term_months, outstanding_balance, status, purpose, policy_notes, requested_by, from_app)
  values (m.id, a.id, a.branch_id, c->>'product', v_amount, (c->>'rate')::numeric, v_months, v_amount, 'Pending', v_why, c->'notes', null, true) returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'Pending', 'rate', c->'rate', 'notes', c->'notes');
end; $function$;

CREATE OR REPLACE FUNCTION public.create_loan_application(p_account_id uuid, p_product_type text, p_principal numeric, p_term_months integer, p_interest_rate numeric DEFAULT 9.5, p_purpose text DEFAULT NULL::text, p_collateral uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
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
  if jsonb_array_length((v_check->'notes') - 'No guarantee is linked') > 0 and (select loan_policy_strict from public.org_settings where id) then
    raise exception 'The loan policy does not allow this loan. %', (select string_agg(x, '. ') from jsonb_array_elements_text((v_check->'notes') - 'No guarantee is linked') x) using errcode = '22023';
  end if;
  insert into public.loans(member_id, account_id, branch_id, product_type, principal, interest_rate, term_months, outstanding_balance, status, purpose, collateral_id, policy_notes)
  values (a.member_id, a.id, a.branch_id, v_check->>'product', p_principal, (v_check->>'rate')::numeric, p_term_months, p_principal, 'Pending',
    nullif(btrim(p_purpose), ''), p_collateral, v_check->'notes')
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'Pending', 'rate', v_check->'rate', 'notes', v_check->'notes');
end; $function$;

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
        'owner', coalesce(r.data->>'owner', g.data->>'owner'), 'value', case when g.kind = 'collateral' then coalesce((r.data->>'estimated')::numeric, (g.data->>'value')::numeric) else g.amount end, 'details', coalesce(r.data->'details', g.data->'details', '{}'), 'docs', coalesce(r.data->'docs', g.data->'docs', '[]'),
        'cover', public.guarantee_cover(g), 'note', g.note, 'by', w.full_name, 'by_member', w.role = 'customer', 'at', coalesce(g.decided_at, g.created_at)) order by g.status in ('Refused', 'Withdrawn'), g.created_at)
      from public.loan_guarantees g left join public.register_items r on r.id = g.item_id left join public.members x on x.id = g.guarantor_id left join public.profiles w on w.id = coalesce(g.decided_by, g.created_by) where g.loan_id = l.id), '[]'),
    'registered', case when v_edit then coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'code', g.code, 'name', g.name, 'owner', g.data->>'owner', 'value', (g.data->>'estimated')::numeric) order by g.created_at desc)
      from public.register_items g where g.kind = 'collateral' and g.status = 'Active' and g.branch_id = l.branch_id and not exists (select 1 from public.loan_guarantees o where o.loan_id = l.id and o.item_id = g.id and o.status = 'Accepted')), '[]') else '[]'::jsonb end);
end $function$;

CREATE OR REPLACE FUNCTION public.save_register_item(p_id uuid, p_kind text, p_data jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me record; r public.register_items%rowtype; v_keys text[]; v_need text[] := '{}'; v_extra jsonb := '{}'; k text; x text; v_branch uuid; v_id uuid;
  c_num constant text[] := array['rate', 'max_ltv', 'amount', 'estimated', 'max_members', 'opening', 'depreciation', 'rate_women', 'commission', 'max_loan'];
  c_long constant text[] := array['documents', 'used_for', 'details']; l jsonb; i integer;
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
    when 'collateral_category' then v_keys := '{max_ltv,max_loan,documents,details}';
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
  -- Details and pictures of collateral come from save_collateral and stay.
  if p_kind = 'collateral' and p_id is not null then v_extra := (r.data - v_keys) || v_extra; end if;
  r.status := coalesce(p_data->>'status', r.status, 'Active');
  if p_kind = 'collateral' and r.status = 'Inactive' and exists (select 1 from public.loan_guarantees g join public.loans o on o.id = g.loan_id where g.item_id = p_id and g.status = 'Accepted' and o.status in ('Pending', 'Approved', 'Active', 'Written off')) then
    raise exception 'This collateral covers an open loan, so it stays on' using errcode = '22023';
  end if;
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
end; $function$;

CREATE OR REPLACE FUNCTION public.member_doc_save(p_path text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare t public.member_doc_tickets%rowtype;
begin
  delete from public.member_doc_tickets where path = p_path and user_id = auth.uid() and doc_type <> 'guarantee' and created_at > now() - interval '15 minutes' returning * into t;
  if t.path is null then raise exception 'This took too long. Choose the picture again' using errcode = '22023'; end if;
  insert into public.kyc_documents(member_id, doc_type, storage_path, status) values (t.member_id, t.doc_type, t.path, 'pending');
end; $function$;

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

CREATE OR REPLACE FUNCTION public.enforce_money_safety()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a record; v_kyc text; v_hold numeric; v_free numeric;
  v_in boolean := new.tx_type in ('deposit', 'loan_disbursement', 'savings_interest', 'dividend', 'share_refund') or (new.tx_type = 'transfer' and new.balance_after > new.balance_before);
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

  -- Joined in the app and not checked yet: paying in, saving and buying shares work, money out and loans wait.
  if (new.tx_type in ('withdrawal', 'loan_disbursement') or (new.tx_type = 'transfer' and not v_in)) and exists (select 1 from public.members where id = new.member_id and app_opened_at is not null) then
    raise exception 'The ID check is not finished yet, so money cannot go out' using errcode = '42501';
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

  -- Savings and shares that guarantee a loan stay until it is repaid. Moving money between own accounts or into shares changes nothing.
  if not v_in and new.tx_type in ('withdrawal', 'transfer') then
    v_hold := public.guarantee_hold(new.member_id);
    if v_hold > 0 then
      v_free := public.member_funds(new.member_id) - v_hold * 100 / greatest(coalesce(public.member_guarantee_percent(), 100), 1) - (case when new.status = 'Pending' then new.amount else 0 end);
      if v_free < 0 then
        raise exception 'ETB % of the savings and shares guarantee a loan. Up to ETB % can be taken out now', to_char(v_hold, 'FM999,999,999,990.00'), to_char(greatest(0, floor(v_free + new.amount)), 'FM999,999,999,990') using errcode = '22023';
      end if;
    end if;
  end if;

  if not v_in and a.matures_on > public.business_today() then
    raise exception 'This time deposit is locked until %', to_char(a.matures_on, 'DD Mon YYYY') using errcode = '42501';
  end if;

  -- Members send money with send_to_member. For everything else, owning the account is not enough.
  if new.tx_type = 'transfer' and not v_in and auth.uid() is not null and not public.app_serves(new.member_id) and not public.is_super_admin()
     and not (public.has_permission('finance.transfer')
       and a.branch_id is not distinct from (select branch_id from public.current_active_profile())) then
    raise exception 'Transfers are made by authorized staff only' using errcode = '42501';
  end if;
  return new;
end; $function$;

CREATE OR REPLACE FUNCTION public.share_change_check(p_kind text, p_member uuid, p_count integer, p_to uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o public.org_settings%rowtype; v_has integer := public.shares_held(p_member); v_to integer; v_min integer := public.min_shares_for(p_member);
begin
  select * into o from public.org_settings where id;
  if not coalesce((o.share_rules->>p_kind)::boolean, false) then
    raise exception '%', case p_kind when 'transfer' then 'Share transfers are switched off' else 'Paying shares back is switched off' end using errcode = '42501';
  end if;
  if not exists (select 1 from public.members where id = p_member and kyc_status = 'verified') then raise exception 'The ID check of this member is not approved' using errcode = '22023'; end if;
  if p_count is null or p_count < 1 then raise exception 'Enter the number of shares' using errcode = '22023'; end if;
  if p_count > v_has then raise exception 'This member has % approved shares', v_has using errcode = '22023'; end if;
  if v_has - p_count between 1 and v_min - 1 then
    raise exception 'The member must keep at least % shares, or give up all %', v_min, v_has using errcode = '22023';
  end if;
  if exists (select 1 from public.shares where member_id = p_member and status = 'Pending') then raise exception 'A share purchase of this member is waiting for approval. Decide on it first' using errcode = '22023'; end if;
  if (o.share_rules->>'loan_block')::boolean and exists (select 1 from public.loans where member_id = p_member and status in ('Pending', 'Approved', 'Active', 'Written off')) then
    raise exception 'This member has an open loan, so the shares stay until it is repaid' using errcode = '22023';
  end if;
  if public.share_account(p_member) is null then raise exception 'This member has no active savings account' using errcode = '22023'; end if;
  if p_kind = 'transfer' and public.guarantee_hold(p_member) > 0 and public.member_funds(p_member) - (select coalesce(sum(s.take * s.unit_price), 0) from public.share_lots(p_member, p_count) s) < public.guarantee_hold(p_member) * 100 / greatest(coalesce(public.member_guarantee_percent(), 100), 1) then
    raise exception 'This member guarantees a loan, so these shares stay until it is repaid' using errcode = '22023';
  end if;
  if p_kind = 'transfer' then
    if p_to is null or p_to = p_member then raise exception 'Choose another member who receives the shares' using errcode = '22023'; end if;
    if not exists (select 1 from public.members where id = p_to and kyc_status = 'verified') then raise exception 'The ID check of the receiving member is not approved' using errcode = '22023'; end if;
    if public.share_account(p_to) is null then raise exception 'The receiving member has no active savings account' using errcode = '22023'; end if;
    v_to := public.shares_held(p_to) + p_count;
    v_min := public.min_shares_for(p_to);
    if v_to < v_min then raise exception 'The receiver needs at least % shares and would have %', v_min, v_to using errcode = '22023'; end if;
  end if;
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
    'guarantees', (select count(*) from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.status = 'Offered' and l.status = 'Pending' and public.may_enter_guarantee(g.branch_id)),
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


revoke all on function public.loan_owed(public.loans), public.member_guarantee_percent(), public.member_funds(uuid), public.guarantee_room(uuid, uuid), public.guarantee_hold(uuid), public.collateral_cover(text, numeric), public.guarantee_cover(public.loan_guarantees), public.loan_cover(uuid),
  public.take_guarantee_docs(jsonb, uuid, jsonb), public.guarantee_facts(jsonb, boolean), public.loan_for_guarantee(uuid), public.guarantee_amount(text, public.loans), public.may_enter_guarantee(uuid), public.not_my_guarantee(uuid[]), public.guarantees_follow_loan(), public.guarantee_kinds(),
  public.guarantee_doc_start(uuid, text), public.offer_guarantee(jsonb), public.answer_guarantee(uuid, boolean), public.withdraw_guarantee(uuid), public.my_guarantees(), public.set_loan_guarantee(uuid, uuid), public.save_collateral(jsonb), public.guarantor_lookup(text), public.add_guarantor(jsonb), public.end_guarantee(uuid, text), public.collateral_desk() from public, anon, authenticated;
grant execute on function public.guarantee_doc_start(uuid, text), public.offer_guarantee(jsonb), public.answer_guarantee(uuid, boolean), public.withdraw_guarantee(uuid), public.my_guarantees(), public.set_loan_guarantee(uuid, uuid), public.save_collateral(jsonb), public.guarantor_lookup(text), public.add_guarantor(jsonb), public.end_guarantee(uuid, text), public.collateral_desk() to authenticated;
