-- Two things of the money rules:
-- 1. Dividends are paid for a financial year (Organization settings, first month of the financial year), not always for January to December.
-- 2. When a loan is very late, the shares of the borrower can be used after the savings (loan policy: "Offset from savings and shares").

/* ---------- 1. dividends for a financial year ---------- */
-- The first day after the period. Lists made before this kept a calendar year.
alter table public.posting_runs add column if not exists period_end date;
update public.posting_runs set period_end = (period + case kind when 'dividend' then interval '1 year' else interval '1 month' end)::date where period_end is null;

-- The financial year of a day, without the months that another list already pays. So nothing is paid twice when the first month of the
-- year is changed: the first year after the change is a short one. Nothing is returned when all of the year is prepared or paid.
create or replace function public.dividend_period(p_day date) returns table(starts date, ends date) language plpgsql stable security definer set search_path = public as $$
declare s date := public.report_start('year', p_day); e date := (public.report_start('year', p_day) + interval '1 year')::date;
begin
  s := greatest(s, (select max(coalesce(period_end, (period + interval '1 year')::date)) from public.posting_runs where kind = 'dividend' and status <> 'Rejected' and period <= s));
  e := least(e, (select min(period) from public.posting_runs where kind = 'dividend' and status <> 'Rejected' and period >= s));
  if s < e then return query select s, e; end if;
end $$;
create or replace function public.dividend_label(p_start date, p_end date) returns text language sql immutable set search_path = public as $$
  select case when to_char(p_start, 'MM-DD') = '01-01' and p_end = (p_start + interval '1 year')::date then to_char(p_start, 'YYYY') else to_char(p_start, 'Mon YYYY') || ' to ' || to_char(p_end - 1, 'Mon YYYY') end;
$$;
-- The running year and the two before it, for the form.
create or replace function public.dividend_years() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.can_prepare_postings() then raise exception 'Your access does not include interest and dividends' using errcode = '42501'; end if;
  return (select jsonb_agg(jsonb_build_object('day', q.y, 'name', public.dividend_label(coalesce(d.starts, q.y), coalesce(d.ends, (q.y + interval '1 year')::date)), 'done', d.starts is null, 'running', coalesce(d.ends, (q.y + interval '1 year')::date) > public.business_today()) order by q.y desc)
    from (select (public.report_start('year', public.business_today()) - make_interval(years => n))::date as y from generate_series(0, 2) n) q left join lateral public.dividend_period(q.y) d on true);
end $$;

/* ---------- 2. shares for a late loan ---------- */
-- shares: the shares of the borrower can be used. keep_min: the member keeps the shares that every member needs.
alter table public.org_settings alter column loan_collect set default '{"days": 90, "notice": 14, "shares": true, "keep_min": true}';
update public.org_settings set loan_collect = '{"shares": true, "keep_min": true}'::jsonb || loan_collect where not (loan_collect ? 'shares' and loan_collect ? 'keep_min');
-- Null: savings. A number: so many shares of the borrower. account_id is then the loan account, where the money of the shares goes first.
alter table public.loan_collections add column if not exists shares integer check (shares > 0);
alter table public.loan_collections add column if not exists shares_taken integer check (shares_taken > 0);
drop index if exists public.loan_collections_once;
create unique index if not exists loan_collections_once_each on public.loan_collections(loan_id, account_id, (shares is not null)) where status = 'Waiting';

-- How many shares can be used now: only for what the savings of the borrower do not cover, whole shares, never those that guarantee another loan.
create or replace function public.shares_to_use(l public.loans, p_asking boolean) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r jsonb; v_held integer := public.shares_held(l.member_id); v_keep integer := 0; v_free numeric; v_own numeric; v_need numeric; v_n integer := 0; v_worth numeric := 0; k integer; x record;
begin
  select loan_collect into r from public.org_settings where id;
  if (r->>'keep_min')::boolean then v_keep := coalesce(public.min_shares_for(l.member_id), 0); end if;
  v_free := greatest(0, public.member_funds(l.member_id) - coalesce((select sum(least(g.amount - g.collected, public.loan_owed(o))) from public.loan_guarantees g join public.loans o on o.id = g.loan_id
    where g.guarantor_id = l.member_id and g.status = 'Accepted' and o.id <> l.id and o.status in ('Approved', 'Active', 'Written off')), 0) * 100 / greatest(coalesce(public.member_guarantee_percent(), 100), 1));
  v_own := least(v_free, coalesce((select sum(public.collectable(l.id, a)) from public.accounts a where a.member_id = l.member_id and a.status <> 'Closed'), 0));
  v_need := public.loan_all_owed(l) - v_own;
  -- What guarantors are already asked for is not asked again.
  if p_asking then v_need := v_need - coalesce((select sum(amount) from public.loan_collections where loan_id = l.id and status = 'Waiting' and guarantee_id is not null), 0); end if;
  if coalesce((r->>'shares')::boolean, false) then
    for x in select * from public.share_lots(l.member_id, greatest(v_held - v_keep, 0)) loop
      k := greatest(0, least(x.take, ceil((v_need - v_worth) / x.unit_price), floor((v_free - v_own - v_worth) / x.unit_price)));
      v_n := v_n + k; v_worth := v_worth + k * x.unit_price; exit when k < x.take;
    end loop;
  end if;
  return jsonb_build_object('on', coalesce((r->>'shares')::boolean, false), 'held', v_held, 'keep', v_keep, 'can', v_n, 'worth', v_worth, 'savings', v_own, 'covered', v_need <= 0,
    'lots', coalesce((select jsonb_agg(jsonb_build_array(s.take, s.unit_price)) from public.share_lots(l.member_id, v_n) s), '[]'::jsonb));
end $$;

create or replace function public.ask_share_collection(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; m public.members%rowtype; a public.accounts%rowtype; r jsonb; s jsonb; v_n integer; v_worth numeric; v_reason text := btrim(coalesce(p->>'reason', '')); v_from date; v_id uuid; v_no text; v_what text;
begin
  perform public.require_staff();
  select * into l from public.loans where id = nullif(p->>'loan', '')::uuid for update;
  if not found or not public.can_ask_write_off(l.branch_id) then raise exception 'This loan is not in your branch' using errcode = '42501'; end if;
  if l.status not in ('Active', 'Written off') then raise exception 'This loan is not open any more' using errcode = '22023'; end if;
  select loan_collect into r from public.org_settings where id;
  if not coalesce((r->>'shares')::boolean, false) then raise exception 'Using shares for late loans is switched off' using errcode = '42501'; end if;
  if l.status = 'Active' and (public.loan_late(l)->>'days')::integer < greatest((r->>'days')::integer, 1) then
    raise exception 'Shares can be used when the loan is % days late. It is % days late now', greatest((r->>'days')::integer, 1), public.loan_late(l)->>'days' using errcode = '22023'; end if;
  perform public.not_my_guarantee(array[l.member_id]);
  if coalesce(p->>'shares', '') !~ '^[0-9]{1,8}$' or (p->>'shares')::integer < 1 then raise exception 'Enter the number of shares' using errcode = '22023'; end if;
  if length(v_reason) not between 10 and 500 then raise exception 'Write what was tried to collect the money, 10 letters or more' using errcode = '22023'; end if;
  if exists (select 1 from public.loan_collections where loan_id = l.id and shares is not null and status = 'Waiting') then raise exception 'A request for the shares is already waiting' using errcode = '22023'; end if;
  select * into a from public.accounts where id = l.account_id;
  if a.status not in ('Verified', 'Debit Suspension') then raise exception 'Account % cannot receive money now, so shares cannot be used', a.account_number using errcode = '22023'; end if;
  s := public.shares_to_use(l, true); v_n := (p->>'shares')::integer;
  if v_n > (s->>'can')::integer then
    raise exception '%', case when (s->>'covered')::boolean then 'The savings cover what is owed. Use them first' else 'Up to ' || (s->>'can') || ' shares can be used for this loan' end using errcode = '22023'; end if;
  select sum(t.take * t.unit_price) into v_worth from public.share_lots(l.member_id, v_n) t;
  v_from := public.business_today() + (r->>'notice')::integer;
  insert into public.loan_collections(loan_id, branch_id, member_id, account_id, amount, shares, reason, take_from, asked_by) values (l.id, l.branch_id, l.member_id, l.account_id, v_worth, v_n, v_reason, v_from, auth.uid()) returning id into v_id;
  select * into m from public.members where id = l.member_id; v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8)));
  v_what := v_n || case v_n when 1 then ' share' else ' shares' end || ' worth ETB ' || to_char(v_worth, 'FM999,999,999,990.00');
  perform public.tell_member(m.user_id, 'loan', 'Your shares may be used for your loan', 'Loan ' || v_no || ' is not repaid. On ' || to_char(v_from, 'DD Mon YYYY') || ' or later, ' || v_what || ' can be used to pay it. This does not happen if the late payments are made before that day. Your branch can answer questions.', l.id);
  perform public.notify_users(case when public.general_manager_of(l.branch_id) is null then array(select id from public.profiles where role = 'super_admin' and account_status = 'active') else array[public.general_manager_of(l.branch_id)] end,
    'waiting_loan', 'Shares to use for a late loan', v_no || ', ' || m.full_name || ': ' || v_what || '. You can decide from ' || to_char(v_from, 'DD Mon YYYY') || ' on.', l.id);
  return jsonb_build_object('id', v_id, 'from', v_from, 'app', m.user_id is not null, 'phone', m.phone, 'name', m.full_name);
end $$;

-- Called by decide_collection after its checks. The shares become money in the loan account and pay the loan at once. What is left over stays in the account.
create or replace function public.use_shares(c public.loan_collections, p_note text) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare l public.loans%rowtype; a public.accounts%rowtype; s jsonb; t record; v_n integer; v_worth numeric(14,2) := 0; v_pay numeric(14,2); v_no text; v_key text := 'collect:' || c.id || ':sh'; v_left integer; v_min integer := public.min_shares_for(c.member_id);
begin
  select * into l from public.loans where id = c.loan_id; v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8)));
  perform 1 from public.members where id = c.member_id for update;
  perform 1 from public.accounts where member_id = c.member_id order by id for update;
  s := public.shares_to_use(l, false); v_n := least(c.shares, (s->>'can')::integer);
  if v_n < 1 then raise exception '%', case when (s->>'covered')::boolean then 'The savings of the member cover this loan now. Use them first' else 'No shares can be used now. Refuse the request' end using errcode = '22023'; end if;
  for t in select * from public.share_lots(c.member_id, v_n) loop
    insert into public.shares(member_id, account_id, branch_id, category, shares_count, unit_price, status, registered_by)
    values (c.member_id, t.account_id, (select branch_id from public.members where id = c.member_id), t.category, -t.take, t.unit_price, 'Verified', c.asked_by);
    v_worth := v_worth + t.take * t.unit_price;
  end loop;
  select * into a from public.accounts where id = l.account_id;
  update public.accounts set balance = a.balance + v_worth, updated_at = now() where id = a.id;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, checker_id, status, narration)
  values (v_key, encode(digest(v_key || '|' || v_worth::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'SHR-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'share_refund', v_worth, a.balance, a.balance + v_worth, 'Internal', c.asked_by, auth.uid(), 'Completed',
    v_n || case v_n when 1 then ' share' else ' shares' end || ' used for loan ' || v_no);
  v_pay := least(v_worth, l.outstanding_balance + l.interest_owed + l.penalty_owed);
  update public.loan_collections set status = 'Taken', taken = v_pay, shares_taken = v_n, decided_by = auth.uid(), decided_at = now(), note = p_note where id = c.id;
  perform public.post_loan_repayment('collect:' || c.id || ':loan', l.id, v_pay, auth.uid());
  select * into l from public.loans where id = l.id; v_left := public.shares_held(c.member_id);
  perform public.tell_member((select user_id from public.members where id = c.member_id), 'loan', 'Your shares paid your loan', v_n || case v_n when 1 then ' share' else ' shares' end || ' worth ETB ' || to_char(v_worth, 'FM999,999,999,990.00') || ' paid ETB ' || to_char(v_pay, 'FM999,999,999,990.00') || ' of loan ' || v_no || '.'
    || case when v_worth > v_pay then ' ETB ' || to_char(v_worth - v_pay, 'FM999,999,999,990.00') || ' is in account ' || a.account_number || '.' else '' end || ' You have ' || v_left || case v_left when 1 then ' share' else ' shares' end || ' now.'
    || case when v_left < v_min then ' A member needs ' || v_min || '. Please talk to your branch.' else '' end, l.id);
  if c.asked_by <> auth.uid() then perform public.notify_users(array[c.asked_by], 'result', 'Shares used for a late loan', v_no || ': ' || v_n || case v_n when 1 then ' share' else ' shares' end || ', ETB ' || to_char(v_pay, 'FM999,999,999,990.00'), l.id); end if;
  return jsonb_build_object('status', 'Taken', 'taken', v_pay, 'shares', v_n, 'over', v_worth - v_pay, 'loan', l.status, 'left', public.loan_all_owed(l));
end $$;

/* ---------- earlier functions, with the two changes ---------- */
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
      from public.accounts x join public.members mm on mm.id = x.member_id and mm.kyc_status = 'verified'
      left join lateral (select sum(s.v) filter (where s.created_at >= z) as later,
          sum(s.v * (s.day - v_start)) filter (where s.created_at < z) as missing
        from (select created_at, day, case side when 'Credit' then amount else -amount end as v from public.ledger_lines
          where account_id = x.id and class = 'Liability' and created_at >= a) s) m on true
      where x.status in ('Verified', 'Debit Suspension')) q
    where round(q.days * q.interest_rate / 100 / 365, 2) > 0;
  else
    insert into public.posting_lines(run_id, account_id, base, amount)
    select v_id, s.account_id, sum(s.total_amount), round(sum(s.total_amount) * p_rate / 100, 2)
    from public.shares s join public.accounts x on x.id = s.account_id and x.status in ('Verified', 'Debit Suspension')
    join public.members mm on mm.id = s.member_id and mm.kyc_status = 'verified'
    where s.status = 'Verified' and s.created_at < z group by s.account_id having round(sum(s.total_amount) * p_rate / 100, 2) > 0;
  end if;
  if not found then raise exception 'There is nothing to pay for this period' using errcode = '22023'; end if;
  update public.posting_runs set (members, total) = (select count(*), sum(amount) from public.posting_lines where run_id = v_id) where id = v_id;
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
  for l in select * from public.posting_lines where run_id = r.id order by account_id loop
    select * into a from public.accounts where id = l.account_id for update;
    -- An account that was suspended or closed after the list was made is left out and counted.
    if a.status not in ('Verified', 'Debit Suspension') or not exists (select 1 from public.members where id = a.member_id and kyc_status = 'verified') then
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

CREATE OR REPLACE FUNCTION public.posting_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.can_prepare_postings() then raise exception 'Your access does not include interest and dividends' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(q) order by q.prepared_at desc) from (select r.id, r.kind, r.period, case r.kind when 'dividend' then public.dividend_label(r.period, coalesce(r.period_end, (r.period + interval '1 year')::date)) end as period_name, r.rate, r.status, r.members, r.total, r.skipped, r.prepared_at,
    p.full_name as prepared_by, v.full_name as reviewed_by, public.is_super_admin() and r.status = 'Pending' as can_review, coalesce(r.prepared_by = public.second_person(), false) as own
    from public.posting_runs r left join public.profiles p on p.id = r.prepared_by left join public.profiles v on v.id = r.reviewed_by order by r.prepared_at desc limit 60) q), '[]');
end; $function$;

create or replace function public.collect_options(p_loan uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype; r jsonb; v_days integer;
begin
  perform public.require_staff();
  select * into l from public.loans where id = p_loan;
  if not found or not public.can_ask_write_off(l.branch_id) then raise exception 'This loan is not in your branch' using errcode = '42501'; end if;
  select loan_collect into r from public.org_settings where id; v_days := (public.loan_late(l)->>'days')::integer;
  return jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', (select full_name from public.members where id = l.member_id), 'owed', public.loan_all_owed(l),
    'overdue', case when l.status = 'Written off' then public.loan_all_owed(l) else (public.loan_late(l)->>'overdue')::numeric end, 'late', v_days, 'days', (r->>'days')::integer, 'notice', (r->>'notice')::integer,
    'ready', l.status = 'Written off' or (l.status = 'Active' and v_days >= greatest((r->>'days')::integer, 1)), 'from', public.business_today() + (r->>'notice')::integer,
    'shares', public.shares_to_use(l, true) || jsonb_build_object('asked', exists (select 1 from public.loan_collections c where c.loan_id = l.id and c.shares is not null and c.status = 'Waiting')),
    'sources', coalesce((select jsonb_agg(jsonb_build_object('member', m.full_name, 'number', m.member_number, 'guarantee', s.g, 'left', s.v_left, 'waiting', s.v_wait, 'accounts',
        coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category, 'free', least(public.collectable(l.id, a), coalesce(s.v_left - s.v_wait, 999999999999)),
            'locked', a.matures_on > public.business_today(), 'asked', exists (select 1 from public.loan_collections c where c.loan_id = l.id and c.account_id = a.id and c.shares is null and c.status = 'Waiting')) order by a.created_at)
          from public.accounts a where a.member_id = m.id and a.status <> 'Closed'), '[]')) order by s.g is not null, m.full_name)
      from (select l.member_id as who, null::uuid as g, null::numeric as v_left, 0::numeric as v_wait
        union all select x.guarantor_id, x.id, x.amount - x.collected, coalesce((select sum(c.amount) from public.loan_collections c where c.guarantee_id = x.id and c.status = 'Waiting'), 0)
          from public.loan_guarantees x where x.loan_id = l.id and x.kind = 'member' and x.status = 'Accepted' and x.amount > x.collected) s join public.members m on m.id = s.who), '[]'));
end $$;

create or replace function public.ask_collection(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; a public.accounts%rowtype; g public.loan_guarantees%rowtype; m public.members%rowtype; r jsonb; v_amount numeric; v_reason text := btrim(coalesce(p->>'reason', '')); v_left numeric; v_from date; v_id uuid; v_no text; v_who text;
begin
  if p ? 'shares' then return public.ask_share_collection(p); end if;
  perform public.require_staff();
  select * into l from public.loans where id = nullif(p->>'loan', '')::uuid for update;
  if not found or not public.can_ask_write_off(l.branch_id) then raise exception 'This loan is not in your branch' using errcode = '42501'; end if;
  if l.status not in ('Active', 'Written off') then raise exception 'This loan is not open any more' using errcode = '22023'; end if;
  select loan_collect into r from public.org_settings where id;
  if l.status = 'Active' and (public.loan_late(l)->>'days')::integer < greatest((r->>'days')::integer, 1) then
    raise exception 'Savings can be used when the loan is % days late. It is % days late now', greatest((r->>'days')::integer, 1), public.loan_late(l)->>'days' using errcode = '22023'; end if;
  select * into a from public.accounts where id = nullif(p->>'account', '')::uuid;
  if a.id is null then raise exception 'Choose the account' using errcode = '22023'; end if;
  if a.member_id <> l.member_id then
    select * into g from public.loan_guarantees where loan_id = l.id and guarantor_id = a.member_id and kind = 'member' and status = 'Accepted' for update;
    if not found then raise exception 'This member does not guarantee the loan' using errcode = '22023'; end if;
  end if;
  perform public.not_my_guarantee(array[l.member_id, a.member_id]);
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' or (p->>'amount')::numeric <= 0 then raise exception 'Enter the amount' using errcode = '22023'; end if;
  if length(v_reason) not between 10 and 500 then raise exception 'Write what was tried to collect the money, 10 letters or more' using errcode = '22023'; end if;
  if exists (select 1 from public.loan_collections where loan_id = l.id and account_id = a.id and shares is null and status = 'Waiting') then raise exception 'A request for this account is already waiting' using errcode = '22023'; end if;
  v_amount := (p->>'amount')::numeric;
  v_left := least(public.collectable(l.id, a), public.loan_all_owed(l) - coalesce((select sum(amount) from public.loan_collections where loan_id = l.id and status = 'Waiting'), 0),
    case when g.id is not null then g.amount - g.collected - coalesce((select sum(amount) from public.loan_collections where guarantee_id = g.id and status = 'Waiting'), 0) end);
  if v_amount > v_left then raise exception 'Up to ETB % can be taken from this account for this loan', to_char(greatest(v_left, 0), 'FM999,999,999,990.00') using errcode = '22023'; end if;
  v_from := public.business_today() + (r->>'notice')::integer;
  insert into public.loan_collections(loan_id, branch_id, guarantee_id, member_id, account_id, amount, reason, take_from, asked_by) values (l.id, l.branch_id, g.id, a.member_id, a.id, v_amount, v_reason, v_from, auth.uid()) returning id into v_id;
  select * into m from public.members where id = a.member_id; v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); v_who := (select full_name from public.members where id = l.member_id);
  perform public.tell_member(m.user_id, 'loan', case when g.id is null then 'Your savings may be used for your loan' else 'Your guarantee may be used' end,
    case when g.id is null then 'Loan ' || v_no || ' is not repaid.' else 'The loan of ' || v_who || ' that you guarantee is not repaid.' end || ' On ' || to_char(v_from, 'DD Mon YYYY') || ' or later, ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' can be taken from account ' || a.account_number || '. This does not happen if the late payments are made before that day. Your branch can answer questions.', l.id);
  if g.id is not null then
    perform public.tell_member((select user_id from public.members where id = l.member_id), 'loan', 'Your guarantor may have to pay', 'Loan ' || v_no || ' is not repaid. On ' || to_char(v_from, 'DD Mon YYYY') || ' or later, the savings of ' || m.full_name || ' can be used for it. Please pay before that day.', l.id);
  end if;
  perform public.notify_users(case when public.general_manager_of(l.branch_id) is null then array(select id from public.profiles where role = 'super_admin' and account_status = 'active') else array[public.general_manager_of(l.branch_id)] end,
    'waiting_loan', 'Savings to use for a late loan', v_no || ', ' || v_who || ': ETB ' || to_char(v_amount, 'FM999,999,999,990.00') || ' from ' || case when g.id is null then 'the borrower' else 'the guarantor ' || m.full_name end || '. You can decide from ' || to_char(v_from, 'DD Mon YYYY') || ' on.', l.id);
  return jsonb_build_object('id', v_id, 'from', v_from, 'app', m.user_id is not null, 'phone', m.phone, 'name', m.full_name);
end $$;

create or replace function public.decide_collection(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.loan_collections%rowtype; l public.loans%rowtype; a public.accounts%rowtype; b public.accounts%rowtype; g public.loan_guarantees%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v numeric(14,2); v_no text; v_hash text; v_tx uuid; v_user uuid; v_who text;
begin
  perform public.require_staff();
  -- The loan first, then the request: the same order as everywhere else.
  select x.* into l from public.loans x join public.loan_collections y on y.loan_id = x.id where y.id = p_id for update of x;
  select * into c from public.loan_collections where id = p_id for update;
  if c.id is null or not (public.may_decide_collection(c.branch_id) or (p_yes is false and c.asked_by = auth.uid())) then raise exception 'The General Manager of the branch decides about this' using errcode = '42501'; end if;
  if c.status <> 'Waiting' then raise exception 'This was already decided' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse' using errcode = '22023'; end if;
  if length(v_note) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  perform public.not_my_guarantee(array[l.member_id, c.member_id]);
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); select user_id into v_user from public.members where id = c.member_id; select full_name into v_who from public.members where id = l.member_id;
  if not p_yes then
    if coalesce(length(v_note), 0) < 5 then raise exception 'Write why, 5 letters or more' using errcode = '22023'; end if;
    update public.loan_collections set status = 'Refused', decided_by = auth.uid(), decided_at = now(), note = v_note where id = c.id;
    perform public.tell_member(v_user, 'loan', case when c.shares is null then 'Your savings are not used' else 'Your shares are not used' end, case when c.shares is null then 'The money for loan ' || v_no || ' will not be taken from your account now.' else 'Your shares will not be used for loan ' || v_no || ' now.' end, l.id);
    if c.asked_by <> auth.uid() then perform public.notify_users(array[c.asked_by], 'result', case when c.shares is null then 'Savings are not used' else 'Shares are not used' end, v_no || '. ' || v_note, l.id); end if;
    return jsonb_build_object('status', 'Refused');
  end if;
  if c.asked_by = public.second_person() then raise exception 'You asked for this, so another person must approve it' using errcode = '42501'; end if;
  if c.take_from > public.business_today() then raise exception 'The member has time until %. You can approve from that day on', to_char(c.take_from, 'DD Mon YYYY') using errcode = '22023'; end if;
  if l.status not in ('Active', 'Written off') then raise exception 'This loan is not open any more' using errcode = '22023'; end if;
  if l.status = 'Active' then
    if (public.loan_late(l)->>'days')::integer < 1 then raise exception 'This loan is not late any more. Refuse the request' using errcode = '22023'; end if;
    perform public.accrue_loan(l.id); select * into l from public.loans where id = l.id;
  end if;
  if c.shares is not null then return public.use_shares(c, v_note); end if;
  if c.guarantee_id is not null then
    select * into g from public.loan_guarantees where id = c.guarantee_id for update;
    if g.status <> 'Accepted' then raise exception 'This guarantee was released' using errcode = '22023'; end if;
  end if;
  perform 1 from public.accounts where id in (c.account_id, l.account_id) order by id for update;
  select * into a from public.accounts where id = c.account_id; select * into b from public.accounts where id = l.account_id;
  -- The amounts of today: the member may have paid or used money since the request.
  v := least(c.amount, l.outstanding_balance + l.interest_owed + l.penalty_owed, public.collectable(l.id, a), case when g.id is not null then g.amount - g.collected end);
  if v <= 0 then raise exception 'Nothing can be taken from this account now. Refuse the request' using errcode = '22023'; end if;
  if a.id <> b.id then
    perform set_config('vertex.collect', c.id::text, true);
    v_hash := encode(digest(a.id::text || '|' || b.id::text || '|' || v::text, 'sha256'), 'hex');
    update public.accounts set balance = a.balance - v, updated_at = now() where id = a.id;
    update public.accounts set balance = b.balance + v, updated_at = now() where id = b.id;
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, checker_id, status, narration)
    values ('collect:' || c.id || ':dr', v_hash, a.id, a.member_id, a.branch_id, 'TRF-DR-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'transfer', v, a.balance, a.balance - v, 'Internal', c.asked_by, auth.uid(), 'Completed',
      case when g.id is null then 'Used for loan ' || v_no else 'Guarantee used for loan ' || v_no end);
    insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, checker_id, status, narration)
    values ('collect:' || c.id || ':cr', v_hash, b.id, b.member_id, b.branch_id, 'TRF-CR-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'transfer', v, b.balance, b.balance + v, 'Internal', c.asked_by, auth.uid(), 'Completed',
      case when g.id is null then 'Own savings for loan ' || v_no else 'Paid by the guarantor for loan ' || v_no end) returning id into v_tx;
    perform set_config('vertex.collect', '', true);
  end if;
  if g.id is not null then update public.loan_guarantees set collected = collected + v where id = g.id; end if;
  update public.loan_collections set status = 'Taken', taken = v, transfer_id = v_tx, decided_by = auth.uid(), decided_at = now(), note = v_note where id = c.id;
  perform public.post_loan_repayment('collect:' || c.id || ':loan', l.id, v, auth.uid());
  select * into l from public.loans where id = l.id;
  perform public.tell_member(v_user, 'loan', case when g.id is null then 'Your savings paid your loan' else 'Your guarantee was used' end, 'ETB ' || to_char(v, 'FM999,999,999,990.00') || ' was taken from account ' || a.account_number || ' for ' || case when g.id is null then 'loan ' || v_no else 'the loan of ' || v_who end || '.'
    || case when g.id is not null and l.status <> 'Closed' then ' You still guarantee ETB ' || to_char(least(g.amount - g.collected - v, l.outstanding_balance), 'FM999,999,999,990.00') || '.' else '' end, l.id);
  if g.id is not null then perform public.tell_member((select user_id from public.members where id = l.member_id), 'loan', 'Your guarantor paid for you', 'ETB ' || to_char(v, 'FM999,999,999,990.00') || ' of the savings of ' || (select full_name from public.members where id = c.member_id) || ' was used for loan ' || v_no || '.', l.id); end if;
  if c.asked_by <> auth.uid() then perform public.notify_users(array[c.asked_by], 'result', 'Savings used for a late loan', v_no || ': ETB ' || to_char(v, 'FM999,999,999,990.00'), l.id); end if;
  return jsonb_build_object('status', 'Taken', 'taken', v, 'loan', l.status, 'left', public.loan_all_owed(l));
end $$;

create or replace function public.collection_list() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_super boolean := public.is_super_admin(); v_mine uuid[] := public.my_gm_branches();
begin
  perform public.require_staff();
  return coalesce((select jsonb_agg(q.j order by q.w desc, q.at desc) from (select c.status = 'Waiting' as w, c.asked_at as at, jsonb_build_object('id', c.id, 'loan_id', l.id, 'loan', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'borrower', b.full_name, 'member', m.full_name, 'number', m.member_number, 'phone', m.phone,
      'app', m.user_id is not null, 'guarantor', c.guarantee_id is not null, 'account', a.account_number, 'amount', c.amount, 'taken', c.taken, 'reason', c.reason, 'from', c.take_from, 'due', c.take_from <= public.business_today(), 'status', c.status, 'note', c.note,
      'shares', c.shares, 'shares_taken', c.shares_taken, 'free', case when c.status <> 'Waiting' then null when c.shares is null then public.collectable(l.id, a) else (u.s->>'worth')::numeric end,
      'can_shares', least(c.shares, (u.s->>'can')::integer), 'savings_first', coalesce((u.s->>'covered')::boolean, false), 'owed', public.loan_all_owed(l), 'late', l.status = 'Written off' or (public.loan_late(l)->>'days')::integer > 0, 'by', p1.full_name, 'at', c.asked_at, 'decided_by', p2.full_name, 'decided_at', c.decided_at,
      'can', c.status = 'Waiting' and public.may_decide_collection(c.branch_id), 'mine', c.asked_by = public.second_person(), 'own', c.asked_by = auth.uid()) as j
    from public.loan_collections c join public.loans l on l.id = c.loan_id join public.members b on b.id = l.member_id join public.members m on m.id = c.member_id join public.accounts a on a.id = c.account_id
      left join public.profiles p1 on p1.id = c.asked_by left join public.profiles p2 on p2.id = c.decided_by
      left join lateral (select public.shares_to_use(l, false) as s where c.status = 'Waiting' and c.shares is not null) u on true
    where v_super or c.branch_id = any(v_mine) or public.can_ask_write_off(c.branch_id) order by (c.status = 'Waiting') desc, c.asked_at desc limit 200) q), '[]');
end $$;

create or replace function public.save_loan_collect(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'days', '') !~ '^[0-9]{1,4}$' or (p->>'days')::integer < 1 then raise exception 'Enter how many days late the loan must be, 1 or more' using errcode = '22023'; end if;
  if coalesce(p->>'notice', '') !~ '^[0-9]{1,3}$' or (p->>'notice')::integer > 365 then raise exception 'The notice can be 0 to 365 days' using errcode = '22023'; end if;
  update public.org_settings set loan_collect = jsonb_build_object('days', (p->>'days')::integer, 'notice', (p->>'notice')::integer,
    'shares', coalesce((p->>'shares')::boolean, (loan_collect->>'shares')::boolean, true), 'keep_min', coalesce((p->>'keep_min')::boolean, (loan_collect->>'keep_min')::boolean, true)), updated_by = auth.uid(), updated_at = now() where id;
end $$;

create or replace function public.collections_follow_loan() returns trigger language plpgsql security definer set search_path = public as $$
declare c record;
begin
  for c in update public.loan_collections set status = 'Ended', note = 'The loan is repaid', decided_at = now() where loan_id = new.id and status = 'Waiting' returning member_id, shares loop
    perform public.tell_member((select user_id from public.members where id = c.member_id), 'loan', case when c.shares is null then 'Your savings are not used' else 'Your shares are not used' end, case when c.shares is null then 'The loan is repaid, so no money is taken from your account.' else 'The loan is repaid, so you keep your shares.' end, new.id);
  end loop;
  return null;
end $$;

create or replace function public.late_loans()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'member', m.full_name,
      'member_number', m.member_number, 'phone', m.phone, 'outstanding', l.outstanding_balance, 'penalty', public.loan_penalty_due(l), 'extensions', l.extensions, 'late', q.late,
      'steps', coalesce((select jsonb_agg(jsonb_build_object('step', s.step, 'note', s.note, 'at', s.created_at, 'by', p.full_name) order by s.created_at)
        from public.loan_steps s left join public.profiles p on p.id = s.created_by where s.loan_id = l.id), '[]')) order by (q.late->>'days')::integer desc)
    from public.loans l join public.members m on m.id = l.member_id cross join lateral (select public.loan_late(l) late) q
    where l.status = 'Active' and (public.can_ask_write_off(l.branch_id) or l.branch_id = any((select public.my_gm_branches())::uuid[])) and (q.late->>'days')::integer > 0), '[]');
end; $$;

revoke all on function public.dividend_period(date), public.dividend_label(date, date), public.dividend_years(), public.shares_to_use(public.loans, boolean), public.ask_share_collection(jsonb), public.use_shares(public.loan_collections, text) from public, anon, authenticated;
grant execute on function public.dividend_years() to authenticated;
