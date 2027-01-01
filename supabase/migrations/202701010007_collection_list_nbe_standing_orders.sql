-- Three additions: the list of loan payments to collect, the National Bank figures, and standing orders.

/* ---------- 1. loans: who looks after it, and the sector ---------- */
alter table public.loans add column if not exists officer_id uuid references public.profiles(id) on delete set null;
alter table public.loans add column if not exists sector text;
create index if not exists idx_loans_officer on public.loans(officer_id);
alter table public.org_settings add column if not exists loan_sectors jsonb not null default '["Agriculture", "Manufacturing", "Trade and services", "Housing and construction", "Transport", "Hotel and tourism", "Import and export", "Personal and household", "Other"]'::jsonb;
alter table public.org_settings add column if not exists standing_rules jsonb not null default '{"on": true, "keep": 0, "tries": 3, "misses": 3}'::jsonb;

-- The sector that follows from the product. A business loan can be for anything, so there the officer chooses.
create or replace function public.usual_sector(p_product text) returns text language sql stable security definer set search_path = public as $$
  select s.x from (select case when p_product = 'Instant Credit' then 'Personal and household' else (select case i.data->>'category' when 'Personal' then 'Personal and household' when 'Housing' then 'Housing and construction' when 'Vehicle' then 'Transport' end
      from public.register_items i where i.kind = 'loan_product' and i.name = p_product order by i.status, i.code limit 1) end as x) s
  where s.x is not null and exists (select 1 from public.org_settings o where o.id and o.loan_sectors ? s.x);
$$;
create or replace function public.fill_loan_sector() returns trigger language plpgsql security definer set search_path = public as $$
begin new.sector := coalesce(new.sector, public.usual_sector(new.product_type)); return new; end $$;
drop trigger if exists trg_loan_sector on public.loans;
create trigger trg_loan_sector before insert on public.loans for each row execute function public.fill_loan_sector();
update public.loans set sector = public.usual_sector(product_type) where sector is null and public.usual_sector(product_type) is not null;

create or replace function public.may_collect(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = any(public.my_gm_branches()), false) or coalesce(p_branch = public.my_branch() and (public.has_permission('loans.process_branch') or public.has_permission('branch.approve') or public.has_permission('branch.reports') or public.has_permission('audit.read_only') or public.has_permission('finance.disburse_loan')), false);
$$;
create or replace function public.may_give_loans(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = any(public.my_gm_branches()), false) or coalesce(p_branch = public.my_branch() and public.has_permission('branch.approve'), false);
$$;
create or replace function public.may_set_sector(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.may_give_loans(p_branch) or coalesce(p_branch = public.my_branch() and public.has_permission('loans.process_branch'), false);
$$;

-- Every open loan with what is due now and what comes next. The screen sorts it into late, today, this week and this month.
create or replace function public.payments_to_collect(p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_in uuid[]; l public.loans%rowtype; x record; t date := public.business_today(); v_late jsonb; v_due numeric; v_from integer; v_next date; v_amount numeric; v_rows jsonb := '[]';
begin
  perform public.require_staff();
  select coalesce(array_agg(id), '{}') into v_in from public.branches where public.may_collect(id) and (p_branch is null or id = p_branch);
  if cardinality(v_in) = 0 then raise exception 'Your access does not include the loan payments of this branch' using errcode = '42501'; end if;
  for l in select * from public.loans where status = 'Active' and outstanding_balance > 0 and disbursed_on is not null and branch_id = any(v_in) loop
    v_late := public.loan_late(l); v_due := public.loan_due_today(l); v_next := null; v_amount := null;
    select min(k) into v_from from generate_series(public.loan_months_due(l) + 1, l.term_months) k where public.loan_missed(l, k) > 0;
    if v_from is not null then
      v_next := (l.disbursed_on + make_interval(months => v_from))::date;
      select round(least(p.payment, public.loan_missed(l, v_from) + greatest(public.loan_interest_due(l), case when l.interest_from is null then 0 else l.outstanding_balance * l.interest_rate / 1200 end), public.loan_all_owed(l) + l.outstanding_balance * l.interest_rate / 1200), 2) into v_amount from public.loan_plan(l, v_from) p;
    end if;
    select m.id, m.full_name, m.phone, m.member_number, b.name as branch, p.id as pid, p.full_name as officer into x from public.members m join public.branches b on b.id = l.branch_id left join public.profiles p on p.id = coalesce(l.officer_id, l.requested_by) and p.role <> 'customer' where m.id = l.member_id;
    v_rows := v_rows || jsonb_build_object('id', l.id, 'number', public.loan_no(l), 'product', l.product_type, 'member_id', x.id, 'member', x.full_name, 'member_no', x.member_number, 'phone', x.phone, 'branch', x.branch, 'branch_id', l.branch_id, 'officer_id', x.pid, 'officer', x.officer,
      'late', (v_late->>'days')::integer, 'due', v_due, 'next', v_next, 'amount', v_amount, 'owed', l.outstanding_balance, 'auto', public.autopay_on(l.id), 'give', public.may_give_loans(l.branch_id));
  end loop;
  return jsonb_build_object('today', t, 'me', auth.uid(), 'rows', v_rows,
    'staff', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'branch_id', p.branch_id) order by p.full_name), '[]') from public.profiles p where p.role not in ('customer', 'super_admin') and p.account_status = 'active' and p.branch_id = any(v_in) and public.may_give_loans(p.branch_id)));
end $$;

create or replace function public.set_loan_officer(p_loans uuid[], p_officer uuid) returns integer language plpgsql security definer set search_path = public as $$
declare l record; o record; n integer := 0;
begin
  perform public.require_staff();
  if coalesce(cardinality(p_loans), 0) not between 1 and 500 then raise exception 'Choose 1 to 500 loans' using errcode = '22023'; end if;
  select id, full_name, branch_id into o from public.profiles where id = p_officer and role not in ('customer', 'super_admin') and account_status = 'active';
  if o.id is null then raise exception 'Choose an active person of the staff' using errcode = '22023'; end if;
  for l in select id, branch_id, status from public.loans where id = any(p_loans) order by id for update loop
    if not public.may_give_loans(l.branch_id) then raise exception 'The branch manager or the General Manager gives loans to an officer' using errcode = '42501'; end if;
    if l.branch_id <> o.branch_id then raise exception '% works in another branch', o.full_name using errcode = '22023'; end if;
    if l.status <> 'Active' then raise exception 'Only open loans can be given to an officer' using errcode = '22023'; end if;
    update public.loans set officer_id = o.id where id = l.id; n := n + 1;
  end loop;
  if n = 0 then raise exception 'These loans were not found' using errcode = '22023'; end if;
  perform public.notify_users(array[o.id], 'result', 'Loans to look after', n || case when n = 1 then ' loan was' else ' loans were' end || ' given to you. Open Loan, Collection List.', null);
  return n;
end $$;

create or replace function public.set_loan_sector(p_loan uuid, p_sector text) returns void language plpgsql security definer set search_path = public as $$
declare b uuid;
begin
  perform public.require_staff();
  select branch_id into b from public.loans where id = p_loan;
  if b is null or not public.may_set_sector(b) then raise exception 'Your access does not include this loan' using errcode = '42501'; end if;
  if not exists (select 1 from public.org_settings where id and loan_sectors ? coalesce(p_sector, '')) then raise exception 'Choose the sector from the list' using errcode = '22023'; end if;
  update public.loans set sector = p_sector where id = p_loan;
end $$;
-- Loans without a sector first.
create or replace function public.loan_sector_list(p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_staff();
  return (select jsonb_build_object('missing', count(*) filter (where q.sector is null), 'rows', coalesce(jsonb_agg(to_jsonb(q) order by q.sector is not null, q.member) filter (where q.n <= 300), '[]')) from (
    select l.id, public.loan_no(l) as number, m.full_name as member, l.product_type as product, l.purpose, l.sector, l.principal as amount, row_number() over (order by l.sector is not null, l.created_at desc) as n
    from public.loans l join public.members m on m.id = l.member_id where l.status in ('Pending', 'Approved', 'Active') and (p_branch is null or l.branch_id = p_branch) and public.may_set_sector(l.branch_id)) q);
end $$;
create or replace function public.save_loan_sectors(p_list text[]) returns void language plpgsql security definer set search_path = public as $$
declare v text[];
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change the sectors' using errcode = '42501'; end if;
  select array_agg(y.x order by y.n) into v from (select btrim(x) as x, min(n) as n from unnest(p_list) with ordinality q(x, n) where btrim(x) <> '' group by 1) y;
  if coalesce(cardinality(v), 0) not between 2 and 25 then raise exception 'Write 2 to 25 sectors, one on each line' using errcode = '22023'; end if;
  if exists (select 1 from unnest(v) x where length(x) not between 2 and 60) then raise exception 'A sector has 2 to 60 letters' using errcode = '22023'; end if;
  update public.org_settings set loan_sectors = to_jsonb(v), updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- 2. figures for the National Bank ---------- */
create or replace function public.nbe_report(p_id text, p_branch uuid default null, p_from date default null, p_to date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); v_to date := coalesce(p_to, public.business_today()); v_from date := coalesce(p_from, date_trunc('month', coalesce(p_to, public.business_today()))::date); c jsonb; r jsonb; tot jsonb; v_in uuid[]; v_all numeric;
begin
  if not (public.is_super_admin() or public.has_permission('branch.reports') or public.has_permission('audit.read_only')) then raise exception 'Your access does not include reports' using errcode = '42501'; end if;
  if v_from > v_to then raise exception 'The first date must be before the last date' using errcode = '22023'; end if;
  if v_to > public.business_today() then raise exception 'The last date cannot be in the future' using errcode = '22023'; end if;
  select coalesce(array_agg(id), '{}') into v_in from public.branches where b is null or id = b;
  if p_id = 'nbe_people' then
    if not public.balances_visible() then raise exception 'Balances are hidden for your access' using errcode = '42501'; end if;
    c := '[["Members","text"],["Members now","num"],["Savings now (ETB)","money"],["Borrowers","num"],["Still owed (ETB)","money"],["Borrowers late","num"],["To set aside (ETB)","money"]]';
    with m as (select id, left_at, branch_id, case when kind <> 'individual' then 'Institutions' when gender = 'Female' then 'Women' when gender = 'Male' then 'Men' else 'Not recorded' end as k from public.members),
    a as (select m.k, sum(x.balance) as s from public.accounts x join m on m.id = x.member_id where x.branch_id = any(v_in) and x.status <> 'Closed' group by 1),
    o as (select m.k, count(distinct l.member_id) as n, sum(x.owed) as owed, count(distinct l.member_id) filter (where x.days > 0) as late, sum(round(x.owed * coalesce(g.percent, 0) / 100, 2)) as need from public.loans_on(v_to, v_in) x join public.loans l on l.id = x.loan_id join m on m.id = l.member_id left join lateral public.late_group(x.days) g on true group by 1),
    q as (select k.k, k.pos, (select count(*) from m where m.k = k.k and m.left_at is null and m.branch_id = any(v_in)) as n, coalesce(a.s, 0) as s, coalesce(o.n, 0) as bo, coalesce(o.owed, 0) as owed, coalesce(o.late, 0) as late, coalesce(o.need, 0) as need
      from (values ('Women', 1), ('Men', 2), ('Institutions', 3), ('Not recorded', 4)) k(k, pos) left join a on a.k = k.k left join o on o.k = k.k)
    select jsonb_agg(jsonb_build_array(k, n, s, bo, owed, late, need) order by pos) filter (where pos < 4 or n + bo > 0 or s > 0), jsonb_build_array('Total', sum(n), sum(s), sum(bo), sum(owed), sum(late), sum(need)) into r, tot from q;
  elsif p_id in ('nbe_sector', 'nbe_product', 'nbe_gender', 'nbe_disability') then
    c := jsonb_build_array(jsonb_build_array(case p_id when 'nbe_sector' then 'Sector' when 'nbe_product' then 'Product' when 'nbe_gender' then 'Borrower' else 'Disability' end, 'text')) || '[["Loans paid out","num"],["Paid out (ETB)","money"],["Open loans","num"],["Still owed (ETB)","money"],["Late loans","num"],["Owed on late loans (ETB)","money"],["To set aside (ETB)","money"]]';
    with l as (select l.id, case p_id when 'nbe_sector' then coalesce(l.sector, 'Not recorded') when 'nbe_product' then l.product_type
        when 'nbe_gender' then case when m.kind <> 'individual' then 'Institutions' when m.gender = 'Female' then 'Women' when m.gender = 'Male' then 'Men' else 'Not recorded' end
        else case when m.kind <> 'individual' then 'Institutions' else case coalesce(m.application->>'disability', '') when '' then 'Not recorded' when 'None' then 'No disability' when 'Other' then 'Other disability' else 'Difficulty: ' || lower(m.application->>'disability') end end end as k
      from public.loans l join public.members m on m.id = l.member_id where l.branch_id = any(v_in)),
    p as (select x.loan_id, sum(x.amount) as amount from (select p.loan_id, p.amount from public.loan_payouts p where p.paid_on between v_from and v_to
        union all select z.id, coalesce(z.paid_out, z.principal) from public.loans z where z.disbursed_on between v_from and v_to and not exists (select 1 from public.loan_payouts y where y.loan_id = z.id)) x group by 1),
    o as (select x.loan_id, x.owed, x.days, round(x.owed * coalesce(g.percent, 0) / 100, 2) as need from public.loans_on(v_to, v_in) x left join lateral public.late_group(x.days) g on true),
    q as (select l.k, count(p.loan_id) as pn, coalesce(sum(p.amount), 0) as pa, count(o.loan_id) as n, coalesce(sum(o.owed), 0) as owed, count(o.loan_id) filter (where o.days > 0) as late, coalesce(sum(o.owed) filter (where o.days > 0), 0) as lo, coalesce(sum(o.need), 0) as need
      from l left join p on p.loan_id = l.id left join o on o.loan_id = l.id where p.loan_id is not null or o.loan_id is not null group by 1)
    select jsonb_agg(jsonb_build_array(k, pn, pa, n, owed, late, lo, need) order by k = 'Not recorded', owed desc, k), jsonb_build_array('Total', sum(pn), sum(pa), sum(n), sum(owed), sum(late), sum(lo), sum(need)) into r, tot from q;
  elsif p_id = 'nbe_late' then
    c := '[["Group","text"],["From days late","num"],["Loans","num"],["Still owed (ETB)","money"],["Percent to set aside","num"],["To set aside (ETB)","money"]]';
    with o as (select g.pos, x.owed, round(x.owed * g.percent / 100, 2) as need from public.loans_on(v_to, v_in) x cross join lateral public.late_group(x.days) g),
    q as (select k.i, k.v->>0 as name, (k.v->>1)::integer as d, (k.v->>2)::numeric as pc, count(o.pos) as n, coalesce(sum(o.owed), 0) as owed, coalesce(sum(o.need), 0) as need
      from public.org_settings s cross join lateral jsonb_array_elements(s.loan_provision->'classes') with ordinality k(v, i) left join o on o.pos = k.i where s.id group by 1, 2, 3, 4)
    select jsonb_agg(jsonb_build_array(name, d, n, owed, pc, need) order by i), jsonb_build_array('Total', '', sum(n), sum(owed), '', sum(need)) into r, tot from q;
  elsif p_id = 'nbe_largest' then
    c := '[["Member","text"],["Member number","text"],["Branch","text"],["Open loans","num"],["Still owed (ETB)","money"],["Percent of all loans","num"],["Most days late","num"]]';
    with o as materialized (select * from public.loans_on(v_to, v_in)),
    q as (select m.full_name, m.member_number, br.name, count(*) as n, sum(o.owed) as owed, max(o.days) as days from o join public.loans l on l.id = o.loan_id join public.members m on m.id = l.member_id join public.branches br on br.id = m.branch_id group by m.id, br.name order by 5 desc, 2 limit 10)
    select (select jsonb_agg(jsonb_build_array(q.full_name, q.member_number, q.name, q.n, q.owed, round(q.owed * 100 / nullif(w.s, 0), 2), q.days) order by q.owed desc, q.member_number) from q), (select jsonb_build_array('Total', '', '', sum(q.n), sum(q.owed), round(sum(q.owed) * 100 / nullif(w.s, 0), 2), '') from q) into r, tot from (select sum(owed) as s from o) w;
  else raise exception 'Unknown report' using errcode = '22023'; end if;
  return jsonb_build_object('columns', c, 'rows', coalesce(r, '[]'), 'total', case when r is null then null else tot end, 'from', v_from, 'to', v_to, 'cut', false);
end $$;

/* ---------- 3. standing orders ---------- */
create table if not exists public.standing_orders (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'SO-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  from_id uuid not null references public.accounts(id) on delete restrict,
  to_id uuid not null references public.accounts(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete cascade,
  branch_id uuid not null references public.branches(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  every text not null check (every in ('week', 'month')),
  on_day integer not null check (on_day between 1 and 31),
  first_on date not null,
  last_on date,
  next_on date,
  paper text not null,
  note text check (length(note) <= 80),
  status text not null default 'Pending' check (status in ('Pending', 'Active', 'Paused', 'Refused', 'Ended')),
  misses integer not null default 0,
  tried_on date,
  last_result text,
  asked_by uuid references public.profiles(id) on delete set null,
  asked_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  status_note text,
  check (from_id <> to_id), check (every = 'month' or on_day <= 7), check (last_on is null or last_on >= first_on)
);
create index if not exists idx_standing_orders_due on public.standing_orders(next_on) where status = 'Active';
create index if not exists idx_standing_orders_member on public.standing_orders(member_id);
create index if not exists idx_standing_orders_from on public.standing_orders(from_id);
create index if not exists idx_standing_orders_to on public.standing_orders(to_id);
-- One line for every payment day. The key makes sure that a day is never paid twice.
create table if not exists public.standing_payments (
  order_id uuid not null references public.standing_orders(id) on delete cascade,
  due_on date not null,
  result text not null check (result in ('Paid', 'Missed')),
  amount numeric(14,2) not null,
  tx_id uuid references public.transactions(id) on delete restrict,
  note text,
  at timestamptz not null default now(),
  primary key (order_id, due_on)
);
do $$ declare t text; begin
  foreach t in array array['standing_orders', 'standing_payments'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
  end loop;
end $$;
drop trigger if exists trg_audit on public.standing_orders;
create trigger trg_audit after insert or update on public.standing_orders for each row execute function public.write_audit_log('Standing order');

-- The first payment day on or after a day. A shorter month uses its last day.
create or replace function public.standing_next(p_every text, p_day integer, p_from date) returns date language sql immutable set search_path = public as $$
  select case when p_every = 'week' then p_from + (p_day - extract(isodow from p_from)::integer + 7) % 7
    else (select min(d) from (select least((m + make_interval(days => p_day - 1))::date, (m + interval '1 month')::date - 1) as d from (select (date_trunc('month', p_from) + make_interval(months => i))::date as m from generate_series(0, 1) i) a) b where d >= p_from) end;
$$;
create or replace function public.standing_when(o public.standing_orders) returns text language sql immutable set search_path = public as $$
  select case when o.every = 'week' then 'every ' || (array['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'])[o.on_day] else 'every month on day ' || o.on_day end;
$$;
create or replace function public.may_ask_standing(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = public.my_branch() and (public.has_permission('finance.transfer') or public.has_permission('branch.approve')), false);
$$;

-- Who owns the two accounts, before anything is saved. The same checks as for a transfer file, but the money may come later.
create or replace function public.standing_check(p_from text, p_to text, p_amount text, p_branch uuid) returns table(from_id uuid, to_id uuid, from_name text, to_name text, problem text) language sql stable security definer set search_path = public as $$
  select r.from_id, r.to_id, r.from_name, r.to_name, case when r.problem like 'The paying account does not have enough money%' then null else r.problem end
  from public.transfer_rows(jsonb_build_array(jsonb_build_object('line', '1', 'from', p_from, 'to', p_to, 'amount', p_amount)), p_branch) r;
$$;
create or replace function public.look_standing(p_from text, p_to text, p_amount text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare x record;
begin
  perform public.require_staff();
  if not public.may_ask_standing(public.my_branch()) then raise exception 'Your access does not include standing orders' using errcode = '42501'; end if;
  select * into x from public.standing_check(p_from, p_to, p_amount, case when public.is_super_admin() then null else public.my_branch() end);
  return jsonb_build_object('from', x.from_name, 'to', x.to_name, 'problem', x.problem);
end $$;

create or replace function public.ask_standing(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare x record; a public.accounts%rowtype; o public.standing_orders%rowtype; t date := public.business_today(); v_note text := nullif(btrim(coalesce(p->>'note', '')), '');
begin
  perform public.require_staff();
  if not public.may_ask_standing(public.my_branch()) then raise exception 'Your access does not include standing orders' using errcode = '42501'; end if;
  if not (select (standing_rules->>'on')::boolean from public.org_settings where id) then raise exception 'Standing orders are switched off in Admin, Transactions' using errcode = '22023'; end if;
  select * into x from public.standing_check(p->>'from', p->>'to', p->>'amount', case when public.is_super_admin() then null else public.my_branch() end);
  if x.problem is not null then raise exception '%', x.problem using errcode = '22023'; end if;
  select * into a from public.accounts where id = x.from_id;
  if a.category = 'Time Deposit' or exists (select 1 from public.accounts where id = x.to_id and category = 'Time Deposit') then raise exception 'A time deposit cannot be used for a standing order' using errcode = '22023'; end if;
  if coalesce(p->>'every', '') not in ('week', 'month') then raise exception 'Choose how often the money is sent' using errcode = '22023'; end if;
  if coalesce(p->>'day', '') !~ '^[0-9]{1,2}$' or (p->>'day')::integer not between 1 and (case p->>'every' when 'week' then 7 else 31 end) then raise exception 'Choose the payment day' using errcode = '22023'; end if;
  begin o.first_on := (p->>'first')::date; o.last_on := nullif(p->>'last', '')::date; exception when others then raise exception 'Check the first and the last day' using errcode = '22023'; end;
  if o.first_on is null or o.first_on < t then raise exception 'The first day must be today or later' using errcode = '22023'; end if;
  if o.first_on > t + 366 then raise exception 'The first day can be up to one year from now' using errcode = '22023'; end if;
  if o.last_on < public.standing_next(p->>'every', (p->>'day')::integer, o.first_on) then raise exception 'There is no payment day before the last day' using errcode = '22023'; end if;
  if length(btrim(coalesce(p->>'paper', ''))) not between 2 and 60 then raise exception 'Enter the number of the paper the member signed' using errcode = '22023'; end if;
  if length(v_note) > 80 then raise exception 'The note can have up to 80 letters' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('standing:' || a.id, 0));
  if exists (select 1 from public.standing_orders where from_id = x.from_id and to_id = x.to_id and amount = (p->>'amount')::numeric and every = p->>'every' and on_day = (p->>'day')::integer and status in ('Pending', 'Active', 'Paused')) then raise exception 'The same standing order is already there' using errcode = '22023'; end if;
  if (select count(*) from public.standing_orders where member_id = a.member_id and status in ('Pending', 'Active', 'Paused')) >= 20 then raise exception 'A member can have up to 20 standing orders' using errcode = '22023'; end if;
  insert into public.standing_orders(from_id, to_id, member_id, branch_id, amount, every, on_day, first_on, last_on, paper, note, asked_by)
  values (x.from_id, x.to_id, a.member_id, a.branch_id, (p->>'amount')::numeric, p->>'every', (p->>'day')::integer, o.first_on, o.last_on, btrim(p->>'paper'), v_note, auth.uid()) returning * into o;
  perform public.notify_users(public.staff_who_can('branch.approve', a.branch_id) || public.general_manager_of(a.branch_id), 'waiting_tx', 'Standing order to approve', x.from_name || ', ' || public.cost_money(o.amount) || ' ' || public.standing_when(o) || ' (' || o.number || '). Open Transactions, Standing Orders.', o.id);
  return jsonb_build_object('id', o.id, 'number', o.number);
end $$;

create or replace function public.review_standing(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare o public.standing_orders%rowtype; x record; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_user uuid; v_next date;
begin
  perform public.require_staff();
  select * into o from public.standing_orders where id = p_id for update;
  if o.id is null or o.status <> 'Pending' then raise exception 'This is not waiting for a decision' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse' using errcode = '22023'; end if;
  if not public.may_approve_wakeup(o.branch_id) and (p_yes or o.asked_by is distinct from auth.uid()) then raise exception 'The branch manager or the General Manager decides' using errcode = '42501'; end if;
  if not p_yes then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  else
    if o.asked_by = public.second_person() then raise exception 'You asked for this, so another person must approve it' using errcode = '42501'; end if;
    perform public.assert_within_approval_limit('tx', o.amount);
    select c.* into x from public.accounts f, public.accounts t, public.standing_check(f.account_number, t.account_number, o.amount::text, null) c where f.id = o.from_id and t.id = o.to_id;
    if x.problem is not null then raise exception '%', x.problem using errcode = '22023'; end if;
    v_next := public.standing_next(o.every, o.on_day, greatest(o.first_on, public.business_today()));
    if v_next > o.last_on then raise exception 'The last day is already over' using errcode = '22023'; end if;
  end if;
  update public.standing_orders set status = case when p_yes then 'Active' else 'Refused' end, next_on = v_next, reviewed_by = auth.uid(), reviewed_at = now(), status_note = v_note where id = o.id;
  perform public.notify_users(array[o.asked_by], 'result', case when p_yes then 'Standing order approved' else 'Standing order refused' end, o.number || coalesce(': ' || v_note, '.'), o.id);
  if p_yes then
    select user_id into v_user from public.members where id = o.member_id;
    perform public.tell_member(v_user, 'account', 'Your standing order is ready', public.cost_money(o.amount) || ' goes to ' || x.to_name || ' ' || public.standing_when(o) || '. The first time is ' || to_char(v_next, 'FMDD Mon YYYY') || '. If you did not sign this, please call your branch at once.', o.id);
  end if;
  return jsonb_build_object('status', case when p_yes then 'Active' else 'Refused' end, 'next', v_next);
end $$;

create or replace function public.change_standing(p_id uuid, p_to text, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare o public.standing_orders%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_next date; v_user uuid;
begin
  perform public.require_staff();
  select * into o from public.standing_orders where id = p_id for update;
  if o.id is null or not (public.may_ask_standing(o.branch_id) or public.may_approve_wakeup(o.branch_id)) then raise exception 'Your access does not include this standing order' using errcode = '42501'; end if;
  if public.own_loan(o.member_id) then raise exception 'This is your own account, so another person must do it' using errcode = '42501'; end if;
  if not coalesce((p_to = 'Paused' and o.status = 'Active') or (p_to = 'Active' and o.status = 'Paused') or (p_to = 'Ended' and o.status in ('Active', 'Paused')), false) then raise exception 'This cannot be done now' using errcode = '22023'; end if;
  if p_to <> 'Active' and length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  if p_to = 'Active' then
    -- Payment days that passed while it was paused are not paid later.
    v_next := public.standing_next(o.every, o.on_day, greatest(o.first_on, public.business_today()));
    if exists (select 1 from public.standing_payments where order_id = o.id and due_on = v_next) then v_next := public.standing_next(o.every, o.on_day, v_next + 1); end if;
    if v_next > o.last_on then raise exception 'The last day is already over' using errcode = '22023'; end if;
  end if;
  update public.standing_orders set status = p_to, next_on = v_next, misses = 0, tried_on = null, status_note = v_note where id = o.id;
  select user_id into v_user from public.members where id = o.member_id;
  perform public.tell_member(v_user, 'account', case p_to when 'Paused' then 'Your standing order is paused' when 'Active' then 'Your standing order runs again' else 'Your standing order has ended' end,
    public.cost_money(o.amount) || ' ' || public.standing_when(o) || case when p_to = 'Active' then ' is sent again. The next time is ' || to_char(v_next, 'FMDD Mon YYYY') || '.' else ' is not sent any more.' end, o.id);
end $$;

-- A closed account ends its standing orders.
create or replace function public.end_standing_of_account() returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.standing_orders set status = 'Ended', next_on = null, status_note = 'Account ' || new.account_number || ' was closed' where (from_id = new.id or to_id = new.id) and status in ('Pending', 'Active', 'Paused');
  return null;
end $$;
drop trigger if exists trg_standing_end on public.accounts;
create trigger trg_standing_end after update of status on public.accounts for each row when (new.status = 'Closed' and old.status is distinct from 'Closed') execute function public.end_standing_of_account();

create or replace function public.standing_list(p_branch uuid default null, p_member uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_in uuid[]; v_me uuid := public.second_person(); m public.members%rowtype;
begin
  perform public.require_staff();
  if p_member is not null then
    select * into m from public.members where id = p_member;
    if not public.may_see_member(m) then raise exception 'Your access does not include this member' using errcode = '42501'; end if;
    v_in := array[m.branch_id];
  else
    select coalesce(array_agg(id), '{}') into v_in from public.branches b where (p_branch is null or b.id = p_branch) and (public.may_ask_standing(b.id) or public.may_approve_wakeup(b.id) or coalesce(b.id = public.my_branch() and (public.has_permission('members.view_branch') or public.has_permission('audit.read_only')), false));
    if cardinality(v_in) = 0 then raise exception 'Your access does not include standing orders' using errcode = '42501'; end if;
  end if;
  return jsonb_build_object('today', public.business_today(), 'rules', (select standing_rules from public.org_settings where id), 'ask', case when p_member is null then public.may_ask_standing(public.my_branch()) else public.may_ask_standing(m.branch_id) and not public.own_loan(m.id) and m.left_at is null end,
    'job', exists (select 1 from public.batch_jobs where kind = 'standing_orders' and status = 'Active'),
    'rows', (select coalesce(jsonb_agg(to_jsonb(q) - 'pos' order by q.pos, q.next nulls last, q.at desc), '[]') from (
      select o.id, o.number, o.status, case o.status when 'Pending' then 1 when 'Paused' then 2 when 'Active' then 3 else 4 end as pos, o.member_id, f.full_name as member, a.account_number as from_no, a.category as from_kind, c.account_number as to_no,
        case when c.branch_id = a.branch_id or public.is_super_admin() then t.full_name else split_part(t.full_name, ' ', 1) || ', ' || tb.name end as to_name, c.member_id = o.member_id as own, b.name as branch, o.amount, o.every, o.on_day as day, o.first_on as first, o.last_on as last, o.next_on as next, o.paper, o.note, o.status_note, o.last_result as result, o.tried_on as tried,
        (select count(*) from public.standing_payments y where y.order_id = o.id and y.result = 'Paid') as paid, p.full_name as by, o.asked_at as at, r.full_name as reviewer,
        o.status = 'Pending' and public.may_approve_wakeup(o.branch_id) and o.asked_by is distinct from v_me and not public.own_loan(o.member_id) as can, o.status = 'Pending' and coalesce(o.asked_by = auth.uid(), false) as mine,
        o.status in ('Active', 'Paused') and (public.may_ask_standing(o.branch_id) or public.may_approve_wakeup(o.branch_id)) and not public.own_loan(o.member_id) as can_change
      from public.standing_orders o join public.accounts a on a.id = o.from_id join public.accounts c on c.id = o.to_id join public.members f on f.id = o.member_id join public.members t on t.id = c.member_id join public.branches b on b.id = o.branch_id join public.branches tb on tb.id = c.branch_id
        left join public.profiles p on p.id = o.asked_by left join public.profiles r on r.id = o.reviewed_by
      where case when p_member is null then o.branch_id = any(v_in) else o.member_id = p_member end order by 4, o.asked_at desc limit 500) q));
end $$;
create or replace function public.standing_history(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.standing_orders%rowtype; m public.members%rowtype;
begin
  perform public.require_staff();
  select * into o from public.standing_orders where id = p_id; select * into m from public.members where id = o.member_id;
  if o.id is null or not (public.may_see_member(m) or public.may_ask_standing(o.branch_id) or public.may_approve_wakeup(o.branch_id)) then raise exception 'Your access does not include this standing order' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('due', y.due_on, 'result', y.result, 'amount', y.amount, 'ref', t.tx_ref, 'note', y.note, 'at', y.at) order by y.due_on desc), '[]') from (select * from public.standing_payments where order_id = o.id order by due_on desc limit 60) y left join public.transactions t on t.id = y.tx_id);
end $$;

create or replace function public.save_standing_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'on', '') not in ('true', 'false') then raise exception 'Choose one of the answers' using errcode = '22023'; end if;
  if coalesce(p->>'keep', '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then raise exception 'Enter the amount that stays in the account, 0 or more' using errcode = '22023'; end if;
  if coalesce(p->>'tries', '') !~ '^[1-6]$' then raise exception 'The system can try on 1 to 6 days' using errcode = '22023'; end if;
  if coalesce(p->>'misses', '') !~ '^[0-9]{1,2}$' or (p->>'misses')::integer not between 1 and 12 then raise exception 'The order is paused after 1 to 12 missed payments' using errcode = '22023'; end if;
  update public.org_settings set standing_rules = jsonb_build_object('on', (p->>'on')::boolean, 'keep', (p->>'keep')::numeric, 'tries', (p->>'tries')::integer, 'misses', (p->>'misses')::integer), updated_by = auth.uid(), updated_at = now() where id;
end $$;

create or replace function public.standing_run(p_branch uuid) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r jsonb := (select standing_rules from public.org_settings where id); w public.tx_rules%rowtype; x record; o public.standing_orders%rowtype; a public.accounts%rowtype; c public.accounts%rowtype; f public.members%rowtype; g public.members%rowtype; t date := public.business_today();
  n integer := 0; v_sum numeric := 0; v_short integer := 0; v_bad integer := 0; v_why text; v_next date; v_tx uuid; v_hash text; v_text text; v_miss boolean; v_pause boolean;
  v_claims text := current_setting('request.jwt.claims', true); v_sub text := current_setting('request.jwt.claim.sub', true);
begin
  if not (r->>'on')::boolean then return jsonb_build_object('n', 0, 'text', 'Standing orders are switched off in Admin, Transactions'); end if;
  select * into w from public.tx_rules where code = 'transfer';
  if not w.enabled then return jsonb_build_object('n', 0, 'text', 'Transfers are switched off in Admin, Transactions'); end if;
  -- The system sends this money, not the person who started the job or is signed in at that moment.
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  for x in select id from public.standing_orders where status = 'Active' and next_on <= t and (p_branch is null or branch_id = p_branch) order by next_on, asked_at loop
    begin
      select * into o from public.standing_orders where id = x.id for update; continue when o.status <> 'Active' or o.next_on > t;
      -- After a death the money is settled with the heirs.
      continue when exists (select 1 from public.member_exits e where e.member_id = o.member_id and e.kind = 'died' and e.status in ('Waiting', 'Approved', 'Paying', 'Done'));
      -- Both accounts are locked in one order, so two transfers never wait for each other.
      perform 1 from public.accounts where id in (o.from_id, o.to_id) order by id for update;
      select * into a from public.accounts where id = o.from_id; select * into c from public.accounts where id = o.to_id;
      select * into f from public.members where id = a.member_id; select * into g from public.members where id = c.member_id;
      if f.left_at is not null or g.left_at is not null or 'Closed' in (a.status, c.status) then
        update public.standing_orders set status = 'Ended', next_on = null, status_note = 'An account was closed or a member left' where id = o.id; continue;
      end if;
      v_why := case when a.status not in ('Verified', 'Credit Suspension') then 'The paying account is ' || lower(a.status) when c.status not in ('Verified', 'Debit Suspension') then 'The receiving account is ' || lower(c.status)
        when o.amount > w.max_amount then 'The largest transfer is ' || public.cost_money(w.max_amount) when o.amount < w.min_amount then 'The smallest transfer is ' || public.cost_money(w.min_amount)
        when least(a.balance - greatest(a.reserved_fund, (r->>'keep')::numeric), public.collectable('00000000-0000-0000-0000-000000000000', a)) < o.amount then 'There was not enough money' end;
      if v_why is null then
        begin
          v_hash := encode(digest(o.from_id::text || '|' || o.to_id::text || '|' || o.amount::text, 'sha256'), 'hex');
          update public.accounts set balance = a.balance - o.amount, updated_at = now() where id = a.id;
          update public.accounts set balance = c.balance + o.amount, updated_at = now() where id = c.id;
          insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, checker_id, status, narration)
          values ('SO:' || o.id || ':' || o.next_on || ':dr', v_hash, a.id, a.member_id, a.branch_id, 'TRF-DR-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'transfer', o.amount, a.balance, a.balance - o.amount, 'Internal', o.asked_by, o.reviewed_by, 'Completed', coalesce(o.note, 'Standing order') || ' (' || o.number || ')') returning id into v_tx;
          insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, checker_id, status, narration)
          values ('SO:' || o.id || ':' || o.next_on || ':cr', v_hash, c.id, c.member_id, c.branch_id, 'TRF-CR-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'transfer', o.amount, c.balance, c.balance + o.amount, 'Internal', o.asked_by, o.reviewed_by, 'Completed', coalesce(o.note, 'Standing order') || ' (' || o.number || ')');
          insert into public.standing_payments(order_id, due_on, result, amount, tx_id) values (o.id, o.next_on, 'Paid', o.amount, v_tx);
        exception when others then v_why := sqlerrm; end;
      end if;
      v_miss := v_why is not null and t - o.next_on + 1 >= (r->>'tries')::integer;
      if v_why is not null and not v_miss then
        v_short := v_short + 1;
        if o.tried_on is null or o.tried_on < o.next_on then
          perform public.tell_member(f.user_id, 'account', 'Your standing order could not be sent', public.cost_money(o.amount) || ' for ' || split_part(g.full_name, ' ', 1) || ' was not sent from account ' || a.account_number || '. ' || v_why || '. We try again tomorrow.', o.id);
        end if;
        update public.standing_orders set tried_on = t, last_result = v_why || '. It is tried again the next day' where id = o.id;
        continue;
      end if;
      -- One payment day is done, paid or missed. Days that passed while the system stood still are not paid all at once.
      v_next := public.standing_next(o.every, o.on_day, greatest(o.next_on, t) + 1); if v_next > o.last_on then v_next := null; end if;
      if v_miss then
        v_short := v_short + 1; v_pause := v_next is not null and o.misses + 1 >= (r->>'misses')::integer;
        insert into public.standing_payments(order_id, due_on, result, amount, note) values (o.id, o.next_on, 'Missed', o.amount, left(v_why, 300));
        v_text := case when v_pause then 'It is paused now because ' || o.misses + 1 || ' payments in a row were missed. Please call your branch.' when v_next is null then 'It was the last time.' else 'The next time is ' || to_char(v_next, 'FMDD Mon YYYY') || '.' end;
        update public.standing_orders set misses = misses + 1, tried_on = t, last_result = 'Missed on ' || to_char(o.next_on, 'FMDD Mon YYYY') || '. ' || v_why, next_on = case when v_pause then null else v_next end,
          status = case when v_pause then 'Paused' when v_next is null then 'Ended' else 'Active' end, status_note = case when v_pause then o.misses + 1 || ' payments in a row were missed' when v_next is null then 'The last day is over' else status_note end where id = o.id;
        perform public.tell_member(f.user_id, 'account', 'A payment of your standing order was missed', public.cost_money(o.amount) || ' for ' || split_part(g.full_name, ' ', 1) || ' was not sent. ' || v_why || '. ' || v_text, o.id);
        if v_pause then perform public.notify_users(array[o.asked_by] || public.staff_who_can('branch.approve', o.branch_id), 'result', 'Standing order paused', o.number || ' of ' || f.full_name || ': ' || o.misses + 1 || ' payments in a row were missed. ' || v_why || '.', o.id); end if;
      else
        n := n + 1; v_sum := v_sum + o.amount;
        update public.standing_orders set misses = 0, tried_on = t, last_result = 'Paid on ' || to_char(t, 'FMDD Mon YYYY'), next_on = v_next, status = case when v_next is null then 'Ended' else 'Active' end, status_note = case when v_next is null then 'All payments are done' else status_note end where id = o.id;
        perform public.tell_member(f.user_id, 'account', 'Standing order sent', public.cost_money(o.amount) || ' went from account ' || a.account_number || ' to ' || case when g.id = f.id then 'your account ' || c.account_number else split_part(g.full_name, ' ', 1) end || '. ' || case when v_next is null then 'It was the last time.' else 'The next time is ' || to_char(v_next, 'FMDD Mon YYYY') || '.' end, o.id);
        if g.id <> f.id then perform public.tell_member(g.user_id, 'account', 'Money arrived', public.cost_money(o.amount) || ' from ' || split_part(f.full_name, ' ', 1) || ' is in account ' || c.account_number || '.', o.id); end if;
      end if;
    exception when others then v_bad := v_bad + 1; raise warning 'Standing order %: %', x.id, sqlerrm; end;
  end loop;
  perform set_config('request.jwt.claims', coalesce(v_claims, ''), true); perform set_config('request.jwt.claim.sub', coalesce(v_sub, ''), true);
  return jsonb_build_object('n', n, 'text', case when n = 0 then 'No standing order sent' else n || case when n = 1 then ' standing order' else ' standing orders' end || ' sent, ' || public.cost_money(v_sum) end
    || case when v_short > 0 then '. ' || v_short || ' could not be sent' else '' end || case when v_bad > 0 then '. ' || v_bad || ' had an error' else '' end);
end $$;

/* ---------- the daily job and the waiting work ---------- */
alter table public.batch_jobs drop constraint if exists batch_jobs_kind_check;
alter table public.batch_jobs add constraint batch_jobs_kind_check check (kind in ('loan_due', 'loan_late', 'saving_behind', 'member_message', 'staff_late', 'staff_work', 'savings_interest', 'backup_reminder', 'tidy', 'birthday', 'staff_message', 'day_summary', 'quiet_accounts', 'auto_repay', 'standing_orders'));
create or replace function public.batch_read(p jsonb) returns public.batch_jobs language plpgsql stable security definer set search_path = public as $$
declare j public.batch_jobs%rowtype; v_days integer; v_every integer; v_low integer := 1; v_high integer; v_title text := btrim(coalesce(p->>'title', '')); v_body text := btrim(coalesce(p->>'text', '')); v_word text; w jsonb;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin sets up batch jobs' using errcode = '42501'; end if;
  j.name := btrim(coalesce(p->>'name', '')); j.kind := p->>'kind'; j.pattern := p->>'pattern'; j.params := '{}';
  if length(j.name) not between 3 and 80 then raise exception 'Give the job a name of 3 to 80 characters' using errcode = '22023'; end if;
  if j.kind is null or j.kind not in ('loan_due', 'loan_late', 'saving_behind', 'member_message', 'staff_late', 'staff_work', 'savings_interest', 'backup_reminder', 'tidy', 'birthday', 'staff_message', 'day_summary', 'quiet_accounts', 'auto_repay', 'standing_orders') then raise exception 'Choose what the job does' using errcode = '22023'; end if;
  if j.pattern is null or j.pattern not in ('once', 'daily', 'weekly', 'monthly') then raise exception 'Choose how often the job runs' using errcode = '22023'; end if;
  begin
    j.run_time := (p->>'time')::time; j.start_date := coalesce(nullif(p->>'start', '')::date, public.business_today()); j.end_date := nullif(p->>'end', '')::date;
    j.week_day := case when j.pattern = 'weekly' then (p->>'week_day')::integer end; j.month_day := case when j.pattern = 'monthly' then (p->>'month_day')::integer end;
    v_days := nullif(p->>'days', '')::integer; v_every := nullif(p->>'every', '')::integer; j.branch_id := nullif(p->>'branch', '')::uuid;
  exception when others then raise exception 'Check the time, the dates and the numbers' using errcode = '22023'; end;
  if j.run_time is null then raise exception 'Choose the time' using errcode = '22023'; end if;
  if j.pattern = 'weekly' and (j.week_day is null or j.week_day not between 1 and 7) then raise exception 'Choose the day of the week' using errcode = '22023'; end if;
  if j.pattern = 'monthly' and (j.month_day is null or j.month_day not between 1 and 31) then raise exception 'Choose the day of the month' using errcode = '22023'; end if;
  if j.pattern = 'once' then j.end_date := null; end if;
  if j.end_date < j.start_date then raise exception 'The last day is before the first day' using errcode = '22023'; end if;
  if j.branch_id is not null and not exists (select 1 from public.branches where id = j.branch_id) then raise exception 'Choose the branch' using errcode = '22023'; end if;
  if j.kind in ('savings_interest', 'backup_reminder', 'tidy') then j.branch_id := null; end if;
  if j.kind in ('loan_due', 'loan_late', 'staff_late', 'staff_work', 'backup_reminder', 'tidy', 'day_summary', 'quiet_accounts') then
    v_high := case j.kind when 'loan_due' then 14 when 'day_summary' then 31 when 'tidy' then 3650 when 'quiet_accounts' then 3650 else 365 end;
    v_low := case j.kind when 'tidy' then 90 when 'quiet_accounts' then 30 else 1 end;
    if v_days is null or v_days not between v_low and v_high then raise exception 'The number of days must be between % and %', v_low, v_high using errcode = '22023'; end if;
    j.params := j.params || jsonb_build_object('days', v_days);
  end if;
  if j.kind in ('loan_late', 'saving_behind') then
    if v_every is null or v_every not between 1 and 90 then raise exception 'The days between two reminders must be between 1 and 90' using errcode = '22023'; end if;
    j.params := j.params || jsonb_build_object('every', v_every);
  end if;
  if j.kind = 'member_message' and j.pattern = 'daily' then raise exception 'A message to all members cannot go out every day' using errcode = '22023'; end if;
  if j.kind = 'birthday' and j.pattern <> 'daily' then raise exception 'Birthday wishes need a job that runs every day' using errcode = '22023'; end if;
  if j.kind = 'auto_repay' and j.pattern <> 'daily' then raise exception 'Automatic loan repayment needs a job that runs every day' using errcode = '22023'; end if;
  if j.kind = 'standing_orders' and j.pattern <> 'daily' then raise exception 'Standing orders need a job that runs every day' using errcode = '22023'; end if;
  w := public.batch_words(j.kind);
  if w is not null then
    -- Left empty or left as it was: the standard words, also when those get better later.
    if w ? 'title' and v_title in ('', w->>'title') and v_body in ('', w->>'text') then return j; end if;
    if length(v_title) not between 3 and 80 or length(v_body) not between 5 and 500 then raise exception 'Write a title of 3 to 80 characters and a message of 5 to 500 characters' using errcode = '22023'; end if;
    for v_word in select m[1] from regexp_matches(v_title || ' ' || v_body, '\{([^{}]*)\}', 'g') m loop
      if not (w->'fields') ? v_word then raise exception 'The system cannot fill in {%} here. Use only the words offered under the message', v_word using errcode = '22023'; end if;
    end loop;
    if regexp_replace(v_title || v_body, '\{[^{}]*\}', '', 'g') ~ '[{}]' then raise exception 'A { or } is missing in the message' using errcode = '22023'; end if;
    j.params := j.params || jsonb_build_object('title', v_title, 'text', v_body);
  end if;
  return j;
end $$;

create or replace function public.batch_do(j public.batch_jobs) returns jsonb language plpgsql security definer set search_path = public as $$
declare x record; n integer := 0; v_no_app integer := 0; v_days integer := (j.params->>'days')::integer; v_every integer := (j.params->>'every')::integer;
  t date := public.business_today(); v_id uuid; v_text text; v_month date; v_more integer; v_branches integer := 0;
  c_money constant text := 'FM999,999,999,990.00'; v jsonb; w jsonb := public.batch_words(j.kind) || (j.params - 'days' - 'every');
  v_from date; v_to date; v_all jsonb;
begin
  if j.kind = 'loan_due' then
    for x in select l.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch, coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as number, q.due_on, least(p.payment, l.outstanding_balance + public.loan_interest_due(l)) as amount
      from public.loans l join public.members m on m.id = l.member_id
      cross join lateral (select public.loan_months_due(l) + 1 as k) k
      cross join lateral (select (l.disbursed_on + make_interval(months => k.k))::date as due_on) q
      cross join lateral public.loan_plan(l, k.k) p
      where l.status = 'Active' and l.outstanding_balance > 0 and l.disbursed_on is not null and k.k <= l.term_months and q.due_on between t and t + v_days
        and (j.branch_id is null or l.branch_id = j.branch_id) and public.loan_missed(l, k.k) > 0 and (public.loan_late(l)->>'days')::integer = 0
        and not exists (select 1 from public.batch_told b where b.kind = j.kind and b.ref = l.id and b.mark = q.due_on::text)
    loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      v := public.batch_who(x.full_name, x.member_kind, x.branch) || jsonb_build_object('amount', 'ETB ' || to_char(x.amount, c_money), 'loan', x.number, 'date', to_char(x.due_on, 'FMDD Mon YYYY'));
      perform public.tell_member(x.user_id, 'loan', public.batch_fill(w->>'title', v), case when public.autopay_on(x.id) then replace(public.batch_fill(w->>'text', v), 'You can pay in the app or at your branch.', 'It is taken from your savings by itself. Please have enough money in the account.') else public.batch_fill(w->>'text', v) end, x.id);
      insert into public.batch_told values (j.kind, x.id, x.due_on::text, t) on conflict (kind, ref) do update set mark = excluded.mark, told_on = excluded.told_on;
      n := n + 1;
    end loop;
    v_text := n || case when n = 1 then ' member' else ' members' end || ' reminded of a loan payment';

  elsif j.kind = 'loan_late' then
    for x in select l.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch, coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as number, (q.late->>'days')::integer as days, (q.late->>'overdue')::numeric as overdue
      from public.loans l join public.members m on m.id = l.member_id cross join lateral (select public.loan_late(l) as late) q
      where l.status = 'Active' and (q.late->>'days')::integer >= v_days and (j.branch_id is null or l.branch_id = j.branch_id)
        and not exists (select 1 from public.batch_told b where b.kind = j.kind and b.ref = l.id and b.told_on > t - v_every)
    loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      v := public.batch_who(x.full_name, x.member_kind, x.branch) || jsonb_build_object('amount', 'ETB ' || to_char(x.overdue, c_money), 'loan', x.number, 'days', x.days || case when x.days = 1 then ' day' else ' days' end);
      perform public.tell_member(x.user_id, 'loan', public.batch_fill(w->>'title', v), public.batch_fill(w->>'text', v), x.id);
      insert into public.batch_told values (j.kind, x.id, 'late', t) on conflict (kind, ref) do update set mark = excluded.mark, told_on = excluded.told_on;
      n := n + 1;
    end loop;
    v_text := n || case when n = 1 then ' member' else ' members' end || ' reminded of a late loan';

  elsif j.kind = 'saving_behind' then
    for x in select m.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch, s.behind from public.saving_status(j.branch_id, null) s join public.members m on m.id = s.member_id
      where s.behind > 0 and not exists (select 1 from public.batch_told b where b.kind = j.kind and b.ref = m.id and b.told_on > t - v_every)
    loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      v := public.batch_who(x.full_name, x.member_kind, x.branch) || jsonb_build_object('amount', 'ETB ' || to_char(x.behind, c_money));
      perform public.tell_member(x.user_id, 'account', public.batch_fill(w->>'title', v), public.batch_fill(w->>'text', v), x.id);
      insert into public.batch_told values (j.kind, x.id, 'behind', t) on conflict (kind, ref) do update set mark = excluded.mark, told_on = excluded.told_on;
      n := n + 1;
    end loop;
    v_text := n || case when n = 1 then ' member' else ' members' end || ' reminded of the monthly saving';

  elsif j.kind = 'member_message' then
    for x in select m.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch from public.members m where m.kyc_status = 'verified' and m.left_at is null and (j.branch_id is null or m.branch_id = j.branch_id) loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      v := public.batch_who(x.full_name, x.member_kind, x.branch);
      perform public.tell_member(x.user_id, 'account', public.batch_fill(w->>'title', v), public.batch_fill(w->>'text', v), x.id); n := n + 1;
    end loop;
    v_text := 'Message sent to ' || n || case when n = 1 then ' member' else ' members' end;

  elsif j.kind = 'birthday' then
    -- Somebody born on 29 February is greeted on the 28th in a year without that day.
    for x in select m.id, m.user_id, m.full_name, m.kind as member_kind, (select b.name from public.branches b where b.id = m.branch_id) as branch from public.members m
      where m.kyc_status = 'verified' and m.left_at is null and m.kind = 'individual' and not exists (select 1 from public.member_exits e where e.member_id = m.id and e.kind = 'died' and e.status in ('Waiting', 'Approved', 'Paying')) and (j.branch_id is null or m.branch_id = j.branch_id) and m.date_of_birth is not null
        and (m.date_of_birth + make_interval(years => (extract(year from t) - extract(year from m.date_of_birth))::integer))::date = t
        and not exists (select 1 from public.batch_told b where b.kind = j.kind and b.ref = m.id and b.mark = to_char(t, 'YYYY'))
    loop
      if x.user_id is null then v_no_app := v_no_app + 1; continue; end if;
      v := public.batch_who(x.full_name, x.member_kind, x.branch);
      perform public.tell_member(x.user_id, 'account', public.batch_fill(w->>'title', v), public.batch_fill(w->>'text', v), x.id);
      insert into public.batch_told values (j.kind, x.id, to_char(t, 'YYYY'), t) on conflict (kind, ref) do update set mark = excluded.mark, told_on = excluded.told_on;
      n := n + 1;
    end loop;
    v_text := 'Birthday wishes sent to ' || n || case when n = 1 then ' member' else ' members' end;

  elsif j.kind = 'staff_message' then
    select count(*)::integer into n from public.profiles where role <> 'customer' and account_status = 'active' and (j.branch_id is null or branch_id = j.branch_id);
    if n > 0 then
      insert into public.staff_notices(title, body, audience, target_id, urgent, sender_id, sender_name, branch_id)
        select w->>'title', w->>'text', case when j.branch_id is null then 'all' else 'branch' end, j.branch_id, false, p.id, p.full_name, p.branch_id from public.profiles p where p.id = coalesce(j.updated_by, j.created_by);
    end if;
    v_text := 'Message sent to ' || n || ' staff';

  elsif j.kind = 'day_summary' then
    -- A job in the morning adds up finished days. From 12:00 on it includes the day itself.
    v_to := case when j.run_time < '12:00' then t - 1 else t end; v_from := v_to - v_days + 1; v_all := '[]';
    for x in select b.id, b.name, q.* from public.branches b cross join lateral (
        select count(*) filter (where c.tx_type = 'deposit') as dep_n, coalesce(sum(c.amount) filter (where c.tx_type = 'deposit'), 0) as dep,
          count(*) filter (where c.tx_type = 'withdrawal') as wd_n, coalesce(sum(c.amount) filter (where c.tx_type = 'withdrawal'), 0) as wd,
          coalesce(sum(c.amount) filter (where c.tx_type = 'loan_disbursement'), 0) as paid, coalesce(sum(c.amount) filter (where c.tx_type in ('loan_repayment', 'loan_interest')), 0) as back,
          (select count(*) from public.members m where m.branch_id = b.id and (m.created_at at time zone 'Africa/Addis_Ababa')::date between v_from and v_to) as new_m,
          (select count(*) from public.transactions p where p.branch_id = b.id and p.status = 'Pending') as waits
        from public.counted_transactions c where c.branch_id = b.id and c.status = 'Completed'
          and c.created_at >= v_from::timestamp at time zone 'Africa/Addis_Ababa' and c.created_at < (v_to + 1)::timestamp at time zone 'Africa/Addis_Ababa') q
      where (j.branch_id is null or b.id = j.branch_id) and (q.dep_n + q.wd_n + q.paid + q.back + q.new_m + q.waits) > 0 order by b.name
    loop
      v_all := v_all || to_jsonb(x); v_branches := v_branches + 1;
      perform public.notify_users(array(select unnest(public.staff_who_can('branch.reports', x.id)) except select unnest(public.super_admins())), 'result',
        'Summary of ' || x.name || ', ' || public.batch_period(v_from, v_to), public.batch_summary(x.dep_n, x.dep, x.wd_n, x.wd, x.paid, x.back, x.new_m, x.waits), null);
    end loop;
    n := v_branches;
    if n > 0 then
      select sum((e->>'dep_n')::bigint)::bigint as dep_n, sum((e->>'dep')::numeric) as dep, sum((e->>'wd_n')::bigint)::bigint as wd_n, sum((e->>'wd')::numeric) as wd, sum((e->>'paid')::numeric) as paid, sum((e->>'back')::numeric) as back,
        sum((e->>'new_m')::bigint)::bigint as new_m, sum((e->>'waits')::bigint)::bigint as waits, min(e->>'name') as name into x from jsonb_array_elements(v_all) e;
      perform public.notify_users(public.super_admins(), 'result', 'Summary of ' || case when n = 1 then x.name else n || ' branches' end || ', ' || public.batch_period(v_from, v_to), public.batch_summary(x.dep_n, x.dep, x.wd_n, x.wd, x.paid, x.back, x.new_m, x.waits), null);
    end if;
    v_text := case when n = 0 then 'Nothing happened in that time' else 'Summary of ' || n || case when n = 1 then ' branch' else ' branches' end || ' sent, ' || public.batch_period(v_from, v_to) end;

  elsif j.kind = 'quiet_accounts' then
    -- Interest, dividends and fees come from the system, so they are not activity of the member.
    for x in select b.id, b.name, count(*)::integer as k, sum(a.balance) as total, (array_agg(a.account_number order by q.last_on))[1:5] as numbers
      from public.accounts a join public.branches b on b.id = a.branch_id
      cross join lateral (select coalesce(max(c.created_at), a.created_at) as last_on from public.transactions c where c.account_id = a.id and c.status = 'Completed' and c.tx_type not in ('savings_interest', 'dividend', 'fee', 'reversal')) q
      where a.status = 'Verified' and q.last_on < now() - make_interval(days => v_days) and (j.branch_id is null or a.branch_id = j.branch_id) group by b.id, b.name order by b.name
    loop
      perform public.notify_users(public.staff_who_can('branch.approve', x.id), 'waiting_account', 'Quiet accounts in ' || x.name,
        x.k || case when x.k = 1 then ' account has' else ' accounts have' end || ' had no activity for ' || v_days || ' days or more, ETB ' || to_char(x.total, c_money) || ' in all. ' || case when x.k > 5 then 'The longest: ' else '' end || array_to_string(x.numbers, ', ') || '.', null);
      n := n + x.k; v_branches := v_branches + 1;
    end loop;
    v_text := case when n = 0 then 'No account is that quiet' else n || case when n = 1 then ' quiet account' else ' quiet accounts' end || ' reported to the staff of ' || v_branches || case when v_branches = 1 then ' branch' else ' branches' end end;

  elsif j.kind = 'staff_late' then
    for x in select b.id, b.name, count(*)::integer as k, sum((q.late->>'overdue')::numeric) as overdue
      from public.loans l join public.branches b on b.id = l.branch_id cross join lateral (select public.loan_late(l) as late) q
      where l.status = 'Active' and (q.late->>'days')::integer >= v_days and (j.branch_id is null or l.branch_id = j.branch_id) group by b.id, b.name
    loop
      perform public.notify_users(public.staff_who_can('loans.process_branch', x.id), 'waiting_loan', 'Late loans in ' || x.name,
        x.k || case when x.k = 1 then ' loan is ' else ' loans are ' end || v_days || case when v_days = 1 then ' day' else ' days' end || ' or more late. ETB ' || to_char(x.overdue, c_money) || ' is due. Open Loan, Loan Performance.', null);
      n := n + x.k; v_branches := v_branches + 1;
    end loop;
    v_text := case when n = 0 then 'No loan is that late' else n || case when n = 1 then ' late loan' else ' late loans' end || ' reported to the staff of ' || v_branches || case when v_branches = 1 then ' branch' else ' branches' end end;

  elsif j.kind = 'staff_work' then
    for x in select b.id, b.name, sum(w.k)::integer as k, string_agg(w.k || ' ' || case when w.k = 1 then rtrim(w.what, 's') else w.what end, ', ' order by w.pos) as list
      from public.branches b cross join lateral (
        select 1 as pos, 'transactions' as what, count(*) as k from public.transactions where status = 'Pending' and branch_id = b.id and created_at < now() - make_interval(days => v_days)
        union all select 2, 'members', count(*) from public.members where kyc_status in ('pending', 'kyc_waiting') and branch_id = b.id and created_at < now() - make_interval(days => v_days)
        union all select 3, 'accounts', count(*) from public.accounts where status in ('New', 'Pending') and branch_id = b.id and created_at < now() - make_interval(days => v_days)
        union all select 4, 'shares', count(*) from public.shares where status = 'Pending' and branch_id = b.id and created_at < now() - make_interval(days => v_days)
        union all select 5, 'loans', count(*) from public.loans where status in ('Pending', 'Approved') and branch_id = b.id and created_at < now() - make_interval(days => v_days)) w
      where w.k > 0 and (j.branch_id is null or b.id = j.branch_id) group by b.id, b.name
    loop
      perform public.notify_users(public.staff_who_can('branch.approve', x.id), 'waiting_tx', 'Work is waiting in ' || x.name, 'Waiting for more than ' || v_days || case when v_days = 1 then ' day: ' else ' days: ' end || x.list || '.', null);
      n := n + x.k; v_branches := v_branches + 1;
    end loop;
    v_text := case when n = 0 then 'Nothing waits that long' else n || case when n = 1 then ' task' else ' tasks' end || ' reported to the staff of ' || v_branches || case when v_branches = 1 then ' branch' else ' branches' end end;

  elsif j.kind = 'savings_interest' then
    v_month := (date_trunc('month', t) - interval '1 month')::date;
    if exists (select 1 from public.posting_runs where kind = 'savings_interest' and period = v_month and status <> 'Rejected') then
      v_text := 'The list of ' || to_char(v_month, 'FMMonth YYYY') || ' was already prepared';
    else
      begin
        v_id := public.prepare_posting_as('savings_interest', v_month, null, coalesce(j.updated_by, j.created_by));
      exception when sqlstate '22023' then v_text := sqlerrm; end;
      if v_id is not null then
        select members, 'Interest of ' || to_char(v_month, 'FMMonth YYYY') || ' prepared for ' || members || case when members = 1 then ' account' else ' accounts' end || ', ETB ' || to_char(total, c_money) || '. It waits for approval' into n, v_text from public.posting_runs where id = v_id;
        perform public.notify_users(public.super_admins(), 'waiting_tx', 'Interest list to approve', v_text || '. Open Finance, Interest and Dividends.', v_id);
      end if;
    end if;

  elsif j.kind = 'backup_reminder' then
    select t - (max(at) at time zone 'Africa/Addis_Ababa')::date into v_more from public.audit_logs where entity = 'Backup';
    if v_more is null or v_more >= v_days then
      n := cardinality(public.super_admins());
      perform public.notify_users(public.super_admins(), 'result', 'Time for a backup', case when v_more is null then 'No backup has been downloaded yet.' else 'The last backup is ' || v_more || ' days old.' end || ' Open Admin, Backup.', null);
      v_text := 'Super Admins reminded';
    else v_text := 'The last backup is new enough'; end if;

  elsif j.kind = 'auto_repay' then
    v := public.auto_repay(j.branch_id); n := (v->>'n')::integer; v_text := v->>'text';

  elsif j.kind = 'standing_orders' then
    v := public.standing_run(j.branch_id); n := (v->>'n')::integer; v_text := v->>'text';

  elsif j.kind = 'tidy' then
    delete from public.member_link_codes where expires_at < now(); get diagnostics v_more = row_count; n := n + v_more;
    delete from public.member_pin_codes where expires_at < now(); get diagnostics v_more = row_count; n := n + v_more;
    v_text := n || case when n = 1 then ' old code' else ' old codes' end;
    delete from public.notifications where read_at is not null and created_at < now() - make_interval(days => v_days); get diagnostics v_more = row_count; n := n + v_more;
    v_text := v_text || ' and ' || v_more || ' read notifications removed';
  end if;
  if v_no_app > 0 then v_text := v_text || '. ' || v_no_app || case when v_no_app = 1 then ' member does' else ' members do' end || ' not use the app and got nothing'; end if;
  return jsonb_build_object('n', n, 'text', v_text);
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

do $$ declare j public.batch_jobs%rowtype; begin
  if not exists (select 1 from public.batch_jobs where kind = 'standing_orders') then
    j.name := 'Send standing orders'; j.kind := 'standing_orders'; j.pattern := 'daily'; j.run_time := '08:00'; j.start_date := public.business_today();
    insert into public.batch_jobs(name, kind, pattern, run_time, start_date, next_run_at) values (j.name, j.kind, j.pattern, j.run_time, j.start_date, public.batch_next(j, now()));
  end if;
end $$;

do $$ declare f text; begin
  foreach f in array array['usual_sector(text)', 'fill_loan_sector()', 'may_collect(uuid)', 'may_give_loans(uuid)', 'may_set_sector(uuid)', 'payments_to_collect(uuid)', 'set_loan_officer(uuid[], uuid)', 'set_loan_sector(uuid, text)', 'loan_sector_list(uuid)', 'save_loan_sectors(text[])', 'nbe_report(text, uuid, date, date)',
    'standing_next(text, integer, date)', 'standing_when(public.standing_orders)', 'may_ask_standing(uuid)', 'standing_check(text, text, text, uuid)', 'look_standing(text, text, text)', 'ask_standing(jsonb)', 'review_standing(uuid, boolean, text)', 'change_standing(uuid, text, text)', 'end_standing_of_account()', 'standing_list(uuid, uuid)', 'standing_history(uuid)', 'save_standing_rules(jsonb)', 'standing_run(uuid)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon, authenticated'; execute 'grant execute on function public.' || f || ' to service_role';
  end loop;
  foreach f in array array['payments_to_collect(uuid)', 'set_loan_officer(uuid[], uuid)', 'set_loan_sector(uuid, text)', 'loan_sector_list(uuid)', 'save_loan_sectors(text[])', 'nbe_report(text, uuid, date, date)', 'look_standing(text, text, text)', 'ask_standing(jsonb)', 'review_standing(uuid, boolean, text)', 'change_standing(uuid, text, text)', 'standing_list(uuid, uuid)', 'standing_history(uuid)', 'save_standing_rules(jsonb)'] loop
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;
notify pgrst, 'reload schema';
