-- Credit score of every member from the real savings, shares and loans, and the borrowing limit that follows from it.
-- The weights, levels and limits are settings (Admin, Transactions). The score advises; it never approves a loan.
alter table public.org_settings add column if not exists credit_rules jsonb not null default
  '{"on": true, "start": 10, "shares": 15, "time": 15, "regular": 25, "balance": 10, "repay": 25, "full_months": 24, "full_balance": 6000,
    "silver_from": 400, "gold_from": 700, "bronze_times": 1, "silver_times": 2, "gold_times": 3, "min_months": 6, "max_limit": null,
    "benefits": ["+0.50% dividend boost", "30-second priority loans", "Zero withdrawal & transfer fees"]}'::jsonb;

/* ---------- the score: 0 to 1,000 points, one row for each member with an open account. For the server only ---------- */
create or replace function public.credit_rows(p_branch uuid, p_member uuid)
returns table (member_id uuid, points integer, level text, times numeric, months integer, savings numeric, owed numeric, credit_limit numeric, reason text, parts jsonb)
language sql stable security definer set search_path = public as $$
  with r as (select credit_rules c, greatest(min_shares, 1) as min_shares, date_trunc('month', public.business_today()::timestamp) as m0 from public.org_settings where id),
    who as (select m.id, m.kyc_status from public.members m where (p_branch is null or m.branch_id = p_branch) and (p_member is null or m.id = p_member)
      and exists (select 1 from public.accounts a where a.member_id = m.id and a.status not in ('New', 'Pending', 'Closed'))),
    sav as (select a.member_id, sum(a.balance) as balance from public.accounts a join who on who.id = a.member_id where a.status not in ('New', 'Pending', 'Closed') group by 1),
    shr as (select s.member_id, sum(s.shares_count) as n from public.shares s join who on who.id = s.member_id where s.status = 'Verified' group by 1),
    dep as (select x.member_id, min(x.mon) as first, count(distinct x.mon) filter (where x.mon >= r.m0 - interval '11 months') as saved, bool_or(x.mon = r.m0) as this_month
      from r cross join (select t.member_id, date_trunc('month', t.created_at at time zone 'Africa/Addis_Ababa') as mon from public.counted_transactions t join who on who.id = t.member_id
        where t.tx_type = 'deposit' and t.status = 'Completed') x group by 1),
    lo as (select l.member_id, sum(l.outstanding_balance) filter (where l.status = 'Active') as owed, coalesce(sum((k.late->>'overdue')::numeric), 0) as overdue,
        sum(l.principal) as lent, sum(l.principal - l.outstanding_balance) as paid
      from public.loans l join who on who.id = l.member_id left join lateral (select public.loan_late(l) as late where l.status = 'Active') k on true where l.status in ('Active', 'Closed') and l.principal > 0 group by 1),
    f as (select who.id, who.kyc_status, r.c, coalesce(sav.balance, 0) as savings, coalesce(lo.owed, 0) as owed, coalesce(lo.overdue, 0) as overdue,
        coalesce((extract(year from age(r.m0, dep.first)) * 12 + extract(month from age(r.m0, dep.first)))::integer, 0) as months, dep.first is not null as started,
        coalesce(dep.saved, 0) as saved, coalesce(dep.this_month, false) as this_month, least(1, coalesce(shr.n, 0)::numeric / r.min_shares) as shares, lo.lent, lo.paid
      from who cross join r left join sav on sav.member_id = who.id left join shr on shr.member_id = who.id left join dep on dep.member_id = who.id left join lo on lo.member_id = who.id),
    -- The current month counts as soon as the member saved in it. Fewer than six months of saving cannot give the full part.
    g as (select f.*, least(11, f.months) + f.this_month::integer as due from f),
    p as (select g.*, jsonb_build_object(
        'start', round(10 * (c->>'start')::numeric * started::integer),
        'shares', round(10 * (c->>'shares')::numeric * shares),
        'time', round(10 * (c->>'time')::numeric * least(1, months / (c->>'full_months')::numeric)),
        'regular', round(10 * (c->>'regular')::numeric * case when due > 0 then least(1, saved::numeric / due) * least(1, due / 6.0) else 0 end),
        'balance', round(10 * (c->>'balance')::numeric * greatest(0, least(1, savings / (c->>'full_balance')::numeric))),
        -- Without a loan so far: half of the part. A late payment takes all of it away.
        'repay', round(10 * (c->>'repay')::numeric * case when overdue > 0 then 0 when lent > 0 then 0.5 + 0.5 * greatest(0, least(1, paid / lent)) else 0.5 end)) as parts from g),
    s as (select p.*, least(1000, (select sum(v::numeric) from jsonb_each_text(p.parts) e(k, v)))::integer as points from p),
    l as (select s.*, case when points >= (c->>'gold_from')::integer then 'Gold' when points >= (c->>'silver_from')::integer then 'Silver' else 'Bronze' end as level from s),
    t as (select l.*, (c->>(lower(level) || '_times'))::numeric as times,
        case when kyc_status <> 'verified' then 'id' when overdue > 0 then 'late' when months < (c->>'min_months')::integer then 'months' end as reason from l)
  select id, points, level, times, months, savings, owed,
    case when reason is null then greatest(0, floor((least(savings * times, coalesce((c->>'max_limit')::numeric, savings * times)) - owed) / 100) * 100) else 0 end, reason, parts from t;
$$;

/* ---------- what a member sees of their own score ---------- */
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
  return coalesce(v, jsonb_build_object('points', 0, 'level', 'Bronze', 'times', c->'bronze_times', 'credit_limit', 0, 'reason', 'account'))
    || jsonb_build_object('silver_from', c->'silver_from', 'gold_from', c->'gold_from', 'min_months', c->'min_months', 'benefits', c->'benefits',
      'full', jsonb_build_object('start', 10 * (c->>'start')::numeric, 'shares', 10 * (c->>'shares')::numeric, 'time', 10 * (c->>'time')::numeric, 'regular', 10 * (c->>'regular')::numeric, 'balance', 10 * (c->>'balance')::numeric, 'repay', 10 * (c->>'repay')::numeric),
      'photo', (select storage_path from public.kyc_documents where member_id = v_member and doc_type = 'photo' and status <> 'rejected' order by created_at desc limit 1));
end; $$;

/* ---------- the scores for the staff, next to the member performance ---------- */
create or replace function public.member_credit(p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch);
begin
  if not public.balances_visible() then raise exception 'Balances are hidden for your access' using errcode = '42501'; end if;
  if not (select (credit_rules->>'on')::boolean from public.org_settings where id) then return null; end if;
  return (select coalesce(jsonb_object_agg(q.member_id, to_jsonb(q) - 'member_id' - 'savings' - 'owed'), '{}') from public.credit_rows(b, null) q);
end; $$;

/* ---------- the settings ---------- */
create or replace function public.save_credit_rules(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare k text; v jsonb := jsonb_build_object('on', coalesce((p->>'on')::boolean, false)); n numeric; v_sum numeric := 0; v_text text[];
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  foreach k in array array['start', 'shares', 'time', 'regular', 'balance', 'repay', 'full_months', 'full_balance', 'silver_from', 'gold_from', 'bronze_times', 'silver_times', 'gold_times', 'min_months'] loop
    if coalesce(p->>k, '') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then raise exception 'Fill in every number of the credit score' using errcode = '22023'; end if;
    n := (p->>k)::numeric; v := v || jsonb_build_object(k, n);
    if k in ('full_months', 'silver_from', 'gold_from', 'min_months') and n <> trunc(n) then raise exception 'Months and points are whole numbers' using errcode = '22023'; end if;
    if k in ('start', 'shares', 'time', 'regular', 'balance', 'repay') then v_sum := v_sum + n; end if;
  end loop;
  if v_sum <> 100 then raise exception 'The six parts must be 100 together. Now they are %', v_sum using errcode = '22023'; end if;
  if (v->>'full_months')::numeric not between 1 and 600 or (v->>'full_balance')::numeric < 1 or (v->>'min_months')::numeric > 600 then raise exception 'Check the months and the savings for the full points' using errcode = '22023'; end if;
  if (v->>'silver_from')::numeric < 1 or (v->>'gold_from')::numeric <= (v->>'silver_from')::numeric or (v->>'gold_from')::numeric > 1000 then raise exception 'Gold needs more points than Silver, and at most 1,000' using errcode = '22023'; end if;
  if (v->>'bronze_times')::numeric > (v->>'silver_times')::numeric or (v->>'silver_times')::numeric > (v->>'gold_times')::numeric or (v->>'gold_times')::numeric > 20 then raise exception 'A higher level cannot allow less, and at most 20 times the savings' using errcode = '22023'; end if;
  if coalesce(p->>'max_limit', '') <> '' and p->>'max_limit' !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then raise exception 'Check the highest limit' using errcode = '22023'; end if;
  select coalesce(array_agg(btrim(x)), '{}') into v_text from jsonb_array_elements_text(case when jsonb_typeof(p->'benefits') = 'array' then p->'benefits' else '[]' end) x where btrim(x) <> '';
  if cardinality(v_text) > 6 or exists (select 1 from unnest(v_text) x where length(x) > 80) then raise exception 'Up to 6 benefits, each up to 80 letters' using errcode = '22023'; end if;
  update public.org_settings set credit_rules = v || jsonb_build_object('max_limit', nullif(p->>'max_limit', '')::numeric, 'benefits', to_jsonb(v_text)), updated_by = auth.uid(), updated_at = now() where id;
end; $$;

/* ---------- the score next to a loan request: advice for the committee, apart from the policy check, so it never stops a loan ---------- */
create or replace function public.loan_credit(p_loan uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype;
begin
  select * into l from public.loans where id = p_loan;
  if not found or not exists (select 1 from public.current_active_profile() p where p.role <> 'customer')
    or not public.has_permission('members.view_branch') and not public.is_super_admin()
    or public.report_scope(null) is not null and public.report_scope(null) is distinct from l.branch_id then
    raise exception 'This loan is not in your branch' using errcode = '42501';
  end if;
  if not public.balances_visible() or not (select (credit_rules->>'on')::boolean from public.org_settings where id) then return null; end if;
  return (select to_jsonb(q) - 'member_id' - 'savings' - 'owed' from public.credit_rows(null, l.member_id) q);
end; $$;

revoke all on function public.credit_rows(uuid, uuid) from public, anon, authenticated;
revoke all on function public.my_credit(), public.member_credit(uuid), public.loan_credit(uuid), public.save_credit_rules(jsonb) from public, anon;
grant execute on function public.my_credit(), public.member_credit(uuid), public.loan_credit(uuid), public.save_credit_rules(jsonb) to authenticated;
