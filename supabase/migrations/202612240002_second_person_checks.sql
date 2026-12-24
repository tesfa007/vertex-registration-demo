-- Second-person and ID checks. They apply to everyone, Super Admin included; server work without a signed-in user is not limited.

alter table public.members add column if not exists id_number text;
-- Who last changed the name, ID, birth date, phone or documents since the last check. That person cannot approve the change.
alter table public.members add column if not exists identity_changed_by uuid references public.profiles(id) on delete set null;
-- Empty for accounts opened before this rule.
alter table public.accounts add column if not exists opened_by uuid references public.profiles(id) on delete set null;
alter table public.accounts alter column opened_by set default auth.uid();

alter table public.kyc_documents drop constraint if exists kyc_documents_doc_type_check;
alter table public.kyc_documents add constraint kyc_documents_doc_type_check
  check (doc_type in ('photo', 'signature', 'national_id', 'kebele_id', 'passport', 'other_id'));

/* ---------- ID check ---------- */
-- One person holds one Fayda number, so this must match exactly. Spaces and dashes do not count.
create or replace function public.digits(p text)
returns text language sql immutable set search_path = public as $$ select nullif(regexp_replace(coalesce(p, ''), '\D', '', 'g'), '') $$;

create or replace function public.member_missing(m public.members)
returns text[] language sql stable security definer set search_path = public as $$
  select array_remove(array[
    case when coalesce(btrim(m.fan), '') = '' and coalesce(btrim(m.fin), '') = '' and coalesce(btrim(m.id_number), '') = '' then 'ID number' end,
    case when not exists (select 1 from public.kyc_documents where member_id = m.id and doc_type = 'photo' and status <> 'rejected') then 'photo' end,
    case when not exists (select 1 from public.kyc_documents where member_id = m.id and doc_type = 'signature' and status <> 'rejected') then 'signature' end,
    case when not exists (select 1 from public.kyc_documents where member_id = m.id and doc_type not in ('photo', 'signature') and status <> 'rejected') then 'ID scan' end
  ], null)
$$;

create or replace function public.verify_blocked(m public.members)
returns text language sql stable security definer set search_path = public as $$
  select case
    when m.user_id = auth.uid() or exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id = m.id)
      then 'This is your own membership, so another officer must verify the KYC'
    when m.registered_by = auth.uid() then 'You registered this member, so another officer must verify the KYC'
    when m.identity_changed_by = auth.uid() then 'You changed the details of this member, so another officer must verify the KYC'
  end
$$;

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

  v_changed := (new.full_name, new.date_of_birth, new.phone, new.fan, new.fin, new.id_type, new.id_number)
    is distinct from (old.full_name, old.date_of_birth, old.phone, old.fan, old.fin, old.id_type, old.id_number);
  -- A checking officer may write down an ID number the registering officer left out.
  v_fills_gap := old.kyc_status <> 'verified' and old.registered_by is not null and old.registered_by <> auth.uid()
    and coalesce(btrim(old.fan), '') = '' and coalesce(btrim(old.fin), '') = '' and coalesce(btrim(old.id_number), '') = ''
    and (new.full_name, new.date_of_birth, new.phone) is not distinct from (old.full_name, old.date_of_birth, old.phone);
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

-- Tell the people who can check when a verified member comes back.
create or replace function public.tell_member_recheck()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public.notify_users(array_remove(public.staff_who_can('kyc.verify_branch', new.branch_id), auth.uid()), 'waiting_member',
    'Member to check again', new.full_name || ' has changed details. Money cannot move until another officer checks them.', new.id);
  return null;
end; $$;
drop trigger if exists trg_member_recheck on public.members;
create trigger trg_member_recheck after update on public.members
  for each row when (old.kyc_status = 'verified' and new.kyc_status = 'pending') execute function public.tell_member_recheck();

-- A document added for the first time is fine; replacing one of a verified member needs a new check.
create or replace function public.recheck_replaced_document()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;
  if new.storage_path not like new.member_id::text || '/%' then
    raise exception 'This file does not belong to the member' using errcode = '22023';
  end if;
  if exists (select 1 from public.members where id = new.member_id and kyc_status = 'verified')
     and exists (select 1 from public.kyc_documents k where k.member_id = new.member_id
       and case when new.doc_type in ('photo', 'signature') then k.doc_type = new.doc_type else k.doc_type not in ('photo', 'signature') end) then
    perform set_config('vertex.member_recheck', new.member_id::text, true);
    update public.members set kyc_status = 'pending' where id = new.member_id;
    perform set_config('vertex.member_recheck', '', true);
  end if;
  return new;
end; $$;
drop trigger if exists trg_replaced_document on public.kyc_documents;
create trigger trg_replaced_document before insert on public.kyc_documents
  for each row execute function public.recheck_replaced_document();

-- A stored document is never swapped in place; a new one is added instead. The portal already works this way.
revoke update on public.kyc_documents from authenticated;
grant update (status, reviewed_by, reviewed_at) on public.kyc_documents to authenticated;
drop policy if exists member_docs_update on storage.objects;

-- What the officer sees before verifying: what is missing, who else looks like this person, and who must do it.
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
  return jsonb_build_object('id', m.id, 'name', m.full_name, 'number', m.member_number, 'phone', m.phone, 'born', m.date_of_birth, 'status', m.kyc_status,
    'id_type', m.id_type, 'id_number', m.id_number, 'fan', m.fan, 'fin', m.fin,
    'registered_by', (select full_name from public.profiles where id = m.registered_by), 'changed_by', (select full_name from public.profiles where id = m.identity_changed_by),
    'missing', to_jsonb(public.member_missing(m)), 'blocked', public.verify_blocked(m),
    'can_verify', v_all or public.has_permission('kyc.verify_branch'), 'can_edit', v_all or public.has_permission('members.update_branch'),
    'docs', (select coalesce(jsonb_object_agg(k, path), '{}'::jsonb) from (
      select distinct on (kind) kind as k, storage_path as path from (
        select case when doc_type in ('photo', 'signature') then doc_type else 'scan' end as kind, storage_path, created_at
        from public.kyc_documents where member_id = m.id and status <> 'rejected') d order by kind, created_at desc) x),
    -- People of other branches are shown without their name.
    'matches', (select coalesce(jsonb_agg(jsonb_build_object('number', o.member_number, 'name', case when v_all or o.branch_id = v_branch then o.full_name end,
        'branch', b.name, 'status', o.kyc_status, 'same', o.same)), '[]'::jsonb)
      from (select x.*, array_remove(array[
          case when public.digits(x.fan) = public.digits(m.fan) or public.digits(x.fin) = public.digits(m.fin) then 'Fayda number' end,
          case when x.id_type is not distinct from m.id_type and nullif(upper(btrim(x.id_number)), '') = upper(btrim(m.id_number)) then 'ID number' end,
          case when right(public.digits(x.phone), 9) = right(public.digits(m.phone), 9) then 'phone' end,
          case when lower(regexp_replace(btrim(x.full_name), '\s+', ' ', 'g')) = lower(regexp_replace(btrim(m.full_name), '\s+', ' ', 'g'))
            and x.date_of_birth = m.date_of_birth then 'name and birth date' end], null) as same
        from public.members x where x.id <> m.id and x.kyc_status <> 'rejected') o
      join public.branches b on b.id = o.branch_id where cardinality(o.same) > 0 limit 10));
end; $$;

/* ---------- a second person for everything else ---------- */
create or replace function public.enforce_second_person()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_member uuid;
begin
  if auth.uid() is null then return new; end if;
  if tg_table_name = 'accounts' then
    if old.opened_by = auth.uid() and old.status in ('New', 'Pending') and new.status = 'Verified' then
      raise exception 'You opened this account, so another person must approve it' using errcode = '42501';
    end if;
  elsif tg_table_name = 'shares' then
    if old.registered_by = auth.uid() and old.status = 'Pending' and new.status = 'Verified' then
      raise exception 'You registered these shares, so another person must approve them' using errcode = '42501';
    end if;
  elsif tg_table_name = 'loan_committee_votes' then
    if exists (select 1 from public.loans where id = new.loan_id and requested_by = auth.uid()) then
      raise exception 'You entered this loan application, so other committee members must vote on it' using errcode = '42501';
    end if;
  else
    v_member := new.member_id;
    if exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id = v_member)
       or exists (select 1 from public.members where id = v_member and user_id = auth.uid()) then
      raise exception 'This is your own member account, so another officer must enter the transaction' using errcode = '42501';
    end if;
  end if;
  return new;
end; $$;

drop trigger if exists trg_second_person on public.accounts;
create trigger trg_second_person before update of status on public.accounts for each row execute function public.enforce_second_person();
drop trigger if exists trg_second_person on public.shares;
create trigger trg_second_person before update of status on public.shares for each row execute function public.enforce_second_person();
drop trigger if exists trg_second_person on public.loan_committee_votes;
create trigger trg_second_person before insert on public.loan_committee_votes for each row execute function public.enforce_second_person();
drop trigger if exists trg_second_person on public.transactions;
create trigger trg_second_person before insert on public.transactions for each row execute function public.enforce_second_person();

revoke all on function public.digits(text), public.member_missing(public.members), public.verify_blocked(public.members), public.protect_member_columns(),
  public.tell_member_recheck(), public.recheck_replaced_document(), public.enforce_second_person(), public.member_check(uuid) from public, anon, authenticated;
grant execute on function public.member_check(uuid) to authenticated;
