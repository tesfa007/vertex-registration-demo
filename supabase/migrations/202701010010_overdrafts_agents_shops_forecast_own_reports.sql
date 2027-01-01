-- Overdrafts, agents and shops with QR payments, a repayment forecast, and reports that staff build themselves.

alter table public.org_settings add column if not exists overdraft_rules jsonb not null default '{"on": true, "max": 50000, "rate": 18, "months": 12, "gm_above": 20000}'::jsonb;
alter table public.org_settings add column if not exists partner_rules jsonb not null default '{"on": true, "agent_percent": 0.5, "agent_least": 2, "agent_most": 50, "shop_percent": 0.5, "move_max": 10000, "day_max": 100000, "minutes": 10}'::jsonb;
alter table public.org_settings add column if not exists predict_rules jsonb not null default '{"watch": 25, "late": 50, "good_pays": 97, "watch_pays": 80, "late_pays": 35}'::jsonb;

-- Money a member may use beyond the savings. The balance of the account never goes below zero: what is used is a debt next to it.
create table if not exists public.overdrafts (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'OD-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  account_id uuid not null references public.accounts(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  limit_amount numeric(14,2) not null check (limit_amount > 0),
  rate numeric(5,2) not null check (rate >= 0 and rate <= 100),
  months integer not null check (months between 1 and 60),
  starts_on date, ends_on date,
  paper text not null check (length(btrim(paper)) between 2 and 60),
  reason text not null check (length(btrim(reason)) between 5 and 300),
  used numeric(14,2) not null default 0 check (used >= 0),
  interest_owed numeric(14,2) not null default 0 check (interest_owed >= 0),
  interest_from date,
  status text not null default 'Pending' check (status in ('Pending', 'Active', 'Ended', 'Rejected')),
  asked_by uuid references public.profiles(id) on delete set null default auth.uid(),
  asked_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  stopped_by uuid references public.profiles(id) on delete set null,
  ended_on date, ended_how text
);
create unique index if not exists overdrafts_one_open on public.overdrafts(account_id) where status in ('Pending', 'Active');
create index if not exists overdrafts_member on public.overdrafts(member_id);

create table if not exists public.partners (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('agent', 'shop')),
  code text not null unique,
  name text not null check (length(btrim(name)) between 2 and 60),
  place text not null check (length(btrim(place)) between 2 and 80),
  phone text not null check (phone ~ '^\+?[0-9]{9,15}$'),
  member_id uuid not null references public.members(id) on delete restrict,
  account_id uuid not null references public.accounts(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  percent numeric(5,2) not null check (percent >= 0 and percent <= 20),
  move_max numeric(14,2) not null check (move_max > 0),
  day_max numeric(14,2) not null check (day_max > 0),
  paper text not null check (length(btrim(paper)) between 2 and 60),
  status text not null default 'Pending' check (status in ('Pending', 'Active', 'Paused', 'Ended', 'Rejected')),
  asked_by uuid references public.profiles(id) on delete set null default auth.uid(),
  asked_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text
);
create unique index if not exists partners_one_open on public.partners(account_id, kind) where status in ('Pending', 'Active', 'Paused');
create index if not exists partners_member on public.partners(member_id);

-- The commission of an agent, paid as one amount.
create table if not exists public.partner_payouts (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'AGC-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  partner_id uuid not null references public.partners(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  moves integer not null,
  amount numeric(14,2) not null check (amount > 0),
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  asked_by uuid references public.profiles(id) on delete set null default auth.uid(),
  asked_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  tx_id uuid references public.transactions(id) on delete restrict
);
create unique index if not exists partner_payouts_one_waiting on public.partner_payouts(partner_id) where status = 'Pending';

create table if not exists public.partner_moves (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'PM-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  partner_id uuid not null references public.partners(id) on delete restrict,
  kind text not null check (kind in ('in', 'out', 'pay')),
  member_id uuid not null references public.members(id) on delete restrict,
  account_id uuid not null references public.accounts(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  -- For an agent what Vertex pays to the agent, for a shop what the shop pays to Vertex.
  fee numeric(14,2) not null default 0 check (fee >= 0),
  bill text check (length(bill) <= 30),
  status text not null default 'Waiting' check (status in ('Waiting', 'Done', 'Refused')),
  request_key text unique,
  asked_at timestamptz not null default now(),
  answered_at timestamptz,
  tx_id uuid references public.transactions(id) on delete restrict,
  payout_id uuid references public.partner_payouts(id) on delete set null
);
create index if not exists partner_moves_partner on public.partner_moves(partner_id, asked_at desc);
create index if not exists partner_moves_waiting on public.partner_moves(member_id) where status = 'Waiting';

-- What the forecast said about each loan at the start of a month, and what came in until the end of it.
create table if not exists public.loan_forecasts (
  id uuid primary key default gen_random_uuid(),
  loan_id uuid not null references public.loans(id) on delete cascade,
  branch_id uuid not null references public.branches(id) on delete restrict,
  month date not null,
  made_on date not null,
  points integer not null,
  grp text not null check (grp in ('good', 'watch', 'late')),
  due numeric(14,2) not null,
  paid numeric(14,2),
  unique (loan_id, month)
);
create index if not exists loan_forecasts_month on public.loan_forecasts(branch_id, month);

create table if not exists public.custom_reports (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 3 and 80),
  def jsonb not null,
  owner uuid references public.profiles(id) on delete cascade default auth.uid(),
  branch_id uuid references public.branches(id) on delete cascade,
  shared boolean not null default false,
  updated_at timestamptz not null default now()
);
create unique index if not exists custom_reports_name on public.custom_reports(owner, lower(name));

do $$ declare x text[]; begin
  foreach x slice 1 in array array[['overdrafts', 'Overdraft'], ['partners', 'Agent or shop'], ['partner_payouts', 'Agent commission'], ['partner_moves', ''], ['loan_forecasts', ''], ['custom_reports', 'Own report']] loop
    execute format('alter table public.%I enable row level security', x[1]);
    execute format('revoke all on public.%I from public, anon, authenticated', x[1]);
    execute format('grant select, insert, update, delete on public.%I to service_role', x[1]);
    execute format('drop trigger if exists trg_audit on public.%I', x[1]);
    if x[2] <> '' then execute format('create trigger trg_audit after insert or update on public.%I for each row execute function public.write_audit_log(%L)', x[1], x[2]); end if;
  end loop;
end $$;
insert into public.ledger_accounts(name, class, created_by) select v[1], v[2], null from (values (array['Overdrafts to members', 'Asset']), (array['Overdraft interest', 'Income']), (array['Shop payment fees', 'Income']), (array['Agent commission', 'Expense'])) q(v) where not exists (select 1 from public.ledger_accounts where lower(name) = lower(v[1]));


/* ---------- overdrafts ---------- */
create or replace function public.od_interest(o public.overdrafts) returns numeric language sql stable security definer set search_path = public as $$
  select o.interest_owed + case when o.used > 0 and o.interest_from is not null then round(o.used * o.rate / 100 * greatest(public.business_today() - o.interest_from, 0) / 365, 2) else 0 end;
$$;
-- What can still be used. A limit whose time is over, or that was stopped, gives nothing.
create or replace function public.od_room(o public.overdrafts) returns numeric language sql stable security definer set search_path = public as $$
  select case when o.status = 'Active' and o.ends_on >= public.business_today() and (select (overdraft_rules->>'on')::boolean from public.org_settings where id) then greatest(o.limit_amount - o.used, 0) else 0 end;
$$;
-- Money on the account that is not reserved and not already asked for in a waiting withdrawal.
create or replace function public.od_free(a public.accounts) returns numeric language sql stable security definer set search_path = public as $$
  select greatest(a.balance - a.reserved_fund - coalesce((select sum(amount) from public.transactions where account_id = a.id and status = 'Pending' and tx_type = 'withdrawal'), 0), 0);
$$;
create or replace function public.may_review_overdraft(o public.overdrafts) returns boolean language sql stable security definer set search_path = public as $$
  select case when o.limit_amount > (select (overdraft_rules->>'gm_above')::numeric from public.org_settings where id) then public.is_super_admin() or coalesce(o.branch_id = any(public.my_gm_branches()), false) else public.may_approve_wakeup(o.branch_id) end;
$$;

create or replace function public.od_entry(o public.overdrafts, p_type text, p_amount numeric, p_step text, p_text text) returns void language plpgsql security definer set search_path = public, extensions as $$
declare a public.accounts%rowtype; v_new numeric(14,2); v_old text := coalesce(current_setting('vertex.app_service', true), ''); v_note text := coalesce(current_setting('vertex.narration', true), '');
begin
  if p_amount <= 0 then return; end if;
  select * into a from public.accounts where id = o.account_id for update;
  v_new := a.balance + case when p_type = 'loan_disbursement' then p_amount else -p_amount end;
  update public.accounts set balance = v_new, updated_at = now() where id = a.id;
  -- The system books this, whoever made the payment.
  perform set_config('vertex.app_service', a.member_id::text, true);
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, status, narration)
  values ('OD:' || o.id || ':' || p_step, encode(digest(o.id::text || '|' || p_step || '|' || p_amount::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id,
    case p_type when 'loan_disbursement' then 'ODU-' when 'loan_interest' then 'ODI-' else 'ODP-' end || upper(substr(gen_random_uuid()::text, 1, 8)), p_type, p_amount, a.balance, v_new, 'Internal', o.number, auth.uid(), 'Completed', p_text || ' (' || o.number || ')');
  perform set_config('vertex.app_service', v_old, true); perform set_config('vertex.narration', v_note, true);
end $$;

-- Before a payment at the counter: what the account does not have comes from the overdraft. Without an overdraft nothing happens here, and the payment itself refuses.
create or replace function public.od_cover(p_account uuid, p_amount numeric, p_key text) returns void language plpgsql security definer set search_path = public as $$
declare o public.overdrafts%rowtype; a public.accounts%rowtype; v_need numeric; v_room numeric;
begin
  if p_amount is null or p_amount <= 0 or coalesce(current_setting('vertex.back_day', true), '') <> '' or exists (select 1 from public.transactions where idempotency_key in (p_key, p_key || ':dr')) then return; end if;
  if not exists (select 1 from public.overdrafts where account_id = p_account and status = 'Active') then return; end if;
  select * into a from public.accounts where id = p_account for update;
  select * into o from public.overdrafts where account_id = p_account and status = 'Active' for update;
  v_need := p_amount - public.od_free(a);
  if v_need <= 0 then return; end if;
  v_room := public.od_room(o);
  if v_room < v_need then raise exception 'The account has % free and the overdraft %, less than %', public.cost_money(public.od_free(a)), public.cost_money(v_room), public.cost_money(p_amount) using errcode = '22023'; end if;
  perform public.od_entry(o, 'loan_disbursement', v_need, 'use:' || p_key, 'Overdraft used');
  update public.overdrafts set interest_owed = public.od_interest(o), interest_from = public.business_today(), used = o.used + v_need where id = o.id;
  perform public.tell_member((select user_id from public.members where id = o.member_id), 'money', 'Your overdraft was used', public.cost_money(v_need) || ' of your overdraft was used for a payment. You owe ' || public.cost_money(o.used + v_need) || ' now. Money that comes into your account pays it back first.', o.id);
end $$;

-- Free money on the account pays the overdraft back: first the interest, then the amount used.
create or replace function public.od_payback(p_account uuid) returns void language plpgsql security definer set search_path = public as $$
declare o public.overdrafts%rowtype; a public.accounts%rowtype; v_free numeric; v_int numeric; v_i numeric; v_p numeric; v_step text := gen_random_uuid()::text;
begin
  select * into a from public.accounts where id = p_account for update;
  select * into o from public.overdrafts where account_id = p_account and status = 'Active' for update;
  if o.id is null or a.status = 'Closed' then return; end if;
  v_int := public.od_interest(o); v_free := public.od_free(a);
  if o.used + v_int <= 0 or v_free <= 0 then return; end if;
  v_i := least(v_int, v_free); v_p := least(o.used, v_free - v_i);
  perform public.od_entry(o, 'loan_interest', v_i, 'interest:' || v_step, 'Overdraft interest');
  perform public.od_entry(o, 'loan_repayment', v_p, 'back:' || v_step, 'Overdraft paid back');
  update public.overdrafts set interest_owed = v_int - v_i, used = o.used - v_p, interest_from = case when o.used - v_p > 0 then public.business_today() end where id = o.id returning * into o;
  if o.used = 0 and o.interest_owed = 0 and o.ends_on < public.business_today() then update public.overdrafts set status = 'Ended', ended_on = public.business_today(), ended_how = coalesce(ended_how, 'The time was over') where id = o.id; end if;
  perform public.tell_member((select user_id from public.members where id = o.member_id), 'money', 'Overdraft paid back', public.cost_money(v_i + v_p) || ' from your account paid your overdraft' || case when v_i > 0 then ', ' || public.cost_money(v_i) || ' of it interest' else '' end || '. ' || case when o.used + o.interest_owed > 0 then 'You still owe ' || public.cost_money(o.used + o.interest_owed) || '.' else 'You owe nothing now.' end, o.id);
end $$;
create or replace function public.od_after_payment() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status <> 'Pending' and new.idempotency_key not like 'OD:%' and exists (select 1 from public.overdrafts where account_id = new.account_id and status = 'Active' and (used > 0 or interest_owed > 0)) then perform public.od_payback(new.account_id); end if;
  return null;
exception when others then
  -- The payment of the member counts in any case. The debt stays and is paid with the next money.
  raise warning 'Overdraft not paid back for %: %', new.account_id, sqlerrm; return null;
end $$;
-- At the very end of the payment, so that money that only passes through is not taken.
drop trigger if exists trg_overdraft on public.transactions;
create constraint trigger trg_overdraft after insert or update on public.transactions deferrable initially deferred for each row execute function public.od_after_payment();

create or replace function public.overdraft_blocked(a public.accounts) returns text language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; r jsonb := (select overdraft_rules from public.org_settings where id);
begin
  select * into m from public.members where id = a.member_id;
  if not (r->>'on')::boolean then return 'Overdrafts are switched off in Admin, Transactions'; end if;
  if m.kyc_status <> 'verified' or m.app_opened_at is not null then return 'The ID check of this member is not finished'; end if;
  if m.left_at is not null then return 'This member has left Vertex'; end if;
  if a.status <> 'Verified' then return 'This account is not open (' || a.status || ')'; end if;
  if a.category not in ('Voluntary Saving', 'Regular Saving') then return 'Only a voluntary or regular savings account can have an overdraft'; end if;
  if a.joint_rule is not null then return 'A joint account cannot have an overdraft'; end if;
  if exists (select 1 from public.loans l where l.member_id = m.id and (l.status = 'Written off' or (l.status = 'Active' and (public.loan_late(l)->>'days')::integer > 0))) then return 'This member has a late loan'; end if;
  return null;
end $$;
-- Limits that are over and not used make room for a new one.
create or replace function public.od_clean(p_account uuid) returns void language sql security definer set search_path = public as $$
  update public.overdrafts o set status = 'Ended', ended_on = public.business_today(), ended_how = coalesce(ended_how, 'The time was over') where account_id = p_account and status = 'Active' and ends_on < public.business_today() and used = 0 and public.od_interest(o) = 0;
$$;

create or replace function public.look_overdraft(p_account text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare a public.accounts%rowtype; m public.members%rowtype; v_no text;
begin
  perform public.require_staff();
  select * into a from public.accounts where account_number = btrim(coalesce(p_account, ''));
  select * into m from public.members where id = a.member_id;
  if a.id is null or not public.may_see_member(m) then return jsonb_build_object('problem', 'Account not found in your branch'); end if;
  v_no := coalesce(public.overdraft_blocked(a), (select 'This account already has overdraft ' || number from public.overdrafts o where account_id = a.id and (status = 'Pending' or (status = 'Active' and (ends_on >= public.business_today() or used > 0 or interest_owed > 0)))),
    case when not public.may_ask_wakeup(a.branch_id) then 'Your access does not include asking for an overdraft' when public.own_loan(a.member_id) then 'This is your own account, so another person must enter this' end);
  return jsonb_build_object('problem', v_no, 'account_id', a.id, 'member', m.full_name, 'number', m.member_number, 'category', a.category, 'balance', case when public.balances_visible() then a.balance end,
    -- What the account got in the last three months helps to choose a limit.
    'came_in', (select round(coalesce(sum(amount), 0) / 3, 2) from public.counted_transactions where account_id = a.id and status = 'Completed' and balance_after > balance_before and tx_type in ('deposit', 'transfer') and created_at > now() - interval '90 days'));
end $$;

create or replace function public.ask_overdraft(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare x jsonb; a public.accounts%rowtype; o public.overdrafts%rowtype; r jsonb := (select overdraft_rules from public.org_settings where id);
begin
  perform public.require_staff();
  x := public.look_overdraft(p->>'account');
  if x->>'problem' is not null then raise exception '%', x->>'problem' using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' or (p->>'amount')::numeric <= 0 or (p->>'amount')::numeric > (r->>'max')::numeric then raise exception 'The limit can be up to %', public.cost_money((r->>'max')::numeric) using errcode = '22023'; end if;
  if coalesce(p->>'months', '') !~ '^[0-9]{1,2}$' or (p->>'months')::integer not between 1 and (r->>'months')::integer then raise exception 'Choose 1 to % months', r->>'months' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'paper', ''))) not between 2 and 60 then raise exception 'Enter the number of the paper the member signed' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'reason', ''))) not between 5 and 300 then raise exception 'Write what the overdraft is for, 5 to 300 characters' using errcode = '22023'; end if;
  select * into a from public.accounts where id = (x->>'account_id')::uuid for update;
  perform public.od_clean(a.id);
  insert into public.overdrafts(account_id, member_id, branch_id, limit_amount, rate, months, paper, reason) values (a.id, a.member_id, a.branch_id, (p->>'amount')::numeric, (r->>'rate')::numeric, (p->>'months')::integer, btrim(p->>'paper'), btrim(p->>'reason')) returning * into o;
  perform public.notify_users(array_remove(case when o.limit_amount > (r->>'gm_above')::numeric then array[public.general_manager_of(a.branch_id)] || public.super_admins() else public.staff_who_can('branch.approve', a.branch_id) || public.general_manager_of(a.branch_id) end, auth.uid()), 'waiting_tx', 'Overdraft to approve', (x->>'member') || ', ' || public.cost_money(o.limit_amount) || ' (' || o.number || '). Open Loans, Overdrafts.', o.id);
  return jsonb_build_object('id', o.id, 'number', o.number);
end $$;

create or replace function public.review_overdraft(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare o public.overdrafts%rowtype; a public.accounts%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_no text; t date := public.business_today(); v_user uuid;
begin
  perform public.require_staff();
  select * into o from public.overdrafts where id = p_id for update;
  if o.id is null or o.status <> 'Pending' then raise exception 'This is not waiting for a decision' using errcode = '22023'; end if;
  if not public.may_review_overdraft(o) and (coalesce(p_yes, false) or o.asked_by is distinct from auth.uid()) then raise exception '%', case when public.may_approve_wakeup(o.branch_id) then 'The General Manager decides on a limit this high' else 'The branch manager or the General Manager decides on this' end using errcode = '42501'; end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.overdrafts set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = o.id;
    if o.asked_by is distinct from auth.uid() then perform public.notify_users(array[o.asked_by], 'result', 'Overdraft refused', o.number || ': ' || v_note, o.id); end if;
    return jsonb_build_object('status', 'Rejected');
  end if;
  if o.asked_by = public.second_person() then raise exception 'You asked for this, so another person must approve it' using errcode = '42501'; end if;
  if public.own_loan(o.member_id) then raise exception 'This is your own account, so another person must decide' using errcode = '42501'; end if;
  select * into a from public.accounts where id = o.account_id for update;
  v_no := public.overdraft_blocked(a); if v_no is not null then raise exception '%', v_no using errcode = '22023'; end if;
  update public.overdrafts set status = 'Active', starts_on = t, ends_on = (t + make_interval(months => o.months))::date, reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = o.id returning * into o;
  select user_id into v_user from public.members where id = o.member_id;
  perform public.notify_users(array_remove(array[o.asked_by], auth.uid()), 'result', 'Overdraft approved', o.number || ', ' || public.cost_money(o.limit_amount) || '.', o.id);
  perform public.tell_member(v_user, 'money', 'You have an overdraft', 'At your branch you can take out up to ' || public.cost_money(o.limit_amount) || ' more than you have on account ****' || right(a.account_number, 4) || ', until ' || to_char(o.ends_on, 'FMDD Mon YYYY') || '. What you use costs ' || trim_scale(o.rate) || '% interest a year, counted by days.', o.id);
  return jsonb_build_object('status', 'Active', 'ends', o.ends_on);
end $$;

-- No more use. What is owed stays until it is paid back.
create or replace function public.stop_overdraft(p_id uuid, p_note text) returns jsonb language plpgsql security definer set search_path = public as $$
declare o public.overdrafts%rowtype; v_owed numeric; v_note text := btrim(coalesce(p_note, ''));
begin
  perform public.require_staff();
  select * into o from public.overdrafts where id = p_id for update;
  if o.id is null or o.status <> 'Active' or o.stopped_by is not null then raise exception 'This overdraft is not open' using errcode = '22023'; end if;
  if not public.may_approve_wakeup(o.branch_id) then raise exception 'The branch manager or the General Manager stops an overdraft' using errcode = '42501'; end if;
  if public.own_loan(o.member_id) then raise exception 'This is your own account, so another person must decide' using errcode = '42501'; end if;
  if length(v_note) not between 5 and 200 then raise exception 'Write the reason, 5 to 200 characters' using errcode = '22023'; end if;
  v_owed := o.used + public.od_interest(o);
  update public.overdrafts set stopped_by = auth.uid(), ended_how = 'Stopped: ' || v_note, ends_on = least(ends_on, public.business_today() - 1), status = case when v_owed = 0 then 'Ended' else 'Active' end, ended_on = case when v_owed = 0 then public.business_today() end where id = o.id;
  perform public.tell_member((select user_id from public.members where id = o.member_id), 'money', 'Your overdraft is stopped', case when v_owed > 0 then 'You still owe ' || public.cost_money(v_owed) || '. Money that comes into your account pays it back.' else 'You owe nothing. Ask your branch if you need it again.' end, o.id);
  return jsonb_build_object('owed', v_owed);
end $$;

create or replace function public.overdraft_list(p_branch uuid default null, p_member uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_in uuid[]; v_me uuid := public.second_person(); m public.members%rowtype; r jsonb := (select overdraft_rules from public.org_settings where id); t date := public.business_today();
begin
  perform public.require_staff();
  if p_member is not null then
    select * into m from public.members where id = p_member;
    if not public.may_see_member(m) then raise exception 'Your access does not include this member' using errcode = '42501'; end if;
    v_in := array[m.branch_id];
  else
    select coalesce(array_agg(id), '{}') into v_in from public.branches b where (p_branch is null or b.id = p_branch) and public.may_see_deposits(b.id);
    if cardinality(v_in) = 0 then raise exception 'Your access does not include overdrafts' using errcode = '42501'; end if;
  end if;
  return jsonb_build_object('today', t, 'rules', r, 'ask', (r->>'on')::boolean and case when p_member is null then public.may_ask_wakeup(public.my_branch()) else public.may_ask_wakeup(m.branch_id) and not public.own_loan(m.id) and m.left_at is null end,
    'rows', (select coalesce(jsonb_agg(to_jsonb(q) - 'pos' order by q.pos, q.at desc), '[]') from (
      select o.id, o.number, o.status, case when o.status = 'Pending' then 1 when o.status = 'Active' and o.ends_on < t and o.used > 0 then 2 when o.status = 'Active' then 3 else 4 end as pos, o.member_id, f.full_name as member, f.member_number, f.phone, b.name as branch, a.account_number as account, case when public.balances_visible() then a.balance end as balance,
        o.limit_amount as "limit", o.rate, o.months, o.starts_on as starts, o.ends_on as ends, o.used, case when o.status = 'Active' then public.od_interest(o) else 0 end as interest, public.od_room(o) as room, o.paper, o.reason, o.status = 'Active' and o.ends_on < t as over, o.stopped_by is not null as stopped, o.ended_on, o.ended_how,
        p.full_name as by, o.asked_at as at, v.full_name as reviewer, o.reviewed_at, o.review_note as note, o.status = 'Pending' and public.may_review_overdraft(o) and o.asked_by is distinct from v_me and not public.own_loan(o.member_id) as can, o.status = 'Pending' and coalesce(o.asked_by = auth.uid(), false) as mine,
        o.status = 'Active' and o.stopped_by is null and public.may_approve_wakeup(o.branch_id) and not public.own_loan(o.member_id) as can_stop, o.status = 'Pending' and o.limit_amount > (r->>'gm_above')::numeric as high
      from public.overdrafts o join public.accounts a on a.id = o.account_id join public.members f on f.id = o.member_id join public.branches b on b.id = o.branch_id left join public.profiles p on p.id = o.asked_by left join public.profiles v on v.id = o.reviewed_by
      where case when p_member is null then o.branch_id = any(v_in) else o.member_id = p_member end order by 4, o.asked_at desc limit 500) q));
end $$;

create or replace function public.overdraft_moves(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.overdrafts%rowtype; m public.members%rowtype;
begin
  perform public.require_staff();
  select * into o from public.overdrafts where id = p_id; select * into m from public.members where id = o.member_id;
  if o.id is null or not (public.may_see_member(m) or public.may_see_deposits(o.branch_id)) then raise exception 'Overdraft not found' using errcode = 'P0002'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('at', q.created_at, 'kind', q.tx_type, 'ref', q.tx_ref, 'amount', q.amount) order by q.created_at desc, q.tx_ref), '[]') from (select * from public.transactions where account_id = o.account_id and idempotency_key like 'OD:' || o.id || ':%' order by created_at desc limit 200) q);
end $$;

-- For the payment form: what the overdraft of this account can still give.
create or replace function public.overdraft_room(p_account uuid) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((select public.od_room(o) from public.overdrafts o join public.members m on m.id = o.member_id where o.account_id = p_account and o.status = 'Active' and public.may_see_member(m)), 0);
$$;

create or replace function public.save_overdraft_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'on', '') not in ('true', 'false') then raise exception 'Choose yes or no' using errcode = '22023'; end if;
  if coalesce(p->>'max', '') !~ '^[1-9][0-9]{0,8}$' then raise exception 'Enter the highest limit' using errcode = '22023'; end if;
  if coalesce(p->>'rate', '') !~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' then raise exception 'The interest is between 0 and 99.99%%' using errcode = '22023'; end if;
  if coalesce(p->>'months', '') !~ '^[0-9]{1,2}$' or (p->>'months')::integer not between 1 and 60 then raise exception 'The longest time is 1 to 60 months' using errcode = '22023'; end if;
  if coalesce(p->>'gm_above', '') !~ '^[0-9]{1,9}$' then raise exception 'Enter the amount above which the General Manager decides' using errcode = '22023'; end if;
  update public.org_settings set overdraft_rules = jsonb_build_object('on', (p->>'on')::boolean, 'max', (p->>'max')::numeric, 'rate', (p->>'rate')::numeric, 'months', (p->>'months')::integer, 'gm_above', (p->>'gm_above')::numeric), updated_by = auth.uid(), updated_at = now() where id;
end $$;

-- An account with a debt stays open. When it closes, its limit and its place as agent or shop end too.
create or replace function public.guard_extras_close() returns trigger language plpgsql security definer set search_path = public as $$
declare o public.overdrafts%rowtype;
begin
  if new.status <> 'Closed' or old.status = 'Closed' then return new; end if;
  select * into o from public.overdrafts where account_id = new.id and status = 'Active';
  if o.id is not null and o.used + public.od_interest(o) > 0 then raise exception 'Overdraft % is not paid back yet: % is owed', o.number, public.cost_money(o.used + public.od_interest(o)) using errcode = '22023'; end if;
  update public.overdrafts set status = case status when 'Pending' then 'Rejected' else 'Ended' end, ended_on = public.business_today(), ended_how = 'The account was closed' where account_id = new.id and status in ('Pending', 'Active');
  update public.partners set status = case status when 'Pending' then 'Rejected' else 'Ended' end, review_note = 'The account was closed' where account_id = new.id and status in ('Pending', 'Active', 'Paused');
  return new;
end $$;
drop trigger if exists trg_extras_close on public.accounts;
create trigger trg_extras_close before update of status on public.accounts for each row execute function public.guard_extras_close();

/* ---------- agents and shops ---------- */
create or replace function public.partner_rule(p text) returns numeric language sql stable security definer set search_path = public as $$ select (partner_rules->>p)::numeric from public.org_settings where id; $$;
create or replace function public.partners_on() returns boolean language sql stable security definer set search_path = public as $$ select (partner_rules->>'on')::boolean from public.org_settings where id; $$;
-- A move whose transfer was taken back by a correction does not count.
create or replace function public.move_counts(v public.partner_moves) returns boolean language sql stable security definer set search_path = public as $$
  select v.status = 'Done' and not exists (select 1 from public.transactions t join public.transactions r on r.reverses = t.id and r.status = 'Completed' where t.id = v.tx_id);
$$;
create or replace function public.partner_earned(p_id uuid) returns table(moves integer, amount numeric) language sql stable security definer set search_path = public as $$
  select count(*)::integer, coalesce(sum(v.fee), 0) from public.partner_moves v where v.partner_id = p_id and v.kind in ('in', 'out') and v.payout_id is null and v.fee > 0 and public.move_counts(v);
$$;
-- A waiting request of an agent is only good for some minutes.
create or replace function public.move_open(v public.partner_moves) returns boolean language sql stable security definer set search_path = public as $$
  select v.status = 'Waiting' and v.asked_at > now() - make_interval(mins => public.partner_rule('minutes')::integer);
$$;
create or replace function public.partner_today(p_id uuid) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(v.amount), 0) from public.partner_moves v where v.partner_id = p_id and (v.status = 'Done' or public.move_open(v)) and (v.asked_at at time zone 'Africa/Addis_Ababa')::date = public.business_today();
$$;

create or replace function public.look_partner(p_account text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare a public.accounts%rowtype; m public.members%rowtype; v_no text;
begin
  perform public.require_staff();
  select * into a from public.accounts where account_number = btrim(coalesce(p_account, '')); select * into m from public.members where id = a.member_id;
  if a.id is null or not public.may_see_member(m) then return jsonb_build_object('problem', 'Account not found in your branch'); end if;
  v_no := case when not public.partners_on() then 'Agents and shops are switched off in Admin, Transactions' when m.kyc_status <> 'verified' or m.app_opened_at is not null then 'The ID check of this member is not finished' when m.left_at is not null then 'This member has left Vertex'
    when a.status <> 'Verified' then 'This account is not open (' || a.status || ')' when a.category not in ('Voluntary Saving', 'Regular Saving') then 'Use a voluntary or regular savings account' when a.joint_rule is not null then 'A joint account cannot be used for an agent or a shop'
    when not public.may_ask_wakeup(a.branch_id) then 'Your access does not include registering agents and shops' when public.own_loan(m.id) then 'This is your own account, so another person must enter this' end;
  return jsonb_build_object('problem', v_no, 'account_id', a.id, 'member', m.full_name, 'number', m.member_number, 'phone', m.phone, 'city', m.city, 'app', m.user_id is not null);
end $$;

create or replace function public.ask_partner(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare x jsonb; a public.accounts%rowtype; r public.partners%rowtype; v_code text; v_phone text := regexp_replace(coalesce(p->>'phone', ''), '[\s-]', '', 'g');
begin
  perform public.require_staff();
  x := public.look_partner(p->>'account');
  if x->>'problem' is not null then raise exception '%', x->>'problem' using errcode = '22023'; end if;
  if coalesce(p->>'kind', '') not in ('agent', 'shop') then raise exception 'Choose agent or shop' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'name', ''))) not between 2 and 60 then raise exception 'Enter the name of the business' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'place', ''))) not between 2 and 80 then raise exception 'Enter where it is' using errcode = '22023'; end if;
  if v_phone !~ '^\+?[0-9]{9,15}$' then raise exception 'Enter the phone number' using errcode = '22023'; end if;
  if coalesce(p->>'percent', '') !~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' or (p->>'percent')::numeric > 20 then raise exception 'The percent is between 0 and 20' using errcode = '22023'; end if;
  if coalesce(p->>'move_max', '') !~ '^[1-9][0-9]{0,8}$' or coalesce(p->>'day_max', '') !~ '^[1-9][0-9]{0,8}$' or (p->>'day_max')::numeric < (p->>'move_max')::numeric then raise exception 'Enter the largest amount for one payment and for one day' using errcode = '22023'; end if;
  if (p->>'move_max')::numeric > public.partner_rule('move_max') or (p->>'day_max')::numeric > public.partner_rule('day_max') then raise exception 'Vertex allows up to % for one payment and % a day', public.cost_money(public.partner_rule('move_max')), public.cost_money(public.partner_rule('day_max')) using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'paper', ''))) not between 2 and 60 then raise exception 'Enter the number of the signed agreement' using errcode = '22023'; end if;
  select * into a from public.accounts where id = (x->>'account_id')::uuid for update;
  if exists (select 1 from public.partners where account_id = a.id and kind = p->>'kind' and status in ('Pending', 'Active', 'Paused')) then raise exception 'This account is already registered as %', case p->>'kind' when 'agent' then 'an agent' else 'a shop' end using errcode = '22023'; end if;
  loop v_code := case p->>'kind' when 'agent' then 'A' else 'S' end || (100000 + floor(random() * 900000))::integer; exit when not exists (select 1 from public.partners where code = v_code); end loop;
  insert into public.partners(kind, code, name, place, phone, member_id, account_id, branch_id, percent, move_max, day_max, paper)
  values (p->>'kind', v_code, btrim(p->>'name'), btrim(p->>'place'), v_phone, a.member_id, a.id, a.branch_id, (p->>'percent')::numeric, (p->>'move_max')::numeric, (p->>'day_max')::numeric, btrim(p->>'paper')) returning * into r;
  perform public.notify_users(array_remove(public.staff_who_can('branch.approve', a.branch_id) || public.general_manager_of(a.branch_id), auth.uid()), 'waiting_tx', case r.kind when 'agent' then 'Agent to approve' else 'Shop to approve' end, r.name || ', ' || r.place || ' (' || r.code || '). Open Transactions, Agents and Shops.', r.id);
  return jsonb_build_object('id', r.id, 'code', r.code);
end $$;

create or replace function public.review_partner(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare r public.partners%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_state text; v_what text;
begin
  perform public.require_staff();
  select * into r from public.partners where id = p_id for update; v_what := case r.kind when 'agent' then 'Agent' else 'Shop' end;
  if r.id is null or r.status <> 'Pending' then raise exception 'This is not waiting for a decision' using errcode = '22023'; end if;
  if not public.may_approve_wakeup(r.branch_id) and (coalesce(p_yes, false) or r.asked_by is distinct from auth.uid()) then raise exception 'The branch manager or the General Manager decides on this' using errcode = '42501'; end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.partners set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = r.id;
    perform public.notify_users(array_remove(array[r.asked_by], auth.uid()), 'result', v_what || ' refused', r.name || ': ' || v_note, r.id);
    return jsonb_build_object('status', 'Rejected');
  end if;
  if r.asked_by = public.second_person() then raise exception 'You registered this, so another person must approve it' using errcode = '42501'; end if;
  if public.own_loan(r.member_id) then raise exception 'This is your own account, so another person must decide' using errcode = '42501'; end if;
  select status into v_state from public.accounts where id = r.account_id; if v_state <> 'Verified' then raise exception 'This account is not open (%)', v_state using errcode = '22023'; end if;
  update public.partners set status = 'Active', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = r.id;
  perform public.notify_users(array_remove(array[r.asked_by], auth.uid()), 'result', v_what || ' approved', r.name || ' (' || r.code || ').', r.id);
  perform public.tell_member((select user_id from public.members where id = r.member_id), 'account', case r.kind when 'agent' then 'You are an agent of Vertex' else 'Your shop can take payments' end, r.name || ', code ' || r.code || '. Open Merchant in the app' || case r.kind when 'agent' then ' to take in and pay out money for members.' else ' to show your QR code and see the payments.' end, r.id);
  return jsonb_build_object('status', 'Active', 'code', r.code);
end $$;

create or replace function public.change_partner(p_id uuid, p_to text, p_note text) returns void language plpgsql security definer set search_path = public as $$
declare r public.partners%rowtype; v_note text := btrim(coalesce(p_note, ''));
begin
  perform public.require_staff();
  select * into r from public.partners where id = p_id for update;
  if r.id is null or not ((r.status = 'Active' and p_to in ('Paused', 'Ended')) or (r.status = 'Paused' and p_to in ('Active', 'Ended'))) then raise exception 'This cannot be changed now' using errcode = '22023'; end if;
  -- Stopping is quick. Only an approver opens it again or ends it.
  if not (public.may_approve_wakeup(r.branch_id) or (p_to = 'Paused' and public.may_ask_wakeup(r.branch_id))) then raise exception 'The branch manager or the General Manager decides on this' using errcode = '42501'; end if;
  if public.own_loan(r.member_id) then raise exception 'This is your own account, so another person must decide' using errcode = '42501'; end if;
  if length(v_note) not between 5 and 200 then raise exception 'Write the reason, 5 to 200 characters' using errcode = '22023'; end if;
  update public.partners set status = p_to, review_note = v_note where id = r.id;
  if p_to <> 'Active' then update public.partner_moves set status = 'Refused', answered_at = now() where partner_id = r.id and status = 'Waiting'; end if;
  perform public.tell_member((select user_id from public.members where id = r.member_id), 'account', r.name || case p_to when 'Active' then ' is open again' when 'Paused' then ' is stopped for now' else ' has ended' end, case p_to when 'Active' then 'You can use Merchant in the app again.' else 'Please ask your branch.' end, r.id);
end $$;

create or replace function public.partner_page(p_branch uuid default null, p_member uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_in uuid[]; v_me uuid := public.second_person(); m public.members%rowtype; r jsonb := (select partner_rules from public.org_settings where id); t date := public.business_today();
begin
  perform public.require_staff();
  if p_member is not null then
    select * into m from public.members where id = p_member;
    if not public.may_see_member(m) then raise exception 'Your access does not include this member' using errcode = '42501'; end if;
    v_in := array[m.branch_id];
  else
    select coalesce(array_agg(id), '{}') into v_in from public.branches b where (p_branch is null or b.id = p_branch) and public.may_see_deposits(b.id);
    if cardinality(v_in) = 0 then raise exception 'Your access does not include agents and shops' using errcode = '42501'; end if;
  end if;
  return jsonb_build_object('today', t, 'rules', r, 'ask', (r->>'on')::boolean and public.may_ask_wakeup(case when p_member is null then public.my_branch() else m.branch_id end),
    'rows', (select coalesce(jsonb_agg(to_jsonb(q) - 'pos' order by q.pos, q.kind, q.name), '[]') from (
      select x.id, x.kind, x.code, x.name, x.place, x.phone, x.status, case x.status when 'Pending' then 1 when 'Active' then 2 when 'Paused' then 3 else 4 end as pos, x.member_id, f.full_name as member, f.member_number, f.user_id is not null as app, b.name as branch, a.account_number as account, case when public.balances_visible() then a.balance end as balance,
        x.percent, x.move_max, x.day_max, x.paper, p.full_name as by, x.asked_at as at, v.full_name as reviewer, x.review_note as note, e.moves as unpaid_moves, e.amount as unpaid, w.number as payout,
        d.n as month_n, d.total as month_sum, x.status = 'Pending' and public.may_approve_wakeup(x.branch_id) and x.asked_by is distinct from v_me and not public.own_loan(x.member_id) as can, x.status = 'Pending' and coalesce(x.asked_by = auth.uid(), false) as mine,
        x.status in ('Active', 'Paused') and public.may_approve_wakeup(x.branch_id) and not public.own_loan(x.member_id) as can_change, x.status = 'Active' and public.may_ask_wakeup(x.branch_id) and not public.own_loan(x.member_id) as can_pause, x.kind = 'agent' and e.amount > 0 and w.id is null and public.may_charge_fees(x.branch_id) and not public.own_loan(x.member_id) as can_pay
      from public.partners x join public.accounts a on a.id = x.account_id join public.members f on f.id = x.member_id join public.branches b on b.id = x.branch_id left join public.profiles p on p.id = x.asked_by left join public.profiles v on v.id = x.reviewed_by left join public.partner_payouts w on w.partner_id = x.id and w.status = 'Pending'
        cross join lateral public.partner_earned(x.id) e cross join lateral (select count(*) as n, coalesce(sum(y.amount), 0) as total from public.partner_moves y where y.partner_id = x.id and y.status = 'Done' and (y.asked_at at time zone 'Africa/Addis_Ababa')::date >= date_trunc('month', t)::date) d
      where case when p_member is null then x.branch_id = any(v_in) else x.member_id = p_member end order by 8, x.kind, x.name limit 500) q),
    'payouts', case when p_member is null then (select coalesce(jsonb_agg(to_jsonb(q) order by q.status <> 'Pending', q.at desc), '[]') from (
      select w.id, w.number, x.name, x.code, b.name as branch, w.moves, w.amount, w.status, p.full_name as by, w.asked_at as at, v.full_name as reviewer, w.review_note as note, w.status = 'Pending' and public.may_approve_wakeup(w.branch_id) and w.asked_by is distinct from v_me and not public.own_loan(x.member_id) as can, w.status = 'Pending' and coalesce(w.asked_by = auth.uid(), false) as mine
      from public.partner_payouts w join public.partners x on x.id = w.partner_id join public.branches b on b.id = w.branch_id left join public.profiles p on p.id = w.asked_by left join public.profiles v on v.id = w.reviewed_by where w.branch_id = any(v_in) order by w.status <> 'Pending', w.asked_at desc limit 100) q) end);
end $$;

create or replace function public.partner_rows(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r public.partners%rowtype;
begin
  perform public.require_staff();
  select * into r from public.partners where id = p_id;
  if r.id is null or not public.may_see_deposits(r.branch_id) then raise exception 'Not found' using errcode = 'P0002'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('number', q.number, 'at', coalesce(q.answered_at, q.asked_at), 'kind', q.kind, 'member', f.full_name, 'member_number', f.member_number, 'amount', q.amount, 'fee', q.fee, 'bill', q.bill, 'ref', t.tx_ref,
      'status', case when q.status = 'Waiting' and not public.move_open(q) then 'No answer' when q.status = 'Done' and not public.move_counts(q) then 'Taken back' else q.status end, 'paid', q.payout_id is not null) order by q.asked_at desc), '[]')
    from (select * from public.partner_moves where partner_id = r.id order by asked_at desc limit 200) q join public.members f on f.id = q.member_id left join public.transactions t on t.id = q.tx_id);
end $$;

-- Finance asks for the commission the system counted. Another person approves, then it is on the account of the agent.
create or replace function public.ask_commission(p_partner uuid) returns jsonb language plpgsql security definer set search_path = public as $$
declare r public.partners%rowtype; e record; w public.partner_payouts%rowtype;
begin
  perform public.require_staff();
  select * into r from public.partners where id = p_partner for update;
  if r.id is null or r.kind <> 'agent' or not public.may_charge_fees(r.branch_id) then raise exception 'Finance prepares the commission of agents' using errcode = '42501'; end if;
  if public.own_loan(r.member_id) then raise exception 'This is your own account, so another person must enter this' using errcode = '42501'; end if;
  if exists (select 1 from public.partner_payouts where partner_id = r.id and status = 'Pending') then raise exception 'A commission for this agent is already waiting for approval' using errcode = '22023'; end if;
  select * into e from public.partner_earned(r.id);
  if e.amount <= 0 then raise exception 'There is no commission to pay' using errcode = '22023'; end if;
  insert into public.partner_payouts(partner_id, branch_id, moves, amount) values (r.id, r.branch_id, e.moves, e.amount) returning * into w;
  update public.partner_moves v set payout_id = w.id where v.partner_id = r.id and v.kind in ('in', 'out') and v.payout_id is null and v.fee > 0 and public.move_counts(v);
  perform public.notify_users(array_remove(public.staff_who_can('branch.approve', r.branch_id) || public.general_manager_of(r.branch_id), auth.uid()), 'waiting_tx', 'Agent commission to approve', r.name || ', ' || public.cost_money(w.amount) || ' (' || w.number || '). Open Transactions, Agents and Shops.', w.id);
  return jsonb_build_object('id', w.id, 'number', w.number, 'amount', w.amount, 'moves', w.moves);
end $$;

create or replace function public.review_commission(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare w public.partner_payouts%rowtype; r public.partners%rowtype; a public.accounts%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_tx uuid; v_old text := coalesce(current_setting('vertex.collect', true), '');
begin
  perform public.require_staff();
  select * into w from public.partner_payouts where id = p_id for update; select * into r from public.partners where id = w.partner_id;
  if w.id is null or w.status <> 'Pending' then raise exception 'This is not waiting for a decision' using errcode = '22023'; end if;
  if not public.may_approve_wakeup(w.branch_id) and (coalesce(p_yes, false) or w.asked_by is distinct from auth.uid()) then raise exception 'The branch manager or the General Manager decides on this' using errcode = '42501'; end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.partner_moves set payout_id = null where payout_id = w.id;
    update public.partner_payouts set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = w.id;
    perform public.notify_users(array_remove(array[w.asked_by], auth.uid()), 'result', 'Agent commission refused', w.number || ': ' || v_note, w.id);
    return jsonb_build_object('status', 'Rejected');
  end if;
  if w.asked_by = public.second_person() then raise exception 'You prepared this, so another person must approve it' using errcode = '42501'; end if;
  if public.own_loan(r.member_id) then raise exception 'This is your own account, so another person must decide' using errcode = '42501'; end if;
  -- A payment that was taken back in the meantime is not paid for.
  if exists (select 1 from public.partner_moves v where v.payout_id = w.id and not public.move_counts(v)) then raise exception 'A payment in this commission was taken back. Refuse it and prepare it again' using errcode = '22023'; end if;
  select * into a from public.accounts where id = r.account_id for update;
  perform set_config('vertex.collect', w.id::text, true);
  update public.accounts set balance = a.balance + w.amount, updated_at = now() where id = a.id;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, checker_id, status, narration)
  values ('PRC:' || w.id, encode(digest(w.id::text || '|' || w.amount::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, w.number, 'transfer', w.amount, a.balance, a.balance + w.amount, 'Internal', w.number, w.asked_by, auth.uid(), 'Completed', 'Agent commission, ' || w.moves || ' payments') returning id into v_tx;
  perform set_config('vertex.collect', v_old, true);
  update public.partner_payouts set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note, tx_id = v_tx where id = w.id;
  perform public.notify_users(array_remove(array[w.asked_by], auth.uid()), 'result', 'Agent commission paid', r.name || ', ' || public.cost_money(w.amount) || '.', w.id);
  return jsonb_build_object('status', 'Completed', 'ref', w.number);
end $$;

create or replace function public.save_partner_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'on', '') not in ('true', 'false') then raise exception 'Choose yes or no' using errcode = '22023'; end if;
  foreach k in array array['agent_percent', 'shop_percent'] loop if coalesce(p->>k, '') !~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' or (p->>k)::numeric > 20 then raise exception 'The percent is between 0 and 20' using errcode = '22023'; end if; end loop;
  foreach k in array array['agent_least', 'agent_most'] loop if coalesce(p->>k, '') !~ '^[0-9]{1,6}(\.[0-9]{1,2})?$' then raise exception 'Enter the smallest and the largest commission' using errcode = '22023'; end if; end loop;
  if (p->>'agent_least')::numeric > (p->>'agent_most')::numeric then raise exception 'The smallest commission is above the largest' using errcode = '22023'; end if;
  foreach k in array array['move_max', 'day_max'] loop if coalesce(p->>k, '') !~ '^[1-9][0-9]{0,8}$' then raise exception 'Enter the largest amounts' using errcode = '22023'; end if; end loop;
  if (p->>'move_max')::numeric > (p->>'day_max')::numeric then raise exception 'The amount for one day must be at least the amount for one payment' using errcode = '22023'; end if;
  if coalesce(p->>'minutes', '') !~ '^[0-9]{1,2}$' or (p->>'minutes')::integer not between 2 and 60 then raise exception 'A request can wait 2 to 60 minutes' using errcode = '22023'; end if;
  update public.org_settings set partner_rules = jsonb_build_object('on', (p->>'on')::boolean, 'agent_percent', (p->>'agent_percent')::numeric, 'agent_least', (p->>'agent_least')::numeric, 'agent_most', (p->>'agent_most')::numeric, 'shop_percent', (p->>'shop_percent')::numeric, 'move_max', (p->>'move_max')::numeric, 'day_max', (p->>'day_max')::numeric, 'minutes', (p->>'minutes')::integer), updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* the app: all of it is for a signed-in member, and only for the own account, the own shop or the own agent desk */
create or replace function public.app_member() returns public.members language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid();
  if m.id is null or m.kyc_status <> 'verified' then raise exception 'Your membership is not open yet' using errcode = '42501'; end if;
  return m;
end $$;

create or replace function public.my_partners() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid();
  return jsonb_build_object('on', public.partners_on() and (select app_auto from public.org_settings where id), 'minutes', public.partner_rule('minutes'),
    'list', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'kind', x.kind, 'code', x.code, 'name', x.name, 'place', x.place, 'status', x.status, 'account', '****' || right(a.account_number, 4), 'free', greatest(a.balance - a.reserved_fund, 0), 'percent', x.percent, 'move_max', x.move_max, 'left', greatest(x.day_max - public.partner_today(x.id), 0),
        'today_n', d.n, 'today', d.total, 'earned', e.amount, 'rows', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'kind', q.kind, 'who', split_part(f.full_name, ' ', 1) || coalesce(' ' || nullif(left(split_part(f.full_name, ' ', 2), 1), '') || '.', ''), 'amount', q.amount, 'fee', q.fee, 'bill', q.bill, 'at', coalesce(q.answered_at, q.asked_at), 'status', case when q.status = 'Waiting' and not public.move_open(q) then 'No answer' when q.status = 'Done' and not public.move_counts(q) then 'Taken back' else q.status end) order by q.asked_at desc), '[]')
          from (select * from public.partner_moves where partner_id = x.id order by asked_at desc limit 20) q join public.members f on f.id = q.member_id)) order by x.kind, x.name), '[]')
      from public.partners x join public.accounts a on a.id = x.account_id cross join lateral public.partner_earned(x.id) e cross join lateral (select count(*) as n, coalesce(sum(y.amount), 0) as total from public.partner_moves y where y.partner_id = x.id and y.status = 'Done' and (y.asked_at at time zone 'Africa/Addis_Ababa')::date = public.business_today()) d
      where x.member_id = m.id and x.status in ('Active', 'Paused')),
    'asked', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'agent', x.name, 'place', x.place, 'code', x.code, 'amount', v.amount, 'account', '****' || right(a.account_number, 4), 'until', v.asked_at + make_interval(mins => public.partner_rule('minutes')::integer)) order by v.asked_at), '[]')
      from public.partner_moves v join public.partners x on x.id = v.partner_id join public.accounts a on a.id = v.account_id where v.member_id = m.id and public.move_open(v)));
end $$;

-- Checks that are the same for the three kinds of payments. The row of the partner stays locked, so the limits cannot be passed by two payments at once.
create or replace function public.partner_ready(p_id uuid, p_kind text, p_amount text) returns public.partners language plpgsql security definer set search_path = public as $$
declare r public.partners%rowtype; v numeric;
begin
  if not public.partners_on() or not (select app_auto from public.org_settings where id) then raise exception 'This is switched off now. Please visit your branch' using errcode = '22023'; end if;
  select * into r from public.partners where id = p_id and kind = p_kind for update;
  if r.id is null or r.status <> 'Active' then raise exception '%', case p_kind when 'shop' then 'This shop cannot take payments now' else 'This agent is not open now' end using errcode = '22023'; end if;
  if coalesce(p_amount, '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' or p_amount::numeric <= 0 then raise exception 'Enter the amount' using errcode = '22023'; end if;
  v := p_amount::numeric;
  if v > r.move_max then raise exception 'One payment can be up to %', public.cost_money(r.move_max) using errcode = '22023'; end if;
  if v > r.day_max - public.partner_today(r.id) then raise exception 'Only % more is possible here today', public.cost_money(greatest(r.day_max - public.partner_today(r.id), 0)) using errcode = '22023'; end if;
  return r;
end $$;
create or replace function public.agent_fee(r public.partners, p_amount numeric) returns numeric language sql stable security definer set search_path = public as $$
  select case when r.percent = 0 then 0 else round(least(greatest(p_amount * r.percent / 100, public.partner_rule('agent_least')), public.partner_rule('agent_most')), 2) end;
$$;
create or replace function public.partner_transfer(p_from uuid, p_to uuid, p_payer uuid, p_amount numeric, p_key text, p_text text) returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare v uuid;
begin
  perform set_config('vertex.app_service', p_payer::text, true); perform set_config('vertex.narration', left(p_text, 120), true);
  v := public.transfer_between_accounts(p_key, p_from, p_to, p_amount);
  perform set_config('vertex.app_service', '', true); perform set_config('vertex.narration', '', true);
  return v;
end $$;
create or replace function public.move_answer(v public.partner_moves) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('number', v.number, 'status', v.status, 'amount', v.amount, 'fee', v.fee, 'tx_ref', (select tx_ref from public.transactions where id = v.tx_id));
$$;

create or replace function public.look_shop(p_code text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r public.partners%rowtype; m public.members%rowtype;
begin
  m := public.app_member();
  select * into r from public.partners where code = upper(btrim(coalesce(p_code, ''))) and kind = 'shop';
  if r.id is null or r.status <> 'Active' or not public.partners_on() then raise exception 'This is not the code of an open shop' using errcode = '22023'; end if;
  if r.member_id = m.id then raise exception 'This is your own shop' using errcode = '22023'; end if;
  return jsonb_build_object('id', r.id, 'code', r.code, 'name', r.name, 'place', r.place, 'move_max', r.move_max);
end $$;

create or replace function public.pay_shop(p jsonb) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.members%rowtype; r public.partners%rowtype; v public.partner_moves%rowtype; f public.accounts%rowtype; a public.accounts%rowtype; v_key text; v_amount numeric; v_fee numeric; v_bill text := nullif(btrim(regexp_replace(coalesce(p->>'bill', ''), '[^A-Za-z0-9 ./-]', '', 'g')), '');
begin
  m := public.app_member();
  if coalesce(p->>'key', '') !~ '^[A-Za-z0-9-]{8,40}$' then raise exception 'Please try again' using errcode = '22023'; end if;
  v_key := 'shop:' || m.id || ':' || (p->>'key');
  select * into v from public.partner_moves where request_key = v_key; if v.id is not null then return public.move_answer(v); end if;
  if length(v_bill) > 30 then raise exception 'The bill number can have up to 30 characters' using errcode = '22023'; end if;
  select id into r.id from public.partners where code = upper(btrim(coalesce(p->>'code', ''))) and kind = 'shop';
  r := public.partner_ready(r.id, 'shop', p->>'amount'); v_amount := (p->>'amount')::numeric;
  if r.member_id = m.id then raise exception 'This is your own shop' using errcode = '22023'; end if;
  begin select * into f from public.accounts where id = (p->>'from')::uuid and member_id = m.id; exception when invalid_text_representation then null; end;
  if f.id is null then raise exception 'You have no open savings account. Please contact your branch' using errcode = '22023'; end if;
  v_fee := round(v_amount * r.percent / 100, 2);
  insert into public.partner_moves(partner_id, kind, member_id, account_id, amount, fee, bill, status, request_key, answered_at) values (r.id, 'pay', m.id, f.id, v_amount, v_fee, v_bill, 'Done', v_key, now()) returning * into v;
  update public.partner_moves set tx_id = public.partner_transfer(f.id, r.account_id, m.id, v_amount, 'PRT:' || v.id, 'Paid at ' || r.name || coalesce(', bill ' || v_bill, '')) where id = v.id returning * into v;
  if v_fee > 0 then
    select * into a from public.accounts where id = r.account_id for update;
    perform set_config('vertex.app_service', r.member_id::text, true);
    update public.accounts set balance = a.balance - v_fee, updated_at = now() where id = a.id;
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, status, narration)
    values ('PRF:' || v.id, encode(digest(v.id::text || '|' || v_fee::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'SHF-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'fee', v_fee, a.balance, a.balance - v_fee, 'Internal', v.number, auth.uid(), 'Completed', 'Fee for payment ' || v.number);
    perform set_config('vertex.app_service', '', true);
  end if;
  return public.move_answer(v) || jsonb_build_object('name', r.name);
end $$;

-- The agent took cash from a member: the money goes from the account of the agent to the member.
create or replace function public.agent_take(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; r public.partners%rowtype; v public.partner_moves%rowtype; c public.accounts%rowtype; v_key text;
begin
  m := public.app_member();
  if coalesce(p->>'key', '') !~ '^[A-Za-z0-9-]{8,40}$' then raise exception 'Please try again' using errcode = '22023'; end if;
  v_key := 'take:' || m.id || ':' || (p->>'key');
  select * into v from public.partner_moves where request_key = v_key; if v.id is not null then return public.move_answer(v); end if;
  begin select id into r.id from public.partners where id = (p->>'agent')::uuid and member_id = m.id; select * into c from public.accounts where id = (p->>'to')::uuid and member_id <> m.id and category <> 'Time Deposit'; exception when invalid_text_representation then null; end;
  r := public.partner_ready(r.id, 'agent', p->>'amount');
  if c.id is null then raise exception 'Choose the member' using errcode = '22023'; end if;
  insert into public.partner_moves(partner_id, kind, member_id, account_id, amount, fee, status, request_key, answered_at) values (r.id, 'in', c.member_id, c.id, (p->>'amount')::numeric, public.agent_fee(r, (p->>'amount')::numeric), 'Done', v_key, now()) returning * into v;
  update public.partner_moves set tx_id = public.partner_transfer(r.account_id, c.id, m.id, v.amount, 'PRT:' || v.id, 'Cash paid in at ' || r.name || ' (' || r.code || ')') where id = v.id returning * into v;
  return public.move_answer(v);
end $$;

-- The member wants cash from the agent. The agent writes the amount, the member says yes in the own app, and only then the agent gives the cash.
create or replace function public.agent_ask(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; r public.partners%rowtype; v public.partner_moves%rowtype; c public.accounts%rowtype; v_key text; v_user uuid;
begin
  m := public.app_member();
  if coalesce(p->>'key', '') !~ '^[A-Za-z0-9-]{8,40}$' then raise exception 'Please try again' using errcode = '22023'; end if;
  v_key := 'ask:' || m.id || ':' || (p->>'key');
  select * into v from public.partner_moves where request_key = v_key; if v.id is not null then return public.move_answer(v); end if;
  begin select id into r.id from public.partners where id = (p->>'agent')::uuid and member_id = m.id; select * into c from public.accounts where id = (p->>'to')::uuid and member_id <> m.id and category <> 'Time Deposit'; exception when invalid_text_representation then null; end;
  r := public.partner_ready(r.id, 'agent', p->>'amount');
  if c.id is null then raise exception 'Choose the member' using errcode = '22023'; end if;
  select user_id into v_user from public.members where id = c.member_id;
  if v_user is null then raise exception 'This member does not use the app yet, so the payment cannot be confirmed. Please send the member to the branch' using errcode = '22023'; end if;
  if exists (select 1 from public.partner_moves x where x.member_id = c.member_id and public.move_open(x)) then raise exception 'This member already has a request to answer' using errcode = '22023'; end if;
  insert into public.partner_moves(partner_id, kind, member_id, account_id, amount, fee, request_key) values (r.id, 'out', c.member_id, c.id, (p->>'amount')::numeric, public.agent_fee(r, (p->>'amount')::numeric), v_key) returning * into v;
  perform public.tell_member(v_user, 'money', 'Do you want to take out cash?', r.name || ' (' || r.code || ') asks for ' || public.cost_money(v.amount) || '. Open Merchant in the app and say yes or no. Say yes only when you are at the agent.', v.id);
  return public.move_answer(v) || jsonb_build_object('id', v.id);
end $$;

create or replace function public.answer_cash_out(p_id uuid, p_yes boolean) returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; r public.partners%rowtype; v public.partner_moves%rowtype; v_agent uuid;
begin
  m := public.app_member();
  select partner_id into v.partner_id from public.partner_moves where id = p_id and member_id = m.id;
  perform 1 from public.partners where id = v.partner_id for update;
  select * into v from public.partner_moves where id = p_id and member_id = m.id for update;
  if v.id is null or v.kind <> 'out' then raise exception 'This request was not found' using errcode = '22023'; end if;
  if v.status = 'Done' and coalesce(p_yes, false) then return public.move_answer(v); end if;
  if not public.move_open(v) then raise exception 'This request is over. Please ask the agent to send it again' using errcode = '22023'; end if;
  select * into r from public.partners where id = v.partner_id; select user_id into v_agent from public.members where id = r.member_id;
  if not coalesce(p_yes, false) then
    update public.partner_moves set status = 'Refused', answered_at = now() where id = v.id returning * into v;
    perform public.tell_member(v_agent, 'money', 'Do not pay out', 'The member said no to ' || public.cost_money(v.amount) || ' (' || v.number || ').', v.id);
    return public.move_answer(v);
  end if;
  if r.status <> 'Active' or not public.partners_on() then raise exception 'This agent is not open now' using errcode = '22023'; end if;
  update public.partner_moves set status = 'Done', answered_at = now(), tx_id = public.partner_transfer(v.account_id, r.account_id, m.id, v.amount, 'PRT:' || v.id, 'Cash taken out at ' || r.name || ' (' || r.code || ')') where id = v.id returning * into v;
  perform public.tell_member(v_agent, 'money', 'Pay out the cash now', 'The member said yes to ' || public.cost_money(v.amount) || ' (' || v.number || '). The money is on your account.', v.id);
  return public.move_answer(v);
end $$;

/* ---------- repayment forecast ---------- */
create or replace function public.may_see_reports() returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or public.has_permission('branch.reports') or public.has_permission('audit.read_only');
$$;
create or replace function public.forecast_group(p_points integer) returns text language sql stable security definer set search_path = public as $$
  select case when p_points >= (predict_rules->>'late')::integer then 'late' when p_points >= (predict_rules->>'watch')::integer then 'watch' else 'good' end from public.org_settings where id;
$$;
-- Points for each running loan with the reasons, and the payments of this month and the next two by the plan.
create or replace function public.forecast_loans(p_branches uuid[]) returns table(loan_id uuid, branch_id uuid, member_id uuid, points integer, why jsonb, days_late integer, overdue numeric, next_on date, due numeric[]) language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype; a public.accounts%rowtype; x jsonb; t date := public.business_today(); v_month date := date_trunc('month', public.business_today())::date; v_pay numeric; v_left numeric; v_now numeric; v_was numeric; v_n integer; k integer; d date; v_old boolean;
begin
  for l in select q.* from public.loans q where q.status = 'Active' and q.outstanding_balance > 0 and q.disbursed_on is not null and q.branch_id = any(p_branches) loop
    select * into a from public.accounts where id = l.account_id;
    x := public.loan_late(l); loan_id := l.id; branch_id := l.branch_id; member_id := l.member_id; days_late := (x->>'days')::integer; overdue := (x->>'overdue')::numeric; points := 0; why := '[]'; next_on := null; due := array[0, 0, 0]::numeric[];
    v_left := l.outstanding_balance;
    for v_n in greatest(public.loan_months_due(l), 0) + 1 .. l.term_months loop
      d := (public.loan_start(l) + make_interval(months => v_n))::date; continue when d < t;
      k := (extract(year from d) * 12 + extract(month from d) - extract(year from v_month) * 12 - extract(month from v_month))::integer;
      exit when v_left <= 0 or (k > 2 and next_on is not null);
      select least(p.payment, v_left * (1 + l.interest_rate / 1200)) into v_pay from public.loan_plan(l, v_n) p;
      if v_n = l.term_months then v_pay := v_left * (1 + l.interest_rate / 1200); end if;
      if next_on is null then next_on := d; v_now := v_pay; end if;
      if k <= 2 then due[k + 1] := due[k + 1] + round(v_pay, 2); end if;
      v_left := v_left - greatest(v_pay - v_left * l.interest_rate / 1200, 0);
    end loop;
    if days_late > 0 then
      v_n := case when days_late > 90 then 70 when days_late > 30 then 55 else 30 end; points := points + v_n; why := why || jsonb_build_array(jsonb_build_array('Late by ' || days_late || case when days_late = 1 then ' day' else ' days' end, v_n));
    end if;
    if coalesce(l.paid_late, false) then points := points + 15; why := why || '[["Paid late before", 15]]'::jsonb; end if;
    if l.plan_from is not null then points := points + 10; why := why || '[["Got new payment dates", 10]]'::jsonb; end if;
    if next_on is not null and greatest(a.balance - a.reserved_fund, 0) < v_now then points := points + 15; why := why || '[["Savings are below the next payment", 15]]'::jsonb; end if;
    select coalesce(sum(y.amount) filter (where y.created_at > now() - interval '90 days'), 0), coalesce(sum(y.amount) filter (where y.created_at <= now() - interval '90 days'), 0) into v_now, v_was
      from public.counted_transactions y where y.account_id = l.account_id and y.status = 'Completed' and y.tx_type in ('deposit', 'transfer') and y.balance_after > y.balance_before and y.created_at > now() - interval '180 days';
    v_old := (a.created_at at time zone 'Africa/Addis_Ababa')::date < t - 180;
    if v_old and v_now = 0 then points := points + 15; why := why || '[["No money came in for 90 days", 15]]'::jsonb;
    elsif v_old and v_now < v_was / 2 then points := points + 10; why := why || '[["Less than half of the money of the 90 days before came in", 10]]'::jsonb; end if;
    if exists (select 1 from public.loans o where o.member_id = l.member_id and o.id <> l.id and (o.status = 'Written off' or (o.status = 'Active' and (public.loan_late(o)->>'days')::integer > 0))) then points := points + 20; why := why || '[["Another loan is late or written off", 20]]'::jsonb; end if;
    points := least(points, 100);
    return next;
  end loop;
end $$;

-- Keeps the forecast of this month for loans that have none yet, and writes what came in during months that are over.
create or replace function public.keep_forecasts(p_branches uuid[]) returns void language plpgsql security definer set search_path = public as $$
declare v_month date := date_trunc('month', public.business_today())::date;
begin
  insert into public.loan_forecasts(loan_id, branch_id, month, made_on, points, grp, due) select f.loan_id, f.branch_id, v_month, public.business_today(), f.points, public.forecast_group(f.points), f.due[1] from public.forecast_loans(p_branches) f where f.due[1] > 0 on conflict (loan_id, month) do nothing;
  update public.loan_forecasts f set paid = coalesce((select sum(t.amount) from public.loans l join public.counted_transactions t on t.account_id = l.account_id where l.id = f.loan_id and t.status = 'Completed' and t.tx_type in ('loan_repayment', 'loan_interest') and t.created_at >= f.made_on::timestamp at time zone 'Africa/Addis_Ababa'
      and t.created_at < (f.month + interval '1 month') at time zone 'Africa/Addis_Ababa' and public.repaid_loan((select z from public.transactions z where z.id = t.id)) = l.id), 0)
    where f.branch_id = any(p_branches) and f.paid is null and f.month < v_month;
end $$;

create or replace function public.forecast_page(p_branch uuid default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); v_in uuid[]; r jsonb := (select predict_rules from public.org_settings where id); v_month date := date_trunc('month', public.business_today())::date; v_out jsonb;
begin
  if not public.may_see_reports() then raise exception 'Your access does not include reports' using errcode = '42501'; end if;
  select coalesce(array_agg(id), '{}') into v_in from public.branches where b is null or id = b;
  perform public.keep_forecasts(v_in);
  with f as (select x.*, public.forecast_group(x.points) as grp from public.forecast_loans(v_in) x),
    rate as (select * from (values ('good', (r->>'good_pays')::numeric), ('watch', (r->>'watch_pays')::numeric), ('late', (r->>'late_pays')::numeric)) q(g, pct))
  select jsonb_build_object('today', public.business_today(), 'rules', r, 'super', public.is_super_admin(), 'count', (select count(*) from f),
    'groups', (select jsonb_agg(jsonb_build_object('group', rate.g, 'n', (select count(*) from f where grp = rate.g), 'owed', (select coalesce(sum(l.outstanding_balance), 0) from f join public.loans l on l.id = f.loan_id where f.grp = rate.g), 'pct', rate.pct)) from rate),
    'months', (select jsonb_agg(jsonb_build_object('month', (v_month + make_interval(months => i - 1))::date, 'plan', (select coalesce(sum(due[i]), 0) from f), 'expect', (select coalesce(round(sum(due[i] * rate.pct / 100), 2), 0) from f join rate on rate.g = f.grp)) order by i) from generate_series(1, 3) i),
    'rows', (select coalesce(jsonb_agg(q.j order by q.points desc, q.owed desc), '[]') from (select f.points, l.outstanding_balance as owed, jsonb_build_object('id', l.id, 'loan', public.loan_no(l), 'product', l.product_type, 'member_id', m.id, 'member', m.full_name, 'number', m.member_number, 'phone', m.phone, 'branch', br.name, 'owed', l.outstanding_balance, 'points', f.points, 'group', f.grp, 'why', f.why, 'late', f.days_late, 'overdue', f.overdue, 'next', f.next_on, 'due', f.due) as j
      from f join public.loans l on l.id = f.loan_id join public.members m on m.id = f.member_id join public.branches br on br.id = f.branch_id order by f.points desc, l.outstanding_balance desc limit 500) q),
    'past', (select coalesce(jsonb_agg(to_jsonb(q) order by q.month desc, q.grp), '[]') from (select month, grp, count(*) as n, count(*) filter (where paid >= due * 0.9) as came, sum(due) as due, sum(paid) as paid from public.loan_forecasts where branch_id = any(v_in) and paid is not null and month >= v_month - interval '6 months' group by 1, 2) q)) into v_out;
  return v_out;
end $$;

create or replace function public.save_forecast_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  foreach k in array array['watch', 'late', 'good_pays', 'watch_pays', 'late_pays'] loop if coalesce(p->>k, '') !~ '^[0-9]{1,3}$' or (p->>k)::integer > 100 then raise exception 'Use whole numbers from 0 to 100' using errcode = '22023'; end if; end loop;
  if (p->>'watch')::integer < 1 or (p->>'watch')::integer >= (p->>'late')::integer then raise exception 'The points for "likely late" must be above the points for "watch"' using errcode = '22023'; end if;
  update public.org_settings set predict_rules = jsonb_build_object('watch', (p->>'watch')::integer, 'late', (p->>'late')::integer, 'good_pays', (p->>'good_pays')::integer, 'watch_pays', (p->>'watch_pays')::integer, 'late_pays', (p->>'late_pays')::integer), updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- own reports ---------- */
-- Every list and every column a person can choose. The SQL of a column is only ever taken from here. "bal" = hidden when balances are hidden.
create or replace function public.report_sources() returns jsonb language sql immutable set search_path = public as $$ select $j$[
 {"id":"members","label":"Members","from":"public.members m join public.branches b on b.id = m.branch_id","branch":"m.branch_id","date":"(m.created_at at time zone 'Africa/Addis_Ababa')::date","date_label":"Joined","fields":[
  ["number","Member number","text","m.member_number"],["name","Name","text","m.full_name"],["sex","Sex","text","m.gender"],["phone","Phone","text","m.phone"],["city","City","text","m.city"],["work","Work","text","m.occupation"],["branch","Branch","text","b.name"],["channel","Registered with","text","initcap(m.channel)"],
  ["check","ID check","text","case m.kyc_status when 'verified' then 'Checked' when 'rejected' then 'Refused' else 'Waiting' end"],["left","Left Vertex","text","case when m.left_at is null then 'No' else 'Yes' end"],["joined","Joined","date","(m.created_at at time zone 'Africa/Addis_Ababa')::date"],
  ["savings","Savings (ETB)","money","coalesce((select sum(x.balance) from public.accounts x where x.member_id = m.id and x.status <> 'Closed'), 0)","bal"],["shares","Share capital (ETB)","money","coalesce((select sum(x.total_amount) from public.shares x where x.member_id = m.id and x.status = 'Verified'), 0)"],["owed","Loans owed (ETB)","money","coalesce((select sum(x.outstanding_balance) from public.loans x where x.member_id = m.id and x.status = 'Active'), 0)"]]},
 {"id":"accounts","label":"Savings accounts","from":"public.accounts a join public.members m on m.id = a.member_id join public.branches b on b.id = a.branch_id","branch":"a.branch_id","date":"(a.created_at at time zone 'Africa/Addis_Ababa')::date","date_label":"Opened","fields":[
  ["account","Account","text","a.account_number"],["category","Type","text","a.category"],["status","Status","text","a.status"],["number","Member number","text","m.member_number"],["name","Member","text","m.full_name"],["phone","Phone","text","m.phone"],["branch","Branch","text","b.name"],["joint","Joint account","text","case when a.joint_rule is null then 'No' else 'Yes' end"],["rate","Interest (%)","num","a.interest_rate"],["opened","Opened","date","(a.created_at at time zone 'Africa/Addis_Ababa')::date"],["ends","Locked until","date","a.matures_on"],
  ["balance","Balance (ETB)","money","a.balance","bal"],["reserved","Reserved (ETB)","money","a.reserved_fund","bal"]]},
 {"id":"payments","label":"Transactions","from":"public.transactions t join public.accounts a on a.id = t.account_id join public.members m on m.id = t.member_id join public.branches b on b.id = t.branch_id left join public.profiles p on p.id = t.maker_id left join public.profiles c on c.id = t.checker_id","branch":"t.branch_id","date":"(t.created_at at time zone 'Africa/Addis_Ababa')::date","date_label":"Date","fields":[
  ["day","Date","date","(t.created_at at time zone 'Africa/Addis_Ababa')::date"],["month","Month","month","date_trunc('month', t.created_at at time zone 'Africa/Addis_Ababa')::date"],["ref","Reference","text","t.tx_ref"],["type","Type","text","initcap(replace(t.tx_type, '_', ' '))"],["way","In or out","text","case when t.balance_after > t.balance_before or (t.status = 'Pending' and t.tx_type = 'deposit') then 'In' else 'Out' end"],["status","Status","text","t.status"],["paid","Paid with","text","coalesce(t.payment_gateway, 'Cash')"],["account","Account","text","a.account_number"],["number","Member number","text","m.member_number"],["name","Member","text","m.full_name"],["branch","Branch","text","b.name"],["by","Entered by","text","coalesce(p.full_name, 'System')"],["ok","Approved by","text","c.full_name"],["note","Description","text","t.narration"],["amount","Amount (ETB)","money","t.amount"]]},
 {"id":"loans","label":"Loans","from":"public.loans l join public.members m on m.id = l.member_id join public.branches b on b.id = l.branch_id left join public.profiles p on p.id = coalesce(l.officer_id, l.requested_by)","branch":"l.branch_id","date":"coalesce(l.disbursed_on, (l.created_at at time zone 'Africa/Addis_Ababa')::date)","date_label":"Paid out","fields":[
  ["loan","Loan","text","public.loan_no(l)"],["product","Product","text","l.product_type"],["status","Status","text","l.status"],["number","Member number","text","m.member_number"],["name","Member","text","m.full_name"],["sex","Sex","text","m.gender"],["phone","Phone","text","m.phone"],["branch","Branch","text","b.name"],["officer","Loan officer","text","p.full_name"],["purpose","Purpose","text","l.purpose"],["sector","Sector","text","l.sector"],["rate","Interest (%)","num","l.interest_rate"],["months","Months","num","l.term_months"],["started","Paid out","date","l.disbursed_on"],["late","Days late","num","(public.loan_late(l)->>'days')::integer"],["principal","Loan (ETB)","money","l.principal"],["owed","Still owed (ETB)","money","l.outstanding_balance"],["overdue","Overdue (ETB)","money","(public.loan_late(l)->>'overdue')::numeric"]]},
 {"id":"shares","label":"Shares","from":"public.shares s join public.members m on m.id = s.member_id join public.branches b on b.id = s.branch_id","branch":"s.branch_id","date":"(s.created_at at time zone 'Africa/Addis_Ababa')::date","date_label":"Date","fields":[
  ["day","Date","date","(s.created_at at time zone 'Africa/Addis_Ababa')::date"],["number","Member number","text","m.member_number"],["name","Member","text","m.full_name"],["sex","Sex","text","m.gender"],["branch","Branch","text","b.name"],["status","Status","text","case s.status when 'Verified' then 'Approved' else s.status end"],["count","Shares","num","s.shares_count"],["amount","Amount (ETB)","money","s.total_amount"]]},
 {"id":"costs","label":"Running costs","from":"public.branch_costs k join public.branches b on b.id = k.branch_id left join public.profiles p on p.id = k.prepared_by","branch":"k.branch_id","date":"k.paid_on","date_label":"Paid on","fields":[
  ["day","Paid on","date","k.paid_on"],["month","Month","month","date_trunc('month', k.paid_on)::date"],["number","Number","text","k.number"],["type","Type","text","k.type_name"],["payee","Paid to","text","k.payee"],["method","Paid with","text","k.method"],["status","Status","text","k.status"],["branch","Branch","text","b.name"],["by","Entered by","text","p.full_name"],["amount","Amount (ETB)","money","k.amount"]]},
 {"id":"partners","label":"Agent and shop payments","from":"public.partner_moves v join public.partners r on r.id = v.partner_id join public.members m on m.id = v.member_id join public.branches b on b.id = r.branch_id","branch":"r.branch_id","date":"(v.asked_at at time zone 'Africa/Addis_Ababa')::date","date_label":"Date","fields":[
  ["day","Date","date","(v.asked_at at time zone 'Africa/Addis_Ababa')::date"],["month","Month","month","date_trunc('month', v.asked_at at time zone 'Africa/Addis_Ababa')::date"],["number","Number","text","v.number"],["what","Kind","text","case v.kind when 'in' then 'Cash taken in' when 'out' then 'Cash paid out' else 'Paid at a shop' end"],["code","Code","text","r.code"],["place","Agent or shop","text","r.name"],["branch","Branch","text","b.name"],["member","Member number","text","m.member_number"],["name","Member","text","m.full_name"],["status","Status","text","case when v.status = 'Waiting' and not public.move_open(v) then 'No answer' else v.status end"],["amount","Amount (ETB)","money","v.amount"],["fee","Commission or fee (ETB)","money","v.fee"]]}
]$j$::jsonb $$;

create or replace function public.report_builder() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_all boolean := public.is_super_admin();
begin
  perform public.report_scope(null);
  if not public.may_see_reports() then raise exception 'Your access does not include reports' using errcode = '42501'; end if;
  return jsonb_build_object('sources', (select jsonb_agg(jsonb_build_object('id', s->>'id', 'label', s->>'label', 'date', s->>'date_label', 'fields', (select jsonb_agg(jsonb_build_array(f->>0, f->>1, f->>2)) from jsonb_array_elements(s->'fields') f where f->>4 is null or public.balances_visible()))) from jsonb_array_elements(public.report_sources()) s),
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'def', c.def, 'shared', c.shared, 'mine', c.owner = auth.uid(), 'by', p.full_name, 'at', c.updated_at, 'can', c.owner = auth.uid() or v_all) order by lower(c.name)), '[]') from public.custom_reports c left join public.profiles p on p.id = c.owner where c.owner = auth.uid() or v_all or (c.shared and (c.branch_id is null or c.branch_id = public.my_branch()))));
end $$;

-- def: {"source", "columns": [], "filters": [[column, test, value]], "groups": [], "sort", "desc"}
create or replace function public.run_custom(p_def jsonb, p_branch uuid default null, p_from date default null, p_to date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); s jsonb; f jsonb; x jsonb; v_keys text[]; v_groups text[]; v_cols jsonb := '[]'; v_sel text := ''; v_by text := ''; v_tot text := ''; v_where text := 'true'; v_expr text; v_type text; v_val text; v_order text; k text; n integer := 0; v_rows jsonb; v_total jsonb; v_all bigint; v_max constant integer := 1000; v_sort integer;
begin
  if not public.may_see_reports() then raise exception 'Your access does not include reports' using errcode = '42501'; end if;
  if p_from > p_to then raise exception 'The first date must be before the last date' using errcode = '22023'; end if;
  select q into s from jsonb_array_elements(public.report_sources()) q where q->>'id' = p_def->>'source';
  if s is null then raise exception 'Choose a list' using errcode = '22023'; end if;
  if jsonb_typeof(coalesce(p_def->'columns', '[]')) <> 'array' or jsonb_typeof(coalesce(p_def->'groups', '[]')) <> 'array' or jsonb_typeof(coalesce(p_def->'filters', '[]')) <> 'array' then raise exception 'This report cannot be read' using errcode = '22023'; end if;
  select coalesce(array_agg(v order by o), '{}') into v_keys from jsonb_array_elements_text(coalesce(p_def->'columns', '[]')) with ordinality q(v, o);
  select coalesce(array_agg(v order by o), '{}') into v_groups from jsonb_array_elements_text(coalesce(p_def->'groups', '[]')) with ordinality q(v, o);
  if cardinality(v_keys) > 15 or cardinality(v_groups) > 2 or jsonb_array_length(coalesce(p_def->'filters', '[]')) > 8 then raise exception 'Use up to 15 columns, 2 groups and 8 conditions' using errcode = '22023'; end if;
  if cardinality(v_keys) + cardinality(v_groups) = 0 then raise exception 'Choose at least one column' using errcode = '22023'; end if;
  -- Grouped: the groups, how many, and the sums of the amounts that were chosen. Not grouped: the columns as they are.
  foreach k in array v_groups || v_keys loop
    select q into f from jsonb_array_elements(s->'fields') q where q->>0 = k;
    if f is null then raise exception 'This column does not exist: %', left(k, 40) using errcode = '22023'; end if;
    if f->>4 = 'bal' and not public.balances_visible() then raise exception 'Balances are hidden for your access' using errcode = '42501'; end if;
    continue when cardinality(v_groups) > 0 and k <> all(v_groups) and f->>2 <> 'money';
    continue when cardinality(v_groups) > 0 and k = any(v_groups) and n >= cardinality(v_groups);
    n := n + 1; v_expr := f->>3; v_type := f->>2;
    if cardinality(v_groups) > 0 and n <= cardinality(v_groups) then v_by := v_by || case when v_by = '' then '' else ', ' end || n::text; v_cols := v_cols || jsonb_build_array(jsonb_build_array(f->>1, v_type)); v_sel := v_sel || format('%s as c%s, ', v_expr, n); v_tot := v_tot || case when n = 1 then '''Total''::text, ' else 'null, ' end;
    else v_cols := v_cols || jsonb_build_array(jsonb_build_array(f->>1, v_type)); v_sel := v_sel || format(case when cardinality(v_groups) > 0 then 'sum(%s) as c%s, ' else '%s as c%s, ' end, v_expr, n); v_tot := v_tot || case when v_type = 'money' then format('sum(c%s), ', n) when n = 1 then '''Total''::text, ' else 'null, ' end; end if;
    if k = p_def->>'sort' then v_sort := n; end if;
    if n = cardinality(v_groups) then n := n + 1; v_sel := v_sel || format('count(*) as c%s, ', n); v_cols := v_cols || '[["How many", "num"]]'::jsonb; v_tot := v_tot || format('sum(c%s), ', n); if p_def->>'sort' = 'count' then v_sort := n; end if; end if;
  end loop;
  for x in select * from jsonb_array_elements(coalesce(p_def->'filters', '[]')) loop
    select q into f from jsonb_array_elements(s->'fields') q where q->>0 = x->>0;
    if f is null then raise exception 'A condition uses a column that does not exist' using errcode = '22023'; end if;
    if f->>4 = 'bal' and not public.balances_visible() then raise exception 'Balances are hidden for your access' using errcode = '42501'; end if;
    v_type := f->>2; v_val := btrim(coalesce(x->>2, '')); v_expr := f->>3;
    if v_val = '' or length(v_val) > 100 then raise exception 'Write a value for the condition on %', f->>1 using errcode = '22023'; end if;
    if v_type in ('money', 'num') then
      if v_val !~ '^-?[0-9]{1,12}(\.[0-9]{1,4})?$' or x->>1 not in ('is', 'least', 'most') then raise exception 'Write a number for %', f->>1 using errcode = '22023'; end if;
      v_where := v_where || format(' and (%s) %s %L::numeric', v_expr, case x->>1 when 'is' then '=' when 'least' then '>=' else '<=' end, v_val);
    elsif v_type in ('date', 'month') then
      if v_val !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or x->>1 not in ('is', 'least', 'most') then raise exception 'Choose a date for %', f->>1 using errcode = '22023'; end if;
      begin perform v_val::date; exception when others then raise exception 'Choose a date for %', f->>1 using errcode = '22023'; end;
      v_where := v_where || format(' and (%s) %s %L::date', v_expr, case x->>1 when 'is' then '=' when 'least' then '>=' else '<=' end, v_val);
    else
      if x->>1 not in ('is', 'not', 'has') then raise exception 'Choose how to compare %', f->>1 using errcode = '22023'; end if;
      v_where := v_where || case x->>1 when 'has' then format(' and position(lower(%L) in lower(coalesce(%s, ''''))) > 0', v_val, v_expr) when 'not' then format(' and lower(coalesce(%s, '''')) <> lower(%L)', v_expr, v_val) else format(' and lower(coalesce(%s, '''')) = lower(%L)', v_expr, v_val) end;
    end if;
  end loop;
  v_order := case when v_sort is null then '1' else v_sort::text end || case when coalesce((p_def->>'desc')::boolean, false) then ' desc nulls last' else ' asc nulls last' end;
  execute format('with q as (select %s from %s where ($1 is null or %s = $1) and ($2 is null or %s >= $2) and ($3 is null or %s <= $3) and %s %s),
      l as (select row_number() over () as rn, z.* from (select * from q order by %s limit %s) z)
    select (select jsonb_agg(jsonb_build_array(%s) order by rn) from l), (select jsonb_build_array(%s) from q having true), (select count(*) from q)',
    rtrim(v_sel, ', '), s->>'from', s->>'branch', s->>'date', s->>'date', v_where, case when v_by = '' then '' else 'group by ' || v_by end, v_order, v_max,
    (select string_agg('c' || i, ', ' order by i) from generate_series(1, n) i), rtrim(v_tot, ', ')) into v_rows, v_total, v_all using b, p_from, p_to;
  return jsonb_build_object('columns', v_cols, 'rows', coalesce(v_rows, '[]'), 'total', case when v_all > 0 and v_tot like '%sum(%' then v_total end, 'count', v_all, 'cut', v_all > v_max, 'from', p_from, 'to', p_to);
end $$;

create or replace function public.save_custom(p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; c public.custom_reports%rowtype; v_name text := btrim(coalesce(p->>'name', ''));
begin
  if not public.may_see_reports() then raise exception 'Your access does not include reports' using errcode = '42501'; end if;
  if length(v_name) not between 3 and 80 then raise exception 'Give the report a name, 3 to 80 characters' using errcode = '22023'; end if;
  if length((p->'def')::text) > 6000 then raise exception 'This report is too large' using errcode = '22023'; end if;
  -- Running it once shows that it works.
  perform public.run_custom(p->'def', null, public.business_today(), public.business_today());
  if exists (select 1 from public.custom_reports where owner = auth.uid() and lower(name) = lower(v_name) and id is distinct from v_id) then raise exception 'You already have a report with this name' using errcode = '22023'; end if;
  if v_id is null then
    if (select count(*) from public.custom_reports where owner = auth.uid()) >= 50 then raise exception 'You can keep up to 50 reports' using errcode = '22023'; end if;
    insert into public.custom_reports(name, def, branch_id, shared) values (v_name, p->'def', case when public.is_super_admin() then null else public.my_branch() end, coalesce((p->>'shared')::boolean, false)) returning id into v_id;
  else
    select * into c from public.custom_reports where id = v_id for update;
    if c.id is null or not (c.owner = auth.uid() or public.is_super_admin()) then raise exception 'Only the person who made this report can change it' using errcode = '42501'; end if;
    update public.custom_reports set name = v_name, def = p->'def', shared = coalesce((p->>'shared')::boolean, false), updated_at = now() where id = v_id;
  end if;
  return v_id;
end $$;
create or replace function public.drop_custom(p_id uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.require_staff();
  delete from public.custom_reports where id = p_id and (owner = auth.uid() or public.is_super_admin());
  if not found then raise exception 'Only the person who made this report can remove it' using errcode = '42501'; end if;
end $$;

create or replace view public.ledger_lines as
select t.id as tx_id, t.created_at, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, t.tx_ref, t.tx_type,
  t.branch_id, t.member_id, t.account_id, l.head, l.class, l.side, t.amount, k.kind
from public.transactions t
join public.accounts a on a.id = t.account_id
left join public.transactions o on o.id = t.reverses
cross join lateral (select case when coalesce(o.payment_gateway, t.payment_gateway) = 'Opening balance' then 'opening' when coalesce(o.tx_ref, t.tx_ref) like 'LNW-%' then 'recovery' when coalesce(o.tx_ref, t.tx_ref) ~ '^OD[UP]-' then 'overdraft' when coalesce(o.tx_ref, t.tx_ref) like 'ODI-%' then 'overdraft_interest' when coalesce(o.tx_ref, t.tx_ref) like 'SHF-%' then 'shop_fee' when coalesce(o.tx_ref, t.tx_ref) like 'AGC-%' then 'commission' else coalesce(o.tx_type, t.tx_type) end as kind,
  t.tx_type in ('deposit', 'loan_disbursement', 'savings_interest', 'dividend', 'share_refund') or (t.tx_type in ('transfer', 'reversal') and t.balance_after > t.balance_before) as money_in) k
cross join lateral (values
  (case k.kind when 'opening' then 'Opening balances' when 'deposit' then coalesce(t.payment_gateway, 'Cash') when 'withdrawal' then coalesce(t.payment_gateway, 'Cash')
     when 'transfer' then 'Transfers between accounts' when 'share_purchase' then 'Share capital' when 'share_refund' then 'Share capital' when 'fee' then 'Fee income'
     when 'loan_interest' then 'Loan interest income' when 'savings_interest' then 'Interest paid on savings' when 'dividend' then 'Dividends paid' when 'recovery' then 'Written-off loans recovered' when 'overdraft' then 'Overdrafts to members' when 'overdraft_interest' then 'Overdraft interest' when 'shop_fee' then 'Shop payment fees' when 'commission' then 'Agent commission' else 'Loans to members' end,
   case k.kind when 'opening' then 'Capital' when 'share_purchase' then 'Capital' when 'share_refund' then 'Capital' when 'dividend' then 'Capital' when 'fee' then 'Income' when 'loan_interest' then 'Income' when 'recovery' then 'Income' when 'overdraft_interest' then 'Income' when 'shop_fee' then 'Income' when 'commission' then 'Expense'
     when 'savings_interest' then 'Expense' when 'transfer' then 'Transfers' else 'Asset' end,
   case when k.money_in then 'Debit' else 'Credit' end),
  ('Savings: ' || a.category, 'Liability', case when k.money_in then 'Credit' else 'Debit' end)
) as l(head, class, side)
where t.status = 'Completed'
union all
-- Shares given without payment: no account changes, but the capital moves to the other member (and branch).
select r.id, r.reviewed_at, (r.reviewed_at at time zone 'Africa/Addis_Ababa')::date, r.number, 'share_gift', x.branch_id, x.member_id, x.account_id, l.head, l.class, l.side, r.amount, 'share_gift'
from public.share_requests r
cross join lateral (values (r.branch_id, r.member_id, r.account_id, true), (r.to_branch_id, r.to_member_id, r.to_account_id, false)) as x(branch_id, member_id, account_id, gives)
cross join lateral (values ('Share capital', 'Capital', case when x.gives then 'Debit' else 'Credit' end), ('Transfers between accounts', 'Transfers', case when x.gives then 'Credit' else 'Debit' end)) as l(head, class, side)
where r.status = 'Completed' and r.kind = 'transfer' and not r.paid
union all
-- Money one branch paid to another to settle what it owes.
select s.id, s.reviewed_at, (s.reviewed_at at time zone 'Africa/Addis_Ababa')::date, s.number, 'settlement', x.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, s.amount, 'settlement'
from public.branch_settlements s
cross join lateral (values (s.from_branch, true), (s.to_branch, false)) as x(branch_id, pays)
cross join lateral (values (s.method, 'Asset', case when x.pays then 'Credit' else 'Debit' end), ('Transfers between accounts', 'Transfers', case when x.pays then 'Debit' else 'Credit' end)) as l(head, class, side)
where s.status = 'Completed'
union all
-- A loan that cannot be collected: what is still owed of the loan itself becomes a loss.
select w.id, w.reviewed_at, (w.reviewed_at at time zone 'Africa/Addis_Ababa')::date, w.number, 'write_off', w.branch_id, w.member_id, w.account_id, l.head, l.class, l.side, w.amount, 'write_off'
from public.loan_write_offs w cross join lateral (values ('Loan losses', 'Expense', 'Debit'), ('Loans to members', 'Asset', 'Credit')) as l(head, class, side)
where w.status = 'Completed' and w.amount > 0
union all
-- Running costs, on the day they were paid. A cancelled cost gets the opposite entry on the day it was cancelled.
select c.id, x.at, (x.at at time zone 'Africa/Addis_Ababa')::date, c.number, 'cost', c.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, c.amount, l.kind
from public.branch_costs c
cross join lateral (values (case when c.paid_on = (c.reviewed_at at time zone 'Africa/Addis_Ababa')::date then c.reviewed_at else (c.paid_on + time '12:00') at time zone 'Africa/Addis_Ababa' end, true), (c.cancelled_at, false)) as x(at, pays)
cross join lateral (values (case when c.is_asset then 'Equipment' else c.type_name end, case when c.is_asset then 'Asset' else 'Expense' end, case when x.pays then 'Debit' else 'Credit' end, case when c.is_asset then 'equipment' else 'cost' end), (c.method, 'Asset', case when x.pays then 'Credit' else 'Debit' end, 'cost')) as l(head, class, side, kind)
where c.status in ('Completed', 'Cancelled') and x.at is not null
union all
-- The part of the profit of a finished year that is kept as legal reserve.
select y.id, y.reviewed_at, (y.reviewed_at at time zone 'Africa/Addis_Ababa')::date, y.number, 'reserve', y.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, y.amount, 'reserve'
from public.year_reserves y cross join lateral (values ('Profit set aside', 'Capital', 'Debit'), ('Legal reserve', 'Capital', 'Credit')) as l(head, class, side)
where y.status = 'Completed'
union all
-- Money set aside for loans that may not be paid back. A smaller need gives a part back, with the opposite entry.
select p.id, x.at, (x.at at time zone 'Africa/Addis_Ababa')::date, p.number, 'provision', p.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, abs(p.amount)::numeric(14,2), 'provision'
from public.loan_provisions p
cross join lateral (select case when p.as_of = (p.reviewed_at at time zone 'Africa/Addis_Ababa')::date then p.reviewed_at else (p.as_of + time '12:00') at time zone 'Africa/Addis_Ababa' end as at) x
cross join lateral (values ('Cost of bad loans', 'Expense', case when p.amount > 0 then 'Debit' else 'Credit' end), ('Set aside for bad loans', 'Asset', case when p.amount > 0 then 'Credit' else 'Debit' end)) as l(head, class, side)
where p.status = 'Completed'
union all
-- The yearly loss of value of equipment, on the last day of the year. Old equipment comes into the books with its first loss.
select e.id, (e.ends_on + time '12:00') at time zone 'Africa/Addis_Ababa', e.ends_on, e.number, 'equipment', e.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, l.amount::numeric(14,2), 'equipment'
from public.equipment_losses e
cross join lateral (values ('Equipment', 'Asset', 'Debit', e.taken_in), ('Equipment owned before', 'Capital', 'Credit', e.taken_in), ('Loss of value of equipment', 'Expense', 'Debit', e.amount), ('Equipment', 'Asset', 'Credit', e.amount)) as l(head, class, side, amount)
where e.status = 'Completed' and l.amount > 0
union all
-- What was missing or too much when a till was counted. The line of the cash itself counts with the costs, so cash reports include it.
select t.id, t.counted_at, (t.counted_at at time zone 'Africa/Addis_Ababa')::date, t.number, 'till', t.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, abs(t.difference)::numeric(14,2), l.kind
from public.till_sessions t
cross join lateral (values (case when t.difference < 0 then 'Cash missing in tills' else 'Cash found too much in tills' end, case when t.difference < 0 then 'Expense' else 'Income' end, case when t.difference < 0 then 'Debit' else 'Credit' end, 'till'),
  ('Cash', 'Asset', case when t.difference < 0 then 'Credit' else 'Debit' end, 'cost')) as l(head, class, side, kind)
where t.status = 'Closed' and t.difference <> 0
union all
-- Entries by hand, approved by a second person. The line of a bank counts with the costs, so cash reports include it.
select j.id, case when j.day = (j.reviewed_at at time zone 'Africa/Addis_Ababa')::date then j.reviewed_at else (j.day + time '12:00') at time zone 'Africa/Addis_Ababa' end, j.day, j.number, 'journal', j.branch_id, null::uuid, null::uuid, l.head, l.class, l.side, l.amount::numeric(14,2), case when l.bank then 'cost' else 'journal' end
from public.ledger_entries j cross join lateral jsonb_to_recordset(j.lines) as l(head text, class text, side text, amount numeric, bank boolean)
where j.status = 'Completed'
union all
-- Shares and loans from the time before this system. The savings of that time are in the transactions above.
select i.id, i.booked_at, (i.booked_at at time zone 'Africa/Addis_Ababa')::date, f.number, 'opening', i.branch_id, i.member_id, i.account_id, l.head, l.class, l.side, i.amount, 'opening'
from public.opening_lines i join public.opening_files f on f.id = i.file_id
cross join lateral (values (case i.kind when 'Shares' then 'Opening balances' else 'Loans to members' end, case i.kind when 'Shares' then 'Capital' else 'Asset' end, 'Debit'), (case i.kind when 'Shares' then 'Share capital' else 'Opening balances' end, 'Capital', 'Credit')) as l(head, class, side)
where i.kind in ('Shares', 'Loan');

/* ---------- existing parts that know about the new ones ---------- */
create or replace function public.record_transaction(p_type text, p_key text, p_account_id uuid, p_amount numeric,
  p_to_account_id uuid default null, p_gateway text default null, p_gateway_ref text default null, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_above numeric;
begin
  if length(p_note) > 200 then raise exception 'The description can have up to 200 characters' using errcode = '22023'; end if;
  perform set_config('vertex.narration', coalesce(p_note, ''), true);
  if p_type = 'deposit' then
    select deposit_approval_above into v_above from public.org_settings where id;
    if p_amount > v_above then v_id := public.request_deposit(p_key, p_account_id, p_amount, p_gateway, p_gateway_ref);
    else v_id := public.post_financial_transaction(p_key, p_account_id, 'deposit', p_amount, p_gateway, p_gateway_ref); end if;
  elsif p_type = 'withdrawal' then perform public.od_cover(p_account_id, p_amount, p_key); v_id := (public.request_withdrawal(p_key, p_account_id, p_amount, p_gateway, p_gateway_ref)->>'id')::uuid;
  elsif p_type = 'transfer' then perform public.od_cover(p_account_id, p_amount, p_key); v_id := public.transfer_between_accounts(p_key, p_account_id, p_to_account_id, p_amount);
  else raise exception 'Unknown transaction type' using errcode = '22023'; end if;
  perform set_config('vertex.narration', '', true);
  return (select jsonb_build_object('id', id, 'tx_ref', tx_ref, 'status', status, 'narration', narration) from public.transactions where id = v_id);
end; $$;
create or replace function public.request_reversal(p_tx uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare t public.transactions%rowtype; a public.accounts%rowtype; v_reason text := btrim(coalesce(p_reason, '')); v_id uuid; v_ref text; v_out boolean;
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  if length(v_reason) < 5 then raise exception 'Write the reason for the reversal' using errcode = '22023'; end if;
  if length(v_reason) > 150 then raise exception 'The reason can have up to 150 characters' using errcode = '22023'; end if;
  select * into t from public.transactions where id = p_tx for update;
  if not found then raise exception 'Transaction not found' using errcode = '22023'; end if;
  if not public.is_super_admin() and not (public.has_permission('finance.reverse')
      and t.branch_id = (select branch_id from public.current_active_profile())) then
    raise exception 'You do not have permission to reverse this transaction' using errcode = '42501';
  end if;
  if t.tx_type = 'reversal' then raise exception 'A reversal cannot be reversed. Enter the transaction again instead' using errcode = '22023'; end if;
  if t.idempotency_key like 'OD:%' then raise exception 'The system books this for the overdraft. It cannot be reversed by hand' using errcode = '22023'; end if;
  if t.idempotency_key like 'PRC:%' then raise exception 'The commission of an agent cannot be reversed here' using errcode = '22023'; end if;
  if t.idempotency_key like 'FD:%' then raise exception 'This belongs to a fixed deposit. End the deposit instead' using errcode = '22023'; end if;
  if t.status <> 'Completed' then raise exception 'Only completed transactions can be reversed' using errcode = '22023'; end if;
  if t.tx_type in ('share_purchase', 'share_refund', 'loan_disbursement', 'dividend') then
    raise exception 'Share purchases, loan payouts and dividends cannot be reversed here, because the shares or the loan would remain' using errcode = '22023';
  end if;
  if t.tx_type in ('loan_repayment', 'loan_interest') and public.repaid_loan(t) is null then raise exception 'The loan of this repayment was not found' using errcode = '22023'; end if;
  -- A transfer has two entries. The request is made on the receiving side, where the money must still be.
  if t.tx_type = 'transfer' and t.idempotency_key like '%:dr' then
    select * into t from public.transactions where idempotency_key = regexp_replace(t.idempotency_key, ':dr$', ':cr') and request_hash = t.request_hash for update;
    if not found then raise exception 'The other side of this transfer was not found' using errcode = '22023'; end if;
  end if;
  if exists (select 1 from public.transactions where reverses = t.id and status = 'Pending') then raise exception 'A reversal of this transaction is already waiting for approval' using errcode = '22023'; end if;
  if exists (select 1 from public.transactions where reverses = t.id and status = 'Completed') then raise exception 'This transaction is already reversed' using errcode = '22023'; end if;

  select * into a from public.accounts where id = t.account_id;
  v_out := t.tx_type in ('deposit', 'transfer', 'savings_interest');
  perform public.reversal_possible(a, v_out, t.amount);
  v_ref := 'REV-' || upper(substr(gen_random_uuid()::text, 1, 8));
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount,
    balance_before, balance_after, payment_gateway, maker_id, status, reverses, narration)
  values ('REV:' || gen_random_uuid(), encode(digest(t.id::text || '|reversal', 'sha256'), 'hex'), t.account_id, t.member_id, t.branch_id, v_ref, 'reversal', t.amount,
    a.balance, a.balance, t.payment_gateway, auth.uid(), 'Pending', t.id, 'Reversal of ' || t.tx_ref || ': ' || v_reason)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'tx_ref', v_ref, 'status', 'Pending');
end; $$;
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
    -- The overdraft writes its own messages.
    if new.idempotency_key like 'OD:%' then return null; end if;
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
      perform public.notify_users(case when new.idempotency_key like 'instant:%' or new.idempotency_key like 'auto:%' or new.idempotency_key like 'FD:%' then '{}' else array[v_login] end, case when new.tx_type like 'loan%' then 'loan' else 'money' end, v_title, 'ETB ' || v_amt || ', account ' || v_acc || '. Ref ' || new.tx_ref || '.', new.id);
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
  for r in select o.number, o.used + public.od_interest(o) as owed from public.overdrafts o where o.member_id = m.id and o.status = 'Active' and o.used + public.od_interest(o) > 0 loop
    b_loans := b_loans || format('Overdraft %s is not paid back yet. ETB %s must be paid first', r.number, to_char(r.owed, 'FM999,999,999,990.00')); end loop;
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
    'standing', (select count(*) from public.standing_orders o where o.status = 'Pending' and public.may_approve_wakeup(o.branch_id) and o.asked_by is distinct from public.second_person() and not public.own_loan(o.member_id)),
    'joint', (select count(*) from public.joint_requests j where j.status = 'Pending' and public.may_approve_wakeup(j.branch_id) and j.asked_by is distinct from public.second_person() and not public.own_loan(j.member_id)),
    'openings', (select count(*) from public.opening_files f where f.status = 'Pending' and public.may_approve_opening(f.branch_id) and f.prepared_by is distinct from public.second_person()),
    'redates', (select count(*) from public.loan_redates w where w.status = 'Pending' and w.requested_by is distinct from public.second_person() and public.may_review_redate(w) and not public.own_loan(w.member_id)),
    'deposits', (select count(*) from public.term_deposits d where d.status in ('Pending', 'Active') and not public.own_loan(d.member_id) and (((d.status = 'Pending' or d.early_at is not null) and public.may_approve_wakeup(d.branch_id) and case when d.status = 'Pending' then d.asked_by else d.early_by end is distinct from public.second_person())
      or (public.deposit_task(d) is not null and public.may_pay_loan(d.branch_id)))),
    'fees', (select count(*) from public.fee_runs r where r.status = 'Pending' and r.prepared_by is distinct from public.second_person() and public.may_approve_wakeup(r.branch_id)),
    'overdrafts', (select count(*) from public.overdrafts o where o.status = 'Pending' and o.asked_by is distinct from public.second_person() and public.may_review_overdraft(o) and not public.own_loan(o.member_id)),
    'partners', (select count(*) from public.partners x where x.status = 'Pending' and x.asked_by is distinct from public.second_person() and public.may_approve_wakeup(x.branch_id) and not public.own_loan(x.member_id))
      + (select count(*) from public.partner_payouts w join public.partners x on x.id = w.partner_id where w.status = 'Pending' and w.asked_by is distinct from public.second_person() and public.may_approve_wakeup(w.branch_id) and not public.own_loan(x.member_id)),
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
    'collaterals', (select count(*) from public.collateral_checks c join public.register_items i on i.id = c.item_id where c.status = 'Waiting' and i.status = 'Active' and public.may_approve_collateral(i.branch_id, coalesce((i.data->>'estimated')::numeric, 0)) and ((public.collateral_state(i))->>'can_review')::boolean and ((public.collateral_state(i))->>'ready')::boolean),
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

do $$ declare f text; begin
  foreach f in array array['od_interest(public.overdrafts)', 'od_room(public.overdrafts)', 'od_free(public.accounts)', 'may_review_overdraft(public.overdrafts)', 'od_entry(public.overdrafts, text, numeric, text, text)', 'od_cover(uuid, numeric, text)', 'od_payback(uuid)', 'od_after_payment()', 'overdraft_blocked(public.accounts)', 'od_clean(uuid)', 'look_overdraft(text)', 'ask_overdraft(jsonb)', 'review_overdraft(uuid, boolean, text)', 'stop_overdraft(uuid, text)', 'overdraft_list(uuid, uuid)', 'overdraft_moves(uuid)', 'overdraft_room(uuid)', 'save_overdraft_rules(jsonb)', 'guard_extras_close()', 'partner_rule(text)', 'partners_on()', 'move_counts(public.partner_moves)', 'partner_earned(uuid)', 'move_open(public.partner_moves)', 'partner_today(uuid)', 'look_partner(text)', 'ask_partner(jsonb)', 'review_partner(uuid, boolean, text)', 'change_partner(uuid, text, text)', 'partner_page(uuid, uuid)', 'partner_rows(uuid)', 'ask_commission(uuid)', 'review_commission(uuid, boolean, text)', 'save_partner_rules(jsonb)', 'app_member()', 'my_partners()', 'partner_ready(uuid, text, text)', 'agent_fee(public.partners, numeric)', 'partner_transfer(uuid, uuid, uuid, numeric, text, text)', 'move_answer(public.partner_moves)', 'look_shop(text)', 'pay_shop(jsonb)', 'agent_take(jsonb)', 'agent_ask(jsonb)', 'answer_cash_out(uuid, boolean)', 'may_see_reports()', 'forecast_group(integer)', 'forecast_loans(uuid[])', 'keep_forecasts(uuid[])', 'forecast_page(uuid)', 'save_forecast_rules(jsonb)', 'report_sources()', 'report_builder()', 'run_custom(jsonb, uuid, date, date)', 'save_custom(jsonb)', 'drop_custom(uuid)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon, authenticated'; execute 'grant execute on function public.' || f || ' to service_role';
  end loop;
  foreach f in array array['look_overdraft(text)', 'ask_overdraft(jsonb)', 'review_overdraft(uuid, boolean, text)', 'stop_overdraft(uuid, text)', 'overdraft_list(uuid, uuid)', 'overdraft_moves(uuid)', 'overdraft_room(uuid)', 'save_overdraft_rules(jsonb)', 'look_partner(text)', 'ask_partner(jsonb)', 'review_partner(uuid, boolean, text)', 'change_partner(uuid, text, text)', 'partner_page(uuid, uuid)', 'partner_rows(uuid)', 'ask_commission(uuid)', 'review_commission(uuid, boolean, text)', 'save_partner_rules(jsonb)', 'my_partners()', 'look_shop(text)', 'pay_shop(jsonb)', 'agent_take(jsonb)', 'agent_ask(jsonb)', 'answer_cash_out(uuid, boolean)', 'forecast_page(uuid)', 'save_forecast_rules(jsonb)', 'report_builder()', 'run_custom(jsonb, uuid, date, date)', 'save_custom(jsonb)', 'drop_custom(uuid)'] loop
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;
notify pgrst, 'reload schema';
