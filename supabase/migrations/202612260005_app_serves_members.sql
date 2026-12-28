-- 1. Photos and documents of members: a clear answer before the upload, and one more way in for the staff who may add them.
-- 2. The app serves its members by itself: account opened with the first payment, instant credit, transfers, saving accounts.
--
-- org_settings.app_auto is the switch (Admin, Transactions). It is on at the start, to show the whole app at work.
-- TURN IT OFF BEFORE REAL CUSTOMERS USE THE APP. While it is on, nobody of the staff decides before
--   * a new member gets an open account with the first payment (members.app_opened_at: the ID is still to be checked),
--   * instant credit is paid into the savings account, up to the limit of instant_limit(),
--   * shares paid in the app are registered.
-- Staff see all of it, and the ID check stays on their list until confirm_app_member(). Bigger loans still go to the committee.

/* ---------- 1. documents ---------- */
-- The file store does not get the device of the staff member and can only say no. So the portal asks here first, gets
-- the reason in words, and a permission for this one file that ends after ten minutes.
create table if not exists public.member_doc_tickets (
  path text primary key,
  member_id uuid not null references public.members(id) on delete cascade,
  user_id uuid not null,
  doc_type text not null,
  created_at timestamptz not null default now()
);
alter table public.member_doc_tickets enable row level security;
revoke all on public.member_doc_tickets from public, anon, authenticated;
grant select, insert, update, delete on public.member_doc_tickets to service_role;

create or replace function public.member_doc_start(p_member uuid, p_type text, p_ext text)
returns text language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; me record; s record; v_path text;
begin
  select role, branch_id into me from public.profiles where id = auth.uid() and account_status = 'active';
  if not found then raise exception 'Sign in again, then add the document' using errcode = '42501'; end if;
  select * into m from public.members where id = p_member;
  if m.id is null then raise exception 'Member not found' using errcode = '22023'; end if;
  if m.user_id is distinct from auth.uid() and not public.is_super_admin() then
    if me.role = 'customer' then raise exception 'Member not found' using errcode = '22023'; end if;
    select * into s from public.staff_access_state(auth.uid());
    if s.mode <> 'normal' and s.reason is not null and not public.has_permission('members.create_branch') and public.staff_base_permission(auth.uid(), 'members.create_branch') then
      raise exception 'You cannot add documents now. %', s.reason using errcode = '42501';
    end if;
    if not (public.has_permission('members.create_branch') or public.has_permission('members.update_branch') or public.has_permission('kyc.verify_branch')) then
      raise exception 'Your role cannot add photos and documents. A customer service officer or the branch manager can do it' using errcode = '42501';
    end if;
    if me.branch_id is distinct from m.branch_id then raise exception 'This member belongs to %. Staff of that branch add the documents', (select name from public.branches where id = m.branch_id) using errcode = '42501'; end if;
  end if;
  if coalesce(p_type, '') not in ('photo', 'signature', 'national_id', 'kebele_id', 'passport', 'other_id', 'licence', 'tin_certificate', 'authority_letter', 'contact_id', 'bylaws') then
    raise exception 'Unknown document' using errcode = '22023';
  end if;
  if coalesce(p_ext, '') not in ('jpg', 'png', 'webp') then raise exception 'Choose a JPG, PNG or WEBP picture' using errcode = '22023'; end if;
  delete from public.member_doc_tickets where created_at < now() - interval '1 day';
  v_path := m.id || '/' || p_type || '-' || (extract(epoch from clock_timestamp()) * 1000)::bigint || '-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 6) || '.' || p_ext;
  insert into public.member_doc_tickets(path, member_id, user_id, doc_type) values (v_path, m.id, auth.uid(), p_type);
  return v_path;
end; $$;

create or replace function public.member_doc_save(p_path text)
returns void language plpgsql security definer set search_path = public as $$
declare t public.member_doc_tickets%rowtype;
begin
  delete from public.member_doc_tickets where path = p_path and user_id = auth.uid() and created_at > now() - interval '15 minutes' returning * into t;
  if t.path is null then raise exception 'This took too long. Choose the picture again' using errcode = '22023'; end if;
  insert into public.kyc_documents(member_id, doc_type, storage_path, status) values (t.member_id, t.doc_type, t.path, 'pending');
end; $$;

create or replace function public.may_upload_member_doc(p_path text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.member_doc_tickets where path = p_path and user_id = auth.uid() and created_at > now() - interval '10 minutes');
$$;
revoke all on function public.member_doc_start(uuid, text, text), public.member_doc_save(text), public.may_upload_member_doc(text) from public, anon;
grant execute on function public.member_doc_start(uuid, text, text), public.member_doc_save(text), public.may_upload_member_doc(text) to authenticated;
drop policy if exists member_docs_ticket on storage.objects;
create policy member_docs_ticket on storage.objects for insert to authenticated
  with check (bucket_id = 'member-docs' and public.may_upload_member_doc(name));

/* ---------- 2. the app serves its members ---------- */
alter table public.org_settings add column if not exists app_auto boolean not null default true;
-- least: the limit of a member who saved little. rate: interest a year. most: never more than this.
alter table public.org_settings add column if not exists instant_credit jsonb not null default '{"on": true, "least": 3000, "most": 50000, "rate": 9.5}';
alter table public.members add column if not exists app_opened_at timestamptz;

create or replace function public.save_app_auto(p_on boolean, p_credit jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if p_on is null or jsonb_typeof(p_credit->'on') is distinct from 'boolean' then raise exception 'Choose on or off' using errcode = '22023'; end if;
  foreach k in array array['least', 'most', 'rate'] loop
    if coalesce(p_credit->>k, '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then raise exception 'Fill in the limits and the interest of instant credit' using errcode = '22023'; end if;
  end loop;
  if (p_credit->>'rate')::numeric > 100 then raise exception 'The interest is 0 to 100 percent a year' using errcode = '22023'; end if;
  if (p_credit->>'most')::numeric < greatest(500, (p_credit->>'least')::numeric) then raise exception 'The largest instant credit must be ETB 500 or more, and not below the smallest limit' using errcode = '22023'; end if;
  update public.org_settings set app_auto = p_on, instant_credit = jsonb_build_object('on', p_credit->'on', 'least', (p_credit->>'least')::numeric, 'most', (p_credit->>'most')::numeric, 'rate', (p_credit->>'rate')::numeric),
    updated_by = auth.uid(), updated_at = now() where id;
end; $$;
revoke all on function public.save_app_auto(boolean, jsonb) from public, anon;
grant execute on function public.save_app_auto(boolean, jsonb) to authenticated;

-- Only the functions below set vertex.app_service. It holds the member that is served right now; a browser cannot set it.
create or replace function public.app_serves(p_member uuid)
returns boolean language sql stable set search_path = public as $$
  select p_member is not null and coalesce(current_setting('vertex.app_service', true), '') = p_member::text;
$$;
revoke all on function public.app_serves(uuid) from public, anon, authenticated;

-- A message to the member who acts. notify_users leaves this person out.
create or replace function public.tell_member(p_user uuid, p_kind text, p_title text, p_body text, p_ref uuid)
returns void language sql security definer set search_path = public as $$
  insert into public.notifications(user_id, kind, title, body, ref_id) select p_user, p_kind, p_title, p_body, p_ref
  where p_user is not null and not exists (select 1 from public.notification_settings s where s.user_id = p_user and p_kind = any(coalesce(s.muted, '{}')));
$$;
revoke all on function public.tell_member(uuid, text, text, text, uuid) from public, anon, authenticated;

-- Opens the membership and the savings account of a person who uses the app. Returns the account, or nothing when staff must decide.
create or replace function public.open_app_member(p_member uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; a public.accounts%rowtype;
begin
  if not (select app_auto from public.org_settings where id) then return null; end if;
  select * into m from public.members where id = p_member for update;
  if m.id is null or m.user_id is null or m.kind <> 'individual' or m.kyc_status = 'rejected' then return null; end if;
  if m.kyc_status <> 'verified' then
    -- Somebody else is already a member with this Fayda number, so staff look at it first.
    if exists (select 1 from public.members o where o.id <> m.id and o.kyc_status = 'verified' and (nullif(public.digits(o.fan), '') = public.digits(m.fan) or nullif(public.digits(o.fin), '') = public.digits(m.fin))) then return null; end if;
    perform set_config('vertex.app_service', m.id::text, true);
    update public.members set kyc_status = 'verified', app_opened_at = now() where id = m.id;
  end if;
  select * into a from public.accounts where member_id = m.id and status = 'Verified' and category <> 'Time Deposit' order by category <> 'Compulsory Saving', created_at limit 1;
  if a.id is null then
    select * into a from public.accounts where member_id = m.id and status in ('New', 'Pending') and category <> 'Time Deposit' order by category <> 'Compulsory Saving', created_at limit 1;
    if a.id is not null then
      perform set_config('vertex.app_service', m.id::text, true);
      update public.accounts set status = 'Verified', updated_at = now() where id = a.id;
    elsif not exists (select 1 from public.accounts where member_id = m.id and status <> 'Closed' and category <> 'Time Deposit') then
      insert into public.accounts(member_id, branch_id, account_number, category, account_type, status, opened_by)
      values (m.id, m.branch_id, nextval('public.account_number_seq')::text, 'Compulsory Saving', 'Personal', 'Verified', null) returning * into a;
    end if;
  end if;
  perform set_config('vertex.app_service', '', true);
  return a.id;
end; $$;
revoke all on function public.open_app_member(uuid) from public, anon, authenticated;

-- The officer saw the ID, photo and signature of a member whose account was opened in the app. Same rules as every ID check.
create or replace function public.confirm_app_member(p_member uuid)
returns void language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_missing text[];
begin
  select * into m from public.members where id = p_member for update;
  if m.id is null or not (public.is_super_admin() or (public.has_permission('kyc.verify_branch') and m.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'You are not allowed to check this member' using errcode = '42501';
  end if;
  if m.app_opened_at is null or m.kyc_status <> 'verified' then raise exception 'The ID of this member is not waiting for a check' using errcode = '22023'; end if;
  if (select ho_verifies_members from public.org_settings where id) and not public.is_super_admin() then raise exception 'Head Office must give the final approval for customers' using errcode = '42501'; end if;
  if public.verify_blocked(m) is not null then raise exception '%', public.verify_blocked(m) using errcode = '42501'; end if;
  v_missing := public.member_missing(m);
  if cardinality(v_missing) > 0 then raise exception 'Not complete yet. Missing: %', array_to_string(v_missing, ', ') using errcode = '22023'; end if;
  if exists (select 1 from public.members o where o.id <> m.id and o.kyc_status = 'verified' and (nullif(public.digits(o.fan), '') = public.digits(m.fan) or nullif(public.digits(o.fin), '') = public.digits(m.fin))) then
    raise exception 'Another member already has this Fayda number' using errcode = '22023';
  end if;
  perform set_config('vertex.app_service', m.id::text, true);
  update public.members set app_opened_at = null, verified_by = auth.uid(), verified_at = now(), identity_changed_by = null where id = m.id;
  perform set_config('vertex.app_service', '', true);
  perform public.notify_users(array[m.user_id], 'account', 'Your ID is checked', 'Your branch checked your ID. Thank you.', m.id);
end; $$;
revoke all on function public.confirm_app_member(uuid) from public, anon;
grant execute on function public.confirm_app_member(uuid) to authenticated;

-- Changed rules: the app acts for the one member named in vertex.app_service.
create or replace function public.protect_member_columns()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_super boolean; v_changed boolean; v_fills_gap boolean; v_recheck boolean; v_missing text[]; v_other text;
begin
  -- Server-side work (migrations, SQL editor, service_role) has no signed-in user.
  if auth.uid() is null then return new; end if;
  if public.app_serves(new.id) then return new; end if;
  v_super := public.is_super_admin();
  new.app_opened_at := case when tg_op = 'UPDATE' then old.app_opened_at end;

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

  v_changed := (new.full_name, new.date_of_birth, new.gender, new.phone, new.fan, new.fin, new.id_type, new.id_number, new.institution)
    is distinct from (old.full_name, old.date_of_birth, old.gender, old.phone, old.fan, old.fin, old.id_type, old.id_number, old.institution);
  -- A checking officer may write down an ID number the registering officer left out.
  v_fills_gap := old.kyc_status <> 'verified' and old.registered_by is not null and old.registered_by <> auth.uid()
    and coalesce(btrim(old.fan), '') = '' and coalesce(btrim(old.fin), '') = '' and coalesce(btrim(old.id_number), '') = ''
    and (new.full_name, new.date_of_birth, new.gender, new.phone, new.institution) is not distinct from (old.full_name, old.date_of_birth, old.gender, old.phone, old.institution);
  -- Set by recheck_replaced_document for the one member it is changing.
  v_recheck := coalesce(current_setting('vertex.member_recheck', true), '') = old.id::text;

  new.identity_changed_by := case when v_recheck or (v_changed and not v_fills_gap) then auth.uid() else old.identity_changed_by end;

  -- The ID of a member opened in the app is not checked yet, so there is nothing to check again.
  if (v_changed or v_recheck) and old.kyc_status = 'verified' and new.kyc_status = 'verified' and old.app_opened_at is null then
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

create or replace function public.recheck_replaced_document()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;
  if new.storage_path not like new.member_id::text || '/%' then
    raise exception 'This file does not belong to the member' using errcode = '22023';
  end if;
  if exists (select 1 from public.members where id = new.member_id and kyc_status = 'verified' and app_opened_at is null)
     and exists (select 1 from public.kyc_documents k where k.member_id = new.member_id
       and case when new.doc_type in ('photo', 'signature') then k.doc_type = new.doc_type else k.doc_type not in ('photo', 'signature') end) then
    perform set_config('vertex.member_recheck', new.member_id::text, true);
    update public.members set kyc_status = 'pending' where id = new.member_id;
    perform set_config('vertex.member_recheck', '', true);
  end if;
  return new;
end; $$;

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
       and (tg_op = 'INSERT' or old.kyc_status is distinct from 'verified') and not public.app_serves(new.id) then
      raise exception 'Head Office must give the final approval for customers' using errcode = '42501';
    end if;
  elsif tg_table_name = 'accounts' then
    -- An account that Head Office approved before can still be suspended and reopened by its branch.
    if s.ho_verifies_accounts and new.status = 'Verified' and old.status <> 'Verified' and old.approved_by is null and not public.is_super_admin() and not public.app_serves(new.member_id) then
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
  elsif new.tx_type in ('savings_interest', 'dividend') then
    return new;  -- the same rule for every member, approved as one list
  elsif public.app_serves(new.member_id) or (new.tx_type = 'transfer' and coalesce(current_setting('vertex.app_service', true), '') <> '') then
    return new;  -- the member acts in the app
  else
    -- A payment of the app that finish_direct_payment books right now. Nobody of the staff entered it.
    if new.maker_id is null and exists (select 1 from public.payment_notices n where n.direct and n.status = 'waiting' and n.member_id = new.member_id
         and (new.idempotency_key = 'notice:' || n.id or new.idempotency_key like 'notice:' || n.id || ':loan%')) then return new; end if;
    v_member := new.member_id;
    if exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id = v_member)
       or exists (select 1 from public.members where id = v_member and user_id = auth.uid()) then
      raise exception 'This is your own member account, so another officer must enter the transaction' using errcode = '42501';
    end if;
  end if;
  return new;
end; $$;

create or replace function public.enforce_money_safety()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  a record; v_kyc text;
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

  if v_in and a.status not in ('Verified', 'Debit Suspension') then
    raise exception 'Account status (%) does not allow money in', a.status using errcode = '42501';
  elsif not v_in and a.status not in ('Verified', 'Credit Suspension') then
    raise exception 'Account status (%) does not allow money out', a.status using errcode = '42501';
  end if;

  -- A completed entry has already been taken from the balance; a waiting one has not.
  if not v_in and a.balance - (case when new.status = 'Pending' then new.amount else 0 end) < a.reserved_fund then
    raise exception 'ETB % of this account is reserved and cannot be used', a.reserved_fund using errcode = '22023';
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
end; $$;

/* ---------- payments ---------- */
create or replace function public.send_payment_notice(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; a public.accounts%rowtype; l public.loans%rowtype; r public.tx_rules%rowtype; o public.org_settings%rowtype;
  v_to jsonb; v_what text := p->>'purpose'; v_ref text := upper(regexp_replace(coalesce(p->>'reference', ''), '\s', '', 'g')); v_amount numeric; v_count integer; v_has integer; v_id uuid; v_seen record; v_direct boolean := false; v_tx text;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if not found then raise exception 'Your sign-in is not linked to a member record yet. Please contact your branch' using errcode = '42501'; end if;
  if m.kyc_status = 'rejected' then raise exception 'Your ID check was not accepted. Please contact your branch' using errcode = '42501'; end if;
  select * into o from public.org_settings where id;
  if coalesce(v_what, '') not in ('savings', 'shares', 'loan', 'registration') then raise exception 'Choose what the payment is for' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then raise exception 'Enter the amount you paid' using errcode = '22023'; end if;
  v_amount := (p->>'amount')::numeric;
  select * into r from public.tx_rules where code = 'deposit';
  if v_amount < r.min_amount then raise exception 'The smallest deposit is ETB %', r.min_amount using errcode = '22023'; end if;
  if v_amount > r.max_amount then raise exception 'The largest deposit is ETB %. Please visit your branch', r.max_amount using errcode = '22023'; end if;
  select x into v_to from jsonb_array_elements(o.payment_accounts) x where x->>'provider' = p->>'provider';
  -- The bank or wallet has no account of Vertex yet, so the payment runs inside the app.
  if v_to is null and o.direct_pay and p->>'direct' = 'true' and p->>'provider' in ('TB', 'CBE', 'CB', 'AW', 'AM', 'CH', 'BOA', 'HB', 'ZB') then
    v_direct := true; v_to := jsonb_build_object('provider', p->>'provider', 'number', 'Vertex SACCO');
    if v_ref !~ '^VX-[A-Z0-9]{10}$' then raise exception 'The payment has no reference of the app' using errcode = '22023'; end if;
    -- The answer got lost and the app asks again: the same payment is not made twice.
    select n.id, n.status, t.tx_ref into v_seen from public.payment_notices n left join public.transactions t on t.id = n.transaction_id
      where n.member_id = m.id and n.direct and n.reference = v_ref and n.provider = p->>'provider' and n.purpose = v_what and n.amount = v_amount and n.status <> 'refused';
    if found then return jsonb_build_object('id', v_seen.id, 'status', v_seen.status, 'tx_ref', v_seen.tx_ref); end if;
    if v_what = 'registration' and v_amount is distinct from (m.application->>'purchased')::numeric * o.share_price + (m.application->>'monthly')::numeric then raise exception 'The amount does not match your shares and monthly saving' using errcode = '22023'; end if;
    if v_what = 'registration' and exists (select 1 from public.payment_notices where member_id = m.id and purpose = 'registration' and status <> 'refused') then raise exception 'Your first payment is already saved' using errcode = '22023'; end if;
  end if;
  if v_to is null then raise exception 'Choose the bank or wallet you paid with' using errcode = '22023'; end if;
  if v_ref !~ '^[A-Z0-9/_-]{4,40}$' then raise exception 'Enter the reference number from your payment receipt' using errcode = '22023'; end if;
  if (select count(*) from public.payment_notices where member_id = m.id and status = 'waiting') >= 10 then raise exception 'Your branch is still checking 10 payments. Please wait for them first' using errcode = '22023'; end if;
  if exists (select 1 from public.payment_notices where provider = p->>'provider' and reference = v_ref and status <> 'refused') then raise exception 'This reference number was already sent' using errcode = '22023'; end if;

  -- Whoever pays in the app has an account from now on.
  if v_direct and v_what in ('savings', 'shares') then perform public.open_app_member(m.id); end if;
  if v_what = 'registration' then
    if m.kyc_status = 'verified' then raise exception 'Your membership is already active. Choose savings or shares' using errcode = '22023'; end if;
  elsif v_what = 'loan' then
    begin select * into l from public.loans where id = (p->>'loan_id')::uuid and member_id = m.id;
    exception when invalid_text_representation then l := null; end;
    if l.id is null or l.status not in ('Active', 'Written off') then raise exception 'Choose one of your active loans' using errcode = '22023'; end if;
    select * into a from public.accounts where id = l.account_id;
    if v_direct and v_amount > l.outstanding_balance + public.loan_interest_due(l) + public.loan_penalty_due(l) - coalesce((select sum(x.amount) from public.payment_notices x where x.loan_id = l.id and x.status = 'waiting'), 0) then
      raise exception 'This is more than you still have to pay for this loan' using errcode = '22023';
    end if;
  else
    begin
      select * into a from public.accounts x where x.member_id = m.id and x.status = 'Verified' and x.category <> 'Time Deposit' and (nullif(p->>'account_id', '') is null or x.id = (p->>'account_id')::uuid) order by x.created_at limit 1;
    exception when invalid_text_representation then a := null; end;
    if a.id is null then raise exception 'You have no open savings account for this payment. Please contact your branch' using errcode = '22023'; end if;
    if v_what = 'shares' then
      if mod(v_amount, o.share_price) <> 0 then raise exception 'One share costs ETB %. Pay for whole shares', o.share_price using errcode = '22023'; end if;
      v_count := (v_amount / o.share_price)::integer;
      select coalesce(sum(shares_count), 0) into v_has from public.shares where member_id = m.id and status <> 'Rejected';
      if v_has + v_count < public.min_shares_for(m.id) then raise exception 'A member needs at least % shares', public.min_shares_for(m.id) using errcode = '22023'; end if;
    end if;
  end if;

  insert into public.payment_notices(member_id, branch_id, purpose, account_id, loan_id, shares_count, amount, provider, paid_to, reference, direct)
  values (m.id, coalesce(a.branch_id, m.branch_id), v_what, a.id, l.id, v_count, v_amount, v_to->>'provider', v_to->>'number', v_ref, v_direct) returning id into v_id;
  if v_direct then
    v_tx := public.finish_direct_payment(v_id);
    if v_tx is not null then return jsonb_build_object('id', v_id, 'status', 'accepted', 'tx_ref', v_tx); end if;
  end if;
  perform public.notify_users(public.staff_who_can('finance.deposit', coalesce(a.branch_id, m.branch_id)), 'waiting_tx', 'Payment from the app to check',
    m.full_name || ', ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' (' || v_ref || ').', v_id);
  return jsonb_build_object('id', v_id, 'status', 'waiting');
end; $$;

create or replace function public.finish_direct_payment(p_id uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare n public.payment_notices%rowtype; m public.members%rowtype; a public.accounts%rowtype; o public.org_settings%rowtype; v_tx uuid; v_ref text; v_gate text; v_amt text; v_loan text; v_acc uuid; v_shares integer;
begin
  select * into n from public.payment_notices where id = p_id and direct and status = 'waiting' and (purpose in ('savings', 'shares', 'loan') or (select app_auto from public.org_settings where id)) for update;
  if not found then return null; end if;
  if n.purpose = 'registration' then
    -- The first payment opens the membership and the account. The shares are bought with it, the rest is the first saving.
    v_acc := public.open_app_member(n.member_id);
    if v_acc is null then return null; end if;
    update public.payment_notices set account_id = v_acc where id = n.id;
    n.account_id := v_acc;
  end if;
  select * into m from public.members where id = n.member_id; select * into o from public.org_settings where id;
  perform set_config('vertex.app_service', m.id::text, true);
  if m.kyc_status <> 'verified' or n.amount > o.deposit_approval_above then return null; end if;  -- staff decide
  select * into a from public.accounts where id = n.account_id for update;
  v_gate := public.payment_channel(n.provider); v_ref := 'TXN-' || upper(substr(gen_random_uuid()::text, 1, 8)); v_amt := to_char(n.amount, 'FM999,999,999,990.00');
  update public.accounts set balance = a.balance + n.amount, updated_at = now() where id = a.id;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, status, narration)
  values ('notice:' || n.id, encode(digest(a.id::text || '|deposit|' || n.amount::text || '|' || v_gate || '|' || n.reference, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, v_ref, 'deposit', n.amount, a.balance, a.balance + n.amount,
    v_gate, n.reference, null, 'Completed', case n.purpose when 'registration' then 'First payment in the app' else 'Paid in the app' end) returning id into v_tx;
  if n.purpose = 'loan' then
    perform public.post_loan_repayment('notice:' || n.id || ':loan', n.loan_id, n.amount, null);
    select coalesce(loan_number, 'LN-' || upper(left(id::text, 8))) into v_loan from public.loans where id = n.loan_id;
  elsif o.app_auto and n.purpose in ('shares', 'registration') then
    v_shares := case n.purpose when 'shares' then n.shares_count else (m.application->>'purchased')::integer end;
    if v_shares > 0 and v_shares * o.share_price <= n.amount then
      insert into public.shares(member_id, account_id, branch_id, category, shares_count, unit_price, status, registered_by)
      values (m.id, a.id, a.branch_id, case when exists (select 1 from public.shares where member_id = m.id and status = 'Verified') then 'REGULAR SHARE' else 'MEMBERS SHARE' end, v_shares, o.share_price, 'Verified', null);
      update public.accounts set balance = a.balance + n.amount - v_shares * o.share_price where id = a.id;
      insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
      values ('notice:' || n.id || ':shares', encode(digest(a.id::text || '|shares|' || n.id::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'TXN-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'share_purchase', v_shares * o.share_price,
        a.balance + n.amount, a.balance + n.amount - v_shares * o.share_price, 'Internal', null, 'Completed', v_shares || ' shares bought in the app');
    end if;
  elsif n.purpose = 'shares' then
    insert into public.shares(member_id, account_id, branch_id, category, shares_count, unit_price, status, registered_by)
    values (m.id, a.id, a.branch_id, case when exists (select 1 from public.shares where member_id = m.id and status = 'Verified') then 'REGULAR SHARE' else 'MEMBERS SHARE' end, n.shares_count, o.share_price, 'Pending', null);
  end if;
  update public.payment_notices set status = 'accepted', transaction_id = v_tx, decided_at = now() where id = n.id;

  -- notify_users leaves out the person who acts, and here that is the member, so the message is written directly.
  insert into public.notifications(user_id, kind, title, body, ref_id)
  select m.user_id, x.k, x.t, x.b, n.id from (select case n.purpose when 'loan' then 'loan' else 'money' end as k,
      case n.purpose when 'loan' then 'Loan payment received' when 'shares' then 'Payment for shares received' when 'registration' then 'Your account is open' else 'Deposit received' end as t,
      'ETB ' || v_amt || case n.purpose when 'loan' then ' for loan ' || v_loan || '. ' when 'shares' then ' for ' || n.shares_count || case when o.app_auto then ' shares. The shares are yours. ' else ' shares. Vertex approves the shares next. ' end when 'registration' then ' received: ' || coalesce(v_shares, 0) || ' shares and your first saving in account ****' || right(a.account_number, 4) || '. ' else ' to account ****' || right(a.account_number, 4) || '. ' end || 'Ref ' || v_ref || '.' as b) x
  where m.user_id is not null and not exists (select 1 from public.notification_settings s where s.user_id = m.user_id and x.k = any(coalesce(s.muted, '{}')));
  perform public.notify_users(public.staff_who_can('finance.deposit', a.branch_id) || case when n.purpose = 'loan' then public.staff_who_can('loans.process_branch', a.branch_id) else '{}' end, 'waiting_tx', 'Payment from the app received',
    m.full_name || ', ETB ' || v_amt || case n.purpose when 'loan' then ' for loan ' || v_loan when 'shares' then ' for ' || n.shares_count || ' shares' when 'registration' then ' as first payment, the account is open. The ID check is still to do' else ' to savings' end || ' (' || v_ref || '). Booked without a bank.', n.id);
  perform set_config('vertex.app_service', '', true);
  return v_ref;
end; $$;

create or replace function public.register_and_pay(p jsonb, p_pay jsonb default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb; v_why text; v jsonb;
begin
  r := public.register_as_member(p);
  if p_pay is null or jsonb_typeof(p_pay) <> 'object' then return r || jsonb_build_object('paid', false); end if;
  begin
    v := public.send_payment_notice(p_pay || jsonb_build_object('purpose', 'registration'));
  exception when others then
    v_why := case when sqlstate in ('22023', '42501') then sqlerrm else 'The payment could not be saved' end;
  end;
  return r || jsonb_build_object('paid', v_why is null, 'why', v_why, 'open', coalesce(v->>'status' = 'accepted', false), 'tx_ref', v->>'tx_ref');
end; $$;

create or replace function public.app_settings()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('share_price', o.share_price, 'min_shares', o.min_shares, 'monthly', public.monthly_minimum(), 'payment_accounts', o.payment_accounts, 'terms', o.app_terms,
    'direct_pay', o.direct_pay, 'auto', o.app_auto, 'instant', o.instant_credit,
    -- For the receipt of the first payment, before the person has a sign-in. The website shows the same contacts.
    'org', jsonb_build_object('name', o.name, 'short_name', o.short_name, 'city', o.city, 'address', nullif(concat_ws(', ', nullif(btrim(o.subtown), ''), nullif(btrim(o.kebele), '')), ''), 'phones', o.phones, 'email', o.email, 'tin', o.tin, 'color', o.primary_color), 'max_deposit', (select max_amount from public.tx_rules where code = 'deposit'),
    'savings_rates', o.savings_rates, 'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'city', b.city) order by b.name) from public.branches b where b.is_active), '[]'::jsonb))
  from public.org_settings o where o.id;
$$;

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
    'member', jsonb_build_object('number', m.member_number, 'phone', m.phone, 'kyc', m.kyc_status, 'id_waiting', m.app_opened_at is not null, 'since', m.created_at, 'city', m.city, 'subcity', m.subcity,
      'nominee', m.nominee_name, 'nominee_relationship', case when m.kind = 'individual' then m.nominee_relationship else m.institution->>'contact_role' end, 'kind', m.kind, 'gender', m.gender, 'dob', m.date_of_birth, 'occupation', m.occupation, 'nominee_phone', m.nominee_phone, 'fan', m.fan is not null,
      'application', case when m.kyc_status in ('pending', 'kyc_waiting') then jsonb_build_object('shares', m.application->'purchased', 'monthly', m.application->'monthly') end, 'branch', (select name from public.branches where id = m.branch_id)),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category, 'balance', a.balance, 'reserved', a.reserved_fund,
        'rate', a.interest_rate, 'matures', a.matures_on, 'status', a.status) order by a.created_at) from public.accounts a where a.member_id = m.id), '[]'::jsonb),
    'saving', (select jsonb_build_object('monthly', s.monthly, 'behind', s.behind, 'months', s.months_behind) from public.saving_status(null, m.id) s where s.monthly > 0 or s.behind > 0),
    'shares', coalesce((select jsonb_agg(jsonb_build_object('count', s.shares_count, 'total', s.total_amount, 'status', s.status, 'at', s.created_at) order by s.created_at) from public.shares s where s.member_id = m.id), '[]'::jsonb),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'purpose', l.purpose, 'paid_out', l.disbursed_on,
        'next_due', case when l.status = 'Active' and l.disbursed_on is not null and l.outstanding_balance > 0 then (l.disbursed_on + make_interval(months => least(public.loan_months_due(l) + 1, l.term_months)))::date end, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 
        -- Of a loan paid out in parts, the app counts only the money the member already has.
        'principal', case when l.status in ('Active', 'Closed', 'Written off') then coalesce(l.paid_out, l.principal) else l.principal end, 'approved', l.principal, 'to_come', case when l.status = 'Active' then public.loan_to_come(l) else 0 end, 'rate', l.interest_rate,
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'overdue', case when l.status = 'Written off' then to_jsonb(l.outstanding_balance + l.interest_owed + l.penalty_owed) else public.loan_late(l)->'overdue' end,
        -- The member still owes a written-off loan, so the app shows it as an open, late loan.
        'status', case l.status when 'Written off' then 'Active' else l.status end, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'notices', coalesce((select jsonb_agg(n.j order by n.created_at desc) from (select x.created_at, jsonb_build_object('purpose', x.purpose, 'amount', x.amount, 'provider', x.provider, 'reference', x.reference,
        'status', x.status, 'reason', x.reason, 'at', x.created_at) j from public.payment_notices x where x.member_id = m.id order by x.created_at desc limit 20) n), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
end; $$;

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
    'needs', case when m.kind <> 'individual' then (select institution_rules->'docs' from public.org_settings where id) end, 'name', m.full_name, 'number', m.member_number, 'phone', m.phone, 'born', m.date_of_birth, 'status', m.kyc_status, 'app_opened', m.app_opened_at,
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

create or replace function public.work_waiting()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return '{}'::jsonb; end if;
  b := public.report_scope(null);
  return jsonb_build_object(
    'transactions', (select count(*) from public.transactions where status = 'Pending' and (b is null or branch_id = b)),
    'members', (select count(*) from public.members where (kyc_status in ('pending', 'kyc_waiting') or (kyc_status = 'verified' and app_opened_at is not null)) and (b is null or branch_id = b)),
    'accounts', (select count(*) from public.accounts where status in ('New', 'Pending') and (b is null or branch_id = b)),
    'shares', (select count(*) from public.shares where status = 'Pending' and (b is null or branch_id = b))
      + (select count(*) from public.share_requests where status = 'Pending' and pay_from <= public.business_today() and (b is null or branch_id = b)),
    'notices', (select count(*) from public.payment_notices where status = 'waiting' and (b is null or branch_id = b)),
    'transfers', (select count(*) from public.transfer_files where status = 'Pending' and (b is null or branch_id = b)),
    'loans_committee', (select count(*) from public.loans where status = 'Pending' and (b is null or branch_id = b)),
    'write_offs', (select count(*) from public.loan_write_offs where status = 'Pending' and (b is null or branch_id = b)),
    -- Not a task of today, so it is shown but does not light the menu.
    'loans_parts', (select count(*) from public.loans l where l.status = 'Active' and public.loan_to_come(l) > 0 and (b is null or l.branch_id = b)),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and (b is null or branch_id = b)));
end; $$;

/* ---------- instant credit ---------- */
-- Savings of the member's own times the level, at least the smallest limit, less what is still owed. Money that came
-- from a loan does not raise the limit.
create or replace function public.instant_limit(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.org_settings%rowtype; q record; v_reason text; v_limit numeric := 0; v_most numeric;
begin
  select * into o from public.org_settings where id;
  if not o.app_auto or not (o.instant_credit->>'on')::boolean then return null; end if;
  select * into q from public.credit_rows(null, p_member) limit 1;
  v_reason := case when not found then 'account' when q.reason in ('id', 'late') then q.reason
    when exists (select 1 from public.loans where member_id = p_member and status = 'Written off') then 'late' end;
  if v_reason is null then
    v_most := least((o.instant_credit->>'most')::numeric, coalesce((o.credit_rules->>'max_limit')::numeric, (o.instant_credit->>'most')::numeric));
    v_limit := greatest(0, floor((least(v_most, greatest((o.instant_credit->>'least')::numeric, (q.savings - q.owed) * q.times)) - q.owed) / 100) * 100);
  end if;
  return jsonb_build_object('limit', v_limit, 'reason', v_reason, 'rate', (o.instant_credit->>'rate')::numeric);
end; $$;
revoke all on function public.instant_limit(uuid) from public, anon, authenticated;

create or replace function public.take_instant_credit(p jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.members%rowtype; a public.accounts%rowtype; l public.loans%rowtype; t public.transactions%rowtype; c jsonb; v_amount numeric; v_months integer; v_key text; v_gate text; v_to text := coalesce(p->>'payout', ''); v_tx uuid; v_ref text; v_amt text;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if not found then raise exception 'Your sign-in is not linked to a member record yet. Please contact your branch' using errcode = '42501'; end if;
  if coalesce(p->>'key', '') !~ '^[A-Za-z0-9-]{8,40}$' then raise exception 'Please try again' using errcode = '22023'; end if;
  v_key := 'instant:' || m.id || ':' || (p->>'key');
  select * into t from public.transactions where idempotency_key = v_key;
  if found then return jsonb_build_object('tx_ref', t.tx_ref, 'amount', t.amount); end if;  -- the app asks again after a lost connection
  c := public.instant_limit(m.id);
  if c is null then raise exception 'Instant credit is switched off at the moment. Apply for a loan instead' using errcode = '22023'; end if;
  if c->>'reason' is not null then raise exception '%', case c->>'reason' when 'late' then 'Pay the late loan first' when 'id' then 'Your membership is not open yet' else 'Open your savings account first' end using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,9}$' or (p->>'amount')::numeric < 500 then raise exception 'The smallest instant credit is ETB 500' using errcode = '22023'; end if;
  v_amount := (p->>'amount')::numeric;
  if v_amount > (c->>'limit')::numeric then raise exception 'You can take up to ETB % now', to_char((c->>'limit')::numeric, 'FM999,999,999,990') using errcode = '22023'; end if;
  if coalesce(p->>'months', '') not in ('1', '3', '6', '12') then raise exception 'Choose 1, 3, 6 or 12 months' using errcode = '22023'; end if;
  v_months := (p->>'months')::integer;
  if p->>'provider' not in ('TB', 'CBE', 'CB') or p->>'provider' is null or v_to !~ (case p->>'provider' when 'CB' then '^[0-9]{13}$' else '^0[79][0-9]{8}$' end) then raise exception 'Check the phone or account number' using errcode = '22023'; end if;
  select * into a from public.accounts where member_id = m.id and status = 'Verified' and category <> 'Time Deposit' order by category <> 'Compulsory Saving', created_at limit 1 for update;
  if not found then raise exception 'You have no open savings account. Please contact your branch' using errcode = '22023'; end if;
  v_gate := public.payment_channel(p->>'provider');

  perform set_config('vertex.app_service', m.id::text, true);
  -- requested_by stays empty: nobody of the staff entered or approved it.
  insert into public.loans(member_id, account_id, branch_id, product_type, principal, interest_rate, term_months, outstanding_balance, status, purpose, policy_notes, requested_by, from_app)
  values (m.id, a.id, a.branch_id, 'Instant Credit', v_amount, (c->>'rate')::numeric, v_months, v_amount, 'Approved', 'Instant credit from the app', '["Given by the app within the instant credit limit, without a committee"]', null, true) returning * into l;
  update public.accounts set balance = a.balance + v_amount, updated_at = now() where id = a.id;
  update public.loans set status = 'Active', disbursement_gateway = 'Internal', paid_out = v_amount where id = l.id returning * into l;
  v_ref := 'LN-' || upper(substr(gen_random_uuid()::text, 1, 8));
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
  values (v_key, encode(digest(l.id::text || '|' || v_amount::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, v_ref, 'loan_disbursement', v_amount, a.balance, a.balance + v_amount, 'Internal', null, 'Completed',
    'Instant credit. ' || v_gate || ' of the member: ****' || right(v_to, 4)) returning id into v_tx;
  insert into public.loan_payouts(loan_id, tx_id, part_no, amount, paid_on, month_no) values (l.id, v_tx, 1, v_amount, public.business_today(), 0);
  perform set_config('vertex.app_service', '', true);
  l.loan_number := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8)));

  v_amt := to_char(v_amount, 'FM999,999,999,990.00');
  perform public.tell_member(m.user_id, 'loan', 'Instant credit received', 'ETB ' || v_amt || ' is in account ****' || right(a.account_number, 4) || '. Loan ' || l.loan_number || ', ' || v_months || case when v_months = 1 then ' month' else ' months' end || '. Ref ' || v_ref || '.', l.id);
  perform public.notify_users(public.staff_who_can('loans.process_branch', a.branch_id), 'waiting_loan', 'Instant credit taken in the app', m.full_name || ', ETB ' || v_amt || ' (' || l.loan_number || '). Paid out by the app, nothing to approve.', l.id);
  return jsonb_build_object('tx_ref', v_ref, 'amount', v_amount, 'loan', l.loan_number);
end; $$;
revoke all on function public.take_instant_credit(jsonb) from public, anon;
grant execute on function public.take_instant_credit(jsonb) to authenticated;

create or replace function public.my_credit()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_member uuid; c jsonb; v jsonb;
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'This sign-in is not active. Please contact your branch' using errcode = '42501'; end if;
  select id into v_member from public.members where user_id = auth.uid();
  select credit_rules into c from public.org_settings where id;
  if v_member is null or not (c->>'on')::boolean then return null; end if;
  -- The place of the member among all members; nothing about the others leaves the server.
  select to_jsonb(x) - 'member_id' into v from (select q.*, rank() over (order by q.points desc, q.savings desc) as rank, count(*) over () as members from public.credit_rows(null, null) q) x where x.member_id = v_member;
  c := c || jsonb_build_object('instant', public.instant_limit(v_member));
  return coalesce(v, jsonb_build_object('points', 0, 'level', 'Bronze', 'times', c->'bronze_times', 'credit_limit', 0, 'reason', 'account'))
    || jsonb_build_object('silver_from', c->'silver_from', 'gold_from', c->'gold_from', 'min_months', c->'min_months', 'benefits', c->'benefits', 'instant', c->'instant',
      'full', jsonb_build_object('start', 10 * (c->>'start')::numeric, 'shares', 10 * (c->>'shares')::numeric, 'time', 10 * (c->>'time')::numeric, 'regular', 10 * (c->>'regular')::numeric, 'balance', 10 * (c->>'balance')::numeric, 'repay', 10 * (c->>'repay')::numeric),
      'photo', (select storage_path from public.kyc_documents where member_id = v_member and doc_type = 'photo' and status <> 'rejected' order by created_at desc limit 1));
end; $$;

/* ---------- money to another member ---------- */
create table if not exists public.member_lookups (id bigint generated always as identity primary key, user_id uuid not null, at timestamptz not null default now());
create index if not exists idx_member_lookups on public.member_lookups(user_id, at desc);
alter table public.member_lookups enable row level security;
revoke all on public.member_lookups from public, anon, authenticated;
grant select, insert, update, delete on public.member_lookups to service_role;

-- Finds the receiver by member number, account number, phone or the full name, never by a part of it. Without a question it
-- gives the people the member sent money to before. At most 60 questions an hour, so nobody can read the list of members.
create or replace function public.find_member(p_q text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; q text := lower(regexp_replace(btrim(coalesce(p_q, '')), '\s+', ' ', 'g')); d text := replace(q, ' ', ''); v_ids uuid[];
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid();
  if not found or not (select app_auto from public.org_settings where id) then return '[]'; end if;
  if length(q) > 120 then return '[]'; end if;
  if q = '' then
    select array_agg(member_id order by at desc) into v_ids from (
      select c.member_id, max(c.created_at) as at from public.transactions t join public.transactions c on c.idempotency_key = regexp_replace(t.idempotency_key, ':dr$', ':cr')
      where t.member_id = m.id and t.tx_type = 'transfer' and t.idempotency_key like 'app:%:dr' and c.member_id <> m.id group by 1 order by 2 desc limit 4) x;
  else
    if (select count(*) from public.member_lookups where user_id = auth.uid() and at > now() - interval '1 hour') >= 60 then raise exception 'Too many searches. Please try again later' using errcode = '22023'; end if;
    delete from public.member_lookups where user_id = auth.uid() and at < now() - interval '1 day';
    insert into public.member_lookups(user_id) values (auth.uid());
    select array_agg(id) into v_ids from (select x.id from public.members x where x.id <> m.id and (lower(x.member_number) = d
      or (d ~ '^(\+?251|0)?[79][0-9]{8}$' and right(public.digits(x.phone), 9) = right(public.digits(d), 9))
      or (q ~ '\S \S' and lower(regexp_replace(btrim(x.full_name), '\s+', ' ', 'g')) = q)
      or exists (select 1 from public.accounts a where a.member_id = x.id and a.account_number = d)) limit 3) y;
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('to', a.id, 'name', x.full_name, 'number', x.member_number, 'branch', b.name, 'account', case when a.account_number = d then a.account_number else '****' || right(a.account_number, 4) end) order by u.n)
    from unnest(v_ids) with ordinality u(id, n) join public.members x on x.id = u.id and x.kyc_status = 'verified' join public.branches b on b.id = x.branch_id
    cross join lateral (select id, account_number from public.accounts where member_id = x.id and status = 'Verified' and category <> 'Time Deposit' order by account_number = d desc, category <> 'Compulsory Saving', created_at limit 1) a), '[]');
end; $$;

create or replace function public.send_to_member(p jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.members%rowtype; a public.accounts%rowtype; r public.accounts%rowtype; v_amount numeric; v_tx uuid;
begin
  perform public.require_customer();
  if not (select app_auto from public.org_settings where id) then raise exception 'Transfers in the app are switched off. Please visit your branch' using errcode = '22023'; end if;
  select * into m from public.members where user_id = auth.uid();
  if not found or m.kyc_status <> 'verified' then raise exception 'Your membership is not open yet' using errcode = '42501'; end if;
  if coalesce(p->>'key', '') !~ '^[A-Za-z0-9-]{8,40}$' then raise exception 'Please try again' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' or (p->>'amount')::numeric <= 0 then raise exception 'Enter the amount' using errcode = '22023'; end if;
  v_amount := (p->>'amount')::numeric;
  begin
    select * into a from public.accounts where id = (p->>'from')::uuid and member_id = m.id;
    select * into r from public.accounts where id = (p->>'to')::uuid and member_id <> m.id and category <> 'Time Deposit';
  exception when invalid_text_representation then null; end;
  if a.id is null then raise exception 'You have no open savings account. Please contact your branch' using errcode = '22023'; end if;
  if r.id is null then raise exception 'Choose who gets the money' using errcode = '22023'; end if;
  if (select kyc_status from public.members where id = r.member_id) <> 'verified' then raise exception 'This member cannot receive money now' using errcode = '22023'; end if;
  perform set_config('vertex.app_service', m.id::text, true);
  v_tx := public.transfer_between_accounts('app:' || m.id || ':' || (p->>'key'), a.id, r.id, v_amount);
  perform set_config('vertex.app_service', '', true);
  return (select jsonb_build_object('tx_ref', tx_ref, 'amount', amount) from public.transactions where id = v_tx);
end; $$;

/* ---------- a further saving account ---------- */
create or replace function public.open_saving_account(p_category text, p_wish text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; a public.accounts%rowtype;
begin
  perform public.require_customer();
  if not (select app_auto from public.org_settings where id) then raise exception 'Your branch opens accounts. Please write to your branch' using errcode = '22023'; end if;
  select * into m from public.members where user_id = auth.uid() for update;
  if not found or m.kyc_status <> 'verified' then raise exception 'Your membership is not open yet' using errcode = '42501'; end if;
  if p_category is null or p_category not in ('Compulsory Saving', 'Voluntary Saving', 'Regular Saving', 'Kids Saving', 'Time Deposit') then raise exception 'Choose the kind of account' using errcode = '22023'; end if;
  if m.kind <> 'individual' and p_category = 'Kids Saving' then raise exception 'Kids Saving is for persons. Choose another account' using errcode = '22023'; end if;
  if (select count(*) from public.accounts where member_id = m.id and status <> 'Closed') >= 8 then raise exception 'You have 8 accounts already. Please ask your branch' using errcode = '22023'; end if;
  insert into public.accounts(member_id, branch_id, account_number, category, account_type, status, opened_by)
  values (m.id, m.branch_id, nextval('public.account_number_seq')::text, p_category, case when m.kind = 'individual' then 'Personal' else 'Company' end, 'Verified', null) returning * into a;
  perform public.notify_users(public.staff_who_can('branch.approve', m.branch_id), 'waiting_account', 'Account opened in the app', m.full_name || ', ' || p_category || ' (' || a.account_number || ').' || coalesce(' ' || left(nullif(btrim(p_wish), ''), 200), ''), a.id);
  return jsonb_build_object('id', a.id, 'number', a.account_number);
end; $$;
revoke all on function public.find_member(text), public.send_to_member(jsonb), public.open_saving_account(text, text) from public, anon;
grant execute on function public.find_member(text), public.send_to_member(jsonb), public.open_saving_account(text, text) to authenticated;

/* ---------- first payments made before this change ---------- */
-- They were saved and waited for the ID check. Now they open the account, as in the app.
do $$ declare n record; begin
  for n in select p.id from public.payment_notices p join public.members m on m.id = p.member_id where p.direct and p.purpose = 'registration' and p.status = 'waiting' and m.kyc_status in ('pending', 'kyc_waiting') order by p.created_at loop
    begin perform public.finish_direct_payment(n.id);
    exception when others then raise warning 'First payment % stays with the branch: %', n.id, sqlerrm; end;
  end loop;
end $$;
