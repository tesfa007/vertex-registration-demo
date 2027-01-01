-- Money reserved by hand, people who may act for a member, a yearly budget, the second check by the Head Office, and more details of a member.
-- Reserved: counts at once, a second person confirms it. Ending it needs two people too. Representatives and budgets count only after the approval.
-- Idempotent: safe to re-run.

alter table public.org_settings add column if not exists budget_rules jsonb not null default '{"over": "warn", "near": 90}';

create table if not exists public.account_holds (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'HLD-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  account_id uuid not null references public.accounts(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  kind text not null check (kind in ('Court order', 'Tax office', 'Asked by the member', 'Wrong payment', 'Dispute', 'Other')),
  paper text not null,
  reason text not null,
  until_day date,
  status text not null default 'Pending' check (status in ('Pending', 'Active', 'Refused', 'Ended')),
  asked_by uuid references public.profiles(id) on delete set null,
  asked_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  end_asked_by uuid references public.profiles(id) on delete set null,
  end_asked_at timestamptz,
  end_note text,
  ended_by uuid references public.profiles(id) on delete set null,
  ended_at timestamptz
);
create index if not exists idx_account_holds_account on public.account_holds(account_id) where status in ('Pending', 'Active');
create index if not exists idx_account_holds_member on public.account_holds(member_id);

create table if not exists public.member_representatives (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'REP-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  member_id uuid not null references public.members(id) on delete cascade,
  branch_id uuid not null references public.branches(id) on delete restrict,
  full_name text not null,
  relation text not null,
  phone text not null,
  id_type text not null,
  id_number text not null,
  may_withdraw boolean not null default false,
  may_transfer boolean not null default false,
  day_limit numeric(14,2) not null check (day_limit > 0),
  from_day date not null,
  until_day date not null,
  file_id uuid not null references public.member_files(id) on delete restrict,
  status text not null default 'Pending' check (status in ('Pending', 'Active', 'Refused', 'Ended')),
  asked_by uuid references public.profiles(id) on delete set null,
  asked_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  ended_by uuid references public.profiles(id) on delete set null,
  ended_at timestamptz,
  end_note text,
  check (until_day > from_day), check (may_withdraw or may_transfer)
);
create index if not exists idx_member_representatives_member on public.member_representatives(member_id);
create table if not exists public.representative_payments (
  tx_id uuid primary key references public.transactions(id) on delete restrict,
  representative_id uuid not null references public.member_representatives(id) on delete restrict,
  day date not null,
  by_id uuid references public.profiles(id) on delete set null,
  at timestamptz not null default now()
);
create index if not exists idx_representative_payments_day on public.representative_payments(representative_id, day);

create table if not exists public.year_budgets (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'BUD-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  branch_id uuid not null references public.branches(id) on delete restrict,
  starts_on date not null,
  lines jsonb not null,
  note text,
  status text not null default 'Pending' check (status in ('Pending', 'Approved', 'Refused', 'Replaced')),
  prepared_by uuid references public.profiles(id) on delete set null,
  prepared_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text
);
create unique index if not exists year_budgets_waiting on public.year_budgets(branch_id, starts_on) where status = 'Pending';
create unique index if not exists year_budgets_approved on public.year_budgets(branch_id, starts_on) where status = 'Approved';

create table if not exists public.head_office_checks (
  transaction_id uuid primary key references public.transactions(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  result text not null check (result in ('Audited', 'Discrepant')),
  note text check (length(note) <= 300),
  checked_by uuid references public.profiles(id) on delete set null,
  checked_at timestamptz not null default now()
);
create index if not exists idx_head_office_checks_branch on public.head_office_checks(branch_id);

do $$ declare t text; begin
  foreach t in array array['account_holds', 'member_representatives', 'representative_payments', 'year_budgets', 'head_office_checks'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
    execute format('drop trigger if exists trg_audit on public.%I', t);
  end loop;
end $$;
create trigger trg_audit after insert or update on public.account_holds for each row execute function public.write_audit_log('Reserved money');
create trigger trg_audit after insert or update on public.member_representatives for each row execute function public.write_audit_log('Representative');
create trigger trg_audit after insert or update on public.year_budgets for each row execute function public.write_audit_log('Yearly budget');
create trigger trg_audit after insert or update on public.head_office_checks for each row execute function public.write_audit_log('Head Office check');

/* ---------- money reserved by hand ---------- */
-- The amount on the account follows the list, also when two things happen at the same time.
create or replace function public.apply_hold() returns trigger language plpgsql security definer set search_path = public as $$
declare v_was numeric := 0; v_now numeric := 0;
begin
  if tg_op = 'UPDATE' and old.status in ('Pending', 'Active') then v_was := old.amount; end if;
  if new.status in ('Pending', 'Active') then v_now := new.amount; end if;
  if v_was <> v_now then update public.accounts set reserved_fund = greatest(reserved_fund + v_now - v_was, 0) where id = new.account_id; end if;
  return null;
end $$;
drop trigger if exists trg_apply_hold on public.account_holds;
create trigger trg_apply_hold after insert or update on public.account_holds for each row execute function public.apply_hold();

create or replace function public.ask_hold(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.accounts%rowtype; h public.account_holds%rowtype; v_until date;
begin
  perform public.require_staff();
  select * into a from public.accounts where id = nullif(p->>'account', '')::uuid for update;
  if a.id is null or not public.may_ask_wakeup(a.branch_id) then raise exception 'Your access does not include reserving money on this account' using errcode = '42501'; end if;
  if public.own_loan(a.member_id) then raise exception 'This is your own account, so another person must do it' using errcode = '42501'; end if;
  if a.status in ('Closed', 'New', 'Pending') then raise exception 'This account is not open' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' or (p->>'amount')::numeric <= 0 then raise exception 'Enter the amount' using errcode = '22023'; end if;
  if coalesce(p->>'kind', '') not in ('Court order', 'Tax office', 'Asked by the member', 'Wrong payment', 'Dispute', 'Other') then raise exception 'Choose why the money is reserved' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'paper', ''))) not between 2 and 80 then raise exception 'Enter the number of the letter or paper' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'reason', ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  begin v_until := nullif(p->>'until', '')::date; exception when others then raise exception 'Check the last day' using errcode = '22023'; end;
  if v_until < public.business_today() then raise exception 'The last day is already over' using errcode = '22023'; end if;
  insert into public.account_holds(account_id, member_id, branch_id, amount, kind, paper, reason, until_day, asked_by)
  values (a.id, a.member_id, a.branch_id, (p->>'amount')::numeric, p->>'kind', btrim(p->>'paper'), btrim(p->>'reason'), v_until, auth.uid()) returning * into h;
  perform public.notify_users(public.staff_who_can('branch.approve', a.branch_id) || public.general_manager_of(a.branch_id), 'waiting_account', 'Reserved money to confirm', public.cost_money(h.amount) || ' on account ' || a.account_number || ' (' || h.number || '). Open Member Management, Account.', h.id);
  return jsonb_build_object('id', h.id, 'number', h.number);
end $$;
create or replace function public.review_hold(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare h public.account_holds%rowtype; v_end boolean; v_by uuid; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_no text; v_user uuid;
begin
  perform public.require_staff();
  select * into h from public.account_holds where id = p_id for update;
  v_end := h.status = 'Active' and h.end_asked_at is not null;
  if h.id is null or not (h.status = 'Pending' or v_end) then raise exception 'This is not waiting for a decision' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse' using errcode = '22023'; end if;
  v_by := case when v_end then h.end_asked_by else h.asked_by end;
  -- Whoever asked can take it back without the right to approve.
  if not public.may_approve_wakeup(h.branch_id) and (p_yes or v_by is distinct from auth.uid()) then raise exception 'The branch manager or the General Manager decides' using errcode = '42501'; end if;
  if public.own_loan(h.member_id) then raise exception 'This is your own account, so another person must decide' using errcode = '42501'; end if;
  select account_number into v_no from public.accounts where id = h.account_id; select user_id into v_user from public.members where id = h.member_id;
  if not p_yes then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    if v_end then update public.account_holds set end_asked_by = null, end_asked_at = null, end_note = null, review_note = 'Stays reserved: ' || v_note where id = h.id;
    else update public.account_holds set status = 'Refused', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = h.id; end if;
    perform public.notify_users(array[v_by], 'result', case when v_end then 'The money stays reserved' else 'Reserving was refused' end, h.number || ': ' || v_note, h.id);
    return jsonb_build_object('status', case when v_end then 'Active' else 'Refused' end);
  end if;
  if v_by = public.second_person() then raise exception 'You asked for this, so another person must approve it' using errcode = '42501'; end if;
  if v_end then
    update public.account_holds set status = 'Ended', ended_by = auth.uid(), ended_at = now() where id = h.id;
    perform public.tell_member(v_user, 'account', 'Money is free again', public.cost_money(h.amount) || ' on account ' || v_no || ' can be used again.', h.id);
  else
    update public.account_holds set status = 'Active', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = h.id;
    perform public.tell_member(v_user, 'account', 'Money is reserved', public.cost_money(h.amount) || ' on account ' || v_no || ' is reserved and cannot be used. Please ask your branch.', h.id);
  end if;
  perform public.notify_users(array[v_by], 'result', case when v_end then 'The money is free again' else 'Reserved money confirmed' end, h.number || ', ' || public.cost_money(h.amount) || '.', h.id);
  return jsonb_build_object('status', case when v_end then 'Ended' else 'Active' end);
end $$;
create or replace function public.ask_hold_end(p_id uuid, p_note text) returns void language plpgsql security definer set search_path = public as $$
declare h public.account_holds%rowtype;
begin
  perform public.require_staff();
  select * into h from public.account_holds where id = p_id for update;
  if h.id is null or not public.may_ask_wakeup(h.branch_id) then raise exception 'Your access does not include reserving money on this account' using errcode = '42501'; end if;
  if public.own_loan(h.member_id) then raise exception 'This is your own account, so another person must do it' using errcode = '42501'; end if;
  if h.status <> 'Active' or h.end_asked_at is not null then raise exception 'This cannot be ended now' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_note, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  update public.account_holds set end_asked_by = auth.uid(), end_asked_at = now(), end_note = btrim(p_note) where id = h.id;
  perform public.notify_users(public.staff_who_can('branch.approve', h.branch_id) || public.general_manager_of(h.branch_id), 'waiting_account', 'Reserved money to set free', public.cost_money(h.amount) || ' (' || h.number || '). Open Member Management, Account.', h.id);
end $$;
-- Once a day: what has a last day ends after it. What was never confirmed stays, because somebody has to decide.
create or replace function public.holds_daily() returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  update public.account_holds set status = 'Ended', ended_at = now(), end_note = coalesce(end_note, 'The last day is over') where status = 'Active' and until_day < public.business_today();
  get diagnostics n = row_count;
  update public.member_representatives set status = 'Ended', ended_at = now(), end_note = 'The last day is over' where status = 'Active' and until_day < public.business_today();
  return n;
end $$;
-- An account with reserved money cannot be closed.
create or replace function public.guard_hold_close() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'Closed' and old.status <> 'Closed' and exists (select 1 from public.account_holds where account_id = new.id and status in ('Pending', 'Active')) then
    raise exception 'Money is reserved on this account. End that first' using errcode = '22023'; end if;
  return new;
end $$;
drop trigger if exists trg_hold_close on public.accounts;
create trigger trg_hold_close before update of status on public.accounts for each row execute function public.guard_hold_close();

/* ---------- people who may act for a member ---------- */
create or replace function public.ask_representative(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; r public.member_representatives%rowtype; v_from date; v_until date; v_phone text := '0' || right(public.sms_phone(p->>'phone'), 9);
begin
  perform public.require_staff();
  select * into m from public.members where id = nullif(p->>'member', '')::uuid;
  if m.id is null or not public.may_ask_wakeup(m.branch_id) then raise exception 'Your access does not include this member' using errcode = '42501'; end if;
  if public.own_loan(m.id) then raise exception 'This is your own membership, so another person must do it' using errcode = '42501'; end if;
  if m.kyc_status <> 'verified' or m.left_at is not null then raise exception 'The ID check of this member must be approved first' using errcode = '22023'; end if;
  if btrim(coalesce(p->>'name', '')) !~ '\S+ \S+' or length(p->>'name') > 100 then raise exception 'Enter the full name, with the father''s name' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'relation', ''))) not between 2 and 60 then raise exception 'Write who this is for the member' using errcode = '22023'; end if;
  if v_phone is null then raise exception 'Enter a valid Ethiopian mobile number' using errcode = '22023'; end if;
  if coalesce(p->>'id_type', '') not in ('Fayda NID', 'Kebele ID', 'Passport', 'Driver''s licence', 'Other') or length(btrim(coalesce(p->>'id_number', ''))) not between 3 and 60 then raise exception 'Enter the ID type and the ID number' using errcode = '22023'; end if;
  if not coalesce((p->>'withdraw')::boolean, false) and not coalesce((p->>'transfer')::boolean, false) then raise exception 'Choose what this person may do' using errcode = '22023'; end if;
  if coalesce(p->>'limit', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' or (p->>'limit')::numeric <= 0 then raise exception 'Enter the largest amount per day' using errcode = '22023'; end if;
  begin v_from := (p->>'from')::date; v_until := (p->>'until')::date; exception when others then raise exception 'Check the first and the last day' using errcode = '22023'; end;
  if v_from is null or v_until is null or v_until <= v_from or v_until < public.business_today() then raise exception 'Check the first and the last day' using errcode = '22023'; end if;
  if v_until > v_from + interval '5 years' then raise exception 'This can be valid for up to 5 years' using errcode = '22023'; end if;
  if not exists (select 1 from public.member_files where id = nullif(p->>'file', '')::uuid and member_id = m.id and removed_at is null) then raise exception 'Add the signed authority paper under Files first, and choose it here' using errcode = '22023'; end if;
  if exists (select 1 from public.member_representatives where member_id = m.id and status in ('Pending', 'Active') and lower(id_number) = lower(btrim(p->>'id_number'))) then raise exception 'This person is already in the list' using errcode = '22023'; end if;
  if (select count(*) from public.member_representatives where member_id = m.id and status in ('Pending', 'Active')) >= 5 then raise exception 'A member can have up to 5 representatives' using errcode = '22023'; end if;
  insert into public.member_representatives(member_id, branch_id, full_name, relation, phone, id_type, id_number, may_withdraw, may_transfer, day_limit, from_day, until_day, file_id, asked_by)
  values (m.id, m.branch_id, regexp_replace(btrim(p->>'name'), '\s+', ' ', 'g'), btrim(p->>'relation'), v_phone, p->>'id_type', btrim(p->>'id_number'), coalesce((p->>'withdraw')::boolean, false), coalesce((p->>'transfer')::boolean, false), (p->>'limit')::numeric, v_from, v_until, (p->>'file')::uuid, auth.uid()) returning * into r;
  perform public.notify_users(public.staff_who_can('branch.approve', m.branch_id) || public.general_manager_of(m.branch_id), 'waiting_account', 'Representative to approve', r.full_name || ' for ' || m.full_name || ' (' || r.number || '). Open Member Management, Account.', r.id);
  return jsonb_build_object('id', r.id, 'number', r.number);
end $$;
create or replace function public.review_representative(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare r public.member_representatives%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_user uuid;
begin
  perform public.require_staff();
  select * into r from public.member_representatives where id = p_id for update;
  if r.id is null or r.status <> 'Pending' then raise exception 'This is not waiting for a decision' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse' using errcode = '22023'; end if;
  if not public.may_approve_wakeup(r.branch_id) and (p_yes or r.asked_by is distinct from auth.uid()) then raise exception 'The branch manager or the General Manager decides' using errcode = '42501'; end if;
  if public.own_loan(r.member_id) then raise exception 'This is your own membership, so another person must decide' using errcode = '42501'; end if;
  if not p_yes then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  else
    if r.asked_by = public.second_person() then raise exception 'You asked for this, so another person must approve it' using errcode = '42501'; end if;
    if r.until_day < public.business_today() then raise exception 'The last day is already over' using errcode = '22023'; end if;
  end if;
  update public.member_representatives set status = case when p_yes then 'Active' else 'Refused' end, reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = r.id;
  perform public.notify_users(array[r.asked_by], 'result', case when p_yes then 'Representative approved' else 'Representative refused' end, r.full_name || ' (' || r.number || ')' || coalesce(': ' || v_note, '.'), r.id);
  if p_yes then select user_id into v_user from public.members where id = r.member_id;
    perform public.tell_member(v_user, 'account', 'A person may act for you now', r.full_name || ' may use your accounts at the branch until ' || to_char(r.until_day, 'DD Mon YYYY') || '. If you did not sign this, please call your branch at once.', r.id); end if;
  return jsonb_build_object('status', case when p_yes then 'Active' else 'Refused' end);
end $$;
-- Ending it protects the member, so one person is enough.
create or replace function public.end_representative(p_id uuid, p_note text) returns void language plpgsql security definer set search_path = public as $$
declare r public.member_representatives%rowtype; v_user uuid;
begin
  perform public.require_staff();
  select * into r from public.member_representatives where id = p_id for update;
  if r.id is null or not (public.may_ask_wakeup(r.branch_id) or public.may_approve_wakeup(r.branch_id)) then raise exception 'Your access does not include this member' using errcode = '42501'; end if;
  if r.status <> 'Active' then raise exception 'This is already closed' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_note, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  update public.member_representatives set status = 'Ended', ended_by = auth.uid(), ended_at = now(), end_note = btrim(p_note) where id = r.id;
  select user_id into v_user from public.members where id = r.member_id;
  perform public.tell_member(v_user, 'account', 'A person may not act for you any more', r.full_name || ' cannot use your accounts any more.', r.id);
end $$;
-- The persons the officer at the counter can choose.
create or replace function public.representatives_now(p_member uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; t date := public.business_today();
begin
  perform public.require_staff();
  select * into m from public.members where id = p_member;
  if not public.may_see_member(m) then return '[]'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'name', r.full_name, 'relation', r.relation, 'id_type', r.id_type, 'id_number', r.id_number, 'withdraw', r.may_withdraw, 'transfer', r.may_transfer, 'limit', r.day_limit,
      'left', greatest(r.day_limit - (select coalesce(sum(x.amount), 0) from public.representative_payments q join public.transactions x on x.id = q.tx_id where q.representative_id = r.id and q.day = t and x.status <> 'Rejected'), 0)) order by r.full_name), '[]')
    from public.member_representatives r where r.member_id = m.id and r.status = 'Active' and t between r.from_day and r.until_day);
end $$;
-- The payment itself is the normal one with all its checks. Here it is only tied to the person, with the limit of the day.
create or replace function public.pay_by_representative(p_rep uuid, p_checked boolean, p_type text, p_key text, p_account_id uuid, p_amount numeric, p_to_account_id uuid default null, p_gateway text default null, p_gateway_ref text default null, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r public.member_representatives%rowtype; t date := public.business_today(); v_out jsonb; v_sum numeric; v_who text;
begin
  perform public.require_staff();
  select * into r from public.member_representatives where id = p_rep for update;
  if r.id is null or r.status <> 'Active' or t not between r.from_day and r.until_day then raise exception 'This person may not act for the member now' using errcode = '42501'; end if;
  if not exists (select 1 from public.accounts where id = p_account_id and member_id = r.member_id) then raise exception 'This account belongs to another member' using errcode = '42501'; end if;
  if not coalesce(p_type = 'withdrawal' and r.may_withdraw or p_type = 'transfer' and r.may_transfer, false) then raise exception 'This person is not allowed to do this for the member' using errcode = '42501'; end if;
  if not coalesce(p_checked, false) then raise exception 'Check the ID of the representative first' using errcode = '22023'; end if;
  v_who := 'By representative ' || r.full_name || ', ' || r.number;
  v_out := public.record_transaction(p_type, p_key, p_account_id, p_amount, p_to_account_id, p_gateway, p_gateway_ref, left(v_who || coalesce('. ' || nullif(btrim(p_note), ''), ''), 200));
  insert into public.representative_payments(tx_id, representative_id, day, by_id) values ((v_out->>'id')::uuid, r.id, t, auth.uid()) on conflict (tx_id) do nothing;
  select coalesce(sum(x.amount), 0) into v_sum from public.representative_payments q join public.transactions x on x.id = q.tx_id where q.representative_id = r.id and q.day = t and x.status <> 'Rejected';
  if v_sum > r.day_limit then raise exception 'This person may take up to % per day. % is left today', public.cost_money(r.day_limit), public.cost_money(greatest(r.day_limit - v_sum + p_amount, 0)) using errcode = '22023'; end if;
  return v_out;
end $$;

-- The part of the profile with reserved money and representatives.
create or replace function public.member_extras(p_member uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; v_ask boolean; v_dec boolean; v_own boolean; v_me uuid := public.second_person();
begin
  perform public.require_staff();
  select * into m from public.members where id = p_member;
  if not public.may_see_member(m) then raise exception 'Your access does not include this member' using errcode = '42501'; end if;
  v_own := public.own_loan(m.id); v_ask := public.may_ask_wakeup(m.branch_id) and not v_own; v_dec := public.may_approve_wakeup(m.branch_id) and not v_own;
  return jsonb_build_object('ask', v_ask and m.left_at is null, 'today', public.business_today(),
    'holds', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'number', h.number, 'account_id', h.account_id, 'account', a.account_number, 'category', a.category, 'amount', h.amount, 'kind', h.kind, 'paper', h.paper, 'reason', h.reason, 'until', h.until_day, 'status', h.status, 'ending', h.end_asked_at is not null, 'end_note', h.end_note, 'note', h.review_note,
        'by', p.full_name, 'at', h.asked_at, 'reviewer', r.full_name, 'end_by', e.full_name, 'ended_at', h.ended_at, 'can', w.waits and v_dec and w.by_id is distinct from v_me, 'mine', w.waits and coalesce(w.by_id = auth.uid(), false) and not v_own, 'can_end', h.status = 'Active' and h.end_asked_at is null and v_ask) order by h.status not in ('Pending', 'Active'), h.asked_at desc), '[]')
      from public.account_holds h join public.accounts a on a.id = h.account_id left join public.profiles p on p.id = h.asked_by left join public.profiles r on r.id = h.reviewed_by left join public.profiles e on e.id = h.end_asked_by
      cross join lateral (select h.status = 'Pending' or (h.status = 'Active' and h.end_asked_at is not null) as waits, case when h.status = 'Pending' then h.asked_by else h.end_asked_by end as by_id) w where h.member_id = m.id),
    'reps', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'number', r.number, 'name', r.full_name, 'relation', r.relation, 'phone', r.phone, 'id_type', r.id_type, 'id_number', r.id_number, 'withdraw', r.may_withdraw, 'transfer', r.may_transfer, 'limit', r.day_limit, 'from', r.from_day, 'until', r.until_day, 'file', f.title, 'path', f.storage_path, 'status', r.status, 'note', coalesce(r.end_note, r.review_note),
        'by', p.full_name, 'at', r.asked_at, 'reviewer', q.full_name, 'used', (select count(*) from public.representative_payments y join public.transactions x on x.id = y.tx_id where y.representative_id = r.id and x.status <> 'Rejected'), 'can', r.status = 'Pending' and v_dec and r.asked_by is distinct from v_me, 'mine', r.status = 'Pending' and coalesce(r.asked_by = auth.uid(), false) and not v_own, 'can_end', r.status = 'Active' and (v_ask or v_dec)) order by r.status not in ('Pending', 'Active'), r.asked_at desc), '[]')
      from public.member_representatives r join public.member_files f on f.id = r.file_id left join public.profiles p on p.id = r.asked_by left join public.profiles q on q.id = r.reviewed_by where r.member_id = m.id));
end $$;
-- What waits for somebody in the branches this person works for.
create or replace function public.member_requests_waiting() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me uuid := public.second_person();
begin
  perform public.require_staff();
  return (select coalesce(jsonb_agg(to_jsonb(q) order by q.at), '[]') from (
    select 'hold' as kind, h.id, h.member_id, m.full_name as member, a.account_number || ', ' || public.cost_money(h.amount) as what, case when h.status = 'Pending' then 'Confirm the reserved money' else 'Set reserved money free' end as task, p.full_name as by, coalesce(h.end_asked_at, h.asked_at) as at, public.may_approve_wakeup(h.branch_id) and p.id is distinct from v_me and not public.own_loan(h.member_id) as can
      from public.account_holds h join public.members m on m.id = h.member_id join public.accounts a on a.id = h.account_id left join public.profiles p on p.id = case when h.status = 'Pending' then h.asked_by else h.end_asked_by end
      where (h.status = 'Pending' or (h.status = 'Active' and h.end_asked_at is not null)) and (public.may_ask_wakeup(h.branch_id) or public.may_approve_wakeup(h.branch_id))
    union all select 'rep', r.id, r.member_id, m.full_name, r.full_name || ', ' || r.relation, 'Approve the representative', p.full_name, r.asked_at, public.may_approve_wakeup(r.branch_id) and r.asked_by is distinct from v_me and not public.own_loan(r.member_id)
      from public.member_representatives r join public.members m on m.id = r.member_id left join public.profiles p on p.id = r.asked_by where r.status = 'Pending' and (public.may_ask_wakeup(r.branch_id) or public.may_approve_wakeup(r.branch_id))) q);
end $$;

/* ---------- yearly budget ---------- */
create or replace function public.may_prepare_budget(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = public.my_branch() and public.has_permission('finance.costs'), false);
$$;
create or replace function public.may_approve_budget(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = any(public.my_gm_branches()), false);
$$;
create or replace function public.may_see_budget(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.may_prepare_budget(p_branch) or public.may_approve_budget(p_branch) or coalesce(p_branch = public.my_branch() and (public.has_permission('branch.approve') or public.has_permission('branch.reports') or public.has_permission('audit.read_only')), false);
$$;
-- Plan and use of one kind of cost in the year of a day. Nothing when the branch has no approved budget. Waiting costs count as used.
create or replace function public.budget_state(p_branch uuid, p_head text, p_day date, p_except uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s date := public.report_start('year', p_day); l jsonb; v_plan numeric; v_used numeric;
begin
  select lines into l from public.year_budgets where branch_id = p_branch and starts_on = s and status = 'Approved';
  -- Equipment is not a cost of the year, so it is not in the budget.
  if l is null or exists (select 1 from public.register_items where kind = 'cost_type' and name = p_head and data->>'asset' = 'Yes') then return null; end if;
  select coalesce(sum((x->>'amount')::numeric), 0) into v_plan from jsonb_array_elements(l) x where x->>'class' = 'Expense' and x->>'head' = p_head;
  select coalesce(sum(amount), 0) into v_used from public.branch_costs where branch_id = p_branch and type_name = p_head and not is_asset and status in ('Pending', 'Completed') and paid_on >= s and paid_on < s + interval '1 year' and id is distinct from p_except;
  return jsonb_build_object('plan', v_plan, 'used', v_used, 'left', v_plan - v_used);
end $$;
create or replace function public.budget_page(p_branch uuid default null, p_year date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_super boolean := public.is_super_admin(); b uuid := coalesce(p_branch, case when public.is_super_admin() then null else coalesce(public.my_branch(), (public.my_gm_branches())[1]) end); v_now date := public.report_start('year', public.business_today()); s date := public.report_start('year', coalesce(p_year, public.business_today())); e date; w public.year_budgets%rowtype; c public.year_budgets%rowtype; v_me uuid := public.second_person();
begin
  perform public.require_staff();
  if not v_super and not public.may_see_budget(b) then raise exception 'Your access does not include the budget' using errcode = '42501'; end if;
  e := (s + interval '1 year')::date;
  if b is not null then
    select * into c from public.year_budgets where branch_id = b and starts_on = s and status = 'Approved';
    select * into w from public.year_budgets where branch_id = b and starts_on = s and status = 'Pending';
  end if;
  return jsonb_build_object('branch', b, 'starts', s, 'name', public.dividend_label(s, e), 'passed', round(greatest(least((public.business_today() - s + 1)::numeric / (e - s), 1), 0) * 100), 'rules', (select budget_rules from public.org_settings where id),
    'years', (select jsonb_agg(jsonb_build_object('day', d::date, 'name', public.dividend_label(d::date, (d + interval '1 year')::date)) order by d desc) from generate_series((v_now - interval '2 years')::timestamp, (v_now + interval '1 year')::timestamp, interval '1 year') d),
    'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name) order by x.name), '[]') from public.branches x where x.is_active and public.may_see_budget(x.id)), 'all', v_super,
    'can_prepare', b is not null and s >= v_now and w.id is null and public.may_prepare_budget(b), 'missing', case when b is null then (select count(*) from public.branches x where x.is_active and not exists (select 1 from public.year_budgets y where y.branch_id = x.id and y.starts_on = s and y.status = 'Approved')) end,
    'approved', case when c.id is not null then jsonb_build_object('number', c.number, 'by', (select full_name from public.profiles where id = c.prepared_by), 'reviewer', (select full_name from public.profiles where id = c.reviewed_by), 'at', c.reviewed_at, 'note', c.note) end,
    'waiting', case when w.id is not null then jsonb_build_object('id', w.id, 'number', w.number, 'lines', w.lines, 'note', w.note, 'by', (select full_name from public.profiles where id = w.prepared_by), 'at', w.prepared_at, 'can', public.may_approve_budget(b) and w.prepared_by is distinct from v_me, 'own', coalesce(w.prepared_by = auth.uid(), false)) end,
    'heads', (select jsonb_agg(jsonb_build_array(q.class, q.head) order by q.class desc, q.head) from (select 'Income' as class, unnest(array['Loan interest income', 'Fee income']) as head union select 'Expense', name from public.register_items where kind = 'cost_type' and status = 'Active' and data->>'asset' is distinct from 'Yes' union select 'Expense', 'Interest paid on savings'
        union select distinct l.class, l.head from public.ledger_lines l where l.class in ('Income', 'Expense') and l.day >= s - interval '1 year' and l.day < e and (b is null or l.branch_id = b)) q),
    'rows', (with plan as (select x->>'class' as class, x->>'head' as head, sum((x->>'amount')::numeric) as v from public.year_budgets y, jsonb_array_elements(y.lines) x where y.starts_on = s and y.status = 'Approved' and (b is null or y.branch_id = b) group by 1, 2),
        act as (select class, head, sum(case when (side = 'Credit') = (class = 'Income') then amount else -amount end) filter (where day >= s) as v, sum(case when (side = 'Credit') = (class = 'Income') then amount else -amount end) filter (where day < s) as before from public.ledger_lines where class in ('Income', 'Expense') and day >= s - interval '1 year' and day < e and (b is null or branch_id = b) group by 1, 2)
      select coalesce(jsonb_agg(jsonb_build_object('class', class, 'head', head, 'plan', plan.v, 'used', coalesce(act.v, 0), 'before', coalesce(act.before, 0)) order by class desc, coalesce(plan.v, 0) desc, head), '[]') from plan full join act using (class, head) where plan.v is not null or coalesce(act.v, 0) <> 0 or coalesce(act.before, 0) <> 0));
end $$;
create or replace function public.save_budget(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare b uuid := nullif(p->>'branch', '')::uuid; s date; x jsonb; l jsonb := '[]'; y public.year_budgets%rowtype; v_name text;
begin
  perform public.require_staff();
  if b is null or not public.may_prepare_budget(b) then raise exception 'The finance officer of the branch prepares its budget' using errcode = '42501'; end if;
  if not exists (select 1 from public.branches where id = b and is_active) then raise exception 'Choose the branch' using errcode = '22023'; end if;
  if coalesce(p->>'year', '') !~ '^\d{4}-\d\d-\d\d$' then raise exception 'Choose the year' using errcode = '22023'; end if;
  s := public.report_start('year', (p->>'year')::date);
  if s < public.report_start('year', public.business_today()) then raise exception 'This year is already over' using errcode = '22023'; end if;
  if s > public.report_start('year', public.business_today()) + interval '1 year' then raise exception 'Only this year and the next one can be planned' using errcode = '22023'; end if;
  if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') not between 1 and 200 then raise exception 'Enter at least one amount' using errcode = '22023'; end if;
  for x in select v from jsonb_array_elements(p->'lines') v loop
    if coalesce(x->>'class', '') not in ('Income', 'Expense') or length(btrim(coalesce(x->>'head', ''))) not between 2 and 80 then raise exception 'One of the lines has no name' using errcode = '22023'; end if;
    if coalesce(x->>'amount', '') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception 'Check the amount of %', x->>'head' using errcode = '22023'; end if;
    if exists (select 1 from jsonb_array_elements(l) o where o->>'class' = x->>'class' and o->>'head' = btrim(x->>'head')) then raise exception '% is in the list two times', x->>'head' using errcode = '22023'; end if;
    if (x->>'amount')::numeric > 0 then l := l || jsonb_build_array(jsonb_build_object('class', x->>'class', 'head', btrim(x->>'head'), 'amount', (x->>'amount')::numeric)); end if;
  end loop;
  if jsonb_array_length(l) = 0 then raise exception 'Enter at least one amount' using errcode = '22023'; end if;
  if length(coalesce(p->>'note', '')) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  if exists (select 1 from public.year_budgets where branch_id = b and starts_on = s and status = 'Pending') then raise exception 'A budget for this year already waits for approval' using errcode = '22023'; end if;
  insert into public.year_budgets(branch_id, starts_on, lines, note, prepared_by) values (b, s, l, nullif(btrim(coalesce(p->>'note', '')), ''), auth.uid()) returning * into y;
  select name into v_name from public.branches where id = b;
  perform public.notify_users(array[public.general_manager_of(b)] || array(select id from public.profiles where role = 'super_admin' and account_status = 'active'), 'waiting_cost', 'Budget to approve', v_name || ', ' || public.dividend_label(s, (s + interval '1 year')::date) || ' (' || y.number || '). Open Finance, Budget.', y.id);
  return jsonb_build_object('id', y.id, 'number', y.number);
end $$;
create or replace function public.review_budget(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare y public.year_budgets%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  perform public.require_staff();
  select * into y from public.year_budgets where id = p_id for update;
  if y.id is null or y.status <> 'Pending' then raise exception 'This budget is not waiting for a decision' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse' using errcode = '22023'; end if;
  if not public.may_approve_budget(y.branch_id) and (p_yes or y.prepared_by is distinct from auth.uid()) then raise exception 'The General Manager decides on the budget' using errcode = '42501'; end if;
  if p_yes and y.prepared_by = public.second_person() then raise exception 'You prepared this budget, so another person must approve it' using errcode = '42501'; end if;
  if not p_yes and length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  -- A changed budget takes the place of the old one. The old one stays on record.
  if p_yes then update public.year_budgets set status = 'Replaced' where branch_id = y.branch_id and starts_on = y.starts_on and status = 'Approved'; end if;
  update public.year_budgets set status = case when p_yes then 'Approved' else 'Refused' end, reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = y.id;
  perform public.notify_users(array[y.prepared_by], 'result', case when p_yes then 'Budget approved' else 'Budget refused' end, y.number || coalesce(': ' || v_note, '.'), y.id);
  return jsonb_build_object('status', case when p_yes then 'Approved' else 'Refused' end);
end $$;
create or replace function public.save_budget_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'over', '') not in ('warn', 'stop') then raise exception 'Choose what happens above the budget' using errcode = '22023'; end if;
  if coalesce(p->>'near', '') !~ '^[0-9]{1,3}$' or (p->>'near')::integer not between 50 and 100 then raise exception 'The warning starts at 50 to 100 percent' using errcode = '22023'; end if;
  update public.org_settings set budget_rules = jsonb_build_object('over', p->>'over', 'near', (p->>'near')::integer), updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- the second check by the Head Office ---------- */
create or replace function public.may_check_all() returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or (public.has_permission('audit.read_only') and exists (select 1 from public.branches where id = public.my_branch() and office_type = 'Head Office'));
$$;
create or replace function public.head_office_overview(p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_staff();
  if not public.may_check_all() then raise exception 'Only the Head Office has this page' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(q) order by q.branch), '[]') from (select b.id, b.name as branch, count(*) as total, count(c.result) as by_branch, count(*) filter (where c.result = 'Discrepant') as branch_bad,
      count(h.result) as by_office, count(*) filter (where h.result = 'Audited') as good, count(*) filter (where h.result = 'Discrepant') as bad, count(*) filter (where h.result <> c.result) as other
    from public.transactions t join public.branches b on b.id = t.branch_id left join public.transaction_checks c on c.transaction_id = t.id left join public.head_office_checks h on h.transaction_id = t.id
    where t.status = 'Completed' and (p_branch is null or t.branch_id = p_branch) group by 1, 2) q);
end $$;
create or replace function public.head_office_list(p_state text, p_branch uuid default null, p_type text default null, p_search text default null, p_only text default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_bal boolean := public.balances_visible(); q text := '%' || replace(replace(replace(coalesce(btrim(p_search), ''), '\', '\\'), '%', '\%'), '_', '\_') || '%'; v_me uuid := public.second_person();
begin
  perform public.require_staff();
  if not public.may_check_all() then raise exception 'Only the Head Office has this page' using errcode = '42501'; end if;
  -- "bad": the branch found a difference. "open": the branch has not checked it. "random": 20 by chance, so nobody knows before what is checked.
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.at desc) from (select t.id, t.tx_ref as ref, t.tx_type as type, t.created_at as at, b.name as branch, m.full_name as member, a.account_number as account, t.amount, t.balance_after >= t.balance_before as money_in,
      case when v_bal then t.balance_before end as before, case when v_bal then t.balance_after end as after, mk.full_name as maker, ck.full_name as checker, c.result as branch_result, c.note as branch_note, ba.full_name as branch_auditor, h.result, h.note, hp.full_name as auditor,
      coalesce(v_me in (t.maker_id, t.checker_id), false) or coalesce(c.checked_by = v_me, false) as own
    from public.transactions t join public.branches b on b.id = t.branch_id join public.members m on m.id = t.member_id join public.accounts a on a.id = t.account_id left join public.profiles mk on mk.id = t.maker_id left join public.profiles ck on ck.id = t.checker_id
    left join public.transaction_checks c on c.transaction_id = t.id left join public.profiles ba on ba.id = c.checked_by left join public.head_office_checks h on h.transaction_id = t.id left join public.profiles hp on hp.id = h.checked_by
    where t.status = 'Completed' and coalesce(h.result, 'Unaudited') = p_state and (p_branch is null or t.branch_id = p_branch) and (nullif(p_type, '') is null or t.tx_type = p_type) and (t.tx_ref || ' ' || m.full_name || ' ' || a.account_number) ilike q
      and case p_only when 'bad' then c.result = 'Discrepant' when 'open' then c.result is null when 'other' then h.result <> c.result else true end
    order by case when p_only = 'random' then random() end, t.created_at desc limit case when p_only = 'random' then 20 else 200 end) x), '[]');
end $$;
create or replace function public.head_office_check(p_tx uuid, p_result text, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare t public.transactions%rowtype; c public.transaction_checks%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_me uuid := public.second_person();
begin
  perform public.require_staff();
  if not public.may_check_all() then raise exception 'Only the Head Office has this page' using errcode = '42501'; end if;
  if p_result is null or p_result not in ('Audited', 'Discrepant') then raise exception 'Unknown result' using errcode = '22023'; end if;
  select * into t from public.transactions where id = p_tx;
  if t.id is null or t.status <> 'Completed' then raise exception 'Only completed transactions can be audited' using errcode = '22023'; end if;
  if coalesce(v_me in (t.maker_id, t.checker_id), false) then raise exception 'You posted or approved this transaction, so another person must audit it' using errcode = '42501'; end if;
  select * into c from public.transaction_checks where transaction_id = t.id;
  if c.checked_by = v_me then raise exception 'You checked this for the branch, so another person must check it for the Head Office' using errcode = '42501'; end if;
  if p_result = 'Discrepant' and v_note is null then raise exception 'Say what is different from the ticket' using errcode = '22023'; end if;
  insert into public.head_office_checks(transaction_id, branch_id, result, note, checked_by) values (t.id, t.branch_id, p_result, left(v_note, 300), auth.uid())
  on conflict (transaction_id) do update set result = excluded.result, note = excluded.note, checked_by = excluded.checked_by, checked_at = now();
  -- The branch hears about a difference it did not find.
  if p_result = 'Discrepant' and c.result is distinct from 'Discrepant' then
    perform public.notify_users(public.staff_who_can('audit.read_only', t.branch_id), 'result', 'The Head Office found a difference', t.tx_ref || ': ' || left(v_note, 300), t.id); end if;
end $$;

/* ---------- existing functions, with the new parts ---------- */
create or replace function public.run_due_batch_jobs(p_source text) returns integer language plpgsql security definer set search_path = public as $$
declare j public.batch_jobs%rowtype; n integer := 0; v timestamptz;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('batch-jobs', 0)) then return 0; end if;
  update public.batch_clock set last_tick = now(), source = p_source where id;
  for j in select * from public.batch_jobs where status = 'Active' and next_run_at <= now() order by next_run_at limit 20 loop
    perform public.batch_execute(j.id, null);
    v := public.batch_next(j, now());
    update public.batch_jobs set next_run_at = v, status = case when v is null then 'Finished' else 'Active' end where id = j.id;
    n := n + 1;
  end loop;
  -- The daily reports use the same clock. A problem there must not stop the jobs.
  begin perform public.make_daily_reports();
  exception when others then raise warning 'Daily reports: %', sqlerrm; end;
  begin perform public.dormant_daily();
  exception when others then raise warning 'Dormant accounts: %', sqlerrm; end;
  begin perform public.aml_scan();
  exception when others then raise warning 'Money laundering checks: %', sqlerrm; end;
  begin perform public.holds_daily();
  exception when others then raise warning 'Reserved money: %', sqlerrm; end;
  return n;
end $$;

CREATE OR REPLACE FUNCTION public.work_waiting()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid; v_mine uuid[] := public.my_gm_branches(); v_steps jsonb; v_reports jsonb;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  v_reports := jsonb_build_object(
    'reports_mine', (select count(*) from public.daily_reports where user_id = auth.uid() and status in ('Draft', 'Returned'))
      + (select count(*) from public.unit_reports u where u.status in ('Draft', 'Returned') and (auth.uid() = any(public.unit_leaders(u)) or (public.is_super_admin() and cardinality(public.unit_leaders(u)) = 0))),
    'reports_check', (select count(*) from public.daily_reports r where r.status = 'Submitted' and public.may_check_daily(r))
      + (select count(*) from public.unit_reports u where u.status = 'Submitted' and public.may_check_unit(u)));
  v_steps := v_reports || jsonb_build_object(
    'collections', (select count(*) from public.loan_collections c where c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)),
    'exits', (select count(*) from public.member_exits e where e.status in ('Waiting', 'Approved', 'Paying') and public.exit_step(e) is not null),
    'costs', (select count(*) from public.branch_costs c where (c.status = 'Pending' or (c.status = 'Completed' and c.cancel_at is not null)) and public.may_review_cost(c.branch_id, c.amount)),
    'provisions', (select count(*) from public.loan_provisions p where p.status = 'Pending' and public.may_review_provision(p.branch_id)),
    'equipment', (select count(*) from public.equipment_losses e where e.status = 'Pending' and public.may_review_provision(e.branch_id)),
    'wakeups', (select count(*) from public.account_wakeups w where w.status = 'Pending' and w.asked_by is distinct from public.second_person() and public.may_approve_wakeup(w.branch_id) and not public.own_loan(w.member_id)),
    'holds', (select count(*) from public.account_holds h where (h.status = 'Pending' or (h.status = 'Active' and h.end_asked_at is not null)) and public.may_approve_wakeup(h.branch_id) and case when h.status = 'Pending' then h.asked_by else h.end_asked_by end is distinct from public.second_person() and not public.own_loan(h.member_id)),
    'reps', (select count(*) from public.member_representatives r where r.status = 'Pending' and public.may_approve_wakeup(r.branch_id) and r.asked_by is distinct from public.second_person() and not public.own_loan(r.member_id)),
    'budgets', (select count(*) from public.year_budgets y where y.status = 'Pending' and public.may_approve_budget(y.branch_id) and y.prepared_by is distinct from public.second_person()),
    'aml', (select count(*) from public.aml_cases c where c.status in ('New', 'Suspicious', 'To report') and public.may_aml(c.branch_id) and not public.is_own_member(c.member_id) and not (c.status = 'Suspicious' and coalesce(c.flagged_by = public.second_person(), false))),
    'entries', (select count(*) from public.ledger_entries e where e.status = 'Pending' and e.prepared_by is distinct from public.second_person() and public.may_review_cost(e.branch_id, e.amount)),
    'banks', (select count(*) from public.bank_statements s where s.status = 'Waiting' and public.may_approve_bank(s.branch_id) and coalesce(public.second_person() not in (s.sent_by, s.created_by), true)),
    'topups', (select count(*) from public.loan_topups t where (t.status = 'Committee' and public.may_vote_topup(t)) or (t.status = 'Manager' and public.may_manage_topup(t))
      or (t.status = 'Approved' and public.may_pay_loan(t.branch_id) and coalesce(public.second_person() not in (t.requested_by, t.gm_by), true))),
    'waivers', (select count(*) from public.loan_waivers w where w.status = 'Pending' and w.requested_by is distinct from public.second_person() and public.may_review_waiver(w) and not public.own_loan(w.member_id)),
    'tills', (select count(*) from public.till_moves m where m.status = 'Pending' and m.asked_by is distinct from public.second_person() and public.may_review_move(m))
      + (select count(*) from public.till_sessions s where s.status = 'Counted' and public.may_keep_vault(s.branch_id) and not coalesce(public.second_person() in (s.officer_id, s.counted_by), false)),
    'reserves', case when public.is_super_admin() then (select count(*) from public.year_reserves where status = 'Pending') else 0 end,
    'postings', case when public.is_super_admin() then (select count(*) from public.posting_runs where status = 'Pending') else 0 end,
    'recoveries', (select count(*) from public.collateral_recoveries c where (c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)) or (c.status = 'Approved' and public.may_pay_loan(c.branch_id))),
    'guarantees', (select count(*) from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.status = 'Offered' and l.status = 'Pending' and public.may_enter_guarantee(g.branch_id)),
    'loans_manager', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is null and (branch_id = any(v_mine) or public.super_stands_in())),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is not null and public.may_pay_loan(branch_id)),
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when branch_approved_at is null then public.super_stands_in() or public.decides_for_branch(branch_id)
      when gm_needed and gm_approved_at is null then branch_id = any(v_mine) or public.super_stands_in() else public.may_pay_loan(branch_id) end));
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return case when cardinality(v_mine) > 0 or public.has_permission('finance.disburse_loan') or public.has_permission('branch.approve') or public.has_permission('cash.vault') or public.has_permission('finance.deposit') or public.has_permission('finance.withdrawal') or public.has_permission('exit.decide') or public.has_permission('exit.check_savings') or public.has_permission('exit.check_loans') or public.has_permission('exit.check_money') then v_steps else v_reports end; end if;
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
    'collateral', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'code', i.code, 'name', i.name, 'category', i.data->>'category', 'owner', i.data->>'owner', 'value', (i.data->>'estimated')::numeric, 'insurance', i.data->>'insurance', 'status', i.status,
        'loans', (select coalesce(jsonb_agg(distinct public.loan_no(l)), '[]') from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.item_id = i.id and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off'))) order by i.created_at desc), '[]')
      from public.register_items i where i.kind = 'collateral' and (exists (select 1 from public.member_collateral c where c.item_id = i.id and c.member_id = m.id) or exists (select 1 from public.loan_guarantees g where g.item_id = i.id and g.member_id = m.id) or exists (select 1 from public.loans l where l.collateral_id = i.id and l.member_id = m.id))),
    'guarantees', (select coalesce(jsonb_agg(jsonb_build_object('mine', g.member_id = m.id, 'kind', g.kind, 'loan_id', l.id, 'loan', public.loan_no(l), 'loan_status', l.status, 'who', case when g.kind = 'collateral' then coalesce(i.name, g.data->>'name', 'Collateral') when g.kind = 'own' then 'Own savings and shares' when g.member_id = m.id then q.full_name else b.full_name end, 'amount', g.amount, 'status', g.status, 'at', g.created_at) order by g.created_at desc), '[]')
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members b on b.id = g.member_id left join public.members q on q.id = g.guarantor_id left join public.register_items i on i.id = g.item_id where g.member_id = m.id or (g.guarantor_id = m.id and g.kind = 'member')),
    'docs', (select coalesce(jsonb_agg(jsonb_build_object('type', k.doc_type, 'path', k.storage_path, 'status', k.status, 'at', k.created_at) order by k.created_at desc), '[]') from public.kyc_documents k where k.member_id = m.id),
    'files', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'kind', f.kind, 'title', f.title, 'path', f.storage_path, 'at', f.added_at, 'by', p.full_name) order by f.added_at desc), '[]') from public.member_files f left join public.profiles p on p.id = f.added_by where f.member_id = m.id and f.removed_at is null),
    'changes', case when (r->>'changes')::boolean then (select coalesce(jsonb_agg(jsonb_build_object('at', q.at, 'who', q.actor_name, 'what', q.action, 'fields', (select coalesce(jsonb_agg(f), '[]') from (select f from jsonb_object_keys(q.changes) f order by 1 limit 12) y)) order by q.at desc), '[]')
      from (select * from public.audit_logs g where g.record_id = m.id::text or g.record_id in (select c.id::text from public.accounts c where c.member_id = m.id) or g.record_id in (select f.id::text from public.member_files f where f.member_id = m.id) order by g.at desc limit 60) q) end);
end $$;

CREATE OR REPLACE FUNCTION public.save_member_details(p_id uuid, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m public.members%rowtype; v_branch uuid; v_app jsonb; v_heirs jsonb := '[]'; v_old jsonb; h jsonb; k text; v text; v_total numeric := 0; v_dob date; v_was text;
  v_name text := regexp_replace(btrim(coalesce(p->>'full_name', '')), '\s+', ' ', 'g'); v_phone text; v_type text := btrim(coalesce(p->>'id_type', '')); v_no text := btrim(coalesce(p->>'id_number', '')); v_fan text;
begin
  select branch_id into v_branch from public.current_active_profile() where role <> 'customer';
  select * into m from public.members where id = p_id and kind = 'individual' for update;
  if m.id is null or not (public.is_super_admin() or (m.branch_id = v_branch and public.has_permission('members.update_branch'))) then
    raise exception 'You are not allowed to change this member' using errcode = '42501';
  end if;
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id) then
    raise exception 'This is your own membership, so another officer must change it' using errcode = '42501';
  end if;
  if m.updated_at is distinct from (p->>'version')::timestamptz then raise exception 'Somebody changed this member in the meantime. Close this window and open it again' using errcode = '22023'; end if;
  for k, v in select key, value from jsonb_each_text(p) where key <> 'heirs' loop
    if length(v) > 160 then raise exception 'One of the answers is too long' using errcode = '22023'; end if;
  end loop;

  if btrim(coalesce(p->>'income', '')) !~ '^([0-9]{1,10}(\.[0-9]{1,2})?)?$' then raise exception 'Check the monthly income' using errcode = '22023'; end if;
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
  foreach k in array array['edu', 'mar', 'work', 'mother', 'income', 'income_src', 'disability', 'issue', 'expiry', 'kebele', 'house', 'email', 'pobox', 'efn', 'efa', 'egf', 'ecity', 'eworeda', 'ephone', 'eemail'] loop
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
end; $function$;

create or replace function public.exit_facts(p_member uuid, p_kind text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; r record; b text[] := '{}'; b_loans text[] := '{}'; b_money text[] := '{}'; v_save numeric; v_int numeric; v_n integer; v_worth numeric; v_owed numeric; v_fee numeric; v_net numeric; v_loans jsonb; v_rules jsonb; v_no text; v_today date := public.business_today();
begin
  select * into m from public.members where id = p_member;
  select exit_rules into v_rules from public.org_settings where id;
  select coalesce(sum(a.balance), 0), coalesce(sum(public.exit_interest(a)), 0) into v_save, v_int from public.accounts a where a.member_id = m.id and a.status <> 'Closed';
  select coalesce(sum(shares_count), 0), coalesce(sum(total_amount), 0) into v_n, v_worth from public.shares where member_id = m.id and status = 'Verified';
  select coalesce(sum(q.owed), 0), coalesce(jsonb_agg(jsonb_build_object('number', q.no, 'owed', q.owed, 'lost', q.status = 'Written off') order by q.no), '[]') into v_owed, v_loans
    from (select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, public.loan_all_owed(l) as owed, l.status from public.loans l where l.member_id = m.id and l.status in ('Active', 'Written off')) q where q.owed > 0;
  v_net := v_save + v_int + v_worth - v_owed;
  v_fee := case when p_kind = 'left' then least(greatest(v_net, 0), coalesce((v_rules->>'fee')::numeric, 0)) else 0 end;

  if m.kyc_status <> 'verified' then b := b || 'The ID check is not approved yet'::text; elsif m.app_opened_at is not null then b := b || 'The ID check is not finished yet'::text; end if;
  if v_net < 0 then b_loans := b_loans || format('The savings and shares do not cover the loans. ETB %s must be paid first', to_char(-v_net, 'FM999,999,999,990.00')); end if;
  for r in select l.*, public.loan_to_come(l) as more from public.loans l where l.member_id = m.id and l.status in ('Pending', 'Approved', 'Active') loop
    v_no := coalesce(r.loan_number, 'LN-' || upper(left(r.id::text, 8)));
    if r.status <> 'Active' then b_loans := b_loans || format('Loan request %s is still open. Refuse it or finish it first', v_no);
    elsif r.more > 0 then b_loans := b_loans || format('Loan %s still has parts to pay out. End the payout first', v_no); end if;
  end loop;
  if exists (select 1 from public.loan_guarantees x join public.loans l on l.id = x.loan_id where x.guarantor_id = m.id and x.member_id <> m.id and x.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off')) then
    b_loans := b_loans || 'The savings and shares guarantee the loan of another member. That loan must be repaid or get another guarantee'::text; end if;
  for r in select * from public.accounts where member_id = m.id and status not in ('Verified', 'New', 'Pending', 'Closed') order by account_number loop
    b := b || format('Account %s is not open (%s). Open it again first', r.account_number, r.status); end loop;
  for r in select h.number, h.amount, h.kind, a.account_number from public.account_holds h join public.accounts a on a.id = h.account_id where h.member_id = m.id and h.status in ('Pending', 'Active') order by h.asked_at loop
    b := b || format('ETB %s is reserved on account %s (%s, %s). End that first', to_char(r.amount, 'FM999,999,999,990.00'), r.account_number, r.kind, r.number); end loop;
  if p_kind = 'left' then
    for r in select * from public.accounts where member_id = m.id and status = 'Verified' and matures_on > v_today order by account_number loop
      b := b || format('Time deposit %s is locked until %s', r.account_number, to_char(r.matures_on, 'DD Mon YYYY')); end loop;
  end if;
  if exists (select 1 from public.transactions where member_id = m.id and status = 'Pending') or exists (select 1 from public.payment_notices where member_id = m.id and status = 'waiting') then b := b || 'A payment is still waiting for a decision'::text; end if;
  if exists (select 1 from public.shares where member_id = m.id and status = 'Pending') or exists (select 1 from public.share_requests where status = 'Pending' and (member_id = m.id or to_member_id = m.id)) then b_money := b_money || 'A share request is still waiting for a decision'::text; end if;
  if exists (select 1 from public.loan_collections c where c.member_id = m.id and c.status = 'Waiting') or exists (select 1 from public.collateral_recoveries c where c.member_id = m.id and c.status in ('Waiting', 'Approved'))
     or exists (select 1 from public.loan_write_offs w where w.member_id = m.id and w.status = 'Pending') then b_loans := b_loans || 'A request about the late loan is still open. Finish it first'::text; end if;
  return jsonb_build_object('savings', v_save, 'interest', v_int, 'shares', v_n, 'share_amount', v_worth, 'loans', v_loans, 'owed', v_owed, 'fee', v_fee, 'pays', greatest(v_net - v_fee, 0), 'blockers', to_jsonb(b || b_loans || b_money), 'parts', jsonb_build_object('savings', b, 'loans', b_loans, 'money', b_money));
end $$;

create or replace function public.aml_case(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare c public.aml_cases%rowtype; m public.members%rowtype; v_me uuid := public.second_person(); v_maker boolean;
begin
  perform public.require_staff();
  select * into c from public.aml_cases where id = p_id;
  if c.id is null or not public.may_aml(c.branch_id) or public.is_own_member(c.member_id) then raise exception 'Your access does not include this case' using errcode = '42501'; end if;
  select * into m from public.members where id = c.member_id;
  v_maker := exists (select 1 from public.transactions where id = any(c.tx_ids) and v_me in (maker_id, checker_id));
  return jsonb_build_object('id', c.id, 'number', c.number, 'rule', (select name from public.aml_rules where code = c.rule), 'facts', c.facts, 'status', c.status, 'day', c.day, 'amount', c.amount, 'found_at', c.found_at, 'paper', c.paper, 'reported_on', c.reported_on, 'branch', (select name from public.branches where id = c.branch_id),
    'member_id', m.id, 'member', m.full_name, 'member_number', m.member_number, 'kind', m.kind, 'phone', m.phone, 'occupation', m.occupation, 'work', coalesce(m.application->>'work', m.institution->>'sector'), 'income', m.application->>'income', 'income_src', m.application->>'income_src', 'joined', m.created_at, 'kyc', m.kyc_status, 'others', (select count(*) from public.aml_cases o where o.member_id = m.id and o.id <> c.id),
    'maker', v_maker, 'second', coalesce(c.flagged_by = v_me, false),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('ref', t.tx_ref, 'at', t.created_at, 'type', t.tx_type, 'in', t.tx_type = 'deposit' or t.balance_after > t.balance_before, 'channel', coalesce(t.payment_gateway, 'Cash'), 'amount', t.amount, 'text', t.narration, 'by', p.full_name, 'branch', b.name) order by t.created_at), '[]') from public.transactions t join public.branches b on b.id = t.branch_id left join public.profiles p on p.id = t.maker_id where t.id = any(c.tx_ids)),
    'steps', (select coalesce(jsonb_agg(jsonb_build_object('at', s.at, 'by', p.full_name, 'action', s.action, 'note', s.note) order by s.id), '[]') from public.aml_steps s left join public.profiles p on p.id = s.by_id where s.case_id = c.id));
end $$;

create or replace function public.record_cost(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare v_branch uuid := coalesce(nullif(p->>'branch', '')::uuid, public.my_branch()); v_type text; v_amt numeric; v_day date; v_today date := public.business_today(); v_why text; v_cash numeric; c public.branch_costs%rowtype; r jsonb; v_to uuid[]; v_gm boolean; v_plan jsonb; v_over boolean;
begin
  if not (public.is_super_admin() or (public.has_permission('finance.costs') and v_branch = public.my_branch())) then raise exception 'The finance officer of the branch records its costs' using errcode = '42501'; end if;
  if v_branch is null or not exists (select 1 from public.branches where id = v_branch and is_active) then raise exception 'Choose the branch' using errcode = '22023'; end if;
  select name into v_type from public.register_items where kind = 'cost_type' and status = 'Active' and id::text = p->>'type';
  if v_type is null then raise exception 'Choose the kind of cost' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' or (p->>'amount')::numeric <= 0 then raise exception 'Enter the amount' using errcode = '22023'; end if;
  v_amt := (p->>'amount')::numeric;
  if coalesce(p->>'method', '') not in ('Cash', 'Bank Transfer', 'Telebirr SuperApp') then raise exception 'Choose how it was paid' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'payee', ''))) not between 2 and 100 then raise exception 'Write who was paid' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'reference', ''))) not between 1 and 60 then raise exception 'Enter the number of the receipt or bank transfer' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'detail', ''))) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  if coalesce(p->>'day', '') !~ '^\d{4}-\d\d-\d\d$' then raise exception 'Choose the day it was paid' using errcode = '22023'; end if;
  v_day := (p->>'day')::date;
  if v_day > v_today then raise exception 'This day has not come yet' using errcode = '22023'; end if;
  if v_day < v_today - (select (cost_rules->>'back_days')::integer from public.org_settings where id) then raise exception 'A cost can be dated up to % days back', (select cost_rules->>'back_days' from public.org_settings where id) using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('close:' || v_branch, 0)); perform pg_advisory_xact_lock(hashtextextended('cash:' || v_branch, 0));
  v_why := public.cost_day_blocked(v_branch, p->>'method', v_day); if v_why is not null then raise exception '%', v_why using errcode = '22023'; end if;
  if exists (select 1 from public.branch_costs where branch_id = v_branch and status in ('Pending', 'Completed') and amount = v_amt and method = p->>'method' and lower(reference) = lower(btrim(p->>'reference')) and lower(payee) = lower(btrim(p->>'payee'))) then
    raise exception 'This cost is already recorded with the same receipt number' using errcode = '22023';
  end if;
  if p->>'method' = 'Cash' then
    v_cash := public.branch_cash(v_branch, v_today) - (select coalesce(sum(amount), 0) from public.branch_costs where branch_id = v_branch and status = 'Pending' and method = 'Cash');
    if v_cash < v_amt then raise exception 'The branch has only % in cash for this', public.cost_money(greatest(v_cash, 0)) using errcode = '22023'; end if;
  end if;
  v_plan := public.budget_state(v_branch, v_type, v_day); v_over := coalesce((v_plan->>'left')::numeric < v_amt, false);
  if v_over and (select budget_rules->>'over' from public.org_settings where id) = 'stop' then
    raise exception 'The budget of % for this year has only % left. Ask for a changed budget first', v_type, public.cost_money(greatest((v_plan->>'left')::numeric, 0)) using errcode = '22023'; end if;
  insert into public.branch_costs(branch_id, type_name, payee, detail, amount, method, reference, paid_on, prepared_by)
  values (v_branch, v_type, btrim(p->>'payee'), nullif(btrim(coalesce(p->>'detail', '')), ''), v_amt, p->>'method', btrim(p->>'reference'), v_day, auth.uid()) returning * into c;
  v_gm := v_amt > (select (cost_rules->>'gm_above')::numeric from public.org_settings where id);
  v_to := case when v_gm then array[public.general_manager_of(v_branch)] || array(select id from public.profiles where role = 'super_admin' and account_status = 'active') else public.staff_who_can('branch.approve', v_branch) end;
  perform public.notify_users(v_to, 'waiting_cost', 'Cost to approve', v_type || ', ' || public.cost_money(v_amt) || ' to ' || c.payee || ' (' || c.number || ').' || case when v_over then ' This is above the budget.' else '' end || ' Open Finance, Running Costs.', c.id);
  return jsonb_build_object('id', c.id, 'number', c.number, 'gm', v_gm, 'over', v_over);
end $$;

create or replace function public.cost_list(p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_all boolean := public.is_super_admin(); v_mine uuid[] := public.my_gm_branches(); v_rec boolean; v_first date := date_trunc('month', public.business_today())::date;
begin
  if not v_all then
    if not exists (select 1 from public.current_active_profile() x where x.role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
    if public.has_permission('finance.costs') or public.has_permission('branch.approve') or public.has_permission('branch.reports') or public.has_permission('audit.read_only') then v_mine := v_mine || public.my_branch(); end if;
    if cardinality(array_remove(v_mine, null)) = 0 then raise exception 'Your access does not include running costs' using errcode = '42501'; end if;
    if p_branch is not null and not p_branch = any(v_mine) then raise exception 'You can only see your own branch' using errcode = '42501'; end if;
  end if;
  v_rec := v_all or public.has_permission('finance.costs');
  return (with q as (select c.*, b.name as branch, p.full_name as by_name, r.full_name as reviewer, k.full_name as cancel_name, x.full_name as cancelled_name, c.status = 'Pending' or (c.status = 'Completed' and c.cancel_at is not null) as waits
      from public.branch_costs c join public.branches b on b.id = c.branch_id left join public.profiles p on p.id = c.prepared_by left join public.profiles r on r.id = c.reviewed_by left join public.profiles k on k.id = c.cancel_by left join public.profiles x on x.id = c.cancelled_by
      where (v_all or c.branch_id = any(v_mine)) and (p_branch is null or c.branch_id = p_branch))
    select jsonb_build_object('today', public.business_today(), 'can_record', v_rec, 'can_choose', v_all, 'gm_above', (select (cost_rules->>'gm_above')::numeric from public.org_settings where id), 'back_days', (select (cost_rules->>'back_days')::integer from public.org_settings where id),
      'types', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'what', data->>'description') order by code = 'OTH', name), '[]') from public.register_items where kind = 'cost_type' and status = 'Active'),
      'waiting', (select count(*) from q where waits), 'waiting_sum', (select coalesce(sum(amount), 0) from q where status = 'Pending'),
      'month', (select coalesce(sum(amount), 0) from q where status = 'Completed' and paid_on >= v_first), 'last_month', (select coalesce(sum(amount), 0) from q where status = 'Completed' and paid_on >= (v_first - interval '1 month') and paid_on < v_first),
      'by_type', (select coalesce(jsonb_agg(jsonb_build_array(type_name, s) order by s desc), '[]') from (select type_name, sum(amount) as s from q where status = 'Completed' and paid_on >= v_first group by 1) t),
      'rows', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', l.number, 'branch', l.branch, 'type', l.type_name, 'payee', l.payee, 'detail', l.detail, 'amount', l.amount, 'method', l.method, 'reference', l.reference, 'day', l.paid_on, 'status', l.status,
          'by', l.by_name, 'at', l.prepared_at, 'reviewer', l.reviewer, 'reviewed_at', l.reviewed_at, 'note', l.review_note, 'cancel', l.cancel_at is not null, 'cancel_by', l.cancel_name, 'cancel_note', l.cancel_note, 'cancelled_by', l.cancelled_name, 'cancelled_at', l.cancelled_at,
          'budget', case when l.status = 'Pending' and not l.is_asset then public.budget_state(l.branch_id, l.type_name, l.paid_on, l.id) end, 'waits', l.waits, 'gm', l.amount > (select (cost_rules->>'gm_above')::numeric from public.org_settings where id), 'can', l.waits and public.may_review_cost(l.branch_id, l.amount), 'own', l.waits and coalesce(case when l.cancel_at is null then l.prepared_by else l.cancel_by end = auth.uid(), false),
          'blocked', l.waits and coalesce(case when l.cancel_at is null then l.prepared_by else l.cancel_by end = public.second_person(), false), 'can_cancel', l.status = 'Completed' and l.cancel_at is null and (v_rec or public.may_review_cost(l.branch_id, l.amount))) order by l.waits desc, l.paid_on desc, l.prepared_at desc)
        from (select * from q order by waits desc, paid_on desc, prepared_at desc limit 300) l), '[]'), 'more', (select count(*) > 300 from q)));
end $$;

revoke all on function public.apply_hold(), public.ask_hold(jsonb), public.review_hold(uuid, boolean, text), public.ask_hold_end(uuid, text), public.holds_daily(), public.guard_hold_close(), public.ask_representative(jsonb), public.review_representative(uuid, boolean, text), public.end_representative(uuid, text), public.representatives_now(uuid), public.pay_by_representative(uuid, boolean, text, text, uuid, numeric, uuid, text, text, text), public.member_extras(uuid), public.member_requests_waiting(),
  public.may_prepare_budget(uuid), public.may_approve_budget(uuid), public.may_see_budget(uuid), public.budget_state(uuid, text, date, uuid), public.budget_page(uuid, date), public.save_budget(jsonb), public.review_budget(uuid, boolean, text), public.save_budget_rules(jsonb), public.may_check_all(), public.head_office_overview(uuid), public.head_office_list(text, uuid, text, text, text), public.head_office_check(uuid, text, text) from public, anon, authenticated;
grant execute on function public.ask_hold(jsonb), public.review_hold(uuid, boolean, text), public.ask_hold_end(uuid, text), public.ask_representative(jsonb), public.review_representative(uuid, boolean, text), public.end_representative(uuid, text), public.representatives_now(uuid), public.pay_by_representative(uuid, boolean, text, text, uuid, numeric, uuid, text, text, text), public.member_extras(uuid), public.member_requests_waiting(),
  public.budget_page(uuid, date), public.save_budget(jsonb), public.review_budget(uuid, boolean, text), public.save_budget_rules(jsonb), public.may_check_all(), public.head_office_overview(uuid), public.head_office_list(text, uuid, text, text, text), public.head_office_check(uuid, text, text) to authenticated;
