-- Equipment and its yearly loss of value. Equipment is bought through Running Costs, with the same approval, but it is not a cost of that day:
-- it is worth something for years. Once a year Finance prepares the loss of value of every branch, the General Manager approves it, and only then
-- it is a cost in the ledger, on the last day of the financial year. The asset list was kept by hand before; an old asset comes into the books with its first loss.
-- Idempotent: safe to re-run.

-- month: the last month of the year can only be closed after the loss is approved. rate: percent a year for new equipment.
alter table public.org_settings add column if not exists equipment_rules jsonb not null default '{"on": true, "month": true, "rate": 20}';
alter table public.branch_costs add column if not exists is_asset boolean not null default false;

insert into public.register_items(kind, code, name, data)
select 'cost_type', 'EQP', 'Equipment bought', '{"description": "Computers, furniture, cars and machines used for years. Write in the note what was bought", "asset": "Yes"}'
where not exists (select 1 from public.register_items where kind = 'cost_type' and (code = 'EQP' or lower(name) = 'equipment bought'));

create table if not exists public.equipment_losses (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'EQL-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  branch_id uuid not null references public.branches(id) on delete restrict,
  starts_on date not null,
  ends_on date not null,
  amount numeric(14,2) not null check (amount > 0),
  -- What old equipment was worth when it came into the books with this entry.
  taken_in numeric(14,2) not null default 0 check (taken_in >= 0),
  -- One line for every asset: id, code, name, before, months, rate, loss, after, take, off.
  items jsonb not null,
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  prepared_by uuid references public.profiles(id) on delete set null,
  prepared_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text
);
create unique index if not exists equipment_losses_once on public.equipment_losses(branch_id, starts_on) where status <> 'Rejected';
alter table public.equipment_losses enable row level security;
revoke all on public.equipment_losses from public, anon, authenticated;
grant all on public.equipment_losses to service_role;
drop trigger if exists trg_audit on public.equipment_losses;
create trigger trg_audit after insert or update on public.equipment_losses for each row execute function public.write_audit_log('Loss of value of equipment');

/* ---------- the ledger ---------- */
create or replace view public.ledger_lines as
select t.id as tx_id, t.created_at, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, t.tx_ref, t.tx_type,
  t.branch_id, t.member_id, t.account_id, l.head, l.class, l.side, t.amount, k.kind
from public.transactions t
join public.accounts a on a.id = t.account_id
left join public.transactions o on o.id = t.reverses
cross join lateral (select case when coalesce(o.tx_ref, t.tx_ref) like 'LNW-%' then 'recovery' else coalesce(o.tx_type, t.tx_type) end as kind,
  t.tx_type in ('deposit', 'loan_disbursement', 'savings_interest', 'dividend', 'share_refund') or (t.tx_type in ('transfer', 'reversal') and t.balance_after > t.balance_before) as money_in) k
cross join lateral (values
  (case k.kind when 'deposit' then coalesce(t.payment_gateway, 'Cash') when 'withdrawal' then coalesce(t.payment_gateway, 'Cash')
     when 'transfer' then 'Transfers between accounts' when 'share_purchase' then 'Share capital' when 'share_refund' then 'Share capital' when 'fee' then 'Fee income'
     when 'loan_interest' then 'Loan interest income' when 'savings_interest' then 'Interest paid on savings' when 'dividend' then 'Dividends paid' when 'recovery' then 'Written-off loans recovered' else 'Loans to members' end,
   case k.kind when 'share_purchase' then 'Capital' when 'share_refund' then 'Capital' when 'dividend' then 'Capital' when 'fee' then 'Income' when 'loan_interest' then 'Income' when 'recovery' then 'Income'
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
where e.status = 'Completed' and l.amount > 0;

/* ---------- buying equipment ---------- */
create or replace function public.cost_is_asset() returns trigger language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if tg_op = 'INSERT' then
    new.is_asset := exists (select 1 from public.register_items where kind = 'cost_type' and status = 'Active' and name = new.type_name and data->>'asset' = 'Yes');
    if new.is_asset and length(btrim(coalesce(new.detail, ''))) < 3 then raise exception 'Write in the note what was bought' using errcode = '22023'; end if;
    return new;
  end if;
  if not new.is_asset or new.status = old.status then return new; end if;
  if new.status = 'Completed' then
    insert into public.register_items(kind, branch_id, code, name, data, created_by, updated_by) values ('asset', new.branch_id, new.number, left(btrim(new.detail), 100),
      jsonb_build_object('opening', new.amount, 'depreciation', 0, 'method', 'Straight line', 'rate', (select (equipment_rules->>'rate')::numeric from public.org_settings where id), 'from', new.paid_on, 'cost', new.number), new.prepared_by, auth.uid());
  elsif new.status = 'Cancelled' then
    select id into v_id from public.register_items where kind = 'asset' and data->>'cost' = new.number;
    if public.equipment_used(v_id) then raise exception 'A loss of value of this equipment is already counted, so the purchase stays' using errcode = '22023'; end if;
    delete from public.register_items where id = v_id;
  end if;
  return new;
end $$;
drop trigger if exists trg_cost_asset on public.branch_costs;
create trigger trg_cost_asset before insert or update of status on public.branch_costs for each row execute function public.cost_is_asset();

/* ---------- what equipment is worth ---------- */
create or replace function public.equipment_used(p_id uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.equipment_losses where status <> 'Rejected' and items @> jsonb_build_array(jsonb_build_object('id', p_id)));
$$;
create or replace function public.equipment_lost(p_id uuid) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum((x->>'loss')::numeric), 0) from public.equipment_losses e cross join lateral jsonb_array_elements(e.items) x where e.status = 'Completed' and e.items @> jsonb_build_array(jsonb_build_object('id', p_id)) and x->>'id' = p_id::text;
$$;
-- The loss of every asset of a branch in the year that starts on this day. The month it was bought counts as a whole month.
create or replace function public.equipment_need(p_branch uuid, p_start date) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r public.register_items%rowtype; v_end date := (p_start + interval '1 year')::date; v_from date; v_worth numeric; v_in boolean; v_m integer; v_rate numeric; v_loss numeric; v_items jsonb := '[]'; v_sum numeric := 0; v_take numeric := 0;
begin
  for r in select * from public.register_items where kind = 'asset' and branch_id = p_branch order by code loop
    v_from := coalesce((r.data->>'from')::date, (r.created_at at time zone 'Africa/Addis_Ababa')::date);
    continue when v_from >= v_end;
    v_worth := (r.data->>'opening')::numeric - coalesce((r.data->>'depreciation')::numeric, 0) - public.equipment_lost(r.id);
    v_in := r.data ? 'cost' or public.equipment_lost(r.id) > 0; v_rate := coalesce((r.data->>'rate')::numeric, 0);
    v_m := least(12, extract(year from v_end)::integer * 12 + extract(month from v_end)::integer - extract(year from v_from)::integer * 12 - extract(month from v_from)::integer);
    -- Switched off: it is not used any more, so all that is left is lost. Old equipment that never came into the books is left out.
    v_loss := case when r.status <> 'Active' then case when v_in then v_worth else 0 end
      else least(v_worth, round(case when r.data->>'method' = 'Declining balance' then v_worth else (r.data->>'opening')::numeric end * v_rate / 100 * v_m / 12, 2)) end;
    continue when v_loss <= 0;
    v_items := v_items || jsonb_build_object('id', r.id, 'code', r.code, 'name', r.name, 'before', v_worth, 'months', v_m, 'rate', v_rate, 'loss', v_loss, 'after', v_worth - v_loss, 'take', not v_in, 'off', r.status <> 'Active');
    v_sum := v_sum + v_loss; if not v_in then v_take := v_take + v_worth; end if;
  end loop;
  return jsonb_build_object('amount', v_sum, 'taken_in', v_take, 'items', v_items);
end $$;
-- The loss of this year must still be prepared or approved.
create or replace function public.equipment_missing(p_branch uuid, p_start date) returns boolean language sql stable security definer set search_path = public as $$
  select (o.equipment_rules->>'on')::boolean and (o.equipment_rules->>'month')::boolean
    and not exists (select 1 from public.equipment_losses where branch_id = p_branch and status = 'Completed' and starts_on >= p_start) and (public.equipment_need(p_branch, p_start)->>'amount')::numeric > 0
  from public.org_settings o where o.id;
$$;

/* ---------- the page ---------- */
create or replace function public.equipment_branches() returns uuid[] language plpgsql stable security definer set search_path = public as $$
declare v uuid[];
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  if public.can_prepare_postings() then return array(select id from public.branches); end if;
  v := public.my_gm_branches();
  if public.my_branch() is not null and (public.has_permission('finance.costs') or public.has_permission('branch.reports') or public.has_permission('audit.read_only')) then v := v || public.my_branch(); end if;
  if cardinality(v) = 0 then raise exception 'Your access does not include equipment' using errcode = '42501'; end if;
  return array(select distinct unnest(v));
end $$;
create or replace function public.equipment_page() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_all uuid[] := public.equipment_branches(); v_now date := public.report_start('year', public.business_today()); v_last date := (v_now - interval '1 year')::date; r jsonb := (select equipment_rules from public.org_settings where id);
begin
  return jsonb_build_object('on', (r->>'on')::boolean, 'today', public.business_today(), 'can_edit', public.is_super_admin(), 'can_prepare', public.is_super_admin() or public.has_permission('finance.costs'),
    'year', public.dividend_label(v_last, v_now), 'year_end', v_now - 1, 'now', public.dividend_label(v_now, (v_now + interval '1 year')::date), 'now_end', (v_now + interval '1 year')::date - 1,
    'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'last', n.last - 'items', 'items', n.last->'items', 'next', n.next, 'state', (select e.status from public.equipment_losses e where e.branch_id = b.id and e.starts_on = v_last and e.status <> 'Rejected'),
        'why', public.cost_day_blocked(b.id, '', v_now - 1)) order by b.name), '[]')
      from public.branches b cross join lateral (select public.equipment_need(b.id, v_last) as last, public.equipment_need(b.id, v_now) as next) n where b.id = any(v_all)),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'code', i.code, 'name', i.name, 'branch', b.name, 'branch_id', i.branch_id, 'active', i.status = 'Active', 'from', coalesce(i.data->>'from', (i.created_at at time zone 'Africa/Addis_Ababa')::date::text),
        'price', (i.data->>'opening')::numeric, 'rate', (i.data->>'rate')::numeric, 'method', i.data->>'method', 'lost', q.lost, 'worth', (i.data->>'opening')::numeric - q.lost, 'cost', i.data->>'cost') order by i.status, b.name, i.code), '[]')
      from public.register_items i join public.branches b on b.id = i.branch_id cross join lateral (select coalesce((i.data->>'depreciation')::numeric, 0) + public.equipment_lost(i.id) as lost) q where i.kind = 'asset' and i.branch_id = any(v_all)),
    'entries', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'number', e.number, 'branch', b.name, 'year', public.dividend_label(e.starts_on, (e.starts_on + interval '1 year')::date), 'day', e.ends_on, 'amount', e.amount, 'taken_in', e.taken_in, 'items', e.items, 'status', e.status,
        'by', p.full_name, 'at', e.prepared_at, 'reviewer', w.full_name, 'reviewed_at', e.reviewed_at, 'note', e.review_note, 'can', public.may_review_provision(e.branch_id), 'mine', e.prepared_by = auth.uid(), 'blocked', coalesce(e.prepared_by = public.second_person(), false)) order by e.status = 'Pending' desc, e.prepared_at desc), '[]')
      from (select * from public.equipment_losses where branch_id = any(v_all) order by status = 'Pending' desc, prepared_at desc limit 100) e join public.branches b on b.id = e.branch_id left join public.profiles p on p.id = e.prepared_by left join public.profiles w on w.id = e.reviewed_by));
end $$;

/* ---------- prepare and approve, for the year that ended last ---------- */
create or replace function public.prepare_equipment_loss(p_branch uuid) returns jsonb language plpgsql security definer set search_path = public as $$
declare v_end date := public.report_start('year', public.business_today()); v_start date := (v_end - interval '1 year')::date; n jsonb; v_why text; e public.equipment_losses%rowtype; v_gm uuid;
begin
  if not (public.is_super_admin() or (public.has_permission('finance.costs') and coalesce(p_branch = any(public.equipment_branches()), false))) then raise exception 'Your access does not include the equipment of this branch' using errcode = '42501'; end if;
  if not exists (select 1 from public.branches where id = p_branch) then raise exception 'Choose the branch' using errcode = '22023'; end if;
  if not (select (equipment_rules->>'on')::boolean from public.org_settings where id) then raise exception 'The loss of value of equipment is switched off in Admin, Transactions' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtext('vertex.dividend')); perform pg_advisory_xact_lock(hashtextextended('close:' || p_branch, 0));
  if exists (select 1 from public.equipment_losses where branch_id = p_branch and starts_on >= v_start and status <> 'Rejected') then raise exception 'The loss of this year is already prepared' using errcode = '22023'; end if;
  v_why := public.cost_day_blocked(p_branch, '', v_end - 1); if v_why is not null then raise exception '%', v_why using errcode = '22023'; end if;
  n := public.equipment_need(p_branch, v_start);
  if (n->>'amount')::numeric <= 0 then raise exception 'No equipment of this branch lost value in that year' using errcode = '22023'; end if;
  insert into public.equipment_losses(branch_id, starts_on, ends_on, amount, taken_in, items, prepared_by) values (p_branch, v_start, v_end - 1, (n->>'amount')::numeric, (n->>'taken_in')::numeric, n->'items', auth.uid()) returning * into e;
  v_gm := public.general_manager_of(p_branch);
  perform public.notify_users(case when v_gm is null then array(select id from public.profiles where role = 'super_admin' and account_status = 'active') else array[v_gm] end, 'waiting_cost', 'Loss of value of equipment to approve',
    (select name from public.branches where id = p_branch) || ', ' || public.dividend_label(v_start, v_end) || ', ' || public.cost_money(e.amount) || ' (' || e.number || '). Open Finance, Asset Management.', e.id);
  return jsonb_build_object('id', e.id, 'number', e.number, 'amount', e.amount);
end $$;
create or replace function public.review_equipment_loss(p_id uuid, p_yes boolean, p_note text default null) returns void language plpgsql security definer set search_path = public as $$
declare e public.equipment_losses%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_yes boolean := coalesce(p_yes, false); v_why text;
begin
  perform public.equipment_branches();
  perform pg_advisory_xact_lock(hashtext('vertex.dividend'));
  select * into e from public.equipment_losses where id = p_id for update;
  if e.id is null or not (public.may_review_provision(e.branch_id) or (not v_yes and e.prepared_by = auth.uid())) then raise exception 'The General Manager of the branch decides this' using errcode = '42501'; end if;
  if e.status <> 'Pending' then raise exception 'This is not waiting for approval' using errcode = '22023'; end if;
  if v_yes and e.prepared_by = public.second_person() then raise exception 'You prepared this, so another person must approve it' using errcode = '42501'; end if;
  if not v_yes and (v_note is null or length(v_note) not between 5 and 300) then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  if v_yes then
    perform pg_advisory_xact_lock(hashtextextended('close:' || e.branch_id, 0));
    v_why := public.cost_day_blocked(e.branch_id, '', e.ends_on); if v_why is not null then raise exception '%', v_why using errcode = '22023'; end if;
    if public.equipment_need(e.branch_id, e.starts_on)->'items' <> e.items then raise exception 'The equipment list changed since this was prepared. Refuse it, and let Finance prepare it again' using errcode = '22023'; end if;
  end if;
  update public.equipment_losses set status = case when v_yes then 'Completed' else 'Rejected' end, reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = e.id;
  perform public.notify_users(array[e.prepared_by], 'result', case when v_yes then 'Loss of value of equipment approved' else 'Loss of value of equipment refused' end, e.number || ', ' || public.cost_money(e.amount) || coalesce('. ' || v_note, '') || '.', e.id);
end $$;
create or replace function public.save_equipment_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'rate', '') !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$' or (p->>'rate')::numeric not between 1 and 100 then raise exception 'Enter a percent from 1 to 100' using errcode = '22023'; end if;
  update public.org_settings set equipment_rules = jsonb_build_object('on', coalesce((p->>'on')::boolean, true), 'month', coalesce((p->>'month')::boolean, true), 'rate', (p->>'rate')::numeric), updated_by = auth.uid(), updated_at = now() where id;
end $$;

/* ---------- existing functions, with equipment ---------- */
create or replace function public.closing_blocked(p_kind text, p_start date, p_branch uuid)
returns text language plpgsql stable security definer set search_path = public as $$
declare v_end date := public.closing_end(p_kind, p_start); z timestamptz := v_end::timestamp at time zone 'Africa/Addis_Ababa'; a timestamptz := p_start::timestamp at time zone 'Africa/Addis_Ababa'; n integer; v text;
begin
  if p_kind = 'day' and p_start > public.business_today() then return 'This day has not come yet'; end if;
  if p_kind = 'day' and p_start < public.business_today() - 7 then return 'A day can be closed up to 7 days later'; end if;
  if p_kind <> 'day' and v_end > public.business_today() then return 'This ' || p_kind || ' has not ended yet'; end if;
  select count(*) into n from public.transactions where status = 'Pending' and created_at < z and (p_branch is null or branch_id = p_branch);
  if n > 0 then return n || ' transaction' || case n when 1 then ' of this period still waits' else 's of this period still wait' end || ' for a second person'; end if;
  select count(*) into n from public.branch_settlements where status = 'Pending' and prepared_at < z and (p_branch is null or p_branch in (from_branch, to_branch));
  if n > 0 then return 'A payment between branches still waits for confirmation'; end if;
  select count(*) into n from public.branch_costs where status = 'Pending' and paid_on < v_end and (p_branch is null or branch_id = p_branch);
  if n > 0 then return n || ' running cost' || case n when 1 then ' of this period still waits' else 's of this period still wait' end || ' for approval'; end if;
  if exists (select 1 from public.loan_provisions where status = 'Pending' and as_of < v_end and (p_branch is null or branch_id = p_branch)) then return 'Money for bad loans still waits for approval, under Finance, Bad Loans'; end if;
  if p_kind = 'month' and p_branch is not null and (select (loan_provision->>'month')::boolean from public.org_settings where id) and public.provision_missing(p_branch, v_end - 1) then
    return 'The money for bad loans up to ' || to_char(v_end - 1, 'DD Mon YYYY') || ' is not set aside yet. Finance does it under Bad Loans';
  end if;
  if exists (select 1 from public.equipment_losses where status = 'Pending' and ends_on >= p_start and ends_on < v_end and (p_branch is null or branch_id = p_branch)) then return 'The loss of value of equipment still waits for approval, under Finance, Asset Management'; end if;
  if p_kind = 'month' and p_branch is not null and public.report_start('year', v_end) = v_end and public.equipment_missing(p_branch, public.report_start('year', p_start)) then
    return 'The loss of value of equipment of this year is not counted yet. Finance does it under Asset Management';
  end if;
  if p_kind = 'month' and p_branch is null then
    select string_agg(b.name, ', ' order by b.name) into v from public.branches b where exists (select 1 from public.ledger_lines l where l.branch_id = b.id and l.created_at >= a and l.created_at < z)
      and not exists (select 1 from public.period_closings c where c.kind = 'month' and c.starts_on = p_start and c.branch_id = b.id and c.status = 'Completed');
    if v is not null then return 'These branches have not closed the month: ' || v; end if;
  elsif p_kind = 'year' then
    select string_agg(to_char(m, 'Mon'), ', ' order by m) into v from generate_series(p_start::timestamp, p_start + interval '11 months', interval '1 month') m
      where exists (select 1 from public.ledger_lines l where (p_branch is null or l.branch_id = p_branch) and l.created_at >= m at time zone 'Africa/Addis_Ababa' and l.created_at < (m + interval '1 month') at time zone 'Africa/Addis_Ababa')
        and not exists (select 1 from public.period_closings c where c.kind = 'month' and c.starts_on = m::date and c.branch_id is not distinct from p_branch and c.status = 'Completed');
    if v is not null then return 'These months are not closed: ' || v; end if;
  end if;
  return null;
end; $$;

create or replace function public.prepare_reserve(p_day date) returns uuid language plpgsql security definer set search_path = public as $$
declare y record; v_id uuid; v_n integer; v_no text;
begin
  if not public.can_prepare_postings() then raise exception 'Your access does not include the legal reserve' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtext('vertex.dividend'));
  select * into y from public.profit_years() q where p_day >= q.starts and p_day < q.ends;
  if not found then raise exception 'Choose the year' using errcode = '22023'; end if;
  if y.ends > public.business_today() then raise exception 'This year has not ended yet' using errcode = '22023'; end if;
  if y.reserve_id is not null then raise exception 'The reserve of this year is already prepared or set aside' using errcode = '22023'; end if;
  if y.reserve <= 0 then raise exception '%', case when y.income <= y.costs then 'This year has no profit, so nothing is set aside' else 'Nothing has to be set aside for this year' end using errcode = '22023'; end if;
  select count(*) into v_n from public.branch_costs where status = 'Pending' and paid_on >= y.starts and paid_on < y.ends;
  if v_n > 0 then raise exception 'Costs of this year still wait for approval: %. Decide them first', v_n using errcode = '22023'; end if;
  select count(*) into v_n from public.loan_provisions where status = 'Pending' and as_of >= y.starts and as_of < y.ends;
  if v_n > 0 then raise exception 'Money for bad loans of this year still waits for approval. Decide it first, under Finance, Bad Loans' using errcode = '22023'; end if;
  select string_agg(b.name, ', ' order by b.name) into v_no from public.branches b where public.provision_missing(b.id, y.ends - 1);
  if v_no is not null then raise exception 'First set the money for bad loans aside up to %, under Finance, Bad Loans: %', to_char(y.ends - 1, 'DD Mon YYYY'), v_no using errcode = '22023'; end if;
  select count(*) into v_n from public.equipment_losses where status = 'Pending' and starts_on = y.starts;
  if v_n > 0 then raise exception 'The loss of value of equipment of this year still waits for approval. Decide it first, under Finance, Asset Management' using errcode = '22023'; end if;
  select string_agg(b.name, ', ' order by b.name) into v_no from public.branches b where public.equipment_missing(b.id, y.starts);
  if v_no is not null then raise exception 'First count the loss of value of equipment of this year, under Finance, Asset Management: %', v_no using errcode = '22023'; end if;
  insert into public.year_reserves(starts_on, ends_on, branch_id, profit, amount, prepared_by)
  values (y.starts, y.ends, (select id from public.branches order by (office_type = 'Head Office') desc nulls last, created_at, id limit 1), y.income - y.costs, y.reserve, auth.uid()) returning id, number into v_id, v_no;
  perform public.notify_users(array(select id from public.profiles where role = 'super_admin' and account_status = 'active'), 'waiting_cost', 'Legal reserve to approve', public.dividend_label(y.starts, y.ends) || ', ' || public.cost_money(y.reserve) || ' (' || v_no || '). Open Finance, Profit Loss.', v_id);
  return v_id;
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
    'reserves', case when public.is_super_admin() then (select count(*) from public.year_reserves where status = 'Pending') else 0 end,
    'postings', case when public.is_super_admin() then (select count(*) from public.posting_runs where status = 'Pending') else 0 end,
    'recoveries', (select count(*) from public.collateral_recoveries c where (c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)) or (c.status = 'Approved' and public.may_pay_loan(c.branch_id))),
    'guarantees', (select count(*) from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.status = 'Offered' and l.status = 'Pending' and public.may_enter_guarantee(g.branch_id)),
    'loans_manager', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is null and (branch_id = any(v_mine) or public.super_stands_in())),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is not null and public.may_pay_loan(branch_id)),
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when branch_approved_at is null then public.super_stands_in() or public.decides_for_branch(branch_id)
      when gm_needed and gm_approved_at is null then branch_id = any(v_mine) or public.super_stands_in() else public.may_pay_loan(branch_id) end));
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return case when cardinality(v_mine) > 0 or public.has_permission('finance.disburse_loan') or public.has_permission('branch.approve') or public.has_permission('exit.decide') or public.has_permission('exit.check_savings') or public.has_permission('exit.check_loans') or public.has_permission('exit.check_money') then v_steps else v_reports end; end if;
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

CREATE OR REPLACE FUNCTION public.save_register_item(p_id uuid, p_kind text, p_data jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me record; r public.register_items%rowtype; v_keys text[]; v_need text[] := '{}'; v_extra jsonb := '{}'; k text; x text; v_branch uuid; v_id uuid;
  c_num constant text[] := array['rate', 'max_ltv', 'amount', 'estimated', 'max_members', 'opening', 'depreciation', 'rate_women', 'commission', 'max_loan'];
  c_long constant text[] := array['documents', 'used_for', 'details']; l jsonb; i integer;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  if p_id is not null then
    select * into r from public.register_items where id = p_id for update;
    if not found then raise exception 'Not found' using errcode = '22023'; end if;
    p_kind := r.kind;
  end if;
  case p_kind
    when 'loan_product' then v_keys := '{category,rate,rate_women,commission,commission_at_payout,agreed,staff_only,used_for,documents}'; v_need := '{rate}';
    when 'loan_category' then v_keys := '{description}';
    when 'cost_type' then v_keys := '{description,asset}';
    when 'collateral_category' then v_keys := '{max_ltv,max_loan,documents,details}';
    when 'charge' then v_keys := '{applies,type,amount,at_payout}'; v_need := '{amount}';
    when 'asset' then v_keys := '{opening,depreciation,method,rate,from}'; v_need := '{opening}';
    when 'collateral' then v_keys := '{category,owner,estimated,insurance}'; v_need := '{owner,estimated}';
    when 'loan_group' then v_keys := '{max_members,guarantee}'; v_need := '{max_members}';
    else raise exception 'Unknown list' using errcode = '22023';
  end case;
  if not public.is_super_admin() then
    if p_kind not in ('collateral', 'loan_group') then raise exception 'Only a Super Admin can change this list' using errcode = '42501'; end if;
    if not public.has_permission('loans.process_branch') then raise exception 'Your access does not include loans' using errcode = '42501'; end if;
    if p_id is not null and r.branch_id is distinct from me.branch_id then raise exception 'This belongs to another branch' using errcode = '42501'; end if;
    v_branch := me.branch_id;
  else
    v_branch := coalesce(nullif(p_data->>'branch_id', '')::uuid, r.branch_id);
  end if;
  if p_kind in ('collateral', 'loan_group', 'asset') and v_branch is null then raise exception 'Choose the branch' using errcode = '22023'; end if;
  if p_kind not in ('collateral', 'loan_group', 'asset') then v_branch := null; end if;

  r.code := upper(btrim(coalesce(p_data->>'code', r.code, ''))); r.name := btrim(coalesce(p_data->>'name', r.name, ''));
  if r.code !~ '^[A-Z0-9][A-Z0-9 ./_-]{0,29}$' then raise exception 'The code needs 1 to 30 letters or numbers' using errcode = '22023'; end if;
  if r.name = '' or length(r.name) > 100 then raise exception 'The name is required (up to 100 characters)' using errcode = '22023'; end if;
  if p_kind = 'loan_product' and r.name ~ '[()%]' then raise exception 'The product name cannot contain brackets or a percent sign' using errcode = '22023'; end if;
  foreach k in array v_keys loop
    x := btrim(coalesce(p_data->>k, r.data->>k, ''));
    if x = '' then
      if k = any(v_need) then raise exception 'Fill in: %', replace(k, '_', ' ') using errcode = '22023'; end if;
      continue;
    end if;
    if length(x) > (case when k = any(c_long) then 1500 else 100 end) then
      raise exception 'Text is too long (up to % characters)', case when k = any(c_long) then 1500 else 100 end using errcode = '22023';
    end if;
    if k = any(c_num) then
      if x !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception '% must be a number of 0 or more', initcap(replace(k, '_', ' ')) using errcode = '22023'; end if;
      if k in ('rate', 'max_ltv', 'rate_women', 'commission') and x::numeric > 100 then raise exception 'A percentage cannot be above 100' using errcode = '22023'; end if;
      v_extra := v_extra || jsonb_build_object(k, x::numeric);
    else v_extra := v_extra || jsonb_build_object(k, x); end if;
  end loop;
  if v_extra->>'type' = 'Percentage' and (v_extra->>'amount')::numeric > 100 then raise exception 'A percentage cannot be above 100' using errcode = '22023'; end if;
  if v_extra->>'at_payout' = 'Yes' and v_extra->>'applies' is distinct from 'Loan' then
    raise exception 'Only a charge that applies to loans can be taken at loan payout' using errcode = '22023';
  end if;
  if p_kind = 'loan_product' then
    -- One level: months saved, savings %, shares %, largest loan, longest term (null: set by the board).
    l := coalesce(p_data->'levels', r.data->'levels', '[]');
    if jsonb_typeof(l) <> 'array' or jsonb_array_length(l) > 6 or (l = '[]' and coalesce(p_data->>'status', r.status, 'Active') = 'Active') then raise exception 'Enter the largest loan of at least one level' using errcode = '22023'; end if;
    for i in 0..jsonb_array_length(l) - 1 loop
      if jsonb_typeof(l->i) <> 'array' or jsonb_array_length(l->i) <> 5 or exists (select 1 from jsonb_array_elements(l->i) with ordinality e(v, n)
          where jsonb_typeof(v) <> 'number' and not (n = 5 and v = 'null'::jsonb)) then
        raise exception 'Level %: fill in numbers only', i + 1 using errcode = '22023';
      end if;
      if (l->i->>0)::numeric not between 0 and 600 or (l->i->>1)::numeric not between 0 and 100 or (l->i->>2)::numeric not between 0 and 100
         or (l->i->>3)::numeric not between 1 and 100000000 or coalesce((l->i->>4)::numeric, 1) not between 1 and 360
         or (l->i->>0)::numeric % 1 <> 0 or coalesce((l->i->>4)::numeric, 1) % 1 <> 0 then
        raise exception 'Level %: check the months, percentages and amounts', i + 1 using errcode = '22023';
      end if;
    end loop;
    v_extra := v_extra || jsonb_build_object('levels', l);
  end if;
  -- Details and pictures of collateral come from save_collateral and stay.
  if p_kind = 'collateral' and p_id is not null then v_extra := (r.data - v_keys) || v_extra; end if;
  if p_kind = 'asset' then
    if v_extra ? 'from' and (v_extra->>'from' !~ '^\d{4}-\d\d-\d\d$' or (v_extra->>'from')::date not between '1990-01-01' and public.business_today()) then raise exception 'Choose the day from which it loses value, not later than today' using errcode = '22023'; end if;
    if coalesce((v_extra->>'depreciation')::numeric, 0) > (v_extra->>'opening')::numeric then raise exception 'It cannot have lost more than its price' using errcode = '22023'; end if;
    if p_id is not null then
      v_extra := (r.data - v_keys) || v_extra;
      -- What is in the books stays as it was approved.
      if (r.data ? 'cost' or public.equipment_used(p_id)) and (v_branch is distinct from r.branch_id or (v_extra->>'opening')::numeric <> (r.data->>'opening')::numeric or coalesce((v_extra->>'depreciation')::numeric, 0) <> coalesce((r.data->>'depreciation')::numeric, 0) or v_extra->>'from' is distinct from r.data->>'from') then
        raise exception 'This equipment is in the books, so the branch, the price, the day and the value lost before stay as they are' using errcode = '22023';
      end if;
    end if;
  end if;
  r.status := coalesce(p_data->>'status', r.status, 'Active');
  if p_kind = 'collateral' and r.status = 'Inactive' and exists (select 1 from public.loan_guarantees g join public.loans o on o.id = g.loan_id where g.item_id = p_id and g.status = 'Accepted' and o.status in ('Pending', 'Approved', 'Active', 'Written off')) then
    raise exception 'This collateral covers an open loan, so it stays on' using errcode = '22023';
  end if;
  if p_kind = 'cost_type' and lower(r.name) in ('cash', 'bank transfer', 'loan losses', 'interest paid on savings', 'equipment', 'loss of value of equipment', 'cost of bad loans') then raise exception 'Choose another name, because the ledger already uses this one' using errcode = '22023'; end if;
  if p_kind in ('loan_product', 'cost_type') and r.status = 'Active' and exists (select 1 from public.register_items i2 where i2.kind = p_kind
      and i2.status = 'Active' and lower(i2.name) = lower(r.name) and i2.id is distinct from p_id) then
    raise exception 'Another active item has this name' using errcode = '22023';
  end if;
  if exists (select 1 from public.register_items i where i.kind = p_kind and i.code = r.code and i.id is distinct from p_id) then
    raise exception 'The code % is already used', r.code using errcode = '22023';
  end if;
  if p_id is null then
    insert into public.register_items(kind, branch_id, code, name, data, status, created_by, updated_by)
    values (p_kind, v_branch, r.code, r.name, v_extra, r.status, auth.uid(), auth.uid()) returning id into v_id;
  else
    update public.register_items set branch_id = v_branch, code = r.code, name = r.name, data = v_extra, status = r.status,
      updated_by = auth.uid(), updated_at = now() where id = p_id returning id into v_id;
  end if;
  return v_id;
end; $function$;

revoke all on function public.cost_is_asset(), public.equipment_used(uuid), public.equipment_lost(uuid), public.equipment_need(uuid, date), public.equipment_missing(uuid, date), public.equipment_branches(), public.equipment_page(), public.prepare_equipment_loss(uuid), public.review_equipment_loss(uuid, boolean, text), public.save_equipment_rules(jsonb) from public, anon, authenticated;
grant execute on function public.equipment_page(), public.prepare_equipment_loss(uuid), public.review_equipment_loss(uuid, boolean, text), public.save_equipment_rules(jsonb) to authenticated;
