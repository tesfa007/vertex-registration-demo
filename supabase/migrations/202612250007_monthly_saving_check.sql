-- Monthly saving: what each member should save, what was paid in, and who is behind. Nothing here moves money.

alter table public.org_settings add column if not exists monthly_saving jsonb;
do $$ begin
  if (select monthly_saving is null from public.org_settings where id) then
    -- Counting starts with the month in which this is installed, so nobody is behind for the past.
    update public.org_settings set monthly_saving = jsonb_build_object('from', to_char(public.business_today(), 'YYYY-MM-01'), 'grace', 0,
      'categories', '["Compulsory Saving", "Regular Saving"]'::jsonb) where id;
  end if;
end $$;

-- An amount is in force from its month until the next row. A row without a member is the smallest amount for everyone.
create table if not exists public.saving_plans (
  id uuid primary key default gen_random_uuid(),
  member_id uuid references public.members(id) on delete restrict,
  starts_on date not null check (extract(day from starts_on) = 1),
  amount numeric(14,2) not null check (amount >= 0),
  note text check (length(note) <= 200),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create unique index if not exists idx_saving_plans_member on public.saving_plans(member_id, starts_on) where member_id is not null;
create unique index if not exists idx_saving_plans_all on public.saving_plans(starts_on) where member_id is null;
alter table public.saving_plans enable row level security;
revoke all on public.saving_plans from public, anon, authenticated;
grant select, insert, update, delete on public.saving_plans to service_role;
drop trigger if exists trg_audit on public.saving_plans;
create trigger trg_audit after insert or update on public.saving_plans for each row execute function public.write_audit_log('Monthly saving amount');
insert into public.saving_plans(member_id, starts_on, amount) values (null, '2000-01-01', 500) on conflict do nothing;

-- Internal. A month counts once it has ended (and the extra days have passed). Paying ahead covers later months.
create or replace function public.saving_status(p_branch uuid, p_member uuid)
returns table(member_id uuid, monthly numeric, due numeric, paid numeric, last_paid timestamptz, behind numeric, months_behind integer, starts date)
language sql stable security definer set search_path = public as $$
  with o as (
    select (monthly_saving->>'from')::date as from_day, array(select jsonb_array_elements_text(monthly_saving->'categories')) as cats,
      date_trunc('month', public.business_today() - (monthly_saving->>'grace')::integer)::date as open_month, date_trunc('month', public.business_today())::date as this_month
    from public.org_settings where id
  ), who as (
    -- The first full month after the account was opened is the first one that counts.
    select a.member_id, greatest(o.from_day, (date_trunc('month', min(a.created_at) at time zone 'Africa/Addis_Ababa') + interval '1 month')::date) as starts
    from public.accounts a join public.members m on m.id = a.member_id cross join o
    where a.category = any(o.cats) and a.status not in ('New', 'Pending', 'Closed')
      and (p_branch is null or m.branch_id = p_branch) and (p_member is null or m.id = p_member)
    group by a.member_id, o.from_day
  ), plan as (
    select w.member_id, w.starts, g::date as month, coalesce(
      (select s.amount from public.saving_plans s where s.member_id = w.member_id and s.starts_on <= g order by s.starts_on desc limit 1),
      greatest((select s.amount from public.saving_plans s where s.member_id is null and s.starts_on <= g order by s.starts_on desc limit 1),
        (select case when m.application->>'monthly' ~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then (m.application->>'monthly')::numeric end from public.members m where m.id = w.member_id)), 0) as amount
    from who w cross join o cross join lateral generate_series(least(w.starts, o.this_month)::timestamp, o.this_month::timestamp, interval '1 month') g
  ), owed as (
    select p.member_id, p.starts, coalesce(sum(p.amount) filter (where p.month >= p.starts and p.month < o.open_month), 0) as due, max(p.amount) filter (where p.month = o.this_month) as monthly
    from plan p cross join o group by p.member_id, p.starts
  ), got as (
    select t.member_id, sum(t.amount) as paid, max(t.created_at) as last_paid
    from public.counted_transactions t join public.accounts a on a.id = t.account_id cross join o
    where t.status = 'Completed' and a.category = any(o.cats) and t.member_id in (select w.member_id from who w)
      and t.created_at >= o.from_day::timestamp at time zone 'Africa/Addis_Ababa'
      and (t.tx_type = 'deposit' or (t.tx_type = 'transfer' and t.balance_after > t.balance_before
        -- Moving money between two of the member's own saving accounts is not new saving.
        and not exists (select 1 from public.transactions d join public.accounts f on f.id = d.account_id
          where d.idempotency_key = regexp_replace(t.idempotency_key, ':cr$', ':dr') and d.id <> t.id and d.member_id = t.member_id and f.category = any(o.cats))))
    group by t.member_id
  )
  select w.member_id, w.monthly, w.due, coalesce(g.paid, 0), g.last_paid, greatest(w.due - coalesce(g.paid, 0), 0),
    case when w.due <= coalesce(g.paid, 0) then 0 when w.monthly > 0 then ceil((w.due - coalesce(g.paid, 0)) / w.monthly)::integer end, w.starts
  from owed w left join got g on g.member_id = w.member_id;
$$;
revoke all on function public.saving_status(uuid, uuid) from public, anon, authenticated;

create or replace function public.saving_list(p_branch uuid default null, p_all boolean default false)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch);
begin
  return (with s as materialized (select * from public.saving_status(b, null))
    select jsonb_build_object('members', count(*) filter (where s.monthly > 0 or s.behind > 0), 'behind', count(*) filter (where s.behind > 0), 'amount', coalesce(sum(s.behind), 0),
      'expected', coalesce(sum(s.monthly), 0), 'rules', (select monthly_saving from public.org_settings where id),
      'can_edit', public.is_super_admin() or public.has_permission('members.update_branch'),
      'cut', count(*) filter (where p_all or s.behind > 0) > 1000,
      'rows', coalesce((select jsonb_agg(q.j order by q.behind desc, q.name) from (select x.behind, m.full_name as name, jsonb_build_object('id', m.id, 'name', m.full_name, 'number', m.member_number, 'phone', m.phone,
          'branch', br.name, 'monthly', x.monthly, 'due', x.due, 'paid', x.paid, 'behind', x.behind, 'months', x.months_behind, 'last', x.last_paid, 'starts', x.starts) as j
        from s x join public.members m on m.id = x.member_id join public.branches br on br.id = m.branch_id
        where p_all or x.behind > 0 order by x.behind desc, m.full_name limit 1000) q), '[]'))
    from s);
end; $$;

-- The amount of one member, from this month or a later one. The past cannot be rewritten.
create or replace function public.set_monthly_saving(p_member uuid, p_amount numeric, p_from date, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_from date := date_trunc('month', p_from)::date;
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into m from public.members where id = p_member;
  if not found or not (public.is_super_admin() or (public.has_permission('members.update_branch') and m.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'You are not allowed to update this member' using errcode = '42501';
  end if;
  if m.user_id = auth.uid() or exists (select 1 from public.staff_settings where member_id = p_member and user_id = auth.uid()) then
    raise exception 'Another officer must change your own monthly saving' using errcode = '42501';
  end if;
  if p_amount is null or p_amount < 0 or p_amount > 10000000 then raise exception 'Enter the monthly saving, 0 or more' using errcode = '22023'; end if;
  if v_from is null or v_from < date_trunc('month', public.business_today())::date or v_from > public.business_today() + 366 then
    raise exception 'The new amount can start this month or up to one year from now' using errcode = '22023';
  end if;
  if length(btrim(coalesce(p_note, ''))) not between 5 and 200 then raise exception 'Write the reason, 5 to 200 characters' using errcode = '22023'; end if;
  insert into public.saving_plans(member_id, starts_on, amount, note, created_by) values (p_member, v_from, round(p_amount, 2), btrim(p_note), auth.uid())
  on conflict (member_id, starts_on) where member_id is not null do update set amount = excluded.amount, note = excluded.note, created_by = excluded.created_by, created_at = now();
end; $$;

create or replace function public.save_saving_rules(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_min numeric := (p->>'minimum')::numeric(14,2); v_grace integer := (p->>'grace')::integer; v_from date; v_cats jsonb := p->'categories'; v_now date := date_trunc('month', public.business_today())::date;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if v_min is null or v_min not between 0 and 10000000 then raise exception 'Enter the smallest monthly saving, 0 or more' using errcode = '22023'; end if;
  if v_grace is null or v_grace not between 0 and 28 then raise exception 'Extra days must be between 0 and 28' using errcode = '22023'; end if;
  if coalesce(p->>'from', '') !~ '^20[0-9]{2}-(0[1-9]|1[0-2])$' then raise exception 'Choose the first month that counts' using errcode = '22023'; end if;
  v_from := ((p->>'from') || '-01')::date;
  if v_from < v_now - interval '10 years' or v_from > v_now + interval '2 years' then raise exception 'The first month is too far away' using errcode = '22023'; end if;
  if v_cats is null or jsonb_typeof(v_cats) <> 'array' or v_cats = '[]' or exists (select 1 from jsonb_array_elements(v_cats) x
      where jsonb_typeof(x) <> 'string' or x #>> '{}' not in ('Compulsory Saving', 'Voluntary Saving', 'Regular Saving', 'Kids Saving')) then
    raise exception 'Choose at least one savings category' using errcode = '22023';
  end if;
  -- A new smallest amount counts from this month; earlier months keep the old one.
  if v_min is distinct from (select amount from public.saving_plans where member_id is null and starts_on <= v_now order by starts_on desc limit 1) then
    insert into public.saving_plans(member_id, starts_on, amount, created_by) values (null, v_now, v_min, auth.uid())
    on conflict (starts_on) where member_id is null do update set amount = excluded.amount, created_by = excluded.created_by, created_at = now();
  end if;
  update public.org_settings set monthly_saving = jsonb_build_object('from', to_char(v_from, 'YYYY-MM-DD'), 'grace', v_grace, 'categories', v_cats), updated_by = auth.uid(), updated_at = now() where id;
end; $$;

create or replace function public.saving_rules()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can see these settings' using errcode = '42501'; end if;
  return (select monthly_saving from public.org_settings where id) || jsonb_build_object('minimum',
    (select amount from public.saving_plans where member_id is null and starts_on <= public.business_today() order by starts_on desc limit 1));
end; $$;

revoke all on function public.saving_list(uuid, boolean), public.set_monthly_saving(uuid, numeric, date, text), public.save_saving_rules(jsonb), public.saving_rules() from public, anon;
grant execute on function public.saving_list(uuid, boolean), public.set_monthly_saving(uuid, numeric, date, text), public.save_saving_rules(jsonb), public.saving_rules() to authenticated;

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
        'rate', a.interest_rate, 'matures', a.matures_on, 'status', a.status) order by a.created_at) from public.accounts a where a.member_id = m.id), '[]'::jsonb),
    'saving', (select jsonb_build_object('monthly', s.monthly, 'behind', s.behind, 'months', s.months_behind) from public.saving_status(null, m.id) s where s.monthly > 0 or s.behind > 0),
    'shares', coalesce((select jsonb_agg(jsonb_build_object('count', s.shares_count, 'total', s.total_amount, 'status', s.status, 'at', s.created_at) order by s.created_at) from public.shares s where s.member_id = m.id), '[]'::jsonb),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'principal', l.principal, 'rate', l.interest_rate,
        'months', l.term_months, 'outstanding', l.outstanding_balance, 'interest_due', public.loan_interest_due(l), 'penalty_due', public.loan_penalty_due(l), 'overdue', public.loan_late(l)->'overdue', 'status', l.status, 'at', l.created_at) order by l.created_at desc) from public.loans l where l.member_id = m.id), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(t.j order by t.created_at desc) from (select x.created_at, jsonb_build_object('ref', x.tx_ref, 'type', x.tx_type, 'amount', x.amount, 'status', x.status,
        'into', x.balance_after > x.balance_before, 'channel', x.payment_gateway, 'at', x.created_at, 'account', a.account_number)j
        from public.transactions x join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc limit 100) t), '[]'::jsonb));
end; $$;
