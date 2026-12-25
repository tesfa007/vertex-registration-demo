-- Institutions and mini-SACCOs as members, the workers of an institution, and a share minimum for each kind of member.

alter table public.members add column if not exists kind text not null default 'individual';
alter table public.members drop constraint if exists members_kind_check;
alter table public.members add constraint members_kind_check check (kind in ('individual', 'institution', 'mini_sacco'));
-- The institution or mini-SACCO a person works for or belongs to.
alter table public.members add column if not exists employer_id uuid references public.members(id) on delete restrict;
create index if not exists idx_members_employer on public.members(employer_id) where employer_id is not null;
-- TIN, sector, contact person and signatory of an institution. The licence number is in id_type and id_number.
alter table public.members add column if not exists institution jsonb;
alter table public.members drop constraint if exists members_institution_check;
alter table public.members add constraint members_institution_check
  check ((kind = 'individual') = (institution is null) and (institution is null or (jsonb_typeof(institution) = 'object' and length(institution::text) <= 5000)));
create unique index if not exists uq_members_tin on public.members((institution->>'tin')) where institution is not null and kyc_status <> 'rejected';

alter table public.kyc_documents drop constraint if exists kyc_documents_doc_type_check;
alter table public.kyc_documents add constraint kyc_documents_doc_type_check
  check (doc_type in ('photo', 'signature', 'national_id', 'kebele_id', 'passport', 'other_id', 'licence', 'tin_certificate', 'authority_letter', 'contact_id', 'bylaws'));

-- The smallest number of shares and the documents an institution must bring. The minimum for persons stays in min_shares.
alter table public.org_settings add column if not exists institution_rules jsonb not null
  default '{"institution": 20, "mini_sacco": 20, "docs": ["licence", "tin_certificate", "authority_letter", "contact_id"]}';

create or replace function public.min_shares_for(p_member uuid)
returns integer language sql stable security definer set search_path = public as $$
  select case m.kind when 'individual' then o.min_shares else (o.institution_rules->>m.kind)::integer end
  from public.members m cross join public.org_settings o where m.id = p_member and o.id;
$$;
revoke execute on function public.min_shares_for(uuid) from public, anon, authenticated;

create or replace function public.save_institution_rules(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare k text; v jsonb := '{}'; v_docs jsonb := coalesce(p->'docs', '[]');
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  foreach k in array array['institution', 'mini_sacco'] loop
    if coalesce(p->>k, '') !~ '^[0-9]{1,5}$' or (p->>k)::integer < 1 then raise exception 'The smallest number of shares is 1' using errcode = '22023'; end if;
    v := v || jsonb_build_object(k, (p->>k)::integer);
  end loop;
  if jsonb_typeof(v_docs) <> 'array' or not v_docs <@ '["licence", "tin_certificate", "authority_letter", "contact_id", "bylaws"]'::jsonb or not v_docs ? 'licence' then
    raise exception 'The licence is always needed. Check the list of documents' using errcode = '22023';
  end if;
  update public.org_settings set institution_rules = v || jsonb_build_object('docs', v_docs), updated_by = auth.uid(), updated_at = now() where id;
end; $$;

/* ---------- rules for the kind of member ---------- */
create or replace function public.check_member_kind()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and new.kind is distinct from old.kind then
    raise exception 'A person cannot be changed into an institution. Register the institution as a new member' using errcode = '22023';
  end if;
  if new.kind = 'individual' then
    if new.employer_id is not null and (tg_op = 'INSERT' or new.employer_id is distinct from old.employer_id)
       and not exists (select 1 from public.members where id = new.employer_id and kind <> 'individual' and kyc_status <> 'rejected') then
      raise exception 'Choose an institution that is registered here' using errcode = '22023';
    end if;
  else
    if new.employer_id is not null then raise exception 'An institution cannot be the worker of another institution' using errcode = '22023'; end if;
    if tg_op = 'INSERT' or new.institution is distinct from old.institution then
      if coalesce(new.institution->>'tin', '') !~ '^[0-9]{10}$' then raise exception 'The TIN has 10 digits' using errcode = '22023'; end if;
      if coalesce(btrim(new.institution->>'contact_name'), '') !~ '\S+ \S+' then raise exception 'Enter the full name of the contact person' using errcode = '22023'; end if;
      if coalesce(btrim(new.institution->>'contact_role'), '') = '' then raise exception 'Enter the position of the contact person' using errcode = '22023'; end if;
      if public.sms_phone(new.institution->>'contact_phone') is null then raise exception 'Enter a valid mobile number of the contact person' using errcode = '22023'; end if;
    end if;
  end if;
  return new;
end; $$;
revoke execute on function public.check_member_kind() from public, anon, authenticated;
drop trigger if exists trg_member_kind on public.members;
create trigger trg_member_kind before insert or update on public.members for each row execute function public.check_member_kind();

-- Registers an institution, or changes it when p_id is given. A change of a verified institution must be checked again, as for persons.
create or replace function public.save_institution(p_id uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me record; m public.members%rowtype; v jsonb := '{}'; v_app jsonb; k text; v_branch uuid; v_expiry date; v_super boolean := public.is_super_admin();
  v_phone text := regexp_replace(coalesce(p->>'phone', ''), '[\s()-]', '', 'g'); v_name text := regexp_replace(btrim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
begin
  select * into me from public.current_active_profile() where role <> 'customer';
  if not found then raise exception 'Your access does not include registration' using errcode = '42501'; end if;
  if p_id is not null then
    select * into m from public.members where id = p_id and kind <> 'individual' for update;
    if m.id is null or not (v_super or (m.branch_id = me.branch_id and public.has_permission('members.update_branch'))) then
      raise exception 'You are not allowed to change this institution' using errcode = '42501';
    end if;
  else
    if not (v_super or public.has_permission('members.create_branch')) then raise exception 'Your access does not include registration' using errcode = '42501'; end if;
    v_branch := case when v_super then nullif(p->>'branch_id', '')::uuid else me.branch_id end;
    if not exists (select 1 from public.branches where id = v_branch and is_active) then raise exception 'Choose a branch' using errcode = '22023'; end if;
    if coalesce(p->>'kind', '') not in ('institution', 'mini_sacco') then raise exception 'Choose the kind of institution' using errcode = '22023'; end if;
  end if;

  for k in select jsonb_object_keys(p) loop
    if length(p->>k) > 160 then raise exception 'One of the answers is too long' using errcode = '22023'; end if;
  end loop;
  if length(v_name) < 3 then raise exception 'Enter the name of the institution' using errcode = '22023'; end if;
  if v_phone !~ '^(0|\+?251)[1-9][0-9]{8}$' then raise exception 'Enter a valid phone number of the institution' using errcode = '22023'; end if;
  if coalesce(btrim(p->>'id_type'), '') = '' or length(btrim(coalesce(p->>'id_number', ''))) < 3 then raise exception 'Enter the licence or certificate and its number' using errcode = '22023'; end if;
  if coalesce(btrim(p->>'city'), '') = '' or coalesce(btrim(p->>'subcity'), '') = '' then raise exception 'Enter the city and sub-city' using errcode = '22023'; end if;
  if nullif(btrim(p->>'monthly'), '') is not null and p->>'monthly' !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then raise exception 'Check the monthly saving' using errcode = '22023'; end if;
  if nullif(btrim(p->>'workers'), '') is not null and p->>'workers' !~ '^[0-9]{1,7}$' then raise exception 'Check the number of workers' using errcode = '22023'; end if;
  begin v_expiry := nullif(p->>'licence_expiry', '')::date; exception when others then raise exception 'Check the date on which the licence ends' using errcode = '22023'; end;

  p := p || jsonb_build_object('tin', regexp_replace(coalesce(p->>'tin', ''), '[\s-]', '', 'g'));
  foreach k in array array['tin', 'sector', 'workers', 'email', 'licence_expiry', 'contact_name', 'contact_role', 'contact_phone', 'contact_id', 'signatory_name', 'signatory_role'] loop
    if nullif(btrim(p->>k), '') is not null then v := v || jsonb_build_object(k, regexp_replace(btrim(p->>k), '\s+', ' ', 'g')); end if;
  end loop;
  v_app := coalesce(m.application, '{}') - 'purchased' - 'monthly' || jsonb_strip_nulls(jsonb_build_object('purchased', nullif(btrim(p->>'purchased'), ''), 'monthly', nullif(btrim(p->>'monthly'), '')));

  begin
    -- The contact person takes the place of the nominee, which an institution does not have.
    if p_id is null then
      insert into public.members(kind, branch_id, channel, full_name, phone, city, subcity, woreda, occupation, id_type, id_number, institution, application, nominee_name, nominee_relationship, nominee_phone, kyc_status)
      values (p->>'kind', v_branch, 'manual', v_name, v_phone, btrim(p->>'city'), btrim(p->>'subcity'), nullif(btrim(p->>'woreda'), ''), v->>'sector', btrim(p->>'id_type'), btrim(p->>'id_number'), v, v_app,
        coalesce(v->>'contact_name', ''), 'Other', coalesce(v->>'contact_phone', ''), 'pending') returning * into m;
    else
      update public.members set full_name = v_name, phone = v_phone, city = btrim(p->>'city'), subcity = btrim(p->>'subcity'), woreda = nullif(btrim(p->>'woreda'), ''), occupation = v->>'sector',
        id_type = btrim(p->>'id_type'), id_number = btrim(p->>'id_number'), institution = v, application = v_app, nominee_name = coalesce(v->>'contact_name', ''), nominee_phone = coalesce(v->>'contact_phone', ''), updated_at = now()
      where id = p_id returning * into m;
    end if;
  exception when unique_violation then raise exception 'An institution with this TIN is already registered' using errcode = '22023';
  end;
  return jsonb_build_object('id', m.id, 'member_number', m.member_number, 'status', m.kyc_status);
end; $$;

-- Links a member to the institution they work for, or takes the link away.
create or replace function public.link_worker(p_institution uuid, p_number text, p_on boolean default true)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_branch uuid; v_now text;
begin
  select branch_id into v_branch from public.current_active_profile() where role <> 'customer';
  select * into m from public.members where upper(member_number) = upper(btrim(p_number)) for update;
  if m.id is null or not (public.is_super_admin() or (m.branch_id = v_branch and public.has_permission('members.update_branch'))) then
    raise exception 'No member of your branch has this number' using errcode = '42501';
  end if;
  if m.kind <> 'individual' then raise exception 'This number belongs to an institution, not to a person' using errcode = '22023'; end if;
  if p_on then
    if m.employer_id = p_institution then raise exception '% is already on the list', m.full_name using errcode = '22023'; end if;
    select full_name into v_now from public.members where id = m.employer_id;
    if found then raise exception '% is on the list of %. Remove that first', m.full_name, v_now using errcode = '22023'; end if;
    update public.members set employer_id = p_institution, updated_at = now() where id = m.id;
  else
    if m.employer_id is distinct from p_institution then raise exception '% is not on this list', m.full_name using errcode = '22023'; end if;
    update public.members set employer_id = null, updated_at = now() where id = m.id;
  end if;
  return jsonb_build_object('name', m.full_name);
end; $$;

-- Names only, so an officer of any branch can choose the employer of a new member.
create or replace function public.institution_names()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Your access does not include members' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', full_name, 'number', member_number, 'kind', kind) order by full_name), '[]') from public.members where kind <> 'individual' and kyc_status <> 'rejected');
end; $$;

create or replace function public.institution_list(p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; b uuid; v_money boolean := public.balances_visible();
begin
  select * into me from public.current_active_profile() where role <> 'customer';
  if not found or not (public.is_super_admin() or public.has_permission('members.view_branch')) then raise exception 'Your access does not include members' using errcode = '42501'; end if;
  b := case when public.is_super_admin() then p_branch else me.branch_id end;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'kind', m.kind, 'name', m.full_name, 'number', m.member_number, 'phone', m.phone, 'status', m.kyc_status, 'branch', br.name,
      'tin', m.institution->>'tin', 'sector', m.institution->>'sector', 'contact', m.institution->>'contact_name', 'contact_role', m.institution->>'contact_role', 'contact_phone', m.institution->>'contact_phone',
      'workers', (select count(*) from public.members w where w.employer_id = m.id and w.kyc_status <> 'rejected'), 'workers_total', m.institution->>'workers',
      'accounts', (select count(*) from public.accounts a where a.member_id = m.id and a.status <> 'Closed'),
      'savings', case when v_money then (select coalesce(sum(balance), 0) from public.accounts a where a.member_id = m.id and a.status <> 'Closed') end,
      'shares', public.shares_held(m.id), 'waiting', (select coalesce(sum(shares_count), 0) from public.shares s where s.member_id = m.id and s.status = 'Pending'), 'min', public.min_shares_for(m.id)) order by m.created_at desc), '[]')
    from public.members m join public.branches br on br.id = m.branch_id where m.kind <> 'individual' and (b is null or m.branch_id = b));
end; $$;

create or replace function public.institution_workers(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_branch uuid; v_all boolean := public.is_super_admin(); v_money boolean := public.balances_visible();
begin
  select branch_id into v_branch from public.current_active_profile() where role <> 'customer';
  if not (v_all or (public.has_permission('members.view_branch') and exists (select 1 from public.members where id = p_member and kind <> 'individual' and branch_id = v_branch))) then
    raise exception 'You are not allowed to see this institution' using errcode = '42501';
  end if;
  -- Workers who are members of another branch are shown without their name.
  return (select coalesce(jsonb_agg(jsonb_build_object('number', w.member_number, 'name', case when v_all or w.branch_id = v_branch then w.full_name end, 'job', case when v_all or w.branch_id = v_branch then w.occupation end,
      'branch', br.name, 'status', w.kyc_status, 'mine', v_all or w.branch_id = v_branch,
      'savings', case when v_money and (v_all or w.branch_id = v_branch) then (select coalesce(sum(balance), 0) from public.accounts a where a.member_id = w.id and a.status <> 'Closed') end,
      'shares', case when v_all or w.branch_id = v_branch then public.shares_held(w.id) end) order by w.full_name), '[]')
    from public.members w join public.branches br on br.id = w.branch_id where w.employer_id = p_member);
end; $$;

create or replace function public.member_missing(m public.members)
returns text[] language sql stable security definer set search_path = public as $$
  select case when m.kind = 'individual' then array_remove(array[
    case when coalesce(btrim(m.fan), '') = '' and coalesce(btrim(m.fin), '') = '' and coalesce(btrim(m.id_number), '') = '' then 'ID number' end,
    case when not exists (select 1 from public.kyc_documents where member_id = m.id and doc_type = 'photo' and status <> 'rejected') then 'photo' end,
    case when not exists (select 1 from public.kyc_documents where member_id = m.id and doc_type = 'signature' and status <> 'rejected') then 'signature' end,
    case when not exists (select 1 from public.kyc_documents where member_id = m.id and doc_type not in ('photo', 'signature') and status <> 'rejected') then 'ID scan' end
  ], null)
  else array_remove(array[
      case when coalesce(btrim(m.id_number), '') = '' then 'licence number' end,
      case when nullif(m.institution->>'licence_expiry', '')::date < public.business_today() then 'a licence that has not ended' end
    ] || array(select case d when 'licence' then 'licence or certificate' when 'tin_certificate' then 'TIN certificate' when 'authority_letter' then 'authority letter' when 'contact_id' then 'ID of the contact person' when 'bylaws' then 'bylaws' else 'signature' end
      from (select x, n from public.org_settings o, jsonb_array_elements_text(o.institution_rules->'docs') with ordinality t(x, n) where o.id union all select 'signature', 99) q(d, n)
      where not exists (select 1 from public.kyc_documents where member_id = m.id and doc_type = d and status <> 'rejected') order by n), null) end
$$;

revoke execute on function public.save_institution_rules(jsonb), public.save_institution(uuid, jsonb), public.link_worker(uuid, text, boolean), public.institution_names(), public.institution_list(uuid), public.institution_workers(uuid) from public, anon;
grant execute on function public.save_institution_rules(jsonb), public.save_institution(uuid, jsonb), public.link_worker(uuid, text, boolean), public.institution_names(), public.institution_list(uuid), public.institution_workers(uuid) to authenticated;

/* ---------- existing functions, extended ---------- */
create or replace function public.protect_member_columns()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_super boolean; v_changed boolean; v_fills_gap boolean; v_recheck boolean; v_missing text[]; v_other text;
begin
  -- Server-side work (migrations, SQL editor, service_role) has no signed-in user.
  if auth.uid() is null then return new; end if;
  v_super := public.is_super_admin();

  if tg_op = 'INSERT' then
    -- Empty when a customer applied without an officer.
    new.registered_by := case when new.user_id = auth.uid() then null else auth.uid() end;
    new.identity_changed_by := null; new.verified_by := null; new.verified_at := null;
    if new.kyc_status not in ('pending', 'kyc_waiting') then
      raise exception 'A new member starts as pending, and another officer verifies the KYC' using errcode = '42501';
    end if;
    if not v_super and new.user_id is not null and new.user_id <> auth.uid() then
      raise exception 'A member record cannot be linked to another person''s login' using errcode = '42501';
    end if;
    return new;
  end if;

  if new.registered_by is distinct from old.registered_by then
    raise exception 'The registering officer cannot be changed' using errcode = '42501';
  end if;
  if not v_super and new.member_number is distinct from old.member_number then
    raise exception 'Only a Super Admin can change the login or member number of a member' using errcode = '42501';
  end if;
  -- The two functions name the one member they are changing; a browser cannot set this value.
  if not v_super and new.user_id is distinct from old.user_id
     and coalesce(current_setting('vertex.member_link', true), '') <> old.id::text then
    raise exception 'Only a Super Admin can change the login or member number of a member' using errcode = '42501';
  end if;

  v_changed := (new.full_name, new.date_of_birth, new.phone, new.fan, new.fin, new.id_type, new.id_number, new.institution)
    is distinct from (old.full_name, old.date_of_birth, old.phone, old.fan, old.fin, old.id_type, old.id_number, old.institution);
  -- A checking officer may write down an ID number the registering officer left out.
  v_fills_gap := old.kyc_status <> 'verified' and old.registered_by is not null and old.registered_by <> auth.uid()
    and coalesce(btrim(old.fan), '') = '' and coalesce(btrim(old.fin), '') = '' and coalesce(btrim(old.id_number), '') = ''
    and (new.full_name, new.date_of_birth, new.phone, new.institution) is not distinct from (old.full_name, old.date_of_birth, old.phone, old.institution);
  -- Set by recheck_replaced_document for the one member it is changing.
  v_recheck := coalesce(current_setting('vertex.member_recheck', true), '') = old.id::text;

  new.identity_changed_by := case when v_recheck or (v_changed and not v_fills_gap) then auth.uid() else old.identity_changed_by end;

  if (v_changed or v_recheck) and old.kyc_status = 'verified' and new.kyc_status = 'verified' then
    -- Changed details of a verified member must be checked again.
    new.kyc_status := 'pending';
    new.verified_by := null; new.verified_at := null;
  elsif v_recheck then
    new.verified_by := null; new.verified_at := null;
  elsif new.kyc_status is distinct from old.kyc_status then
    if not v_super then
      if not public.has_permission('kyc.verify_branch') then
        raise exception 'You do not have permission to change KYC status' using errcode = '42501';
      end if;
      if old.registered_by = auth.uid() or old.user_id = auth.uid() then
        raise exception 'You registered this member, so another officer must verify the KYC' using errcode = '42501';
      end if;
    end if;
    if new.kyc_status = 'verified' then
      if public.verify_blocked(new) is not null then raise exception '%', public.verify_blocked(new) using errcode = '42501'; end if;
      v_missing := public.member_missing(new);
      if cardinality(v_missing) > 0 then
        raise exception 'Not complete yet. Missing: %', array_to_string(v_missing, ', ') using errcode = '22023';
      end if;
      -- Two officers verifying the same person at the same moment wait for each other.
      perform pg_advisory_xact_lock(hashtextextended('fayda:' || x, 0)) from unnest(array[public.digits(new.fan), public.digits(new.fin)]) x where x is not null order by x;
      select coalesce(member_number, 'without number') into v_other from public.members o
        where o.id <> new.id and o.kyc_status = 'verified'
          and (public.digits(o.fan) = public.digits(new.fan) or public.digits(o.fin) = public.digits(new.fin)) limit 1;
      if found then raise exception 'Member % already has this Fayda number', v_other using errcode = '22023'; end if;
      new.identity_changed_by := null;
    end if;
    -- The server records who decided and when; values sent by the browser are ignored.
    new.verified_by := auth.uid();
    new.verified_at := now();
  else
    new.verified_by := old.verified_by;
    new.verified_at := old.verified_at;
  end if;
  return new;
end; $$;
revoke execute on function public.protect_member_columns() from public, anon, authenticated;

create or replace function public.member_check(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; v_branch uuid; v_all boolean := public.is_super_admin();
begin
  select branch_id into v_branch from public.current_active_profile() where role <> 'customer';
  select * into m from public.members where id = p_member;
  if m.id is null or not (v_all or (m.branch_id = v_branch
      and (public.has_permission('kyc.verify_branch') or public.has_permission('members.create_branch') or public.has_permission('members.update_branch')))) then
    raise exception 'You are not allowed to check this member' using errcode = '42501';
  end if;
  return jsonb_build_object('id', m.id, 'kind', m.kind, 'institution', m.institution, 'city', m.city, 'subcity', m.subcity, 'woreda', m.woreda, 'branch_id', m.branch_id, 'application', case when m.kind <> 'individual' then m.application end,
    'needs', case when m.kind <> 'individual' then (select institution_rules->'docs' from public.org_settings where id) end, 'name', m.full_name, 'number', m.member_number, 'phone', m.phone, 'born', m.date_of_birth, 'status', m.kyc_status,
    'id_type', m.id_type, 'id_number', m.id_number, 'fan', m.fan, 'fin', m.fin,
    'registered_by', (select full_name from public.profiles where id = m.registered_by), 'changed_by', (select full_name from public.profiles where id = m.identity_changed_by),
    'missing', to_jsonb(public.member_missing(m)), 'blocked', public.verify_blocked(m),
    'can_verify', v_all or public.has_permission('kyc.verify_branch'), 'can_edit', v_all or public.has_permission('members.update_branch'),
    'docs', (select coalesce(jsonb_object_agg(k, path), '{}'::jsonb) from (
      select distinct on (kind) kind as k, storage_path as path from (
        select case when m.kind <> 'individual' or doc_type in ('photo', 'signature') then doc_type else 'scan' end as kind, storage_path, created_at
        from public.kyc_documents where member_id = m.id and status <> 'rejected') d order by kind, created_at desc) x),
    -- People of other branches are shown without their name.
    'matches', (select coalesce(jsonb_agg(jsonb_build_object('number', o.member_number, 'name', case when v_all or o.branch_id = v_branch then o.full_name end,
        'branch', b.name, 'status', o.kyc_status, 'same', o.same)), '[]'::jsonb)
      from (select x.*, array_remove(array[
          case when public.digits(x.fan) = public.digits(m.fan) or public.digits(x.fin) = public.digits(m.fin) then 'Fayda number' end,
          case when x.id_type is not distinct from m.id_type and nullif(upper(btrim(x.id_number)), '') = upper(btrim(m.id_number)) then 'ID number' end,
          case when right(public.digits(x.phone), 9) = right(public.digits(m.phone), 9) then 'phone' end,
          case when lower(regexp_replace(btrim(x.full_name), '\s+', ' ', 'g')) = lower(regexp_replace(btrim(m.full_name), '\s+', ' ', 'g'))
            and x.date_of_birth = m.date_of_birth then 'name and birth date' end,
          case when m.kind <> 'individual' and x.kind <> 'individual' and lower(regexp_replace(btrim(x.full_name), '\s+', ' ', 'g')) = lower(regexp_replace(btrim(m.full_name), '\s+', ' ', 'g')) then 'name' end], null) as same
        from public.members x where x.id <> m.id and x.kyc_status <> 'rejected') o
      join public.branches b on b.id = o.branch_id where cardinality(o.same) > 0 limit 10));
end; $$;

create or replace function public.create_member_account(
  p_member_id uuid, p_category text, p_account_type text default 'Personal')
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare m record; v_branch uuid; v_no text; v_id uuid;
begin
  if not exists (select 1 from public.current_active_profile()) then
    raise exception 'Inactive or unauthorized user' using errcode = '42501';
  end if;
  select id, branch_id, kyc_status, kind into m from public.members where id = p_member_id;
  if not found then raise exception 'Member not found'; end if;
  if not public.is_super_admin() then
    select branch_id into v_branch from public.current_active_profile();
    if not (public.has_permission('members.create_branch') or public.has_permission('members.create_all'))
       or v_branch is distinct from m.branch_id then
      raise exception 'Not allowed to open accounts for this member' using errcode = '42501';
    end if;
  end if;
  if m.kyc_status <> 'verified' then
    raise exception 'Member KYC must be verified before opening an account' using errcode = '22023';
  end if;
  if p_category not in ('Compulsory Saving','Voluntary Saving','Regular Saving','Kids Saving','Time Deposit') then
    raise exception 'Invalid account category' using errcode = '22023';
  end if;
  if coalesce(p_account_type,'Personal') not in ('Personal','Group','Company') then
    raise exception 'Invalid account type' using errcode = '22023';
  end if;
  if m.kind <> 'individual' then
    if p_category = 'Kids Saving' then raise exception 'Kids Saving is for persons. Choose another account for an institution' using errcode = '22023'; end if;
    p_account_type := 'Company';
  elsif p_account_type = 'Company' then
    raise exception 'A company account belongs to an institution. Register the institution first' using errcode = '22023';
  end if;
  v_no := nextval('public.account_number_seq')::text;
  insert into public.accounts(member_id, branch_id, account_number, category, account_type, status)
  values (m.id, m.branch_id, v_no, p_category, coalesce(p_account_type,'Personal'), 'Pending')
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'account_number', v_no, 'status', 'Pending');
end;
$$;

create or replace function public.register_shares(
  p_account_id uuid, p_category text, p_shares_count integer)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare a public.accounts%rowtype; v_branch uuid; v_id uuid; v_price numeric; v_min integer; v_has integer;
begin
  if not exists (select 1 from public.current_active_profile()) then
    raise exception 'Inactive or unauthorized user' using errcode = '42501';
  end if;
  if p_shares_count is null or p_shares_count < 1 or p_shares_count > 100000 then
    raise exception 'Invalid number of shares' using errcode = '22023';
  end if;
  if p_category not in ('MEMBERS SHARE','REGULAR SHARE','MEMBERSHIP SHARE_NEW') then
    raise exception 'Invalid share category' using errcode = '22023';
  end if;
  select * into a from public.accounts where id = p_account_id;
  if not found then raise exception 'Account not found'; end if;
  if a.status <> 'Verified' then
    raise exception 'Account must be Verified (active) to buy shares' using errcode = '22023';
  end if;
  if not public.is_super_admin() then
    select branch_id into v_branch from public.current_active_profile();
    if not (public.has_permission('members.create_branch') or public.has_permission('members.create_all'))
       or v_branch is distinct from a.branch_id then
      raise exception 'Not allowed to register shares for this account' using errcode = '42501';
    end if;
  end if;
  select share_price into v_price from public.org_settings where id;
  v_min := public.min_shares_for(a.member_id);
  select coalesce(sum(shares_count), 0) into v_has from public.shares where member_id = a.member_id and status <> 'Rejected';
  if v_has + p_shares_count < v_min then
    raise exception 'This member needs at least % shares and would have %', v_min, v_has + p_shares_count using errcode = '22023';
  end if;
  insert into public.shares(member_id, account_id, branch_id, category, shares_count, unit_price, status, registered_by)
  values (a.member_id, a.id, a.branch_id, p_category, p_shares_count, v_price, 'Pending', auth.uid())
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'Pending', 'total_amount', p_shares_count * v_price);
end;
$$;

create or replace function public.share_change_check(p_kind text, p_member uuid, p_count integer, p_to uuid)
returns void language plpgsql stable security definer set search_path = public as $$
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
  if (o.share_rules->>'loan_block')::boolean and exists (select 1 from public.loans where member_id = p_member and status in ('Pending', 'Approved', 'Active')) then
    raise exception 'This member has an open loan, so the shares stay until it is repaid' using errcode = '22023';
  end if;
  if public.share_account(p_member) is null then raise exception 'This member has no active savings account' using errcode = '22023'; end if;
  if p_kind = 'transfer' then
    if p_to is null or p_to = p_member then raise exception 'Choose another member who receives the shares' using errcode = '22023'; end if;
    if not exists (select 1 from public.members where id = p_to and kyc_status = 'verified') then raise exception 'The ID check of the receiving member is not approved' using errcode = '22023'; end if;
    if public.share_account(p_to) is null then raise exception 'The receiving member has no active savings account' using errcode = '22023'; end if;
    v_to := public.shares_held(p_to) + p_count;
    v_min := public.min_shares_for(p_to);
    if v_to < v_min then raise exception 'The receiver needs at least % shares and would have %', v_min, v_to using errcode = '22023'; end if;
  end if;
end; $$;

create or replace function public.loan_policy_check(p_member uuid, p_product text, p_amount numeric, p_term integer, p_rate numeric, p_collateral uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare i public.register_items%rowtype; c record; l jsonb; v_rate numeric; v_gender text; v_months integer; v_savings numeric; v_shares numeric;
  v_max numeric; v_term integer; n text[]; v_best text[]; v_notes text[] := '{}'; v_name text := btrim(p_product);
begin
  select * into i from public.register_items where kind = 'loan_product' and status = 'Active' and name = v_name order by code limit 1;
  if not found then raise exception 'This loan product is not offered' using errcode = '22023'; end if;
  -- The lower rate is for women; an institution pays the normal one.
  select case when kind = 'individual' then gender else 'Institution' end into v_gender from public.members where id = p_member;

  v_rate := (i.data->>'rate')::numeric;
  if i.data->>'agreed' = 'Yes' then
    if p_rate is null or p_rate < v_rate or p_rate > 100 then raise exception 'Enter the agreed interest, % percent or more', v_rate using errcode = '22023'; end if;
    v_rate := round(p_rate, 2);
  elsif i.data ? 'rate_women' then
    v_rate := case v_gender when 'Female' then (i.data->>'rate_women')::numeric when 'Male' then v_rate when 'Institution' then v_rate else greatest(v_rate, (i.data->>'rate_women')::numeric) end;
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

create or replace function public.loan_catalogue()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_gender text;
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'Sign in first' using errcode = '42501'; end if;
  select case when kind = 'individual' then gender else 'Institution' end into v_gender from public.members where user_id = auth.uid() limit 1;
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'code', i.code, 'name', i.name, 'category', i.data->>'category', 'used_for', i.data->>'used_for',
      'rate', r.men, 'rate_women', r.women, 'agreed', coalesce(i.data->>'agreed' = 'Yes', false), 'commission', (i.data->>'commission')::numeric,
      -- The rate for this member, as in loan_policy_check: the higher one when the gender is not recorded.
      'my_rate', case v_gender when 'Female' then r.women when 'Male' then r.men when 'Institution' then r.men else greatest(r.men, r.women) end,
      'gender', v_gender, 'levels', i.data->'levels') order by i.code), '[]')
    from public.register_items i
    cross join lateral (select (i.data->>'rate')::numeric men, coalesce((i.data->>'rate_women')::numeric, (i.data->>'rate')::numeric) women) r
    where i.kind = 'loan_product' and i.status = 'Active' and i.data->>'staff_only' is distinct from 'Yes'
      and r.men is not null and jsonb_typeof(i.data->'levels') = 'array' and i.data->'levels' <> '[]');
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
      'nominee', m.nominee_name, 'nominee_relationship', case when m.kind = 'individual' then m.nominee_relationship else m.institution->>'contact_role' end, 'kind', m.kind, 'branch', (select name from public.branches where id = m.branch_id)),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category, 'balance', a.balance, 'reserved', a.reserved_fund,
        'rate', a.interest_rate, 'matures', a.matures_on, 'status', a.status) order by a.created_at) from public.accounts a where a.member_id = m.id), '[]'::jsonb),
    'saving', (select jsonb_build_object('monthly', s.monthly, 'behind', s.behind, 'months', s.months_behind) from public.saving_status(null, m.id) s where s.monthly > 0 or s.behind > 0),
    'shares', coalesce((select jsonb_agg(jsonb_build_object('count', s.shares_count, 'total', s.total_amount, 'status', s.status, 'at', s.created_at) order by s.created_at) from public.shares s where s.member_id = m.id), '[]'::jsonb),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'principal', l.principal, 'rate', l.interest_rate,
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'overdue', public.loan_late(l)->'overdue', 'status', l.status, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
end; $$;

create or replace function public.assistant_facts()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; o public.org_settings%rowtype;
begin
  select * into me from public.current_active_profile();
  if not found then raise exception 'Sign in first' using errcode = '42501'; end if;
  select * into o from public.org_settings where id;
  return jsonb_build_object('role', me.role, 'name', o.name, 'phones', o.phones, 'email', o.email, 'share_price', o.share_price, 'min_shares', o.min_shares, 'min_shares_institution', (o.institution_rules->>'institution')::integer, 'min_shares_mini_sacco', (o.institution_rules->>'mini_sacco')::integer, 'savings_rates', o.savings_rates,
    'monthly_minimum', (select amount from public.saving_plans where member_id is null and starts_on <= public.business_today() order by starts_on desc limit 1),
    'share_rules', o.share_rules, 'time_deposit_months', o.time_deposit_months,
    'loans', coalesce((select jsonb_agg(jsonb_build_object('name', i.name, 'used_for', i.data->>'used_for', 'rate', i.data->>'rate', 'rate_women', i.data->>'rate_women') order by i.code)
      from public.register_items i where i.kind = 'loan_product' and i.status = 'Active' and i.data ? 'rate' and (me.role <> 'customer' or i.data->>'staff_only' is distinct from 'Yes')), '[]'));
end; $$;

create or replace function public.member_performance(p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); d date := public.business_today(); m0 timestamptz := date_trunc('month', d)::timestamp at time zone 'Africa/Addis_Ababa';
begin
  if not public.balances_visible() then raise exception 'Balances are hidden for your access' using errcode = '42501'; end if;
  return (
    with who as (select m.id, m.kind, m.full_name, m.member_number, m.phone, br.name as branch from public.members m join public.branches br on br.id = m.branch_id
        where (b is null or m.branch_id = b) and exists (select 1 from public.accounts a where a.member_id = m.id and a.status not in ('New', 'Pending', 'Closed'))),
      sav as (select a.member_id, sum(a.balance) as balance from public.accounts a join who on who.id = a.member_id where a.status <> 'Closed' group by 1),
      shr as (select s.member_id, sum(s.shares_count) as n, sum(s.total_amount) as amount from public.shares s join who on who.id = s.member_id where s.status = 'Verified' group by 1),
      lo as (select l.member_id, sum(l.outstanding_balance) as owed, sum((k.late->>'overdue')::numeric) as overdue, max((k.late->>'days')::integer) as days
        from public.loans l join who on who.id = l.member_id cross join lateral (select public.loan_late(l) as late) k where l.status = 'Active' group by 1),
      dep as (select t.member_id, sum(t.amount) filter (where t.created_at >= m0) as month, sum(t.amount) as year, max(t.created_at) as last
        from public.counted_transactions t join who on who.id = t.member_id where t.tx_type = 'deposit' and t.status = 'Completed' and t.created_at >= m0 - interval '11 months' group by 1),
      st as (select * from public.saving_status(b, null)),
      r as materialized (select who.*, coalesce(sav.balance, 0) as savings, coalesce(shr.n, 0) as shares, coalesce(shr.amount, 0) as share_amount, coalesce(lo.owed, 0) as owed, coalesce(lo.overdue, 0) as overdue,
          coalesce(lo.days, 0) as late_days, coalesce(dep.month, 0) as month, coalesce(dep.year, 0) as year, dep.last, coalesce(st.monthly, 0) as monthly, coalesce(st.behind, 0) as behind,
          case when coalesce(lo.overdue, 0) > 0 then 'loan' when coalesce(st.behind, 0) > 0 then 'saving' when coalesce(sav.balance, 0) = 0 then 'empty' else 'good' end as state
        from who left join sav on sav.member_id = who.id left join shr on shr.member_id = who.id left join lo on lo.member_id = who.id left join dep on dep.member_id = who.id left join st on st.member_id = who.id)
    select jsonb_build_object('today', d, 'cut', count(*) > 1000,
      'totals', jsonb_build_object('members', count(*), 'savings', coalesce(sum(r.savings), 0), 'average', coalesce(round(avg(r.savings), 2), 0), 'saved_members', count(*) filter (where r.month > 0), 'saved_month', coalesce(sum(r.month), 0),
        'planned', count(*) filter (where r.monthly > 0 or r.behind > 0), 'on_time', count(*) filter (where (r.monthly > 0 or r.behind > 0) and r.behind = 0), 'behind', coalesce(sum(r.behind), 0),
        'shares', coalesce(sum(r.shares), 0), 'share_amount', coalesce(sum(r.share_amount), 0), 'owed', coalesce(sum(r.owed), 0), 'borrowers', count(*) filter (where r.owed > 0), 'overdue', coalesce(sum(r.overdue), 0), 'late', count(*) filter (where r.overdue > 0)),
      'rows', coalesce((select jsonb_agg(to_jsonb(q) order by q.savings desc, q.full_name) from (select * from r order by r.savings desc, r.full_name limit 1000) q), '[]'),
      -- The balance at the end of a month is the balance of today without everything that was posted after it.
      'months', (select jsonb_agg(jsonb_build_object('at', g::date, 'savings', (select coalesce(sum(a.balance), 0) from public.accounts a where b is null or a.branch_id = b)
            - coalesce((select sum(t.balance_after - t.balance_before) from public.transactions t join public.accounts a on a.id = t.account_id
              where t.status = 'Completed' and (b is null or a.branch_id = b) and t.created_at >= (g + interval '1 month')::timestamp at time zone 'Africa/Addis_Ababa'), 0)) order by g)
        from generate_series(date_trunc('month', d)::timestamp - interval '11 months', date_trunc('month', d)::timestamp, interval '1 month') g))
    from r);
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

