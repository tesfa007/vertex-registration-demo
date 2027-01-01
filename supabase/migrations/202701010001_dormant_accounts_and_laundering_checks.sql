-- 1. Inactive accounts: an account without any movement of the member for a set time becomes dormant. The member is told first. Money cannot go out of a dormant account,
--    but interest and dividends still come in. To open it again one person checks who came, and another person approves.
-- 2. Money laundering checks: rules find payments worth a closer look. Each find is a case that staff clear or report; a report needs two people.
--    The member is never told about a case, and nobody works on a case about the own membership.
-- Idempotent: safe to re-run.

/* ================= inactive accounts ================= */
-- months per kind of account; 0: never. warn: days between the message to the member and the change.
alter table public.org_settings add column if not exists dormant_rules jsonb not null default '{"on": true, "warn": 30, "months": {"Compulsory Saving": 12, "Voluntary Saving": 12, "Regular Saving": 12, "Kids Saving": 0, "Time Deposit": 0}}';
alter table public.accounts add column if not exists dormant_since date, add column if not exists awake_at timestamptz;
create table if not exists public.dormant_clock (id boolean primary key default true check (id), ran_on date);
insert into public.dormant_clock(id) values (true) on conflict do nothing;
-- Who was told, and about which last movement. A new movement starts everything again.
create table if not exists public.dormant_told (account_id uuid primary key references public.accounts(id) on delete cascade, last_on date not null, told_on date not null);
create table if not exists public.account_wakeups (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'OPN-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  account_id uuid not null references public.accounts(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  paper text not null check (length(btrim(paper)) between 3 and 60),
  reason text not null check (length(btrim(reason)) between 5 and 300),
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  asked_by uuid references public.profiles(id) on delete set null default auth.uid(),
  asked_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text
);
create unique index if not exists idx_account_wakeups_one on public.account_wakeups(account_id) where status = 'Pending';
create index if not exists idx_account_wakeups_branch on public.account_wakeups(branch_id, status);

/* ================= money laundering checks ================= */
create table if not exists public.aml_rules (
  code text primary key check (code in ('large_cash', 'many_cash', 'cash_total', 'in_out', 'woke', 'new_member')),
  name text not null,
  is_on boolean not null default true,
  amount numeric(14,2) not null check (amount > 0),
  times integer check (times between 2 and 50),
  days integer check (days between 1 and 366),
  percent integer check (percent between 1 and 100),
  sort integer not null
);
insert into public.aml_rules(code, name, amount, times, days, percent, sort) values
  ('large_cash', 'Large cash payment', 100000, null, null, null, 1), ('many_cash', 'Many cash deposits in a short time', 50000, 3, 1, null, 2), ('cash_total', 'Much cash over a longer time', 300000, null, 30, null, 3),
  ('in_out', 'Money in and quickly out again', 100000, null, 3, 80, 4), ('woke', 'Large payment after a dormant account was opened again', 50000, null, 30, null, 5), ('new_member', 'Much money from a new member', 200000, null, 30, null, 6)
on conflict (code) do nothing;
-- Finished payments that the rules have not looked at yet. Writing one line here never holds a payment up.
create table if not exists public.aml_queue (tx_id uuid primary key references public.transactions(id) on delete cascade, at timestamptz not null default now());
create table if not exists public.aml_cases (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'AML-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  rule text not null references public.aml_rules(code),
  key text not null unique,
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  day date not null,
  amount numeric(14,2) not null,
  tx_ids uuid[] not null,
  facts text not null,
  status text not null default 'New' check (status in ('New', 'Suspicious', 'To report', 'Reported', 'Cleared')),
  flagged_by uuid references public.profiles(id) on delete set null,
  found_at timestamptz not null default now(),
  closed_at timestamptz,
  paper text,
  reported_on date
);
create index if not exists idx_aml_cases_branch on public.aml_cases(branch_id, status);
create index if not exists idx_aml_cases_member on public.aml_cases(member_id, rule, day);
create table if not exists public.aml_steps (
  id bigint generated always as identity primary key,
  case_id uuid not null references public.aml_cases(id) on delete restrict,
  by_id uuid references public.profiles(id) on delete set null default auth.uid(),
  at timestamptz not null default now(),
  action text not null,
  note text
);
create index if not exists idx_aml_steps_case on public.aml_steps(case_id);

do $$ declare t text; begin
  foreach t in array array['dormant_clock', 'dormant_told', 'account_wakeups', 'aml_rules', 'aml_queue', 'aml_cases', 'aml_steps'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
    execute format('drop trigger if exists trg_audit on public.%I', t);
  end loop;
end $$;
create trigger trg_audit after insert or update on public.account_wakeups for each row execute function public.write_audit_log('Opening a dormant account');
create trigger trg_audit after update on public.aml_rules for each row execute function public.write_audit_log('Money laundering rule');
do $$ begin
  if not exists (select 1 from public.permission_catalog where permission = 'aml.check') then
    insert into public.permission_catalog (permission, module, label, sort) values ('aml.check', 'Auditing', 'Work on money laundering checks', 62);
    insert into public.role_permissions (role, permission) values ('branch_manager', 'aml.check'), ('auditor', 'aml.check') on conflict do nothing;
    insert into public.user_group_permissions (group_id, permission) select distinct group_id, 'aml.check' from public.user_group_permissions where permission in ('audit.read_only', 'branch.approve') on conflict do nothing;
  end if;
end $$;

/* ---------- dormant: the daily work ---------- */
create or replace function public.account_last_move(a public.accounts) returns date language sql stable security definer set search_path = public as $$
  -- Interest, dividends, fees and corrections come from the system, so they are not a movement of the member.
  select (greatest(a.created_at, a.awake_at, (select max(c.created_at) from public.transactions c where c.account_id = a.id and c.status in ('Completed', 'Pending') and c.tx_type not in ('savings_interest', 'dividend', 'fee', 'reversal'))) at time zone 'Africa/Addis_Ababa')::date;
$$;
create or replace function public.dormant_daily(p_force boolean default false) returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb := (select dormant_rules from public.org_settings where id); t date := public.business_today(); v_warn integer := (r->>'warn')::integer; x record; v_told integer := 0; v_done integer := 0; v_user uuid;
begin
  if not (r->>'on')::boolean then return jsonb_build_object('told', 0, 'dormant', 0); end if;
  update public.dormant_clock set ran_on = t where id and (p_force or ran_on is distinct from t);
  if not found then return null; end if;
  for x in select a.id, a.member_id, a.branch_id, a.account_number, a.category, q.last_on, (q.last_on + make_interval(months => (r->'months'->>a.category)::integer))::date as due, w.told_on, w.last_on as told_for
      from public.accounts a join public.members m on m.id = a.member_id cross join lateral (select public.account_last_move(a) as last_on) q left join public.dormant_told w on w.account_id = a.id
      where a.status = 'Verified' and m.left_at is null and coalesce((r->'months'->>a.category)::integer, 0) > 0 and q.last_on + make_interval(months => (r->'months'->>a.category)::integer) <= t + v_warn
        -- An account with an open loan or a payment on its way is in use.
        and not exists (select 1 from public.loans l where l.account_id = a.id and l.status in ('Pending', 'Approved', 'Active', 'Written off')) and not exists (select 1 from public.transactions p where p.account_id = a.id and p.status = 'Pending')
      order by a.id loop
    if x.told_on is null or x.told_for <> x.last_on then
      insert into public.dormant_told values (x.id, x.last_on, t) on conflict (account_id) do update set last_on = excluded.last_on, told_on = excluded.told_on;
      select user_id into v_user from public.members where id = x.member_id;
      if v_user is not null then perform public.tell_member(v_user, 'account', 'Your account is quiet', 'Account ****' || right(x.account_number, 4) || ' had no movement since ' || to_char(x.last_on, 'FMDD Mon YYYY') || '. Pay something in or move money before ' || to_char(greatest(x.due, t + v_warn), 'FMDD Mon YYYY') || ', so it stays open for payments.', x.id); end if;
      v_told := v_told + 1;
    elsif x.due <= t and x.told_on + v_warn <= t then
      update public.accounts set status = 'Dormant', updated_at = now() where id = x.id and status = 'Verified';
      delete from public.dormant_told where account_id = x.id; v_done := v_done + 1;
      select user_id into v_user from public.members where id = x.member_id;
      if v_user is not null then perform public.tell_member(v_user, 'account', 'Your account is dormant', 'Account ****' || right(x.account_number, 4) || ' had no movement since ' || to_char(x.last_on, 'FMDD Mon YYYY') || '. Your money is safe and still earns interest. Visit your branch with your ID to use it again.', x.id); end if;
    end if;
  end loop;
  delete from public.dormant_told w using public.accounts a where a.id = w.account_id and (a.status <> 'Verified' or public.account_last_move(a) <> w.last_on);
  if v_done > 0 then
    for x in select a.branch_id, count(*) as n from public.accounts a where a.status = 'Dormant' and a.dormant_since = t group by 1 loop
      perform public.notify_users(public.staff_who_can('branch.approve', x.branch_id), 'waiting_account', 'Accounts became dormant', x.n || case when x.n = 1 then ' account' else ' accounts' end || ' without movement. Open Member Management, Account.', null);
    end loop;
  end if;
  return jsonb_build_object('told', v_told, 'dormant', v_done);
end $$;

-- Out of dormant only with the approval of a second person, or closed for good.
create or replace function public.guard_dormant() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'Dormant' and old.status <> 'Dormant' then new.dormant_since := public.business_today();
  elsif old.status = 'Dormant' and new.status <> 'Dormant' then
    if new.status <> 'Closed' and coalesce(current_setting('vertex.wake', true), '') <> new.id::text then raise exception 'This account is dormant. Ask to open it again, and another person approves it' using errcode = '42501'; end if;
    new.dormant_since := null; if new.status <> 'Closed' then new.awake_at := now(); end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_dormant on public.accounts;
create trigger trg_dormant before update of status on public.accounts for each row execute function public.guard_dormant();

create or replace function public.may_ask_wakeup(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = public.my_branch() and (public.has_permission('members.update_branch') or public.has_permission('finance.deposit') or public.has_permission('branch.approve')), false);
$$;
create or replace function public.may_approve_wakeup(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = any(public.my_gm_branches()), false) or coalesce(p_branch = public.my_branch() and public.has_permission('branch.approve'), false);
$$;
create or replace function public.request_wakeup(p_account uuid, p_paper text, p_reason text, p_checked boolean) returns jsonb language plpgsql security definer set search_path = public as $$
declare a public.accounts%rowtype; w public.account_wakeups%rowtype; m public.members%rowtype;
begin
  perform public.require_staff();
  select * into a from public.accounts where id = p_account for update; select * into m from public.members where id = a.member_id;
  if a.id is null or not public.may_ask_wakeup(a.branch_id) then raise exception 'Your access does not include this account' using errcode = '42501'; end if;
  if a.status <> 'Dormant' then raise exception 'This account is not dormant' using errcode = '22023'; end if;
  if public.is_own_member(a.member_id) then raise exception 'This is your own account, so another officer must do this' using errcode = '42501'; end if;
  if m.left_at is not null then raise exception 'This member has left Vertex' using errcode = '22023'; end if;
  if p_checked is not true then raise exception 'Check the ID of the person first' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_paper, ''))) not between 3 and 60 then raise exception 'Write which ID you checked, with its number' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) not between 5 and 300 then raise exception 'Write why the account is opened again, 5 to 300 characters' using errcode = '22023'; end if;
  if exists (select 1 from public.account_wakeups where account_id = a.id and status = 'Pending') then raise exception 'This is already waiting for approval' using errcode = '22023'; end if;
  insert into public.account_wakeups(account_id, member_id, branch_id, paper, reason) values (a.id, a.member_id, a.branch_id, btrim(p_paper), btrim(p_reason)) returning * into w;
  perform public.notify_users(array_remove(public.staff_who_can('branch.approve', a.branch_id), auth.uid()), 'waiting_account', 'Dormant account to open again', m.full_name || ', account ' || a.account_number || ' (' || w.number || '). Open Member Management, Account.', w.id);
  return jsonb_build_object('id', w.id, 'number', w.number);
end $$;
create or replace function public.review_wakeup(p_id uuid, p_yes boolean, p_note text default null) returns text language plpgsql security definer set search_path = public as $$
declare w public.account_wakeups%rowtype; a public.accounts%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  perform public.require_staff();
  select * into w from public.account_wakeups where id = p_id for update;
  if w.id is null or w.status <> 'Pending' then raise exception 'This request is not waiting' using errcode = '22023'; end if;
  if not public.may_approve_wakeup(w.branch_id) and (coalesce(p_yes, false) or w.asked_by is distinct from auth.uid()) then raise exception 'The branch manager decides on this' using errcode = '42501'; end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.account_wakeups set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = w.id;
    if w.asked_by is distinct from auth.uid() then perform public.notify_users(array[w.asked_by], 'result', 'Account stays dormant', w.number || ': ' || v_note, w.id); end if;
    return 'Rejected';
  end if;
  if w.asked_by = public.second_person() then raise exception 'You asked for this, so another person must approve it' using errcode = '42501'; end if;
  if public.own_loan(w.member_id) then raise exception 'This is your own account, so another person must approve it' using errcode = '42501'; end if;
  select * into a from public.accounts where id = w.account_id for update;
  if a.status <> 'Dormant' then raise exception 'This account is not dormant any more' using errcode = '22023'; end if;
  perform set_config('vertex.wake', a.id::text, true);
  update public.accounts set status = 'Verified', updated_at = now() where id = a.id;
  perform set_config('vertex.wake', '', true);
  update public.account_wakeups set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = w.id;
  if w.asked_by is distinct from auth.uid() then perform public.notify_users(array[w.asked_by], 'result', 'Account is open again', w.number || ', account ' || a.account_number || '.', w.id); end if;
  perform public.notify_users(array[(select user_id from public.members where id = w.member_id)], 'account', 'Your account is open again', 'Account ****' || right(a.account_number, 4) || ' can be used for all payments again.', a.id);
  return 'Completed';
end $$;
create or replace function public.dormant_page() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_all boolean := public.is_super_admin(); b uuid := public.my_branch(); v_mine uuid[] := public.my_gm_branches(); v_bal boolean := public.balances_visible();
begin
  perform public.require_staff();
  if not v_all and cardinality(v_mine) = 0 and not coalesce(public.has_permission('members.view_branch') or public.may_ask_wakeup(b), false) then raise exception 'Your access does not include accounts' using errcode = '42501'; end if;
  return jsonb_build_object('rules', (select dormant_rules from public.org_settings where id),
    'requests', (select coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'number', w.number, 'member', m.full_name, 'member_number', m.member_number, 'account', a.account_number, 'category', a.category, 'since', a.dormant_since, 'balance', case when v_bal then a.balance end, 'paper', w.paper, 'reason', w.reason, 'by', p.full_name, 'at', w.asked_at, 'branch', br.name,
        'can', public.may_approve_wakeup(w.branch_id), 'own', coalesce(w.asked_by = public.second_person(), false) or public.own_loan(w.member_id), 'mine', coalesce(w.asked_by = auth.uid(), false)) order by w.asked_at), '[]')
      from public.account_wakeups w join public.accounts a on a.id = w.account_id join public.members m on m.id = w.member_id join public.branches br on br.id = w.branch_id left join public.profiles p on p.id = w.asked_by where w.status = 'Pending' and (v_all or w.branch_id = b or w.branch_id = any(v_mine))),
    'dormant', (select coalesce(jsonb_agg(x.j order by x.since desc), '[]') from (select a.dormant_since as since, jsonb_build_object('id', a.id, 'member_id', m.id, 'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'account', a.account_number, 'category', a.category, 'since', a.dormant_since, 'last', public.account_last_move(a), 'balance', case when v_bal then a.balance end, 'branch', br.name,
        'waiting', exists (select 1 from public.account_wakeups w where w.account_id = a.id and w.status = 'Pending'), 'ask', public.may_ask_wakeup(a.branch_id)) as j
      from public.accounts a join public.members m on m.id = a.member_id join public.branches br on br.id = a.branch_id where a.status = 'Dormant' and (v_all or a.branch_id = b or a.branch_id = any(v_mine)) order by a.dormant_since desc limit 500) x),
    'soon', (select coalesce(jsonb_agg(x.j order by x.d), '[]') from (select w.told_on as d, jsonb_build_object('member_id', m.id, 'member', m.full_name, 'phone', m.phone, 'account', a.account_number, 'category', a.category, 'last', w.last_on, 'told', w.told_on, 'app', m.user_id is not null, 'branch', br.name) as j
      from public.dormant_told w join public.accounts a on a.id = w.account_id join public.members m on m.id = a.member_id join public.branches br on br.id = a.branch_id where a.status = 'Verified' and (v_all or a.branch_id = b or a.branch_id = any(v_mine)) order by w.told_on limit 500) x));
end $$;
create or replace function public.save_dormant_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare k text; v jsonb := '{}';
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if jsonb_typeof(p->'on') is distinct from 'boolean' then raise exception 'Choose yes or no' using errcode = '22023'; end if;
  if coalesce(p->>'warn', '') !~ '^[0-9]{1,3}$' or (p->>'warn')::integer not between 7 and 180 then raise exception 'The member is told 7 to 180 days before' using errcode = '22023'; end if;
  foreach k in array array['Compulsory Saving', 'Voluntary Saving', 'Regular Saving', 'Kids Saving', 'Time Deposit'] loop
    if coalesce(p->'months'->>k, '') !~ '^[0-9]{1,3}$' or (p->'months'->>k)::integer > 120 or (p->'months'->>k)::integer between 1 and 2 then raise exception '%: 3 to 120 months, or 0 for never', k using errcode = '22023'; end if;
    v := v || jsonb_build_object(k, (p->'months'->>k)::integer);
  end loop;
  update public.org_settings set dormant_rules = jsonb_build_object('on', p->'on', 'warn', (p->>'warn')::integer, 'months', v), updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- money laundering: finding ---------- */
create or replace function public.aml_remember() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'Completed' and new.tx_type in ('deposit', 'withdrawal', 'transfer') and (tg_op = 'INSERT' or old.status <> 'Completed') then insert into public.aml_queue(tx_id) values (new.id) on conflict do nothing; end if;
  return null;
exception when others then raise warning 'Money laundering checks: %', sqlerrm; return null;
end $$;
drop trigger if exists trg_aml on public.transactions;
create trigger trg_aml after insert or update of status on public.transactions for each row execute function public.aml_remember();

create or replace function public.aml_scan() returns integer language plpgsql security definer set search_path = public as $$
declare q record; r public.aml_rules%rowtype; v_sum numeric; v_out numeric; v_n integer; v_ids uuid[]; v_new integer := 0; v_from date; v_money text := 'FM999,999,999,990.00'; v_id uuid; v_made uuid[] := '{}'; x record;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('aml-scan', 0)) then return 0; end if;
  for q in select t.*, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, coalesce(t.payment_gateway, 'Cash') = 'Cash' and t.tx_type in ('deposit', 'withdrawal') as cash, t.tx_type = 'deposit' or (t.tx_type = 'transfer' and t.balance_after > t.balance_before) as money_in, a.awake_at, m.created_at as joined, k.tx_id
      from public.aml_queue k join public.transactions t on t.id = k.tx_id join public.accounts a on a.id = t.account_id join public.members m on m.id = t.member_id order by k.at, k.tx_id limit 1000 for update of k skip locked loop
    delete from public.aml_queue where tx_id = q.tx_id;
    continue when q.status <> 'Completed' or exists (select 1 from public.transactions v where v.reverses = q.id and v.status = 'Completed');
    for r in select * from public.aml_rules where is_on order by sort loop
      v_id := null; v_from := q.day - coalesce(r.days, 1) + 1;
      if r.code = 'large_cash' and q.cash and q.amount >= r.amount then
        insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'large_cash:' || q.id, q.member_id, q.branch_id, q.day, q.amount, array[q.id], 'Cash ' || q.tx_type || ' of ETB ' || to_char(q.amount, v_money)) on conflict (key) do nothing returning id into v_id;
      elsif r.code = 'many_cash' and q.cash and q.tx_type = 'deposit' then
        select count(*), sum(amount), array_agg(id order by created_at) into v_n, v_sum, v_ids from public.counted_transactions where member_id = q.member_id and status = 'Completed' and tx_type = 'deposit' and coalesce(payment_gateway, 'Cash') = 'Cash' and (created_at at time zone 'Africa/Addis_Ababa')::date between v_from and q.day;
        if v_n >= r.times and v_sum >= r.amount then
          -- One case for the same days; more deposits are added while nobody has worked on it.
          select id into v_id from public.aml_cases where rule = r.code and member_id = q.member_id and day > q.day - r.days and day <= q.day + r.days - 1 order by day desc limit 1;
          if v_id is not null then update public.aml_cases set tx_ids = v_ids, amount = v_sum, day = greatest(day, q.day), facts = v_n || ' cash deposits, together ETB ' || to_char(v_sum, v_money) where id = v_id and status = 'New'; v_id := null;
          else insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'many_cash:' || q.member_id || ':' || q.day, q.member_id, q.branch_id, q.day, v_sum, v_ids, v_n || ' cash deposits, together ETB ' || to_char(v_sum, v_money)) on conflict (key) do nothing returning id into v_id; end if;
        end if;
      elsif r.code = 'cash_total' and q.cash then
        select sum(amount), array_agg(id order by created_at) into v_sum, v_ids from public.counted_transactions where member_id = q.member_id and status = 'Completed' and tx_type in ('deposit', 'withdrawal') and coalesce(payment_gateway, 'Cash') = 'Cash' and (created_at at time zone 'Africa/Addis_Ababa')::date between v_from and q.day;
        if v_sum >= r.amount and not exists (select 1 from public.aml_cases where rule = r.code and member_id = q.member_id and day > q.day - r.days) then
          insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'cash_total:' || q.member_id || ':' || q.day, q.member_id, q.branch_id, q.day, v_sum, v_ids, 'ETB ' || to_char(v_sum, v_money) || ' in cash within ' || r.days || ' days') on conflict (key) do nothing returning id into v_id;
        end if;
      elsif r.code = 'in_out' and not q.money_in then
        -- Transfers between the own accounts are not money in or out.
        select coalesce(sum(t.amount) filter (where t.v > 0), 0), coalesce(sum(t.amount) filter (where t.v < 0), 0), array_agg(t.id order by t.created_at) into v_sum, v_out, v_ids from (select c.id, c.amount, c.created_at, case when c.tx_type = 'deposit' or (c.tx_type = 'transfer' and c.balance_after > c.balance_before) then 1 else -1 end as v
          from public.counted_transactions c where c.member_id = q.member_id and c.status = 'Completed' and c.tx_type in ('deposit', 'withdrawal', 'transfer') and (c.created_at at time zone 'Africa/Addis_Ababa')::date between v_from and q.day
            and not (c.tx_type = 'transfer' and exists (select 1 from public.transactions o where o.member_id = c.member_id and o.id <> c.id and o.idempotency_key = case when c.idempotency_key like '%:dr' then regexp_replace(c.idempotency_key, ':dr$', ':cr') else regexp_replace(c.idempotency_key, ':cr$', ':dr') end))) t;
        if v_sum >= r.amount and v_out >= v_sum * r.percent / 100 and not exists (select 1 from public.aml_cases where rule = r.code and member_id = q.member_id and day > q.day - r.days) then
          insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'in_out:' || q.member_id || ':' || q.day, q.member_id, q.branch_id, q.day, v_sum, v_ids, 'ETB ' || to_char(v_sum, v_money) || ' came in and ETB ' || to_char(v_out, v_money) || ' went out within ' || r.days || case when r.days = 1 then ' day' else ' days' end) on conflict (key) do nothing returning id into v_id;
        end if;
      elsif r.code = 'woke' and q.awake_at is not null and q.created_at >= q.awake_at and q.created_at < q.awake_at + make_interval(days => r.days) and q.amount >= r.amount then
        insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'woke:' || q.id, q.member_id, q.branch_id, q.day, q.amount, array[q.id], initcap(q.tx_type) || ' of ETB ' || to_char(q.amount, v_money) || '. The account was dormant until ' || to_char(q.awake_at at time zone 'Africa/Addis_Ababa', 'FMDD Mon YYYY')) on conflict (key) do nothing returning id into v_id;
      elsif r.code = 'new_member' and q.money_in and q.created_at < q.joined + make_interval(days => r.days) then
        select sum(amount), array_agg(id order by created_at) into v_sum, v_ids from public.counted_transactions where member_id = q.member_id and status = 'Completed' and tx_type = 'deposit' and created_at < q.joined + make_interval(days => r.days);
        if v_sum >= r.amount then insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'new_member:' || q.member_id, q.member_id, q.branch_id, q.day, v_sum, v_ids, 'ETB ' || to_char(v_sum, v_money) || ' paid in within ' || r.days || ' days after joining') on conflict (key) do nothing returning id into v_id; end if;
      end if;
      if v_id is not null then v_new := v_new + 1; v_made := v_made || v_id; insert into public.aml_steps(case_id, by_id, action) values (v_id, null, 'Found by the system'); end if;
    end loop;
  end loop;
  for x in select c.branch_id, count(*) as n from public.aml_cases c where c.id = any(v_made) group by 1 loop
    perform public.notify_users(public.staff_who_can('aml.check', x.branch_id), 'waiting_tx', 'Payments to look at', x.n || case when x.n = 1 then ' new case' else ' new cases' end || '. Open Auditing, Money Laundering.', null);
  end loop;
  return v_new;
end $$;

/* ---------- money laundering: working on a case ---------- */
-- Who checks at the Head Office sees every branch.
create or replace function public.may_aml(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = any(public.my_gm_branches()), false)
    or coalesce(public.has_permission('aml.check') and (p_branch = public.my_branch() or exists (select 1 from public.branches where id = public.my_branch() and office_type = 'Head Office')), false);
$$;
create or replace function public.aml_page() returns jsonb language plpgsql security definer set search_path = public as $$
declare v_any boolean;
begin
  perform public.require_staff();
  v_any := public.is_super_admin() or public.has_permission('aml.check') or cardinality(public.my_gm_branches()) > 0;
  if not v_any then raise exception 'Your access does not include these checks' using errcode = '42501'; end if;
  perform public.aml_scan();
  return jsonb_build_object('admin', public.is_super_admin(), 'rules', (select jsonb_agg(to_jsonb(r) order by r.sort) from public.aml_rules r),
    'counts', (select coalesce(jsonb_object_agg(q.status, q.n), '{}') from (select c.status, count(*) as n from public.aml_cases c where public.may_aml(c.branch_id) and not public.is_own_member(c.member_id) group by 1) q),
    'rows', (select coalesce(jsonb_agg(x.j order by x.o, x.found_at desc), '[]') from (select case c.status when 'To report' then 0 when 'Suspicious' then 1 when 'New' then 2 else 3 end as o, c.found_at, jsonb_build_object('id', c.id, 'number', c.number, 'rule', r.name, 'code', c.rule, 'member', m.full_name, 'member_number', m.member_number, 'branch', b.name, 'day', c.day, 'amount', c.amount, 'facts', c.facts, 'status', c.status, 'found_at', c.found_at, 'paper', c.paper) as j
      from public.aml_cases c join public.aml_rules r on r.code = c.rule join public.members m on m.id = c.member_id join public.branches b on b.id = c.branch_id where public.may_aml(c.branch_id) and not public.is_own_member(c.member_id) order by 1, 2 desc limit 500) x));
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
    'member_id', m.id, 'member', m.full_name, 'member_number', m.member_number, 'kind', m.kind, 'phone', m.phone, 'occupation', m.occupation, 'work', coalesce(m.application->>'work', m.institution->>'sector'), 'joined', m.created_at, 'kyc', m.kyc_status, 'others', (select count(*) from public.aml_cases o where o.member_id = m.id and o.id <> c.id),
    'maker', v_maker, 'second', coalesce(c.flagged_by = v_me, false),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('ref', t.tx_ref, 'at', t.created_at, 'type', t.tx_type, 'in', t.tx_type = 'deposit' or t.balance_after > t.balance_before, 'channel', coalesce(t.payment_gateway, 'Cash'), 'amount', t.amount, 'text', t.narration, 'by', p.full_name, 'branch', b.name) order by t.created_at), '[]') from public.transactions t join public.branches b on b.id = t.branch_id left join public.profiles p on p.id = t.maker_id where t.id = any(c.tx_ids)),
    'steps', (select coalesce(jsonb_agg(jsonb_build_object('at', s.at, 'by', p.full_name, 'action', s.action, 'note', s.note) order by s.id), '[]') from public.aml_steps s left join public.profiles p on p.id = s.by_id where s.case_id = c.id));
end $$;
create or replace function public.aml_act(p_id uuid, p_action text, p_note text default null, p_paper text default null, p_day date default null) returns text language plpgsql security definer set search_path = public as $$
declare c public.aml_cases%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_me uuid := public.second_person(); v_new text; v_text text;
begin
  perform public.require_staff();
  select * into c from public.aml_cases where id = p_id for update;
  if c.id is null or not public.may_aml(c.branch_id) or public.is_own_member(c.member_id) then raise exception 'Your access does not include this case' using errcode = '42501'; end if;
  if p_action is null or p_action not in ('note', 'clear', 'suspect', 'confirm', 'reported', 'reopen') then raise exception 'Unknown step' using errcode = '22023'; end if;
  if length(coalesce(v_note, '')) < 10 and p_action <> 'reported' then raise exception 'Write what you checked, 10 characters or more' using errcode = '22023'; end if;
  if length(v_note) > 1000 then raise exception 'The note can have up to 1,000 characters' using errcode = '22023'; end if;
  -- Whoever entered or approved the payments does not judge them.
  if p_action in ('clear', 'confirm') and exists (select 1 from public.transactions where id = any(c.tx_ids) and v_me in (maker_id, checker_id)) then raise exception 'You entered or approved one of these payments, so another person must decide' using errcode = '42501'; end if;
  if p_action = 'note' then v_new := c.status; v_text := 'Note';
  elsif p_action = 'clear' and c.status in ('New', 'Suspicious') then
    if c.status = 'Suspicious' and c.flagged_by = v_me then raise exception 'You marked this as suspicious, so another person must decide' using errcode = '42501'; end if;
    v_new := 'Cleared'; v_text := 'No problem found';
  elsif p_action = 'suspect' and c.status = 'New' then v_new := 'Suspicious'; v_text := 'Marked as suspicious';
  elsif p_action = 'confirm' and c.status = 'Suspicious' then
    if c.flagged_by = v_me then raise exception 'You marked this as suspicious, so another person must confirm it' using errcode = '42501'; end if;
    v_new := 'To report'; v_text := 'Confirmed, to be reported';
  elsif p_action = 'reported' and c.status = 'To report' then
    if length(btrim(coalesce(p_paper, ''))) not between 3 and 60 then raise exception 'Enter the number of the report' using errcode = '22023'; end if;
    if p_day is null or p_day > public.business_today() or p_day < c.day then raise exception 'Choose the day the report was sent' using errcode = '22023'; end if;
    v_new := 'Reported'; v_text := 'Reported to the authority, number ' || btrim(p_paper);
  elsif p_action = 'reopen' and c.status = 'Cleared' then v_new := 'New'; v_text := 'Opened again';
  else raise exception 'This step is not possible now. The case is: %', c.status using errcode = '22023'; end if;
  update public.aml_cases set status = v_new, flagged_by = case p_action when 'suspect' then auth.uid() when 'reopen' then null else flagged_by end, closed_at = case when v_new in ('Cleared', 'Reported') then coalesce(closed_at, now()) end, paper = case when p_action = 'reported' then btrim(p_paper) else paper end, reported_on = case when p_action = 'reported' then p_day else reported_on end where id = c.id;
  insert into public.aml_steps(case_id, action, note) values (c.id, v_text, v_note);
  if p_action = 'suspect' then perform public.notify_users(array_remove(public.staff_who_can('aml.check', c.branch_id) || public.general_manager_of(c.branch_id), auth.uid()), 'waiting_tx', 'Suspicious payment to confirm', c.number || '. Open Auditing, Money Laundering.', null); end if;
  return v_new;
end $$;
create or replace function public.save_aml_rule(p_code text, p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare r public.aml_rules%rowtype;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these rules' using errcode = '42501'; end if;
  select * into r from public.aml_rules where code = p_code for update; if r.code is null then raise exception 'Unknown rule' using errcode = '22023'; end if;
  if jsonb_typeof(p->'on') is distinct from 'boolean' then raise exception 'Choose yes or no' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' or (p->>'amount')::numeric <= 0 then raise exception 'Enter the amount' using errcode = '22023'; end if;
  if r.times is not null and (coalesce(p->>'times', '') !~ '^[0-9]{1,2}$' or (p->>'times')::integer not between 2 and 50) then raise exception 'The number of deposits is between 2 and 50' using errcode = '22023'; end if;
  if r.days is not null and (coalesce(p->>'days', '') !~ '^[0-9]{1,3}$' or (p->>'days')::integer not between 1 and 366) then raise exception 'The number of days is between 1 and 366' using errcode = '22023'; end if;
  if r.percent is not null and (coalesce(p->>'percent', '') !~ '^[0-9]{1,3}$' or (p->>'percent')::integer not between 1 and 100) then raise exception 'The percent is between 1 and 100' using errcode = '22023'; end if;
  update public.aml_rules set is_on = (p->>'on')::boolean, amount = (p->>'amount')::numeric, times = case when r.times is not null then (p->>'times')::integer end, days = case when r.days is not null then (p->>'days')::integer end, percent = case when r.percent is not null then (p->>'percent')::integer end where code = r.code;
end $$;
-- Looks at older payments with the rules of today. A few thousand at a time; the clock does the rest.
create or replace function public.aml_look_back(p_days integer) returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can do this' using errcode = '42501'; end if;
  if p_days is null or p_days not between 1 and 366 then raise exception 'Choose 1 to 366 days' using errcode = '22023'; end if;
  insert into public.aml_queue(tx_id, at) select id, created_at from public.transactions where status = 'Completed' and tx_type in ('deposit', 'withdrawal', 'transfer') and created_at >= now() - make_interval(days => p_days) on conflict do nothing;
  get diagnostics n = row_count; return n;
end $$;

-- The two lists under Reports, with the limits of the rules.
create or replace function public.aml_report(p_id text, p_branch uuid default null, p_from date default null, p_to date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); v_to date := coalesce(p_to, public.business_today()); v_from date := coalesce(p_from, date_trunc('month', coalesce(p_to, public.business_today()))::date); a timestamptz; z timestamptz; c jsonb; r jsonb; tot jsonb; n integer; u public.aml_rules%rowtype;
begin
  if not (public.is_super_admin() or public.has_permission('branch.reports') or public.has_permission('audit.read_only')) then raise exception 'Your access does not include reports' using errcode = '42501'; end if;
  if v_from > v_to then raise exception 'The first date must be before the last date' using errcode = '22023'; end if;
  select * into u from public.aml_rules where code = p_id; a := v_from::timestamp at time zone 'Africa/Addis_Ababa'; z := (v_to + 1)::timestamp at time zone 'Africa/Addis_Ababa';
  if p_id = 'large_cash' then
    c := '[["Time","time"],["Reference","text"],["Type","text"],["Member","text"],["Account","text"],["Branch","text"],["Amount (ETB)","money"]]';
    with q as (select t.created_at, t.tx_ref, initcap(t.tx_type) as kind, m.full_name, x.account_number, br.name, t.amount from public.counted_transactions t join public.members m on m.id = t.member_id join public.accounts x on x.id = t.account_id join public.branches br on br.id = t.branch_id
      where t.status = 'Completed' and t.tx_type in ('deposit', 'withdrawal') and coalesce(t.payment_gateway, 'Cash') = 'Cash' and t.amount >= u.amount and t.created_at >= a and t.created_at < z and (b is null or t.branch_id = b))
    select (select jsonb_agg(jsonb_build_array(created_at, tx_ref, kind, full_name, account_number, name, amount) order by created_at desc) from (select * from q order by created_at desc limit 1000) x), (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(amount), 0)) from q), (select count(*) from q) into r, tot, n;
  elsif p_id = 'many_cash' then
    c := '[["Date","date"],["Member","text"],["Member number","text"],["Cash deposits","num"],["Together (ETB)","money"]]';
    with q as (select (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, m.full_name, m.member_number, count(*) as k, sum(t.amount) as s from public.counted_transactions t join public.members m on m.id = t.member_id
      where t.status = 'Completed' and t.tx_type = 'deposit' and coalesce(t.payment_gateway, 'Cash') = 'Cash' and t.created_at >= a and t.created_at < z and (b is null or t.branch_id = b) group by 1, m.id having count(*) >= u.times)
    select (select jsonb_agg(jsonb_build_array(day, full_name, member_number, k, s) order by day desc, s desc) from (select * from q order by day desc, s desc limit 1000) x), null, (select count(*) from q) into r, tot, n;
  else raise exception 'Unknown report' using errcode = '22023'; end if;
  return jsonb_build_object('columns', c, 'rows', coalesce(r, '[]'), 'total', case when r is null then null else tot end, 'from', v_from, 'to', v_to, 'cut', coalesce(n, 0) > 1000);
end $$;

revoke all on function public.account_last_move(public.accounts), public.dormant_daily(boolean), public.guard_dormant(), public.may_ask_wakeup(uuid), public.may_approve_wakeup(uuid), public.request_wakeup(uuid, text, text, boolean), public.review_wakeup(uuid, boolean, text), public.dormant_page(), public.save_dormant_rules(jsonb),
  public.aml_remember(), public.aml_scan(), public.may_aml(uuid), public.aml_page(), public.aml_case(uuid), public.aml_act(uuid, text, text, text, date), public.save_aml_rule(text, jsonb), public.aml_look_back(integer), public.aml_report(text, uuid, date, date) from public, anon, authenticated;
grant execute on function public.request_wakeup(uuid, text, text, boolean), public.review_wakeup(uuid, boolean, text), public.dormant_page(), public.save_dormant_rules(jsonb), public.aml_page(), public.aml_case(uuid), public.aml_act(uuid, text, text, text, date), public.save_aml_rule(text, jsonb), public.aml_look_back(integer), public.aml_report(text, uuid, date, date) to authenticated;

/* ---------- existing functions, with the new parts ---------- */
CREATE OR REPLACE FUNCTION public.prepare_posting_as(p_kind text, p_period date, p_rate numeric, p_by uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_id uuid; v_start date; v_end date; v_days integer; z timestamptz; a timestamptz;
begin
  if p_period is null then raise exception 'Choose the period' using errcode = '22023'; end if;
  if p_kind = 'savings_interest' then
    v_start := date_trunc('month', p_period)::date; v_end := (v_start + interval '1 month')::date;
    if v_end > public.business_today() then raise exception 'This month has not ended yet' using errcode = '22023'; end if;
    p_rate := null;
  elsif p_kind = 'dividend' then
    v_start := public.report_start('year', p_period);
    if v_start > public.business_today() then raise exception 'This year has not started yet' using errcode = '22023'; end if;
    if p_rate is null or p_rate <= 0 or p_rate > 100 then raise exception 'Enter a dividend between 0 and 100 percent' using errcode = '22023'; end if;
    -- Two people at the same moment wait for each other, so no month is paid twice.
    perform pg_advisory_xact_lock(hashtext('vertex.dividend'));
    select starts, ends into v_start, v_end from public.dividend_period(p_period);
    if v_start is null then raise exception 'This period is already prepared or paid' using errcode = '22023'; end if;
    if v_start > public.business_today() then raise exception 'This year has not started yet' using errcode = '22023'; end if;
  else raise exception 'Unknown list' using errcode = '22023'; end if;
  if exists (select 1 from public.posting_runs where kind = p_kind and period = v_start and status <> 'Rejected') then
    raise exception 'This period is already prepared or paid' using errcode = '22023';
  end if;
  a := v_start::timestamp at time zone 'Africa/Addis_Ababa'; z := v_end::timestamp at time zone 'Africa/Addis_Ababa'; v_days := v_end - v_start;
  insert into public.posting_runs(kind, period, period_end, rate, prepared_by) values (p_kind, v_start, v_end, p_rate, p_by) returning id into v_id;

  if p_kind = 'savings_interest' then
    insert into public.posting_lines(run_id, account_id, base, amount)
    select v_id, q.id, round(q.days / v_days, 2), round(q.days * q.interest_rate / 100 / 365, 2) from (
      select x.id, x.interest_rate,
        greatest((x.balance - coalesce(m.later, 0)) * v_days - coalesce(m.missing, 0), 0) as days
      from public.accounts x join public.members mm on mm.id = x.member_id and mm.kyc_status = 'verified' and mm.left_at is null
      left join lateral (select sum(s.v) filter (where s.created_at >= z) as later,
          sum(s.v * (s.day - v_start)) filter (where s.created_at < z) as missing
        from (select created_at, day, case side when 'Credit' then amount else -amount end as v from public.ledger_lines
          where account_id = x.id and class = 'Liability' and created_at >= a) s) m on true
      where x.status in ('Verified', 'Debit Suspension', 'Dormant')) q
    where round(q.days * q.interest_rate / 100 / 365, 2) > 0;
  else
    insert into public.posting_lines(run_id, account_id, base, amount)
    select v_id, s.account_id, sum(s.total_amount), round(sum(s.total_amount) * p_rate / 100, 2)
    from public.shares s join public.accounts x on x.id = s.account_id and x.status in ('Verified', 'Debit Suspension', 'Dormant')
    join public.members mm on mm.id = s.member_id and mm.kyc_status = 'verified' and mm.left_at is null
    where s.status = 'Verified' and s.created_at < z group by s.account_id having round(sum(s.total_amount) * p_rate / 100, 2) > 0;
  end if;
  if not found then raise exception 'There is nothing to pay for this period' using errcode = '22023'; end if;
  update public.posting_runs set (members, total) = (select count(*), sum(amount) from public.posting_lines where run_id = v_id) where id = v_id;
  if p_kind = 'dividend' then perform public.assert_dividend_room(v_id); end if;
  return v_id;
end; $function$;

CREATE OR REPLACE FUNCTION public.review_posting(p_run uuid, p_approve boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare r public.posting_runs%rowtype; l record; a public.accounts%rowtype; v_sum numeric(14,2) := 0; v_n integer := 0; v_skip integer := 0; v_key text;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can approve this list' using errcode = '42501'; end if;
  select * into r from public.posting_runs where id = p_run for update;
  if not found or r.status <> 'Pending' then raise exception 'This list is not waiting for approval' using errcode = '22023'; end if;
  if not coalesce(p_approve, false) then
    update public.posting_runs set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now() where id = r.id;
    return;
  end if;
  if r.prepared_by = public.second_person() then raise exception 'You prepared this list, so another person must approve it' using errcode = '42501'; end if;
  if r.kind = 'dividend' then perform pg_advisory_xact_lock(hashtext('vertex.dividend')); perform public.assert_dividend_room(r.id); end if;
  for l in select * from public.posting_lines where run_id = r.id order by account_id loop
    select * into a from public.accounts where id = l.account_id for update;
    -- An account that was suspended or closed after the list was made is left out and counted.
    if a.status not in ('Verified', 'Debit Suspension', 'Dormant') or not exists (select 1 from public.members where id = a.member_id and kyc_status = 'verified' and left_at is null) then
      v_skip := v_skip + 1; continue;
    end if;
    v_key := 'RUN:' || r.id || ':' || a.id;
    update public.accounts set balance = a.balance + l.amount, updated_at = now() where id = a.id;
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, checker_id, status, narration)
    values (v_key, encode(digest(v_key, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, case r.kind when 'dividend' then 'DIV-' else 'INT-' end || upper(substr(gen_random_uuid()::text, 1, 8)),
      r.kind, l.amount, a.balance, a.balance + l.amount, 'Internal', r.prepared_by, auth.uid(), 'Completed',
      case r.kind when 'dividend' then 'Dividend ' || public.dividend_label(r.period, coalesce(r.period_end, (r.period + interval '1 year')::date)) else 'Savings interest ' || to_char(r.period, 'MM/YYYY') end);
    if r.kind = 'dividend' then
      update public.shares set dividend_earned = dividend_earned + round(total_amount * r.rate / 100, 2)
      where account_id = a.id and status = 'Verified' and created_at < coalesce(r.period_end, (r.period + interval '1 year')::date)::timestamp at time zone 'Africa/Addis_Ababa';
    end if;
    v_sum := v_sum + l.amount; v_n := v_n + 1;
  end loop;
  update public.posting_runs set status = 'Completed', members = v_n, total = v_sum, skipped = v_skip, reviewed_by = auth.uid(), reviewed_at = now() where id = r.id;
end; $function$;

CREATE OR REPLACE FUNCTION public.enforce_money_safety()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a record; v_kyc text; v_hold numeric; v_free numeric;
  v_collect boolean := new.tx_type = 'transfer' and coalesce(current_setting('vertex.collect', true), '') <> '';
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

  -- A dormant account still earns interest and dividends. Everything else waits until it is opened again.
  if a.status = 'Dormant' and new.tx_type not in ('savings_interest', 'dividend') then raise exception 'This account is dormant. Open it again first, in the profile of the member' using errcode = '42501'; end if;
  if v_in and a.status not in ('Verified', 'Debit Suspension', 'Dormant') then
    raise exception 'Account status (%) does not allow money in', a.status using errcode = '42501';
  elsif not v_in and a.status not in ('Verified', 'Credit Suspension') then
    raise exception 'Account status (%) does not allow money out', a.status using errcode = '42501';
  end if;

  -- A completed entry has already been taken from the balance; a waiting one has not.
  if not v_in and a.balance - (case when new.status = 'Pending' then new.amount else 0 end) < a.reserved_fund then
    raise exception 'ETB % of this account is reserved and cannot be used', a.reserved_fund using errcode = '22023';
  end if;

  -- Savings and shares that guarantee a loan stay until it is repaid. Moving money between own accounts or into shares changes nothing.
  if not v_in and not v_collect and new.tx_type in ('withdrawal', 'transfer') then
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
  if new.tx_type = 'transfer' and not v_in and not v_collect and auth.uid() is not null and not public.app_serves(new.member_id) and not public.is_super_admin()
     and not (public.has_permission('finance.transfer')
       and a.branch_id is not distinct from (select branch_id from public.current_active_profile())) then
    raise exception 'Transfers are made by authorized staff only' using errcode = '42501';
  end if;
  return new;
end; $function$;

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
