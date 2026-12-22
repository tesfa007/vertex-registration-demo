-- Branch management: full branch details, create/edit/switch off, and import of many branches.
-- manager_id has no foreign key on purpose: a second link between branches and profiles would make
-- the "profiles -> branches" lookup used at sign-in ambiguous for the API and break login.
-- Idempotent: safe to re-run.
alter table public.branches
  add column if not exists office_type text not null default 'Branch',
  add column if not exists branch_type text,
  add column if not exists parent_id uuid references public.branches(id) on delete restrict,
  add column if not exists manager_id uuid,
  add column if not exists region text,
  add column if not exists address text,
  add column if not exists house_no text,
  add column if not exists pobox text,
  add column if not exists postal_code text,
  add column if not exists phones text[] not null default '{}',
  add column if not exists mobile text,
  add column if not exists email text,
  add column if not exists operation_start date,
  add column if not exists established_on date,
  add column if not exists latitude numeric(9,6),
  add column if not exists longitude numeric(9,6),
  add column if not exists altitude numeric(7,1),
  add column if not exists hours_weekdays text,
  add column if not exists hours_saturday text,
  add column if not exists hours_sunday text,
  add column if not exists services text[] not null default '{}',
  add column if not exists has_atm boolean not null default false,
  add column if not exists has_parking boolean not null default false,
  add column if not exists wheelchair boolean not null default false;

grant select on public.branches to authenticated;

create or replace function public.save_branch(p_id uuid, p_data jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := p_id; v_name text := btrim(coalesce(p_data->>'name', '')); v_code text := upper(btrim(coalesce(p_data->>'code', '')));
  v_parent uuid := nullif(p_data->>'parent_id', '')::uuid; v_manager uuid := nullif(p_data->>'manager_id', '')::uuid;
  v_phones text[]; v_services text[]; v_email text := nullif(lower(btrim(coalesce(p_data->>'email', ''))), '');
  v_mobile text := nullif(btrim(coalesce(p_data->>'mobile', '')), ''); x text;
  v_lat numeric := nullif(p_data->>'latitude', '')::numeric; v_lng numeric := nullif(p_data->>'longitude', '')::numeric;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can manage branches' using errcode = '42501'; end if;
  if v_name = '' or v_code = '' or btrim(coalesce(p_data->>'region', '')) = '' or btrim(coalesce(p_data->>'city', '')) = '' then
    raise exception 'Name, code, region and city are required' using errcode = '22023';
  end if;
  if v_code !~ '^[A-Z0-9_-]{1,20}$' then
    raise exception 'Branch code can have only letters, numbers, dashes and underscores (up to 20)' using errcode = '22023';
  end if;
  if exists (select 1 from public.branches where upper(code) = v_code and id is distinct from p_id) then
    raise exception 'Branch code % is already used', v_code using errcode = '22023';
  end if;
  if coalesce(p_data->>'office_type', '') not in ('Head Office', 'Branch', 'Sub-branch') then
    raise exception 'Office type must be Head Office, Branch or Sub-branch' using errcode = '22023';
  end if;
  if coalesce(p_data->>'branch_type', '') not in ('', 'Urban', 'Rural', 'Mobile') then
    raise exception 'Branch type must be Urban, Rural or Mobile' using errcode = '22023';
  end if;
  if jsonb_typeof(p_data->'phones') = 'array' then
    select array_agg(btrim(p)) into v_phones from jsonb_array_elements_text(p_data->'phones') p where btrim(p) <> '';
  end if;
  if jsonb_typeof(p_data->'services') = 'array' then
    select array_agg(distinct s) into v_services from jsonb_array_elements_text(p_data->'services') s;
  end if;
  foreach x in array coalesce(v_phones, '{}') || coalesce(array[v_mobile], '{}') loop
    if x is not null and x !~ '^(\+251|0)[1-9][0-9]{8}$' then
      raise exception 'Phone % is not valid. Use 0911223344 or +251911223344', x using errcode = '22023';
    end if;
  end loop;
  foreach x in array coalesce(v_services, '{}') loop
    if x not in ('Deposit', 'Withdrawal', 'Loan Application', 'Account Opening', 'Foreign Exchange', 'Bill Payment', 'Money Transfer', 'Card Services') then
      raise exception 'Unknown service: %', x using errcode = '22023';
    end if;
  end loop;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Email is not valid' using errcode = '22023'; end if;
  if (v_lat is null) <> (v_lng is null) or v_lat not between -90 and 90 or v_lng not between -180 and 180 then
    raise exception 'Give both latitude (-90 to 90) and longitude (-180 to 180), or neither' using errcode = '22023';
  end if;
  if v_manager is not null and not exists (select 1 from public.profiles
      where id = v_manager and role <> 'customer' and account_status = 'active') then
    raise exception 'The manager must be an active staff member' using errcode = '22023';
  end if;
  if v_parent is not null then
    if not exists (select 1 from public.branches where id = v_parent) then raise exception 'Parent branch not found' using errcode = '22023'; end if;
    if p_id is not null and exists (
      with recursive up(id, parent_id) as (
        select id, parent_id from public.branches where id = v_parent
        union select b.id, b.parent_id from public.branches b join up on b.id = up.parent_id
      ) select 1 from up where id = p_id) then
      raise exception 'A branch cannot be placed under itself or one of its own sub-branches' using errcode = '22023';
    end if;
  end if;

  if p_id is null then v_id := gen_random_uuid(); insert into public.branches(id, code, name, city, office_type, branch_type, parent_id, manager_id, region,
      address, house_no, pobox, postal_code, phones, mobile, email, operation_start, established_on, latitude, longitude, altitude,
      hours_weekdays, hours_saturday, hours_sunday, services, has_atm, has_parking, wheelchair)
    values (v_id, v_code, v_name, btrim(p_data->>'city'), p_data->>'office_type', nullif(p_data->>'branch_type', ''), v_parent, v_manager, btrim(p_data->>'region'),
      nullif(btrim(p_data->>'address'), ''), nullif(btrim(p_data->>'house_no'), ''), nullif(btrim(p_data->>'pobox'), ''), nullif(btrim(p_data->>'postal_code'), ''),
      coalesce(v_phones, '{}'), v_mobile, v_email, nullif(p_data->>'operation_start', '')::date, nullif(p_data->>'established_on', '')::date,
      v_lat, v_lng, nullif(p_data->>'altitude', '')::numeric,
      nullif(btrim(p_data->>'hours_weekdays'), ''), nullif(btrim(p_data->>'hours_saturday'), ''), nullif(btrim(p_data->>'hours_sunday'), ''),
      coalesce(v_services, '{}'), coalesce((p_data->>'has_atm')::boolean, false), coalesce((p_data->>'has_parking')::boolean, false), coalesce((p_data->>'wheelchair')::boolean, false));
  else
    update public.branches set code = v_code, name = v_name, city = btrim(p_data->>'city'), office_type = p_data->>'office_type',
      branch_type = nullif(p_data->>'branch_type', ''), parent_id = v_parent, manager_id = v_manager, region = btrim(p_data->>'region'),
      address = nullif(btrim(p_data->>'address'), ''), house_no = nullif(btrim(p_data->>'house_no'), ''), pobox = nullif(btrim(p_data->>'pobox'), ''),
      postal_code = nullif(btrim(p_data->>'postal_code'), ''), phones = coalesce(v_phones, '{}'), mobile = v_mobile, email = v_email,
      operation_start = nullif(p_data->>'operation_start', '')::date, established_on = nullif(p_data->>'established_on', '')::date,
      latitude = v_lat, longitude = v_lng, altitude = nullif(p_data->>'altitude', '')::numeric,
      hours_weekdays = nullif(btrim(p_data->>'hours_weekdays'), ''), hours_saturday = nullif(btrim(p_data->>'hours_saturday'), ''),
      hours_sunday = nullif(btrim(p_data->>'hours_sunday'), ''), services = coalesce(v_services, '{}'),
      has_atm = coalesce((p_data->>'has_atm')::boolean, false), has_parking = coalesce((p_data->>'has_parking')::boolean, false),
      wheelchair = coalesce((p_data->>'wheelchair')::boolean, false)
    where id = p_id;
    if not found then raise exception 'Branch not found'; end if;
  end if;
  return v_id;
end; $$;

create or replace function public.set_branch_status(p_id uuid, p_active boolean)
returns void language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can manage branches' using errcode = '42501'; end if;
  perform 1 from public.branches where id = p_id for update;
  if not found then raise exception 'Branch not found'; end if;
  if not p_active then
    select count(*) into n from public.profiles where branch_id = p_id and role not in ('customer', 'super_admin') and account_status = 'active';
    if n > 0 then raise exception 'Move or lock the % active staff of this branch first', n using errcode = '22023'; end if;
    select count(*) into n from public.branches where parent_id = p_id and is_active;
    if n > 0 then raise exception 'This branch still has % active branches under it', n using errcode = '22023'; end if;
    if not exists (select 1 from public.branches where is_active and id <> p_id) then
      raise exception 'At least one branch must stay active' using errcode = '22023';
    end if;
  end if;
  update public.branches set is_active = p_active where id = p_id;
end; $$;

-- All rows are saved or none. Parents are given by code and may appear anywhere in the same file.
create or replace function public.import_branches(p_rows jsonb)
returns integer language plpgsql security definer set search_path = public as $$
declare r jsonb; i integer := 0; v_id uuid; v_parent uuid; v_ids uuid[] := '{}';
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can manage branches' using errcode = '42501'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) not between 1 and 500 then
    raise exception 'Import between 1 and 500 branches at a time' using errcode = '22023';
  end if;
  for r in select value from jsonb_array_elements(p_rows) loop
    i := i + 1;
    begin
      v_ids := v_ids || public.save_branch(null, r - 'parent_id' - 'manager_id');
    exception when others then
      raise exception 'Row %: %', coalesce(r->>'row', i::text), sqlerrm using errcode = '22023';
    end;
  end loop;
  i := 0;
  for r in select value from jsonb_array_elements(p_rows) loop
    i := i + 1;
    continue when coalesce(btrim(r->>'parent_code'), '') = '';
    select id into v_parent from public.branches where upper(code) = upper(btrim(r->>'parent_code'));
    if v_parent is null then
      raise exception 'Row %: parent code % does not exist', coalesce(r->>'row', i::text), r->>'parent_code' using errcode = '22023';
    end if;
    update public.branches set parent_id = v_parent where id = v_ids[i];
    if exists (with recursive up(id, parent_id) as (
        select id, parent_id from public.branches where id = v_parent
        union select b.id, b.parent_id from public.branches b join up on b.id = up.parent_id
      ) select 1 from up where id = v_ids[i]) then
      raise exception 'Row %: these branches are placed under each other', coalesce(r->>'row', i::text) using errcode = '22023';
    end if;
  end loop;
  return i;
end; $$;

revoke execute on function public.save_branch(uuid, jsonb), public.set_branch_status(uuid, boolean), public.import_branches(jsonb) from public, anon;
grant execute on function public.save_branch(uuid, jsonb), public.set_branch_status(uuid, boolean), public.import_branches(jsonb) to authenticated;
