-- Customers of the mobile app: apply for membership, connect an existing membership with a one-time code
-- from the branch, and read their own accounts. Idempotent: safe to re-run.

/* ---------- permission ---------- */
insert into public.permission_catalog (permission, module, label, sort) values
  ('members.app_access', 'Registration', 'Connect or disconnect the mobile app of a customer', 14)
on conflict (permission) do update set module = excluded.module, label = excluded.label, sort = excluded.sort;
insert into public.role_permissions (role, permission) values
  ('staff_officer', 'members.app_access'), ('customer_service_officer', 'members.app_access'), ('branch_manager', 'members.app_access')
on conflict do nothing;

/* ---------- tables: only the functions below read them ---------- */
create table if not exists public.member_link_codes (
  member_id uuid primary key references public.members(id) on delete cascade,
  code_hash text not null unique,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create table if not exists public.member_link_attempts (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  at timestamptz not null default now()
);
create index if not exists idx_member_link_attempts on public.member_link_attempts(user_id, at);
do $$ declare t text; begin
  foreach t in array array['member_link_codes', 'member_link_attempts'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
  end loop;
end $$;

/* ---------- members: the login changes only through connect_member and disconnect_member ---------- */
create or replace function public.protect_member_columns()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_super boolean;
begin
  -- Server-side work (migrations, SQL editor, service_role) has no signed-in user.
  if auth.uid() is null then return new; end if;
  v_super := public.is_super_admin();

  if tg_op = 'INSERT' then
    -- Empty when a customer applied without an officer.
    new.registered_by := case when new.user_id = auth.uid() then null else auth.uid() end;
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

  if new.kyc_status is distinct from old.kyc_status then
    if not v_super then
      if not public.has_permission('kyc.verify_branch') then
        raise exception 'You do not have permission to change KYC status' using errcode = '42501';
      end if;
      if old.registered_by = auth.uid() or old.user_id = auth.uid() then
        raise exception 'You registered this member, so another officer must verify the KYC' using errcode = '42501';
      end if;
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

-- A customer applies through register_as_member, which checks the details. Writing the row directly allowed
-- any member number and unchecked values, so that part of the rule is removed. Staff rules are unchanged.
drop policy if exists "members_insert_scoped" on public.members;
create policy "members_insert_scoped" on public.members for insert to authenticated
  with check (
    (
      public.has_permission('members.create_branch')
      and branch_id = (select branch_id from public.current_active_profile())
      and kyc_status = 'pending'
    )
    or public.is_super_admin()
  );

/* ---------- customer side ---------- */
create or replace function public.require_customer()
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile() where role = 'customer') then
    raise exception 'Sign in with a customer account first' using errcode = '42501';
  end if;
end; $$;

create or replace function public.register_as_member(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_phone text := public.sms_phone(p->>'phone'); v_nphone text := public.sms_phone(p->>'nominee_phone');
  v_name text := regexp_replace(btrim(coalesce(p->>'full_name', '')), '\s+', ' ', 'g');
  v_fan text := nullif(regexp_replace(coalesce(p->>'fan', ''), '[\s-]', '', 'g'), '');
  v_dob date; v_branch uuid; k text; m public.members%rowtype;
begin
  perform public.require_customer();
  if exists (select 1 from public.members where user_id = auth.uid()) then
    raise exception 'You already have a membership or an application' using errcode = '22023';
  end if;
  foreach k in array array['full_name', 'occupation', 'city', 'subcity', 'woreda', 'nominee_name'] loop
    if length(coalesce(p->>k, '')) > 120 then raise exception 'One of the answers is too long' using errcode = '22023'; end if;
  end loop;
  if v_name !~ '\S+ \S+' then raise exception 'Enter your full name, with your father''s name' using errcode = '22023'; end if;
  if v_phone is null then raise exception 'Enter a valid Ethiopian mobile number' using errcode = '22023'; end if;
  if coalesce(p->>'gender', '') not in ('Male', 'Female') then raise exception 'Choose your gender' using errcode = '22023'; end if;
  begin v_dob := (p->>'date_of_birth')::date; v_branch := (p->>'branch_id')::uuid;
  exception when others then raise exception 'Check the date of birth and the branch' using errcode = '22023'; end;
  if v_dob is null or v_dob < date '1900-01-01' then raise exception 'Enter your date of birth' using errcode = '22023'; end if;
  if v_dob > public.business_today() - interval '18 years' then raise exception 'You must be 18 or older to apply in the app. Please visit a branch' using errcode = '22023'; end if;
  if v_fan is not null and v_fan !~ '^[0-9]{16}$' then raise exception 'The Fayda number (FAN) has 16 digits' using errcode = '22023'; end if;
  if btrim(coalesce(p->>'city', '')) = '' or btrim(coalesce(p->>'subcity', '')) = '' then raise exception 'Enter your city and sub-city' using errcode = '22023'; end if;
  if btrim(coalesce(p->>'nominee_name', '')) = '' or v_nphone is null then raise exception 'Enter the name and a valid mobile number of your nominee' using errcode = '22023'; end if;
  if coalesce(p->>'nominee_relationship', '') not in ('Spouse', 'Parent', 'Sibling', 'Child', 'Other') then raise exception 'Choose how your nominee is related to you' using errcode = '22023'; end if;
  if not exists (select 1 from public.branches where id = v_branch and is_active) then raise exception 'Choose a branch' using errcode = '22023'; end if;

  -- 'phone' and the ID text tell the officer that nothing was checked yet.
  insert into public.members(user_id, branch_id, channel, fan, id_type, full_name, gender, date_of_birth, occupation, phone, city, subcity, woreda,
    nominee_name, nominee_relationship, nominee_phone, kyc_status)
  values (auth.uid(), v_branch, 'phone', v_fan, 'Mobile app, not checked', v_name, p->>'gender', v_dob, nullif(btrim(p->>'occupation'), ''),
    '0' || right(v_phone, 9), btrim(p->>'city'), btrim(p->>'subcity'), nullif(btrim(p->>'woreda'), ''),
    btrim(p->>'nominee_name'), p->>'nominee_relationship', '0' || right(v_nphone, 9), 'pending')
  returning * into m;
  return jsonb_build_object('member_number', m.member_number);
end; $$;

-- Wrong codes are returned, not raised, so that the attempt stays recorded.
create or replace function public.connect_member(p_code text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.member_link_codes%rowtype; m public.members%rowtype;
begin
  perform public.require_customer();
  if exists (select 1 from public.members where user_id = auth.uid()) then
    raise exception 'You already have a membership or an application' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text, 7));
  if (select count(*) from public.member_link_attempts where user_id = auth.uid() and at > now() - interval '1 hour') >= 5 then
    return jsonb_build_object('ok', false, 'error', 'Too many wrong codes. Try again in one hour, or ask your branch.');
  end if;
  select * into c from public.member_link_codes
    where code_hash = encode(digest(upper(regexp_replace(coalesce(p_code, ''), '[\s-]', '', 'g')), 'sha256'), 'hex') and expires_at > now() for update;
  if found then select * into m from public.members where id = c.member_id and user_id is null and kyc_status <> 'rejected' for update; end if;
  if m.id is null then
    insert into public.member_link_attempts(user_id) values (auth.uid());
    return jsonb_build_object('ok', false, 'error', 'This code is not correct, or it has expired. Ask your branch for a new one.');
  end if;
  perform set_config('vertex.member_link', m.id::text, true);
  update public.members set user_id = auth.uid() where id = m.id;
  perform set_config('vertex.member_link', '', true);
  delete from public.member_link_codes where member_id = m.id;
  delete from public.member_link_attempts where user_id = auth.uid();
  perform public.notify_users(array[c.created_by], 'result', 'Mobile app connected', m.full_name || ' (' || coalesce(m.member_number, '') || ') connected the mobile app.', m.id);
  return jsonb_build_object('ok', true, 'member_number', m.member_number);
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
      'nominee', m.nominee_name, 'nominee_relationship', m.nominee_relationship, 'branch', (select name from public.branches where id = m.branch_id)),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category, 'balance', a.balance, 'reserved', a.reserved_fund,
        'rate', a.interest_rate, 'status', a.status) order by a.created_at) from public.accounts a where a.member_id = m.id), '[]'::jsonb),
    'shares', coalesce((select jsonb_agg(jsonb_build_object('count', s.shares_count, 'total', s.total_amount, 'status', s.status, 'at', s.created_at) order by s.created_at) from public.shares s where s.member_id = m.id), '[]'::jsonb),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'principal', l.principal, 'rate', l.interest_rate,
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'status', l.status, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
end; $$;

/* ---------- staff side ---------- */
create or replace function public.app_access_member(p_member uuid)
returns public.members language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype;
begin
  select * into m from public.members where id = p_member;
  if not found or not (public.is_super_admin() or (public.has_permission('members.app_access') and m.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'You do not have permission to change the mobile app access of this customer' using errcode = '42501';
  end if;
  return m;
end; $$;

create or replace function public.member_app_status(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype;
begin
  m := public.app_access_member(p_member);
  return jsonb_build_object('name', m.full_name, 'number', m.member_number, 'kyc', m.kyc_status, 'linked', m.user_id is not null,
    'email', (select u.email from auth.users u where u.id = m.user_id),
    'code_until', (select expires_at from public.member_link_codes where member_id = m.id and expires_at > now()));
end; $$;

create or replace function public.log_app_access(m public.members, p_action text, p_changes jsonb)
returns void language sql security definer set search_path = public as $$
  insert into public.audit_logs(actor_id, actor_name, actor_role, action, entity, record_id, reference, branch_id, changes)
  select p.id, p.full_name, p.role, p_action, 'Mobile app access', m.id::text, m.member_number, m.branch_id, p_changes from public.profiles p where p.id = auth.uid();
$$;

create or replace function public.create_member_link_code(p_member uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.members%rowtype; v_set constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; b bytea := gen_random_bytes(8); v text := ''; v_until timestamptz := now() + interval '24 hours';
begin
  m := public.app_access_member(p_member);
  if m.user_id is not null then raise exception 'This customer already uses the mobile app. Disconnect it first' using errcode = '22023'; end if;
  if m.kyc_status = 'rejected' then raise exception 'This customer was rejected' using errcode = '22023'; end if;
  for i in 0..7 loop v := v || substr(v_set, get_byte(b, i) % length(v_set) + 1, 1); end loop;
  insert into public.member_link_codes(member_id, code_hash, created_by, created_at, expires_at)
  values (m.id, encode(digest(v, 'sha256'), 'hex'), auth.uid(), now(), v_until)
  on conflict (member_id) do update set code_hash = excluded.code_hash, created_by = excluded.created_by, created_at = now(), expires_at = excluded.expires_at;
  perform public.log_app_access(m, 'Mobile app code created', '{}'::jsonb);
  return jsonb_build_object('code', left(v, 4) || '-' || right(v, 4), 'expires_at', v_until);
end; $$;

create or replace function public.disconnect_member(p_member uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype;
begin
  m := public.app_access_member(p_member);
  if m.user_id is null then raise exception 'This customer does not use the mobile app' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'Write the reason' using errcode = '22023'; end if;
  perform set_config('vertex.member_link', m.id::text, true);
  update public.members set user_id = null where id = m.id;
  perform set_config('vertex.member_link', '', true);
  perform public.log_app_access(m, 'Mobile app disconnected', jsonb_build_object('reason', jsonb_build_object('from', null, 'to', left(btrim(p_reason), 300))));
end; $$;

revoke execute on function public.require_customer(), public.app_access_member(uuid), public.log_app_access(public.members, text, jsonb) from public, anon, authenticated;
revoke execute on function public.register_as_member(jsonb), public.connect_member(text), public.my_account(), public.member_app_status(uuid),
  public.create_member_link_code(uuid), public.disconnect_member(uuid, text) from public, anon;
grant execute on function public.register_as_member(jsonb), public.connect_member(text), public.my_account(), public.member_app_status(uuid),
  public.create_member_link_code(uuid), public.disconnect_member(uuid, text) to authenticated;
