-- Instant credit by performance. The credit score puts a member on a step of a ladder, and every step has its limit.
-- Each loan repaid on time lifts the member one step (up to "rise" steps above the score), each loan repaid late lowers one step.
-- Nobody jumps: without a repaid loan the "start" step is the highest, and the next step opens after a loan of at least half of
-- the limit was repaid on time. "days" is how long a loan must run before it counts (0: at once).
-- The ladder is a setting (Admin, Transactions). The amounts are starting values; management decides about them.
alter table public.org_settings alter column instant_credit set default
  '{"on": true, "rate": 9.5, "smallest": 100, "rise": 2, "start": 3, "days": 0, "steps": [[0, 1000], [250, 2000], [400, 3000], [500, 5000], [600, 10000], [700, 25000], [850, 50000]]}'::jsonb;
update public.org_settings set instant_credit = jsonb_build_object('on', coalesce(instant_credit->'on', 'true'), 'rate', coalesce(instant_credit->'rate', '9.5'), 'smallest', 100, 'rise', 2, 'start', 3, 'days', 0,
  'steps', '[[0, 1000], [250, 2000], [400, 3000], [500, 5000], [600, 10000], [700, 25000], [850, 50000]]'::jsonb) where not instant_credit ? 'steps';

/* ---------- was the loan ever paid late? Empty: closed before this update, so it does not count ---------- */
alter table public.loans add column if not exists paid_late boolean, add column if not exists paid_off_on date;
create or replace function public.mark_paid_late()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.paid_late := coalesce(old.paid_late, false) or old.status = 'Written off' or (public.loan_late(old)->>'overdue')::numeric > 0;
  new.paid_off_on := case when new.outstanding_balance <= 0 then public.business_today() end;
  return new;
end; $$;
drop trigger if exists trg_mark_paid_late on public.loans;
create trigger trg_mark_paid_late before update of outstanding_balance on public.loans for each row
  when (new.outstanding_balance < old.outstanding_balance and old.status in ('Active', 'Written off')) execute function public.mark_paid_late();

/* ---------- the step and the limit ---------- */
create or replace function public.instant_step(p_member uuid, p_points integer, p_reason text, p_owed numeric)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.org_settings%rowtype; c jsonb; v_reason text; v_good integer; v_late integer; v_base integer; v_step integer; v_n integer; v_lift integer; v_most numeric; v_ceiling integer; v_need numeric; v_top numeric; v_cap numeric; v_next jsonb;
begin
  select * into o from public.org_settings where id;
  c := o.instant_credit;
  if not o.app_auto or not (c->>'on')::boolean then return null; end if;
  v_reason := case when p_reason in ('account', 'id', 'late') then p_reason when exists (select 1 from public.loans where member_id = p_member and status = 'Written off') then 'late' end;
  select count(*) filter (where not paid_late and paid_off_on - disbursed_on >= (c->>'days')::integer), count(*) filter (where paid_late),
      coalesce(max(principal) filter (where not paid_late and paid_off_on - disbursed_on >= (c->>'days')::integer), 0)
    into v_good, v_late, v_most from public.loans where member_id = p_member and status = 'Closed';
  v_n := jsonb_array_length(c->'steps');
  select count(*) into v_base from jsonb_array_elements(c->'steps') s where (s->>0)::numeric <= coalesce(p_points, 0);
  v_lift := least((c->>'rise')::integer, v_good - v_late);
  select greatest((c->>'start')::integer, count(*) + 1) into v_ceiling from jsonb_array_elements(c->'steps') s where (s->>1)::numeric <= 2 * v_most;
  v_step := greatest(1, least(v_n, v_base + v_lift, v_ceiling));
  v_cap := coalesce((o.credit_rules->>'max_limit')::numeric, 'Infinity');
  v_top := least(v_cap, (c->'steps'->(v_step - 1)->>1)::numeric);
  -- What the member can do to come higher: repay on time, or raise the score when the lift is used up.
  if v_step < v_n and (c->'steps'->v_step->>1)::numeric <= v_cap then
    -- The smallest loan that opens the next step, when the ceiling is reached.
    if v_step = v_ceiling then v_need := ceil(v_top / 200) * 100; end if;
    v_next := jsonb_build_object('limit', (c->'steps'->v_step->>1)::numeric, 'by', case when v_base + v_lift > v_step or v_lift < (c->>'rise')::integer then 'repay' else 'score' end, 'amount', v_need, 'points', case when v_base < v_n then (c->'steps'->v_base->>0)::integer end);
  end if;
  return jsonb_build_object('limit', case when v_reason is null then greatest(0, floor((v_top - coalesce(p_owed, 0)) / 100) * 100) else 0 end, 'reason', v_reason, 'rate', (c->>'rate')::numeric,
    'smallest', (c->>'smallest')::numeric, 'step', v_step, 'steps', v_n, 'top', v_top, 'next', v_next, 'on_time', v_good, 'late', v_late);
end; $$;

create or replace function public.instant_limit(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare q record;
begin
  select * into q from public.credit_rows(null, p_member) limit 1;
  return public.instant_step(p_member, q.points, case when q.member_id is null then 'account' else q.reason end, q.owed);
end; $$;
revoke all on function public.instant_step(uuid, integer, text, numeric), public.instant_limit(uuid), public.mark_paid_late() from public, anon, authenticated;

/* ---------- the member hears about the new limit when a loan is repaid ---------- */
create or replace function public.tell_new_limit()
returns trigger language plpgsql security definer set search_path = public as $$
declare c jsonb := public.instant_limit(new.member_id); v_user uuid;
begin
  if c is null or c->>'reason' is not null or (c->>'limit')::numeric < (c->>'smallest')::numeric then return null; end if;
  select user_id into v_user from public.members where id = new.member_id;
  perform public.tell_member(v_user, 'loan', case when new.paid_late then 'Loan repaid' else 'Loan repaid on time' end,
    'You can take instant credit up to ETB ' || to_char((c->>'limit')::numeric, 'FM999,999,999,990') || ' now. Step ' || (c->>'step') || ' of ' || (c->>'steps') || '.'
    || case when new.paid_late then ' This loan was late at least once. Loans repaid on time raise your limit.' else '' end, new.id);
  return null;
end; $$;
revoke all on function public.tell_new_limit() from public, anon, authenticated;
drop trigger if exists trg_tell_new_limit on public.loans;
create trigger trg_tell_new_limit after update of status on public.loans for each row
  when (new.status = 'Closed' and old.status = 'Active') execute function public.tell_new_limit();

/* ---------- staff see the step in Member Performance ---------- */
create or replace function public.member_credit(p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch);
begin
  if not public.balances_visible() then raise exception 'Balances are hidden for your access' using errcode = '42501'; end if;
  if not (select (credit_rules->>'on')::boolean from public.org_settings where id) then return null; end if;
  return (select coalesce(jsonb_object_agg(q.member_id, to_jsonb(q) - 'member_id' - 'savings' - 'owed' || jsonb_build_object('instant', public.instant_step(q.member_id, q.points, q.reason, q.owed))), '{}') from public.credit_rows(b, null) q);
end; $$;

/* ---------- settings ---------- */
create or replace function public.save_app_auto(p_on boolean, p_credit jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare k text; s jsonb; v_steps jsonb := '[]'; v_points numeric := -1; v_limit numeric := 0; v_num constant text := '^[0-9]{1,9}(\.[0-9]{1,2})?$';
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if p_on is null or jsonb_typeof(p_credit->'on') is distinct from 'boolean' then raise exception 'Choose on or off' using errcode = '22023'; end if;
  foreach k in array array['smallest', 'rise', 'start', 'days', 'rate'] loop
    if coalesce(p_credit->>k, '') !~ v_num then raise exception 'Fill in the smallest amount, the steps and the interest of instant credit' using errcode = '22023'; end if;
  end loop;
  if (p_credit->>'rate')::numeric > 100 then raise exception 'The interest is 0 to 100 percent a year' using errcode = '22023'; end if;
  if (p_credit->>'rise')::numeric not in (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10) then raise exception 'A good payer can rise 0 to 10 steps' using errcode = '22023'; end if;
  if (p_credit->>'start')::numeric not in (1, 2, 3, 4, 5, 6, 7, 8, 9, 10) then raise exception 'The highest step without a repaid loan is 1 to 10' using errcode = '22023'; end if;
  if (p_credit->>'days')::numeric > 365 or (p_credit->>'days')::numeric <> trunc((p_credit->>'days')::numeric) then raise exception 'The days before a loan counts are 0 to 365' using errcode = '22023'; end if;
  if (p_credit->>'smallest')::numeric < 100 or (p_credit->>'smallest')::numeric % 100 <> 0 then raise exception 'The smallest instant credit is ETB 100 or more, in hundreds' using errcode = '22023'; end if;
  if jsonb_typeof(p_credit->'steps') is distinct from 'array' or jsonb_array_length(p_credit->'steps') not between 1 and 10 then raise exception 'Instant credit needs 1 to 10 steps' using errcode = '22023'; end if;
  for s in select * from jsonb_array_elements(p_credit->'steps') loop
    if coalesce(s->>0, '') !~ '^[0-9]{1,4}$' or coalesce(s->>1, '') !~ '^[0-9]{1,9}$' then raise exception 'Fill in the points and the limit of every step' using errcode = '22023'; end if;
    if v_points < 0 and (s->>0)::numeric <> 0 then raise exception 'The first step starts at 0 points' using errcode = '22023'; end if;
    if (s->>0)::numeric <= v_points or (s->>0)::numeric > 1000 or (s->>1)::numeric <= v_limit then raise exception 'Every step needs more points and a higher limit than the one before, up to 1,000 points' using errcode = '22023'; end if;
    v_points := (s->>0)::numeric; v_limit := (s->>1)::numeric; v_steps := v_steps || jsonb_build_array(jsonb_build_array(v_points, v_limit));
  end loop;
  if (v_steps->0->>1)::numeric < (p_credit->>'smallest')::numeric then raise exception 'The limit of the first step cannot be below the smallest amount' using errcode = '22023'; end if;
  update public.org_settings set app_auto = p_on, instant_credit = jsonb_build_object('on', p_credit->'on', 'rate', (p_credit->>'rate')::numeric, 'smallest', (p_credit->>'smallest')::numeric, 'rise', trunc((p_credit->>'rise')::numeric), 'start', trunc((p_credit->>'start')::numeric), 'days', trunc((p_credit->>'days')::numeric), 'steps', v_steps),
    updated_by = auth.uid(), updated_at = now() where id;
end; $$;

/* ---------- taking it: the smallest amount is a setting, and the loan keeps the step it was given on ---------- */
create or replace function public.take_instant_credit(p jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.members%rowtype; a public.accounts%rowtype; l public.loans%rowtype; t public.transactions%rowtype; c jsonb; v_amount numeric; v_months integer; v_key text; v_gate text; v_to text := coalesce(p->>'payout', ''); v_tx uuid; v_ref text; v_amt text;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if not found then raise exception 'Your sign-in is not linked to a member record yet. Please contact your branch' using errcode = '42501'; end if;
  if coalesce(p->>'key', '') !~ '^[A-Za-z0-9-]{8,40}$' then raise exception 'Please try again' using errcode = '22023'; end if;
  v_key := 'instant:' || m.id || ':' || (p->>'key');
  select * into t from public.transactions where idempotency_key = v_key;
  if found then return jsonb_build_object('tx_ref', t.tx_ref, 'amount', t.amount); end if;  -- the app asks again after a lost connection
  c := public.instant_limit(m.id);
  if c is null then raise exception 'Instant credit is switched off at the moment. Apply for a loan instead' using errcode = '22023'; end if;
  if c->>'reason' is not null then raise exception '%', case c->>'reason' when 'late' then 'Pay the late loan first' when 'id' then 'Your membership is not open yet' else 'Open your savings account first' end using errcode = '22023'; end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,9}$' or (p->>'amount')::numeric < (c->>'smallest')::numeric then raise exception 'The smallest instant credit is ETB %', to_char((c->>'smallest')::numeric, 'FM999,999,990') using errcode = '22023'; end if;
  v_amount := (p->>'amount')::numeric;
  if v_amount > (c->>'limit')::numeric then raise exception 'You can take up to ETB % now', to_char((c->>'limit')::numeric, 'FM999,999,999,990') using errcode = '22023'; end if;
  if coalesce(p->>'months', '') not in ('1', '3', '6', '12') then raise exception 'Choose 1, 3, 6 or 12 months' using errcode = '22023'; end if;
  v_months := (p->>'months')::integer;
  if p->>'provider' not in ('TB', 'CBE', 'CB') or p->>'provider' is null or v_to !~ (case p->>'provider' when 'CB' then '^[0-9]{13}$' else '^0[79][0-9]{8}$' end) then raise exception 'Check the phone or account number' using errcode = '22023'; end if;
  select * into a from public.accounts where member_id = m.id and status = 'Verified' and category <> 'Time Deposit' order by category <> 'Compulsory Saving', created_at limit 1 for update;
  if not found then raise exception 'You have no open savings account. Please contact your branch' using errcode = '22023'; end if;
  v_gate := public.payment_channel(p->>'provider');

  perform set_config('vertex.app_service', m.id::text, true);
  -- requested_by stays empty: nobody of the staff entered or approved it.
  insert into public.loans(member_id, account_id, branch_id, product_type, principal, interest_rate, term_months, outstanding_balance, status, purpose, policy_notes, requested_by, from_app)
  values (m.id, a.id, a.branch_id, 'Instant Credit', v_amount, (c->>'rate')::numeric, v_months, v_amount, 'Approved', 'Instant credit from the app', jsonb_build_array('Given by the app within the instant credit limit, without a committee. Step ' || (c->>'step') || ' of ' || (c->>'steps') || ', limit ETB ' || to_char((c->>'top')::numeric, 'FM999,999,999,990')), null, true) returning * into l;
  update public.accounts set balance = a.balance + v_amount, updated_at = now() where id = a.id;
  update public.loans set status = 'Active', disbursement_gateway = 'Internal', paid_out = v_amount where id = l.id returning * into l;
  v_ref := 'LN-' || upper(substr(gen_random_uuid()::text, 1, 8));
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
  values (v_key, encode(digest(l.id::text || '|' || v_amount::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, v_ref, 'loan_disbursement', v_amount, a.balance, a.balance + v_amount, 'Internal', null, 'Completed',
    'Instant credit. ' || v_gate || ' of the member: ****' || right(v_to, 4)) returning id into v_tx;
  insert into public.loan_payouts(loan_id, tx_id, part_no, amount, paid_on, month_no) values (l.id, v_tx, 1, v_amount, public.business_today(), 0);
  perform set_config('vertex.app_service', '', true);
  l.loan_number := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8)));

  v_amt := to_char(v_amount, 'FM999,999,999,990.00');
  perform public.tell_member(m.user_id, 'loan', 'Instant credit received', 'ETB ' || v_amt || ' is in account ****' || right(a.account_number, 4) || '. Loan ' || l.loan_number || ', ' || v_months || case when v_months = 1 then ' month' else ' months' end || '. Ref ' || v_ref || '.', l.id);
  perform public.notify_users(public.staff_who_can('loans.process_branch', a.branch_id), 'waiting_loan', 'Instant credit taken in the app', m.full_name || ', ETB ' || v_amt || ' (' || l.loan_number || '). Paid out by the app, nothing to approve.', l.id);
  return jsonb_build_object('tx_ref', v_ref, 'amount', v_amount, 'loan', l.loan_number);
end; $$;
