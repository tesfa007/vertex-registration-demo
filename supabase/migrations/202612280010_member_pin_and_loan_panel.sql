-- A 6-digit PIN for members of the mobile app, neutral loan messages, and the loan panel of the staff.
-- Safe to run again.

-- 1. The PIN. Only its hash is kept, in a table that no browser can read.
create table if not exists public.member_pins (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  pin_hash text not null, tries integer not null default 0, closed_until timestamptz, set_at timestamptz not null default now(),
  kept_password text, pass_hash text);
create table if not exists public.member_pin_codes (
  member_id uuid primary key references public.members(id) on delete cascade,
  code_hash text not null, created_by uuid, expires_at timestamptz not null);
alter table public.member_pins enable row level security;
alter table public.member_pin_codes enable row level security;
revoke all on public.member_pins, public.member_pin_codes from public, anon, authenticated;
grant all on public.member_pins, public.member_pin_codes to service_role;
create index if not exists members_phone_end on public.members (right(regexp_replace(phone, '\D', '', 'g'), 9));

create or replace function public.pin_ok(p_pin text) returns boolean language sql immutable set search_path = public as $$
  select coalesce(p_pin ~ '^[0-9]{6}$' and p_pin !~ '^(.)\1{5}$' and position(p_pin in '01234567890') = 0 and position(p_pin in '09876543210') = 0, false);
$$;

-- The member of a phone number or member number, only when it is exactly one with a sign-in.
create or replace function public.pin_member(p_login text) returns uuid language plpgsql stable security definer set search_path = public as $$
declare v text := upper(regexp_replace(coalesce(p_login, ''), '[\s().-]', '', 'g')); v_id uuid; v_n integer;
begin
  select m.id into v_id from public.members m where upper(m.member_number) = v and m.user_id is not null;
  if found then return v_id; end if;
  if v !~ '^(\+?251|00251|0)?[79][0-9]{8}$' then return null; end if;
  select count(*), (array_agg(m.id))[1] into v_n, v_id from public.members m where right(regexp_replace(m.phone, '\D', '', 'g'), 9) = right(v, 9) and m.user_id is not null;
  return case when v_n = 1 then v_id end;
end $$;

-- The sign-in of a phone number, a member number or the email of a customer.
create or replace function public.pin_user(p_login text) returns uuid language plpgsql stable security definer set search_path = public as $$
begin
  if position('@' in coalesce(p_login, '')) > 0 then return (select p.id from auth.users u join public.profiles p on p.id = u.id and p.role = 'customer' where lower(u.email) = lower(btrim(p_login)) limit 1); end if;
  return (select m.user_id from public.members m where m.id = public.pin_member(p_login));
end $$;

-- One try. After 5 wrong tries in a row the PIN closes for 15 minutes, after 10 until a new PIN is made.
-- Answers instead of raising, because an error would also undo the count.
create or replace function public.pin_try(p_user uuid, p_pin text) returns text language plpgsql security definer set search_path = public, extensions as $$
declare r public.member_pins%rowtype;
begin
  select * into r from public.member_pins where user_id = p_user for update;
  if not found then return 'wrong'; end if;
  if r.closed_until > now() then return case when r.tries >= 10 then 'closed' else 'wait' end; end if;
  if coalesce(p_pin, '') ~ '^[0-9]{6}$' and r.pin_hash = crypt(p_pin, r.pin_hash) then
    update public.member_pins set tries = 0, closed_until = null where user_id = p_user; return 'ok';
  end if;
  update public.member_pins set tries = tries + 1, closed_until = case when tries + 1 >= 10 then 'infinity' when tries + 1 = 5 then now() + interval '15 minutes' end where user_id = p_user returning * into r;
  return case when r.tries >= 10 then 'closed' when r.closed_until > now() then 'wait' else 'wrong' end;
end $$;

create or replace function public.my_pin() returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('set', exists (select 1 from public.member_pins where user_id = auth.uid()), 'length', 6);
$$;

-- The first PIN needs a sign-in. A change needs the old PIN, or a sign-in with a link from the email in the last 15 minutes.
create or replace function public.set_my_pin(p_pin text, p_old text default null) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v text; v_link boolean;
begin
  perform public.require_customer();
  if not public.pin_ok(p_pin) then return jsonb_build_object('ok', false, 'field', 'new', 'error', 'Use 6 digits that are not easy to guess, so not 123456 or 111111'); end if;
  if exists (select 1 from public.member_pins where user_id = auth.uid()) then
    v_link := exists (select 1 from jsonb_array_elements(case jsonb_typeof(auth.jwt()->'amr') when 'array' then auth.jwt()->'amr' else '[]' end) a
      where jsonb_typeof(a) = 'object' and a->>'method' in ('otp', 'recovery', 'magiclink') and to_timestamp((a->>'timestamp')::numeric) > now() - interval '15 minutes');
    if not v_link then
      v := public.pin_try(auth.uid(), p_old);
      if v <> 'ok' then return jsonb_build_object('ok', false, 'field', 'old', 'state', v, 'error', case v when 'wrong' then 'The current PIN is not correct' when 'wait' then 'Too many wrong tries. Try again in 15 minutes' else 'This PIN is closed after too many wrong tries. Sign out and press Forgot PIN' end); end if;
      if p_old = p_pin then return jsonb_build_object('ok', false, 'field', 'new', 'error', 'Choose a PIN different from the current one'); end if;
    end if;
  end if;
  insert into public.member_pins(user_id, pin_hash) values (auth.uid(), crypt(p_pin, gen_salt('bf', 10)))
  on conflict (user_id) do update set pin_hash = excluded.pin_hash, tries = 0, closed_until = null, set_at = now();
  return jsonb_build_object('ok', true);
end $$;

-- Confirms a payment or a request inside the app.
create or replace function public.check_my_pin(p_pin text) returns text language plpgsql security definer set search_path = public as $$
begin
  perform public.require_customer();
  return public.pin_try(auth.uid(), p_pin);
end $$;

-- Sign-in with phone or member number and PIN. A correct PIN opens the sign-in for one single password that nobody sees;
-- pin_signed_in() puts the own password of the member back at once.
create or replace function public.pin_sign_in(p_login text, p_pin text) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_user uuid := public.pin_user(p_login); v text; v_email text; v_now text; v_pass text; v_hash text;
begin
  v := case when v_user is null then 'wrong' else public.pin_try(v_user, p_pin) end;
  if v <> 'ok' then return jsonb_build_object('ok', false, 'state', v); end if;
  if not exists (select 1 from public.profiles where id = v_user and role = 'customer' and account_status = 'active') then return jsonb_build_object('ok', false, 'state', 'off'); end if;
  select email, encrypted_password into v_email, v_now from auth.users where id = v_user for update;
  v_pass := encode(gen_random_bytes(24), 'hex'); v_hash := crypt(v_pass, gen_salt('bf', 10));
  update public.member_pins set kept_password = case when pass_hash is not null and pass_hash = v_now then kept_password else v_now end, pass_hash = v_hash where user_id = v_user;
  update auth.users set encrypted_password = v_hash where id = v_user;
  return jsonb_build_object('ok', true, 'email', v_email, 'pass', v_pass);
end $$;

create or replace function public.pin_signed_in() returns void language plpgsql security definer set search_path = public as $$
declare r public.member_pins%rowtype;
begin
  select * into r from public.member_pins where user_id = auth.uid() for update;
  if r.pass_hash is null then return; end if;
  update auth.users set encrypted_password = r.kept_password where id = auth.uid() and encrypted_password = r.pass_hash;
  update public.member_pins set kept_password = null, pass_hash = null where user_id = auth.uid();
end $$;

-- 2. Forgotten PIN without an email: the branch checks the ID and gives a code. It works once, for 24 hours.
create or replace function public.create_member_pin_code(p_member uuid) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.members%rowtype; v_set constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; b bytea := gen_random_bytes(8); v text := ''; v_until timestamptz := now() + interval '24 hours';
begin
  m := public.app_access_member(p_member);
  if m.user_id is null then raise exception 'This customer does not use the mobile app yet' using errcode = '22023'; end if;
  for i in 0..7 loop v := v || substr(v_set, get_byte(b, i) % length(v_set) + 1, 1); end loop;
  insert into public.member_pin_codes(member_id, code_hash, created_by, expires_at) values (m.id, encode(digest(v, 'sha256'), 'hex'), auth.uid(), v_until)
  on conflict (member_id) do update set code_hash = excluded.code_hash, created_by = excluded.created_by, expires_at = excluded.expires_at;
  perform public.log_app_access(m, 'Code for a new PIN created', '{}'::jsonb);
  perform public.tell_member(m.user_id, 'account', 'A new PIN was asked for', 'A code for a new PIN was given out at your branch. If you did not ask for it, call us at once.', m.id);
  return jsonb_build_object('code', left(v, 4) || '-' || right(v, 4), 'expires_at', v_until);
end $$;

create or replace function public.pin_from_code(p_login text, p_code text, p_pin text) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_member uuid := public.pin_member(p_login); v_user uuid;
begin
  if not public.pin_ok(p_pin) then return jsonb_build_object('ok', false, 'error', 'Use 6 digits that are not easy to guess, so not 123456 or 111111'); end if;
  delete from public.member_pin_codes where member_id = v_member and expires_at > now()
    and code_hash = encode(digest(upper(regexp_replace(coalesce(p_code, ''), '[\s-]', '', 'g')), 'sha256'), 'hex');
  if not found then return jsonb_build_object('ok', false, 'error', 'The number or the code is not correct, or the code has expired'); end if;
  select user_id into v_user from public.members where id = v_member;
  insert into public.member_pins(user_id, pin_hash) values (v_user, crypt(p_pin, gen_salt('bf', 10)))
  on conflict (user_id) do update set pin_hash = excluded.pin_hash, tries = 0, closed_until = null, set_at = now();
  perform public.tell_member(v_user, 'account', 'Your PIN was changed', 'If this was not you, call us at once.', v_member);
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.pin_ok(text), public.pin_member(text), public.pin_user(text), public.pin_try(uuid, text), public.my_pin(), public.set_my_pin(text, text), public.check_my_pin(text), public.pin_sign_in(text, text), public.pin_signed_in(), public.create_member_pin_code(uuid), public.pin_from_code(text, text, text) from public, anon, authenticated;
grant execute on function public.my_pin(), public.set_my_pin(text, text), public.check_my_pin(text), public.pin_signed_in(), public.create_member_pin_code(uuid) to authenticated;
grant execute on function public.pin_sign_in(text, text), public.pin_from_code(text, text, text) to anon, authenticated;

-- 3. Messages to a member name the bank only, never a person, a role or a department.
CREATE OR REPLACE FUNCTION public.take_instant_credit(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m public.members%rowtype; a public.accounts%rowtype; l public.loans%rowtype; c jsonb; v_amount numeric; v_months integer; v_key text; v_to text := coalesce(p->>'payout', ''); v_no text;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if not found then raise exception 'Your sign-in is not linked to a member record yet. Please contact your branch' using errcode = '42501'; end if;
  if coalesce(p->>'key', '') !~ '^[A-Za-z0-9-]{8,40}$' then raise exception 'Please try again' using errcode = '22023'; end if;
  v_key := 'instant:' || m.id || ':' || (p->>'key');
  select * into l from public.loans where request_key = v_key;
  if found then return jsonb_build_object('id', l.id, 'status', l.status, 'amount', l.principal); end if;  -- the app asks again after a lost connection
  c := public.instant_limit(m.id);
  if c is null then raise exception 'Instant credit is switched off at the moment. Apply for a loan instead' using errcode = '22023'; end if;
  if c->>'reason' is not null then raise exception '%', case c->>'reason' when 'late' then 'Pay the late loan first' when 'id' then 'Your membership is not open yet' when 'check' then 'Finish your ID check first' else 'Open your savings account first' end using errcode = '22023'; end if;
  if (c->>'waiting')::boolean then raise exception 'Your last request is still waiting for a decision' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,9}$' or (p->>'amount')::numeric < (c->>'smallest')::numeric then raise exception 'The smallest instant credit is ETB %', to_char((c->>'smallest')::numeric, 'FM999,999,990') using errcode = '22023'; end if;
  v_amount := (p->>'amount')::numeric;
  if v_amount > (c->>'limit')::numeric then raise exception 'You can take up to ETB % now', to_char((c->>'limit')::numeric, 'FM999,999,999,990') using errcode = '22023'; end if;
  if coalesce(p->>'months', '') not in ('1', '3', '6', '12') then raise exception 'Choose 1, 3, 6 or 12 months' using errcode = '22023'; end if;
  v_months := (p->>'months')::integer;
  if p->>'provider' not in ('TB', 'CBE', 'CB') or p->>'provider' is null or v_to !~ (case p->>'provider' when 'CB' then '^[0-9]{13}$' else '^0[79][0-9]{8}$' end) then raise exception 'Check the phone or account number' using errcode = '22023'; end if;
  select * into a from public.accounts where member_id = m.id and status = 'Verified' and category <> 'Time Deposit' order by category <> 'Compulsory Saving', created_at limit 1;
  if not found then raise exception 'You have no open savings account. Please contact your branch' using errcode = '22023'; end if;
  insert into public.loans(member_id, account_id, branch_id, product_type, principal, interest_rate, term_months, outstanding_balance, status, purpose, policy_notes, requested_by, from_app, request_key, payout_note)
  values (m.id, a.id, m.branch_id, 'Instant Credit', v_amount, (c->>'rate')::numeric, v_months, v_amount, 'Pending', 'Instant credit from the app', '[]', null, true, v_key, public.payment_channel(p->>'provider') || ' ****' || right(v_to, 4)) returning * into l;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8)));
  perform public.tell_member(m.user_id, 'loan', 'Credit request sent', 'ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' (' || v_no || '). We are checking your request and send you the answer here.', l.id);
  perform public.notify_users(case when cardinality(public.credit_deciders(m.branch_id)) > 0 then public.credit_deciders(m.branch_id)
    else array(select id from public.profiles where role = 'super_admin' and account_status = 'active') end, 'waiting_loan', 'Instant credit to approve', m.full_name || ', ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' for ' || v_months || case when v_months = 1 then ' month' else ' months' end || ' (' || v_no || '). ' || case when cardinality(public.credit_deciders(m.branch_id)) > 0 then 'The branch approves first.' else 'Nobody in the branch can decide, so a Super Admin must.' end, l.id);
  return jsonb_build_object('id', l.id, 'status', 'Pending', 'amount', v_amount, 'loan', v_no);
end; $function$;
CREATE OR REPLACE FUNCTION public.decide_instant_credit(p_loan uuid, p_yes boolean, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare l public.loans%rowtype; m public.members%rowtype; a public.accounts%rowtype; c jsonb; v_super boolean := public.is_super_admin(); v_branch boolean; v_note text := btrim(coalesce(p_note, '')); v_no text; v_amt text; v_tx uuid; v_ref text; v_one boolean; v_stage text;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into l from public.loans where id = p_loan and product_type = 'Instant Credit' and from_app for update;
  if not found or not (v_super or public.decides_for_branch(l.branch_id) or public.is_general_manager() or public.may_pay_loan(l.branch_id)) then raise exception 'You cannot decide on this request. The branch approves first, then the General Manager, then Finance pays' using errcode = '42501'; end if;
  if l.status <> 'Pending' then raise exception 'This request was already decided' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse the request' using errcode = '22023'; end if;
  v_branch := l.branch_approved_at is null;
  v_stage := case when v_branch then 'branch' when l.gm_approved_at is null then 'manager' else 'finance' end;
  if v_stage = 'branch' and not (v_super or public.decides_for_branch(l.branch_id)) then raise exception 'The branch of the member approves this request first' using errcode = '42501'; end if;
  if v_stage = 'manager' and not (public.is_general_manager() or public.super_stands_in()) then raise exception 'The branch has approved this request. The General Manager decides now' using errcode = '42501'; end if;
  if v_stage = 'finance' and not public.may_pay_loan(l.branch_id) then raise exception 'The General Manager has approved this request. Finance pays it out now' using errcode = '42501'; end if;
  select * into m from public.members where id = l.member_id for update;
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id) then raise exception 'This is your own request, so another person must decide' using errcode = '42501'; end if;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); v_amt := to_char(l.principal, 'FM999,999,999,990.00');

  if not p_yes then
    if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.loans set status = 'Rejected', decision_note = v_note where id = l.id;
    perform public.tell_member(m.user_id, 'loan', 'Credit request not approved', 'ETB ' || v_amt || ' (' || v_no || '). ' || v_note, l.id);
    return jsonb_build_object('status', 'Rejected');
  end if;

  if v_stage = 'manager' and l.branch_approved_by = public.second_person() then raise exception 'You gave the approval of the branch, so another person must give the next one' using errcode = '42501'; end if;
  if v_stage = 'finance' and public.second_person() in (l.branch_approved_by, l.gm_approved_by) then raise exception 'You approved this request, so another person must pay it out' using errcode = '42501'; end if;
  if m.kyc_status <> 'verified' or m.app_opened_at is not null then raise exception 'Check the ID of this member first' using errcode = '22023'; end if;
  c := public.instant_limit(m.id);
  if c is null then raise exception 'Instant credit is switched off in Admin, Transactions' using errcode = '22023'; end if;
  if c->>'reason' is not null then raise exception '%', case c->>'reason' when 'late' then 'This member has a late loan' else 'This member has no open savings account' end using errcode = '22023'; end if;
  if l.principal > (c->>'limit')::numeric then raise exception 'The limit of this member is ETB % now, so this request cannot be approved', to_char((c->>'limit')::numeric, 'FM999,999,999,990') using errcode = '22023'; end if;

  -- While all rights are open, one approval of a Super Admin is the step of the branch and of the General Manager. Paying stays a step of its own.
  v_one := v_stage = 'branch' and public.super_stands_in();
  if v_stage = 'branch' then
    update public.loans set branch_approved_by = auth.uid(), branch_approved_at = now() where id = l.id;
    if not v_one then
      perform public.tell_general_manager('Instant credit of ' || m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). The branch approved it.', l.id);
      return jsonb_build_object('status', 'Pending', 'stage', 'manager');
    end if;
  end if;
  if v_stage = 'manager' or v_one then
    update public.loans set gm_approved_by = auth.uid(), gm_approved_at = now(), approved_by = auth.uid() where id = l.id;
    perform public.tell_member(m.user_id, 'loan', 'Your credit is approved', 'ETB ' || v_amt || ' (' || v_no || '). Vertex SACCO approved your request. The money comes to your savings account next.', l.id);
    perform public.tell_loan_payers(l.branch_id, 'Instant credit of ' || m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). The General Manager approved it.', l.id);
    return jsonb_build_object('status', 'Pending', 'stage', 'finance');
  end if;

  select * into a from public.accounts where id = l.account_id for update;
  if a.status <> 'Verified' then raise exception 'The savings account of this member is not open (%)', a.status using errcode = '22023'; end if;
  perform set_config('vertex.app_service', m.id::text, true);
  update public.accounts set balance = a.balance + l.principal, updated_at = now() where id = a.id;
  update public.loans set status = 'Approved', policy_notes = jsonb_build_array('Approved by the branch and the General Manager. Step ' || (c->>'step') || ' of ' || (c->>'steps') || ', limit ETB ' || to_char((c->>'top')::numeric, 'FM999,999,999,990')) where id = l.id;
  update public.loans set status = 'Active', disbursement_gateway = 'Internal', paid_out = l.principal where id = l.id;
  v_ref := 'LN-' || upper(substr(gen_random_uuid()::text, 1, 8));
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
  values ('instant:' || l.id, encode(digest(l.id::text || '|' || l.principal::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, v_ref, 'loan_disbursement', l.principal, a.balance, a.balance + l.principal, 'Internal', auth.uid(), 'Completed',
    'Instant credit' || coalesce('. ' || l.payout_note || ' of the member', '')) returning id into v_tx;
  insert into public.loan_payouts(loan_id, tx_id, part_no, amount, paid_on, month_no, paid_by) values (l.id, v_tx, 1, l.principal, public.business_today(), 0, auth.uid());
  perform set_config('vertex.app_service', '', true);
  perform public.tell_member(m.user_id, 'loan', 'Instant credit received', 'ETB ' || v_amt || ' is in account ****' || right(a.account_number, 4) || '. Loan ' || v_no || ', ' || l.term_months || case when l.term_months = 1 then ' month' else ' months' end
    || '. First payment on ' || to_char(public.business_today() + make_interval(months => 1), 'FMDD Mon YYYY') || case when l.term_months > 1 then ', then every month' else '' end || '. Ref ' || v_ref || '.', l.id);
  perform public.notify_users(public.credit_deciders(l.branch_id), 'waiting_loan', 'Instant credit paid out', m.full_name || ', ETB ' || v_amt || ' (' || v_no || ').', l.id);
  return jsonb_build_object('status', 'Active', 'tx', v_tx, 'tx_ref', v_ref);
end; $function$;
CREATE OR REPLACE FUNCTION public.decide_loan_manager(p_loan uuid, p_yes boolean, p_note text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare l public.loans%rowtype; m public.members%rowtype; v_note text := btrim(coalesce(p_note, '')); v_no text; v_amt text;
begin
  if not (public.is_general_manager() or public.super_stands_in()) then raise exception 'Only the General Manager can decide on this step' using errcode = '42501'; end if;
  select * into l from public.loans where id = p_loan for update;
  if not found or l.status <> 'Approved' then raise exception 'The credit committee must approve this loan first' using errcode = '22023'; end if;
  if l.gm_approved_at is not null then raise exception 'This loan was already approved. Finance pays it out now' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse the loan' using errcode = '22023'; end if;
  select * into m from public.members where id = l.member_id;
  if l.requested_by = public.second_person() then raise exception 'You entered this loan application, so another person must decide' using errcode = '42501'; end if;
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id) then raise exception 'This is your own loan, so another person must decide' using errcode = '42501'; end if;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); v_amt := to_char(l.principal, 'FM999,999,999,990.00');
  if not p_yes then
    if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.loans set status = 'Rejected', decision_note = v_note where id = l.id;
    perform public.notify_users(array[l.requested_by], 'result', 'Loan refused by the General Manager', m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). ' || v_note, l.id);
    perform public.notify_users(array[m.user_id], 'loan', 'Your loan was not approved', 'Request ' || v_no || ' of ETB ' || v_amt || '. ' || v_note, l.id);
    perform public.queue_event_sms('loan.request.rejected', l.member_id, l.branch_id, l.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', to_char(now() at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI')));
    return 'Rejected';
  end if;
  update public.loans set gm_approved_by = auth.uid(), gm_approved_at = now() where id = l.id;
  perform public.tell_loan_payers(l.branch_id, m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). The General Manager approved it.', l.id);
  perform public.notify_users(array[l.requested_by], 'result', 'Loan approved', m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). Finance pays it out now.', l.id);
  perform public.notify_users(array[m.user_id], 'loan', 'Your loan is approved', 'Vertex SACCO approved your request ' || v_no || ' of ETB ' || v_amt || '. The money comes to your account next.', l.id);
  perform public.queue_event_sms('loan.request.approved', l.member_id, l.branch_id, l.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', to_char(now() at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI')));
  return 'Approved';
end; $function$;
CREATE OR REPLACE FUNCTION public.tell_people()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_name text; v_login uuid; v_event text; v_title text; v_text text; v_acc text; v_day text := to_char(now() at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI'); v_amt text; v_old text; v_no text;
begin
  if tg_op = 'UPDATE' then v_old := case when tg_table_name = 'members' then to_jsonb(old)->>'kyc_status' else to_jsonb(old)->>'status' end; end if;
  if tg_table_name = 'members' then
    if tg_op = 'INSERT' and new.kyc_status in ('pending', 'kyc_waiting') then
      perform public.notify_users(public.staff_who_can('kyc.verify_branch', new.branch_id), 'waiting_member', 'New member to verify', new.full_name || ' waits for the ID check.', new.id);
    elsif tg_op = 'UPDATE' and new.kyc_status is distinct from v_old and new.kyc_status in ('verified', 'rejected') then
      perform public.notify_users(array[new.registered_by], 'result', case new.kyc_status when 'verified' then 'Member verified' else 'Member rejected' end, new.full_name || case new.kyc_status when 'verified' then ' passed the ID check.' else ' did not pass the ID check.' end, new.id);
      perform public.notify_users(array[new.user_id], 'account', case new.kyc_status when 'verified' then 'You are verified' else 'Your ID check was not accepted' end, case new.kyc_status when 'verified' then 'Your membership is active. Member number ' || coalesce(new.member_number, '') || '.' else 'Please contact your branch.' end, new.id);
      if new.kyc_status = 'verified' then perform public.queue_event_sms('member.registration.verified', new.id, new.branch_id, new.id, jsonb_build_object('date', v_day)); end if;
    end if;
    return null;
  end if;

  select full_name, user_id into v_name, v_login from public.members where id = new.member_id;
  if tg_table_name = 'accounts' then
    v_acc := '****' || right(new.account_number, 4);
    if tg_op = 'INSERT' and new.status in ('New', 'Pending') then
      perform public.notify_users(public.staff_who_can('branch.approve', new.branch_id), 'waiting_account', 'New account to approve', v_name || ', ' || new.category || '.', new.id);
    elsif new.status = 'Verified' and v_old in ('New', 'Pending') then
      perform public.notify_users(array[v_login], 'account', 'Your account is open', new.category || ' account ' || v_acc || ' is ready to use.', new.id);
      perform public.queue_event_sms('member.account.opened', new.member_id, new.branch_id, new.id, jsonb_build_object('account_number', v_acc, 'date', v_day));
    end if;
  elsif tg_table_name = 'shares' then
    v_amt := to_char(new.total_amount, 'FM999,999,999,990.00');
    if tg_op = 'INSERT' and new.status = 'Pending' then
      perform public.notify_users(public.staff_who_can('branch.approve', new.branch_id), 'waiting_account', 'Share request to approve', v_name || ', ETB ' || v_amt || '.', new.id);
    elsif tg_op = 'UPDATE' and v_old = 'Pending' and new.status in ('Verified', 'Rejected') then
      perform public.notify_users(array[new.registered_by], 'result', case new.status when 'Verified' then 'Share request approved' else 'Share request rejected' end, v_name || ', ETB ' || v_amt || '.', new.id);
    end if;
  elsif tg_table_name = 'loans' then
    if new.from_app and new.product_type = 'Instant Credit' then return null; end if;
    v_amt := to_char(new.principal, 'FM999,999,999,990.00'); v_no := coalesce(new.loan_number, 'LN-' || upper(left(new.id::text, 8)));
    if tg_op = 'INSERT' and new.status = 'Pending' then
      if new.from_app then perform public.tell_member(v_login, 'loan', 'Loan request received', 'Request ' || v_no || ' of ETB ' || v_amt || '. We are checking it and send you the answer here.', new.id); end if;
      perform public.notify_users((select coalesce(array_agg(user_id), '{}') from public.committee_members where is_active and branch_id = new.branch_id) || public.staff_who_can('-', new.branch_id),
        'waiting_loan', 'Loan request for the committee', v_name || ', ETB ' || v_amt || ' (' || v_no || ').', new.id);
    elsif tg_op = 'UPDATE' and v_old = 'Pending' and new.status in ('Approved', 'Rejected') then
      if new.status = 'Approved' then
        -- The answer for the member comes after the step of the General Manager.
        perform public.tell_general_manager(v_name || ', ETB ' || v_amt || ' (' || v_no || '). The credit committee approved it.', new.id);
        perform public.notify_users(array[new.requested_by], 'result', 'Loan approved by the committee', v_name || ', ETB ' || v_amt || ' (' || v_no || '). The General Manager decides now.', new.id);
        return null;
      end if;
      perform public.notify_users(array[new.requested_by], 'result', 'Loan rejected', v_name || ', ETB ' || v_amt || ' (' || v_no || ').', new.id);
      perform public.notify_users(array[v_login], 'loan', 'Your loan was not approved', 'Request ' || v_no || ' of ETB ' || v_amt || '.', new.id);
      perform public.queue_event_sms('loan.request.rejected', new.member_id, new.branch_id, new.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', v_day));
    end if;
  else -- transactions
    v_amt := to_char(new.amount, 'FM999,999,999,990.00');
    if new.status = 'Pending' and tg_op = 'INSERT' then
      perform public.notify_users(public.staff_who_can('branch.approve', new.branch_id), 'waiting_tx', initcap(replace(new.tx_type, '_', ' ')) || ' to authorize', v_name || ', ETB ' || v_amt || ' (' || new.tx_ref || ').', new.id);
    elsif tg_op = 'UPDATE' and v_old = 'Pending' and new.status in ('Completed', 'Rejected') then
      perform public.notify_users(array[new.maker_id], 'result', initcap(replace(new.tx_type, '_', ' ')) || case new.status when 'Completed' then ' approved' else ' rejected' end, v_name || ', ETB ' || v_amt || ' (' || new.tx_ref || ').', new.id);
    end if;
    if new.status = 'Completed' and (tg_op = 'INSERT' or v_old = 'Pending') then
      select '****' || right(account_number, 4) into v_acc from public.accounts where id = new.account_id;
      select e, t into v_event, v_title from (values ('deposit', 'transaction.deposit.completed', 'Deposit received'), ('withdrawal', 'transaction.withdrawal.completed', 'Withdrawal paid'),
        ('share_purchase', 'transaction.shares.purchased', 'Shares bought'), ('loan_disbursement', 'loan.payout.completed', 'Loan paid to your account'), ('loan_repayment', 'loan.repayment.completed', 'Loan repayment received'),
        ('fee', null, 'Fee charged'), ('loan_interest', null, 'Loan interest paid'), ('savings_interest', null, 'Interest added to your savings'), ('dividend', null, 'Dividend paid to you'), ('share_refund', null, 'Money for your shares'), ('reversal', null, 'Correction on your account')) x(k, e, t) where k = new.tx_type;
      if new.tx_type = 'transfer' then
        v_event := case when new.balance_after > new.balance_before then 'transaction.transfer.received' else 'transaction.transfer.sent' end;
        v_title := case when new.balance_after > new.balance_before then 'Transfer received' else 'Transfer sent' end;
      end if;
      perform public.notify_users(case when new.idempotency_key like 'instant:%' then '{}' else array[v_login] end, case when new.tx_type like 'loan%' then 'loan' else 'money' end, v_title, 'ETB ' || v_amt || ', account ' || v_acc || '. Ref ' || new.tx_ref || '.', new.id);
      if v_event is not null then
        perform public.queue_event_sms(v_event, new.member_id, new.branch_id, new.id, jsonb_build_object('amount', v_amt, 'account_number', v_acc,
          'balance', to_char(new.balance_after, 'FM999,999,999,990.00'), 'reference', new.tx_ref, 'date', v_day));
      end if;
    end if;
  end if;
  return null;
exception when others then
  raise warning 'Notification not created for % %: %', tg_table_name, new.id, sqlerrm;
  return null;
end; $function$;
CREATE OR REPLACE FUNCTION public.confirm_app_member(p_member uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  perform public.notify_users(array[m.user_id], 'account', 'Your ID is checked', 'Your ID check is finished. Thank you.', m.id);
end; $function$;

-- The copy of all data leaves out the PINs, like the other one-time codes.
CREATE OR REPLACE FUNCTION public.make_backup()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '60s'
AS $function$
declare t text; v jsonb; v_tables jsonb := '{}'; v_rows jsonb := '{}'; v_total bigint := 0; v_logins jsonb;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can download a backup' using errcode = '42501'; end if;
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r' and c.relname not in ('member_link_codes', 'member_link_attempts', 'staff_devices', 'member_pins', 'member_pin_codes') order by 1 loop
    execute format('select coalesce(jsonb_agg(to_jsonb(x)), ''[]'') from public.%I x', t) into v;
    v_tables := v_tables || jsonb_build_object(t, v); v_rows := v_rows || jsonb_build_object(t, jsonb_array_length(v)); v_total := v_total + jsonb_array_length(v);
  end loop;
  -- Who signs in with which email. Passwords stay on the server.
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'email', email)), '[]') into v_logins from auth.users;
  insert into public.audit_logs(actor_id, actor_name, actor_role, action, entity, reference, branch_id, changes)
    select id, full_name, role, 'Backup downloaded', 'Backup', v_total || ' records', branch_id, '{}' from public.profiles where id = auth.uid();
  return jsonb_build_object('kind', 'vertex-backup', 'version', 1, 'made_at', now(), 'records', v_total, 'rows', v_rows, 'logins', v_logins,
    'numbers', (select jsonb_object_agg(sequencename, last_value) from pg_sequences where schemaname = 'public' and last_value is not null), 'tables', v_tables);
end; $function$;

-- Messages that members already have are worded the same way.
update public.notifications n set title = 'Your request is being checked', body = regexp_replace(n.body, '(The General Manager (decides|looks at it) next\.)', 'You get the answer here.')
  from public.profiles p where p.id = n.user_id and p.role = 'customer' and n.title in ('Your branch approved your credit', 'The committee approved your loan');
update public.notifications n set body = replace(replace(n.body, 'Your branch looks at it first, then the General Manager, and Finance pays it. You get a message about every step.', 'We are checking your request and send you the answer here.'), 'Finance pays it to your', 'The money comes to your')
  from public.profiles p where p.id = n.user_id and p.role = 'customer' and n.kind = 'loan' and (n.body like '%General Manager%' or n.body like '%Finance pays%');

-- 4. The loan panel of the staff: every request that is not paid out yet, the step it is at, and who is next.
create or replace function public.loan_panel() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; v_super boolean := public.is_super_admin(); v_gm boolean := public.is_general_manager(); v_in boolean := public.super_stands_in(); v_seat boolean; v_branch boolean; v_pay boolean; v_quorum integer;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  v_seat := exists (select 1 from public.committee_members where user_id = auth.uid() and is_active);
  v_branch := public.decides_for_branch(me.branch_id); v_pay := public.has_permission('finance.disburse_loan');
  if not (v_super or v_gm or v_seat or v_branch or v_pay) then return jsonb_build_object('on', false, 'list', '[]'::jsonb); end if;
  select required_quorum into v_quorum from public.approval_policies where policy_key = 'default_high_value';
  return jsonb_build_object('on', true, 'quorum', coalesce(v_quorum, 2), 'list', coalesce((select jsonb_agg(to_jsonb(y) order by y.can desc, y.at) from (
    select x.id, coalesce(x.loan_number, 'LN-' || upper(left(x.id::text, 8))) as number, m.full_name as member, m.member_number, b.name as branch, x.product_type as product, x.principal as amount, x.term_months as months, x.created_at as at, x.from_app, x.instant, x.stage,
      (select count(*) from public.loan_committee_votes v where v.loan_id = x.id and v.vote = 'approve') as votes,
      (select coalesce(jsonb_agg(s.full_name order by s.full_name), '[]') from public.profiles s where s.account_status = 'active' and s.id = any(case x.stage when 'branch' then public.credit_deciders(x.branch_id)
        when 'committee' then array(select c.user_id from public.committee_members c where c.is_active and c.branch_id = x.branch_id and not exists (select 1 from public.loan_committee_votes v where v.loan_id = x.id and v.voter_id = c.user_id))
        when 'manager' then array[public.active_general_manager()] else public.loan_payers(x.branch_id) end)) as people,
      case when m.user_id = public.second_person() or exists (select 1 from public.staff_settings z where z.user_id = public.second_person() and z.member_id = m.id) then false
        else case x.stage when 'branch' then v_super or public.decides_for_branch(x.branch_id)
        when 'committee' then (v_super or (v_seat and x.branch_id = me.branch_id)) and x.requested_by is distinct from coalesce(public.second_person(), '00000000-0000-0000-0000-000000000000') and not exists (select 1 from public.loan_committee_votes v where v.loan_id = x.id and v.voter_id = auth.uid())
        when 'manager' then v_gm or v_in else public.may_pay_loan(x.branch_id) end end as can
    from (select l.*, l.product_type = 'Instant Credit' and l.from_app as instant, case when l.status = 'Pending' and not (l.product_type = 'Instant Credit' and l.from_app) then 'committee'
        when l.status = 'Pending' and l.branch_approved_at is null then 'branch' when l.gm_approved_at is null then 'manager' else 'finance' end as stage
      from public.loans l where l.status in ('Pending', 'Approved')) x join public.members m on m.id = x.member_id left join public.branches b on b.id = x.branch_id
    where v_super or v_gm or (x.branch_id = me.branch_id and (v_seat or v_branch or v_pay)) or public.may_pay_loan(x.branch_id)
    order by x.created_at limit 200) y), '[]'::jsonb));
end $$;
revoke all on function public.loan_panel() from public, anon;
grant execute on function public.loan_panel() to authenticated;
