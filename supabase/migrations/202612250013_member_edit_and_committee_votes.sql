-- Changing the details of a person after registration, and the number of credit committee votes as a setting.

/* ---------- details of a person ---------- */
-- The heirs receive the savings, so a change of them is checked by a second person, like a change of the name.
-- Runs before trg_protect_member_columns (alphabetical), which reads this setting for the one member.
create or replace function public.recheck_changed_heirs()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or new.kind <> 'individual' then return new; end if;
  if (new.nominee_name, new.nominee_relationship, new.nominee_phone, new.application->'heirs') is distinct from (old.nominee_name, old.nominee_relationship, old.nominee_phone, old.application->'heirs') then
    if new.kyc_status is distinct from old.kyc_status then raise exception 'Change the heirs and the ID check one after the other' using errcode = '22023'; end if;
    perform set_config('vertex.member_recheck', new.id::text, true);
  end if;
  return new;
end; $$;
revoke execute on function public.recheck_changed_heirs() from public, anon, authenticated;
drop trigger if exists trg_member_heirs on public.members;
create trigger trg_member_heirs before update on public.members for each row execute function public.recheck_changed_heirs();

create or replace function public.save_member_details(p_id uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_branch uuid; v_app jsonb; v_heirs jsonb := '[]'; v_old jsonb; h jsonb; k text; v text; v_total numeric := 0; v_dob date; v_was text;
  v_name text := regexp_replace(btrim(coalesce(p->>'full_name', '')), '\s+', ' ', 'g'); v_phone text; v_type text := btrim(coalesce(p->>'id_type', '')); v_no text := btrim(coalesce(p->>'id_number', '')); v_fan text;
begin
  select branch_id into v_branch from public.current_active_profile() where role <> 'customer';
  select * into m from public.members where id = p_id and kind = 'individual' for update;
  if m.id is null or not (public.is_super_admin() or (m.branch_id = v_branch and public.has_permission('members.update_branch'))) then
    raise exception 'You are not allowed to change this member' using errcode = '42501';
  end if;
  if m.user_id = auth.uid() or exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id = m.id) then
    raise exception 'This is your own membership, so another officer must change it' using errcode = '42501';
  end if;
  if m.updated_at is distinct from (p->>'version')::timestamptz then raise exception 'Somebody changed this member in the meantime. Close this window and open it again' using errcode = '22023'; end if;
  for k, v in select key, value from jsonb_each_text(p) where key <> 'heirs' loop
    if length(v) > 160 then raise exception 'One of the answers is too long' using errcode = '22023'; end if;
  end loop;

  if v_name !~ '\S+ \S+' then raise exception 'Enter the full name, with the father''s name' using errcode = '22023'; end if;
  if coalesce(p->>'gender', '') not in ('', 'Male', 'Female') then raise exception 'Choose the gender' using errcode = '22023'; end if;
  begin v_dob := nullif(p->>'date_of_birth', '')::date; exception when others then raise exception 'Check the date of birth' using errcode = '22023'; end;
  if v_dob < date '1900-01-01' or v_dob > public.business_today() then raise exception 'Check the date of birth' using errcode = '22023'; end if;
  -- The same number written in another way is not a change.
  v_phone := case when btrim(p->>'phone') = m.phone or public.sms_phone(p->>'phone') = public.sms_phone(m.phone) then m.phone else '0' || right(public.sms_phone(p->>'phone'), 9) end;
  if v_phone is null then raise exception 'Enter a valid Ethiopian mobile number' using errcode = '22023'; end if;

  if v_no = coalesce(m.fan, m.fin, m.id_number, '') and (v_type = coalesce(m.id_type, '') or v_no = '') then
    v_fan := m.fan; v_no := m.id_number; v_type := coalesce(m.id_type, '');
  elsif v_type = 'Fayda NID' then
    v_fan := regexp_replace(v_no, '[\s-]', '', 'g'); v_no := null;
    if v_fan !~ '^[0-9]{16}$' then raise exception 'The Fayda number (FAN) has 16 digits' using errcode = '22023'; end if;
  elsif v_type = '' or length(v_no) < 3 then raise exception 'Enter the ID type and the ID number' using errcode = '22023';
  end if;

  if jsonb_typeof(coalesce(p->'heirs', '[]')) <> 'array' or jsonb_array_length(coalesce(p->'heirs', '[]')) > 6 then raise exception 'A member can name up to 6 heirs' using errcode = '22023'; end if;
  for h in select x from jsonb_array_elements(coalesce(p->'heirs', '[]')) x loop
    if length(h::text) > 700 then raise exception 'One of the answers is too long' using errcode = '22023'; end if;
    if btrim(coalesce(h->>'name', '')) = '' or btrim(coalesce(h->>'rel', '')) = '' then raise exception 'Each heir needs a name and a relationship' using errcode = '22023'; end if;
    if coalesce(btrim(h->>'share'), '') <> '' then
      if h->>'share' !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$' then raise exception 'Check the shares of the heirs' using errcode = '22023'; end if;
      v_total := v_total + (h->>'share')::numeric;
    end if;
    v_heirs := v_heirs || jsonb_build_array((select jsonb_object_agg(key, btrim(value)) from jsonb_each_text(h) where key in ('name', 'rel', 'share', 'phone', 'region', 'woreda') and btrim(value) <> ''));
  end loop;
  if v_total > 100 then raise exception 'The shares of the heirs are more than 100 percent' using errcode = '22023'; end if;

  -- What was asked for at registration (shares, fees, witnesses, signature) stays as it was signed.
  v_app := coalesce(m.application, '{}');
  foreach k in array array['edu', 'mar', 'work', 'issue', 'expiry', 'kebele', 'house', 'email', 'pobox', 'efn', 'efa', 'egf', 'ecity', 'eworeda', 'ephone', 'eemail'] loop
    if p ? k then v_app := v_app - k || case when btrim(p->>k) <> '' then jsonb_build_object(k, btrim(p->>k)) else '{}'::jsonb end; end if;
  end loop;
  h := v_heirs->0;
  v_old := case when jsonb_array_length(coalesce(v_app->'heirs', '[]')) > 0 then v_app->'heirs' when m.nominee_name = 'Not given' then '[]'
    else jsonb_build_array(jsonb_build_object('name', m.nominee_name, 'rel', m.nominee_relationship, 'phone', case when m.nominee_phone = 'Not given' then '' else m.nominee_phone end)) end;
  -- An unchanged list keeps the old values, so it does not ask for a new check.
  if p->'heirs' is not null and v_heirs is distinct from coalesce((select jsonb_agg((select jsonb_object_agg(key, btrim(value)) from jsonb_each_text(x) where btrim(value) <> '')) from jsonb_array_elements(v_old) x), '[]') then
    v_app := case when h is null then v_app - 'heirs' else v_app || jsonb_build_object('heirs', v_heirs) end;
    m.nominee_name := coalesce(h->>'name', 'Not given'); m.nominee_phone := coalesce(h->>'phone', 'Not given');
    m.nominee_relationship := case when h->>'rel' ~* '\y(spouse|wife|husband)\y' then 'Spouse' when h->>'rel' ~* '\y(father|mother|parents?)\y' then 'Parent' when h->>'rel' ~* '\y(brother|sister|siblings?)\y' then 'Sibling'
      when h->>'rel' ~* '\y(son|daughter|child|children)\y' then 'Child' else 'Other' end;
  end if;

  v_was := m.kyc_status;
  update public.members set full_name = v_name, gender = nullif(p->>'gender', ''), date_of_birth = v_dob, phone = v_phone, occupation = nullif(btrim(p->>'occupation'), ''),
    city = coalesce(nullif(btrim(p->>'city'), ''), 'Not given'), subcity = coalesce(nullif(btrim(p->>'subcity'), ''), 'Not given'), woreda = nullif(btrim(p->>'woreda'), ''),
    id_type = nullif(v_type, ''), id_number = v_no, fan = v_fan, fin = case when v_fan is distinct from m.fan then null else m.fin end, application = nullif(v_app, '{}'),
    nominee_name = m.nominee_name, nominee_relationship = m.nominee_relationship, nominee_phone = m.nominee_phone, updated_at = clock_timestamp()
  where id = p_id returning kyc_status into v;
  return jsonb_build_object('status', v, 'recheck', v_was = 'verified' and v <> 'verified');
end; $$;

/* ---------- credit committee ---------- */
alter table public.approval_policies drop constraint if exists approval_policies_quorum_check;
alter table public.approval_policies add constraint approval_policies_quorum_check check (required_quorum between 1 and 15) not valid;
drop trigger if exists trg_audit on public.approval_policies;
create trigger trg_audit after update on public.approval_policies for each row execute function public.write_audit_log('Committee rule');

create or replace function public.save_committee_votes(p_votes integer)
returns void language plpgsql security definer set search_path = public as $$
declare v_no text;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if p_votes is null or p_votes not between 2 and 15 then raise exception 'The committee needs between 2 and 15 votes' using errcode = '22023'; end if;
  -- Nobody votes again on a loan that already has enough votes, so it would stay open for ever.
  lock table public.loan_committee_votes in share mode;
  select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) into v_no from public.loans l join public.loan_committee_votes v on v.loan_id = l.id
    where l.status = 'Pending' group by l.id having greatest(count(*) filter (where v.vote = 'approve'), count(*) filter (where v.vote = 'reject')) >= p_votes limit 1;
  if v_no is not null then raise exception 'Loan % already has this many votes. Let the committee decide it first', v_no using errcode = '22023'; end if;
  insert into public.approval_policies(policy_key, required_quorum, updated_by, updated_at) values ('default_high_value', p_votes, auth.uid(), now())
    on conflict (policy_key) do update set required_quorum = excluded.required_quorum, updated_by = excluded.updated_by, updated_at = now();
end; $$;

revoke execute on function public.save_member_details(uuid, jsonb), public.save_committee_votes(integer) from public, anon;
grant execute on function public.save_member_details(uuid, jsonb), public.save_committee_votes(integer) to authenticated;

-- As before, and the sex counts as identity too, because it sets the interest rate of a loan.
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

  v_changed := (new.full_name, new.date_of_birth, new.gender, new.phone, new.fan, new.fin, new.id_type, new.id_number, new.institution)
    is distinct from (old.full_name, old.date_of_birth, old.gender, old.phone, old.fan, old.fin, old.id_type, old.id_number, old.institution);
  -- A checking officer may write down an ID number the registering officer left out.
  v_fills_gap := old.kyc_status <> 'verified' and old.registered_by is not null and old.registered_by <> auth.uid()
    and coalesce(btrim(old.fan), '') = '' and coalesce(btrim(old.fin), '') = '' and coalesce(btrim(old.id_number), '') = ''
    and (new.full_name, new.date_of_birth, new.gender, new.phone, new.institution) is not distinct from (old.full_name, old.date_of_birth, old.gender, old.phone, old.institution);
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
