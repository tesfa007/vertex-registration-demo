-- Organization settings: profile, images, colours, numbering and rules that the database enforces.
-- Every new rule starts switched off, so nothing changes until a Super Admin turns it on.
-- Idempotent: safe to re-run.
alter table public.org_settings
  add column if not exists name text not null default 'Vertex SACCO Ltd',
  add column if not exists short_name text,
  add column if not exists code text,
  add column if not exists slogan text,
  add column if not exists region text,
  add column if not exists city text,
  add column if not exists subtown text,
  add column if not exists kebele text,
  add column if not exists pobox text,
  add column if not exists phones text[] not null default '{}',
  add column if not exists email text,
  add column if not exists fax text,
  add column if not exists tin text,
  add column if not exists tin_date date,
  add column if not exists vat text,
  add column if not exists vat_date date,
  add column if not exists primary_color text,
  add column if not exists secondary_color text,
  add column if not exists idle_minutes integer,
  add column if not exists max_branches integer,
  add column if not exists member_branch_prefix boolean not null default false,
  add column if not exists loan_sequential boolean not null default false,
  add column if not exists reference_required boolean not null default false,
  add column if not exists ho_verifies_members boolean not null default false,
  add column if not exists ho_verifies_accounts boolean not null default false,
  add column if not exists cert_title text,
  add column if not exists cert_manager text,
  add column if not exists cert_chairman text,
  add column if not exists cert_text text;

create table if not exists public.org_images (
  kind text primary key check (kind in ('logo', 'slip_logo', 'stamp')),
  data text not null check (length(data) <= 400000 and data ~ '^data:image/(png|jpeg);base64,[A-Za-z0-9+/]+=*$'),
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);
alter table public.org_images enable row level security;
revoke all on public.org_images from anon, authenticated;
grant select, insert, update, delete on public.org_images to service_role;

drop trigger if exists trg_audit on public.org_settings;
create trigger trg_audit after update on public.org_settings
  for each row execute function public.write_audit_log('Organization setting');

-- For changes that no table trigger can describe (images are too large to copy into the log).
create or replace function public.log_org_change(p_action text, p_reference text, p_changes jsonb default '{}'::jsonb)
returns void language sql security definer set search_path = public as $$
  insert into public.audit_logs(actor_id, actor_name, actor_role, action, entity, reference, branch_id, changes)
  select id, full_name, role, p_action, 'Organization setting', p_reference, branch_id, p_changes
  from public.profiles where id = auth.uid();
$$;
revoke execute on function public.log_org_change(text, text, jsonb) from public, anon, authenticated;

-- What every signed-in staff screen needs: name, colours, images and the rules that affect forms.
create or replace function public.org_profile()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  return (select to_jsonb(o) - 'id' - 'device_approval' - 'updated_by' - 'updated_at' from public.org_settings o)
    || jsonb_build_object('images', coalesce((select jsonb_object_agg(kind, data) from public.org_images), '{}'::jsonb));
end; $$;

-- Saves only the fields that are sent, so each card on the page can be saved by itself.
create or replace function public.save_org_settings(p_data jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare r public.org_settings%rowtype; d jsonb; x text; n integer;
  c_fields constant text[] := array['name','short_name','code','slogan','region','city','subtown','kebele','pobox','phones','email','fax',
    'tin','tin_date','vat','vat_date','primary_color','secondary_color','idle_minutes','max_branches','member_branch_prefix','loan_sequential',
    'reference_required','ho_verifies_members','ho_verifies_accounts','cert_title','cert_manager','cert_chairman','cert_text'];
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change organization settings' using errcode = '42501'; end if;
  if jsonb_typeof(p_data) is distinct from 'object' then raise exception 'Nothing to save' using errcode = '22023'; end if;
  select k into x from jsonb_object_keys(p_data) k where k <> all(c_fields) limit 1;
  if x is not null then raise exception 'Unknown setting: %', x using errcode = '22023'; end if;
  select coalesce(jsonb_object_agg(key, case when jsonb_typeof(value) = 'string'
           then coalesce(to_jsonb(nullif(btrim(value #>> '{}'), '')), 'null'::jsonb) else value end), '{}'::jsonb)
    into d from jsonb_each(p_data);
  select * into r from public.org_settings where id for update;
  r := jsonb_populate_record(r, d);

  if r.name is null or length(r.name) > 100 then raise exception 'Organization name is required (up to 100 characters)' using errcode = '22023'; end if;
  foreach x in array array[r.short_name, r.code, r.slogan, r.region, r.city, r.subtown, r.kebele, r.pobox, r.fax, r.cert_title, r.cert_manager, r.cert_chairman] loop
    if length(x) > 150 then raise exception 'Text is too long (up to 150 characters)' using errcode = '22023'; end if;
  end loop;
  if length(r.cert_text) > 1000 then raise exception 'Certificate wording can have up to 1000 characters' using errcode = '22023'; end if;
  r.phones := coalesce(r.phones, '{}');
  if cardinality(r.phones) > 5 then raise exception 'Up to 5 phone numbers' using errcode = '22023'; end if;
  foreach x in array r.phones loop
    if x is null or x !~ '^(\+251|0)[1-9][0-9]{8}$' then
      raise exception 'Phone % is not valid. Use 0911223344 or +251911223344', x using errcode = '22023';
    end if;
  end loop;
  if r.email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Email is not valid' using errcode = '22023'; end if;
  if r.tin !~ '^[0-9]{10}$' then raise exception 'TIN must have 10 digits' using errcode = '22023'; end if;
  if r.vat !~ '^[0-9]{5,15}$' then raise exception 'VAT number must have 5 to 15 digits' using errcode = '22023'; end if;
  if r.primary_color !~ '^#[0-9a-fA-F]{6}$' or r.secondary_color !~ '^#[0-9a-fA-F]{6}$' then raise exception 'Colour is not valid' using errcode = '22023'; end if;
  if r.idle_minutes not between 1 and 480 then raise exception 'Session time must be 1 to 480 minutes' using errcode = '22023'; end if;
  if r.max_branches is not null then
    select count(*) into n from public.branches where is_active;
    if r.max_branches < greatest(n, 1) then raise exception 'You already have % active branches', n using errcode = '22023'; end if;
  end if;

  update public.org_settings set
    name = r.name, short_name = r.short_name, code = r.code, slogan = r.slogan, region = r.region, city = r.city, subtown = r.subtown,
    kebele = r.kebele, pobox = r.pobox, phones = r.phones, email = r.email, fax = r.fax, tin = r.tin, tin_date = r.tin_date,
    vat = r.vat, vat_date = r.vat_date, primary_color = r.primary_color, secondary_color = r.secondary_color,
    idle_minutes = r.idle_minutes, max_branches = r.max_branches,
    member_branch_prefix = coalesce(r.member_branch_prefix, false), loan_sequential = coalesce(r.loan_sequential, false),
    reference_required = coalesce(r.reference_required, false), ho_verifies_members = coalesce(r.ho_verifies_members, false),
    ho_verifies_accounts = coalesce(r.ho_verifies_accounts, false),
    cert_title = r.cert_title, cert_manager = r.cert_manager, cert_chairman = r.cert_chairman, cert_text = r.cert_text,
    updated_by = auth.uid(), updated_at = now()
  where id;
end; $$;

create or replace function public.save_org_image(p_kind text, p_data text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change organization settings' using errcode = '42501'; end if;
  if p_kind is null or p_kind not in ('logo', 'slip_logo', 'stamp') then raise exception 'Unknown image' using errcode = '22023'; end if;
  if p_data is null then
    delete from public.org_images where kind = p_kind;
    if not found then return; end if;
  else
    if length(p_data) > 400000 then raise exception 'The picture is too large' using errcode = '22023'; end if;
    if p_data !~ '^data:image/(png|jpeg);base64,[A-Za-z0-9+/]+=*$' then raise exception 'Use a PNG or JPG picture' using errcode = '22023'; end if;
    insert into public.org_images(kind, data, updated_by) values (p_kind, p_data, auth.uid())
    on conflict (kind) do update set data = excluded.data, updated_by = excluded.updated_by, updated_at = now();
  end if;
  perform public.log_org_change('Organization picture ' || case when p_data is null then 'removed' else 'updated' end, replace(p_kind, '_', ' '));
end; $$;

/* ---------- numbering ---------- */
create sequence if not exists public.loan_number_seq start 1;
revoke all on sequence public.loan_number_seq from public, anon, authenticated;
alter table public.loans add column if not exists loan_number text unique;

create or replace function public.org_last_number(p_kind text)
returns bigint language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  if p_kind = 'member' then select last_value - (not is_called)::int into v from public.member_number_seq;
  elsif p_kind = 'account' then select last_value - (not is_called)::int into v from public.account_number_seq;
  elsif p_kind = 'loan' then select last_value - (not is_called)::int into v from public.loan_number_seq;
  else raise exception 'Unknown number type' using errcode = '22023'; end if;
  return v;
end; $$;
revoke execute on function public.org_last_number(text) from public, anon, authenticated;

create or replace function public.org_numbers()
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can see this' using errcode = '42501'; end if;
  return jsonb_build_object('member', public.org_last_number('member'), 'account', public.org_last_number('account'), 'loan', public.org_last_number('loan'));
end; $$;

-- Numbers can only move forward: going back would give two people the same number.
create or replace function public.set_last_number(p_kind text, p_last bigint)
returns void language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change numbering' using errcode = '42501'; end if;
  v := public.org_last_number(p_kind);
  if p_last is null or p_last < v then raise exception 'The last number can only be raised. It is now %', v using errcode = '22023'; end if;
  if p_last > (case when p_kind = 'account' then 999999999999 else 9000000 end) then raise exception 'The number is too large' using errcode = '22023'; end if;
  if p_last = v then return; end if;
  perform setval(('public.' || p_kind || '_number_seq')::regclass, p_last, true);
  perform public.log_org_change('Last ' || p_kind || ' number changed', p_last::text,
    jsonb_build_object('last_number', jsonb_build_object('from', v, 'to', p_last)));
end; $$;

create or replace function public.assign_member_number()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_prefix text := 'VTX';
begin
  if new.member_number is null or btrim(new.member_number) = '' then
    if (select member_branch_prefix from public.org_settings where id) then
      select coalesce(nullif(regexp_replace(upper(code), '[^A-Z0-9]', '', 'g'), ''), 'VTX') || '-' into v_prefix
      from public.branches where id = new.branch_id;
    end if;
    new.member_number := coalesce(v_prefix, 'VTX') || lpad(nextval('public.member_number_seq')::text, 7, '0');
  end if;
  return new;
end; $$;

create or replace function public.assign_loan_number()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.loan_number is null and (select loan_sequential from public.org_settings where id) then
    new.loan_number := 'LF-' || lpad(nextval('public.loan_number_seq')::text, 7, '0');
  end if;
  return new;
end; $$;
drop trigger if exists trg_assign_loan_number on public.loans;
create trigger trg_assign_loan_number before insert on public.loans
  for each row execute function public.assign_loan_number();

/* ---------- rules ---------- */
create or replace function public.enforce_org_rules()
returns trigger language plpgsql security definer set search_path = public as $$
declare s public.org_settings%rowtype; n integer;
begin
  if auth.uid() is null then return new; end if;
  select * into s from public.org_settings where id;
  if tg_table_name = 'transactions' then
    if s.reference_required and new.tx_type in ('deposit', 'withdrawal', 'fee') and coalesce(btrim(new.gateway_ref), '') = '' then
      raise exception 'Enter the reference number of this transaction' using errcode = '22023';
    end if;
  elsif tg_table_name = 'members' then
    if s.ho_verifies_members and new.kyc_status = 'verified' and not public.is_super_admin()
       and (tg_op = 'INSERT' or old.kyc_status is distinct from 'verified') then
      raise exception 'Head Office must give the final approval for customers' using errcode = '42501';
    end if;
  elsif tg_table_name = 'accounts' then
    -- An account that Head Office approved before can still be suspended and reopened by its branch.
    if s.ho_verifies_accounts and new.status = 'Verified' and old.status <> 'Verified' and old.approved_by is null and not public.is_super_admin() then
      raise exception 'Head Office must give the final approval for accounts' using errcode = '42501';
    end if;
  elsif tg_table_name = 'branches' then
    if s.max_branches is not null and new.is_active and (tg_op = 'INSERT' or not old.is_active) then
      select count(*) into n from public.branches where is_active and id <> new.id;
      if n >= s.max_branches then raise exception 'The limit of % active branches is reached. Raise it in Organization settings', s.max_branches using errcode = '22023'; end if;
    end if;
  end if;
  return new;
end; $$;
drop trigger if exists trg_org_rules on public.transactions;
create trigger trg_org_rules before insert on public.transactions for each row execute function public.enforce_org_rules();
drop trigger if exists trg_org_rules on public.members;
create trigger trg_org_rules before insert or update of kyc_status on public.members for each row execute function public.enforce_org_rules();
drop trigger if exists trg_org_rules on public.accounts;
create trigger trg_org_rules before update of status on public.accounts for each row execute function public.enforce_org_rules();
drop trigger if exists trg_org_rules on public.branches;
create trigger trg_org_rules before insert or update of is_active on public.branches for each row execute function public.enforce_org_rules();

revoke execute on function public.assign_member_number(), public.assign_loan_number(), public.enforce_org_rules() from public, anon, authenticated;
revoke execute on function public.org_profile(), public.save_org_settings(jsonb), public.save_org_image(text, text),
  public.org_numbers(), public.set_last_number(text, bigint) from public, anon;
grant execute on function public.org_profile(), public.save_org_settings(jsonb), public.save_org_image(text, text),
  public.org_numbers(), public.set_last_number(text, bigint) to authenticated;
