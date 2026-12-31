-- Two changes of a running loan. Top-up: more money on the same loan, in the order of every loan: credit committee, General Manager, Finance pays out.
-- Waiving: interest or penalty the member still owes is forgiven, after another person agrees. The loan itself is never forgiven here; that is a write-off.
-- Interest and penalty are income only when they are paid, so forgiving them needs no entry in the ledger.
-- Idempotent: safe to re-run.

-- min_paid: percent of the loan paid back before a top-up. max_months: the most months a top-up can add. fees: the percent charges of a payout are taken from the new money too.
alter table public.org_settings add column if not exists topup_rules jsonb not null default '{"on": true, "min_paid": 25, "max_months": 12, "fees": true}';
-- gm_above: forgiving more than this needs the General Manager.
alter table public.org_settings add column if not exists waive_rules jsonb not null default '{"on": true, "gm_above": 5000}';

create table if not exists public.loan_topups (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'TOP-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  loan_id uuid not null references public.loans(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  months integer not null default 0 check (months between 0 and 120),
  purpose text not null check (length(btrim(purpose)) between 5 and 300),
  owed numeric(14,2) not null,
  policy_notes jsonb not null default '[]',
  status text not null default 'Committee' check (status in ('Committee', 'Manager', 'Approved', 'Paid', 'Rejected', 'Ended')),
  requested_by uuid references public.profiles(id) on delete set null default auth.uid(),
  requested_at timestamptz not null default now(),
  gm_by uuid references public.profiles(id) on delete set null,
  gm_at timestamptz,
  paid numeric(14,2) not null default 0,
  closed_by uuid references public.profiles(id) on delete set null,
  closed_at timestamptz,
  note text
);
create unique index if not exists idx_loan_topups_one on public.loan_topups(loan_id) where status in ('Committee', 'Manager', 'Approved');
create index if not exists idx_loan_topups_branch on public.loan_topups(branch_id, status);
create table if not exists public.loan_topup_votes (
  topup_id uuid not null references public.loan_topups(id) on delete restrict,
  voter_id uuid not null references public.profiles(id) on delete restrict,
  vote text not null check (vote in ('approve', 'reject')),
  comment text check (length(comment) <= 300),
  created_at timestamptz not null default now(),
  primary key (topup_id, voter_id)
);
create table if not exists public.loan_waivers (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'WAV-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  loan_id uuid not null references public.loans(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  interest numeric(14,2) not null default 0 check (interest >= 0),
  penalty numeric(14,2) not null default 0 check (penalty >= 0),
  reason text not null check (length(btrim(reason)) between 10 and 500),
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  requested_by uuid references public.profiles(id) on delete set null default auth.uid(),
  requested_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  check (interest + penalty > 0)
);
create unique index if not exists idx_loan_waivers_one on public.loan_waivers(loan_id) where status = 'Pending';
create index if not exists idx_loan_waivers_branch on public.loan_waivers(branch_id, status);

do $$ declare t text; begin
  foreach t in array array['loan_topups', 'loan_topup_votes', 'loan_waivers'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
    execute format('drop trigger if exists trg_audit on public.%I', t);
  end loop;
end $$;
create trigger trg_audit after insert or update on public.loan_topups for each row execute function public.write_audit_log('Loan top-up');
create trigger trg_audit after insert on public.loan_topup_votes for each row execute function public.write_audit_log('Vote on a loan top-up');
create trigger trg_audit after insert or update on public.loan_waivers for each row execute function public.write_audit_log('Forgiven interest or penalty');

/* ---------- helpers ---------- */
create or replace function public.loan_no(l public.loans) returns text language sql immutable set search_path = public as $$ select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) $$;
-- The loan belongs to the person who works now. Nobody decides on the own loan, except a Super Admin while all rights are open.
create or replace function public.own_loan(p_member uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members where id = p_member and user_id = public.second_person()) or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = p_member);
$$;

-- Why this loan cannot get a top-up now, or null.
create or replace function public.topup_blocked(l public.loans) returns text language plpgsql stable security definer set search_path = public as $$
declare r jsonb := (select topup_rules from public.org_settings where id); v_paid numeric := coalesce(l.paid_out, l.principal);
begin
  if not (r->>'on')::boolean then return 'Top-ups are switched off in Admin, Transactions'; end if;
  if l.status <> 'Active' then return 'Only a running loan can get a top-up'; end if;
  if l.product_type = 'Instant Credit' then return 'Instant credit has no top-up. The member asks for a new one in the app'; end if;
  if exists (select 1 from public.loan_topups where loan_id = l.id and status in ('Committee', 'Manager', 'Approved')) then return 'A top-up of this loan is already on its way'; end if;
  if public.loan_to_come(l) > 0 then return 'A part of this loan is still to be paid out. Pay it out or end the payout first'; end if;
  if (public.loan_late(l)->>'days')::integer > 0 then return 'The member is late with this loan'; end if;
  if exists (select 1 from public.loan_write_offs where loan_id = l.id and status = 'Pending') then return 'A write-off of this loan is waiting for a decision'; end if;
  if exists (select 1 from public.loans where member_id = l.member_id and status = 'Written off') then return 'Another loan of this member was written off and is not paid back'; end if;
  if exists (select 1 from public.member_exits where member_id = l.member_id and status in ('Waiting', 'Approved', 'Paying')) then return 'This member is leaving Vertex'; end if;
  if public.business_today() >= (l.disbursed_on + make_interval(months => l.term_months))::date then return 'The term of this loan is over'; end if;
  if v_paid - l.outstanding_balance < v_paid * (r->>'min_paid')::numeric / 100 then
    return format('The member must first pay back %s%% of the loan. Paid back so far: %s%%', trim_scale((r->>'min_paid')::numeric), trim_scale(floor((v_paid - l.outstanding_balance) * 1000 / v_paid) / 10));
  end if;
  return null;
end $$;

create or replace function public.may_vote_topup(t public.loan_topups) returns boolean language sql stable security definer set search_path = public as $$
  select t.status = 'Committee' and t.requested_by is distinct from coalesce(public.second_person(), '00000000-0000-0000-0000-000000000000') and not public.own_loan(t.member_id)
    and not exists (select 1 from public.loan_topup_votes where topup_id = t.id and voter_id = auth.uid())
    and (public.is_super_admin() or exists (select 1 from public.committee_members c join public.current_active_profile() p on p.id = c.user_id where c.user_id = auth.uid() and c.is_active and p.branch_id = t.branch_id));
$$;
create or replace function public.may_manage_topup(t public.loan_topups) returns boolean language sql stable security definer set search_path = public as $$
  select t.status = 'Manager' and (coalesce(t.branch_id = any(public.my_gm_branches()), false) or public.super_stands_in())
    and t.requested_by is distinct from coalesce(public.second_person(), '00000000-0000-0000-0000-000000000000') and not public.own_loan(t.member_id);
$$;
create or replace function public.may_review_waiver(w public.loan_waivers) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(w.branch_id = any(public.my_gm_branches()), false)
    or (w.interest + w.penalty <= (select (waive_rules->>'gm_above')::numeric from public.org_settings where id) and public.can_approve_write_off(w.branch_id));
$$;

/* ---------- top-up ---------- */
create or replace function public.request_topup(p_loan uuid, p_amount numeric, p_months integer, p_purpose text, p_agreed boolean) returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; q public.loans%rowtype; t public.loan_topups%rowtype; r jsonb; v_why text; v_amt numeric := round(p_amount, 2); c jsonb; n jsonb; v_name text;
begin
  select * into l from public.loans where id = p_loan for update;
  if l.id is null or not public.can_work_on_loan(l.branch_id) then raise exception 'Not allowed to work on this loan' using errcode = '42501'; end if;
  v_why := public.topup_blocked(l); if v_why is not null then raise exception '%', v_why using errcode = '22023'; end if;
  select topup_rules into r from public.org_settings where id;
  if v_amt is null or v_amt <= 0 or v_amt > 100000000 then raise exception 'Enter how much more money' using errcode = '22023'; end if;
  if p_months is null or p_months < 0 or p_months > (r->>'max_months')::integer then raise exception 'A top-up can add 0 to % months', r->>'max_months' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_purpose, ''))) not between 5 and 300 then raise exception 'Write what the money is for, 5 to 300 characters' using errcode = '22023'; end if;
  if p_agreed is not true then raise exception 'The member and the guarantors must agree first' using errcode = '22023'; end if;
  -- The loan policy looks at what the member owes after the top-up. A too large amount or a too long term is refused here.
  c := public.loan_policy_check(l.member_id, l.product_type, l.outstanding_balance + v_amt, l.term_months + p_months, l.interest_rate, null);
  if jsonb_array_length((c->'notes') - 'No guarantee is linked') > 0 and (select loan_policy_strict from public.org_settings where id) then
    raise exception 'The loan policy does not allow this top-up. %', (select string_agg(x, '. ') from jsonb_array_elements_text((c->'notes') - 'No guarantee is linked') x) using errcode = '22023';
  end if;
  q := l; q.principal := l.outstanding_balance + v_amt; q.term_months := l.term_months + p_months;
  n := public.loan_policy_now(q);
  insert into public.loan_topups(loan_id, member_id, branch_id, amount, months, purpose, owed, policy_notes) values (l.id, l.member_id, l.branch_id, v_amt, p_months, btrim(p_purpose), l.outstanding_balance, n) returning * into t;
  select full_name into v_name from public.members where id = l.member_id;
  perform public.notify_users(array(select c2.user_id from public.committee_members c2 join public.profiles p on p.id = c2.user_id where c2.is_active and p.account_status = 'active' and p.branch_id = l.branch_id and p.id <> auth.uid())
    || array_remove(public.super_admins(), auth.uid()), 'waiting_loan', 'Top-up of a loan to decide', v_name || ', ' || public.cost_money(v_amt) || ' more on loan ' || public.loan_no(l) || ' (' || t.number || '). Open Loan, Top-up and Waiving.', t.id);
  return jsonb_build_object('id', t.id, 'number', t.number, 'notes', n);
end $$;

create or replace function public.refuse_topup(p_id uuid, p_note text) returns void language plpgsql security definer set search_path = public as $$
declare t public.loan_topups%rowtype; l public.loans%rowtype;
begin
  update public.loan_topups set status = 'Rejected', closed_by = auth.uid(), closed_at = now(), note = p_note where id = p_id returning * into t;
  select * into l from public.loans where id = t.loan_id;
  if t.requested_by is distinct from auth.uid() then perform public.notify_users(array[t.requested_by], 'result', 'Top-up refused', t.number || coalesce('. ' || p_note, ''), t.id); end if;
  perform public.notify_users(array[(select user_id from public.members where id = t.member_id)], 'loan', 'More money on your loan was not approved', 'Loan ' || public.loan_no(l) || ', ' || public.cost_money(t.amount) || '. Your loan stays as it is.', l.id);
end $$;

create or replace function public.vote_topup(p_id uuid, p_vote text, p_comment text default null) returns text language plpgsql security definer set search_path = public as $$
declare t public.loan_topups%rowtype; l public.loans%rowtype; v_quorum integer; y integer; n integer; v_gm uuid; v_note text := nullif(btrim(coalesce(p_comment, '')), '');
begin
  select l2.* into l from public.loans l2 join public.loan_topups x on x.loan_id = l2.id where x.id = p_id for update of l2;
  select * into t from public.loan_topups where id = p_id for update;
  if t.id is null or t.status <> 'Committee' then raise exception 'This top-up is not waiting for the credit committee' using errcode = '22023'; end if;
  if p_vote is null or p_vote not in ('approve', 'reject') then raise exception 'Approve or refuse the top-up' using errcode = '22023'; end if;
  if not public.may_vote_topup(t) then raise exception '%', case when t.requested_by = auth.uid() then 'You asked for this top-up, so other people must decide' when exists (select 1 from public.loan_topup_votes where topup_id = t.id and voter_id = auth.uid()) then 'You already voted on this top-up'
    else 'Only active members of the credit committee of this branch can vote' end using errcode = '42501'; end if;
  if p_vote = 'reject' and length(coalesce(v_note, '')) < 5 then raise exception 'Write why you refuse, 5 letters or more' using errcode = '22023'; end if;
  if length(v_note) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  insert into public.loan_topup_votes(topup_id, voter_id, vote, comment) values (t.id, auth.uid(), p_vote, v_note);
  select coalesce((select required_quorum from public.approval_policies where policy_key = 'default_high_value'), 2) into v_quorum;
  if public.second_person() is null then v_quorum := 1; end if;
  select count(*) filter (where vote = 'approve'), count(*) filter (where vote = 'reject') into y, n from public.loan_topup_votes where topup_id = t.id;
  if n >= v_quorum then perform public.refuse_topup(t.id, v_note); return 'Rejected'; end if;
  if y < v_quorum then return 'Committee'; end if;
  update public.loan_topups set status = 'Manager' where id = t.id;
  v_gm := public.general_manager_of(t.branch_id);
  perform public.notify_users(case when v_gm is null then public.super_admins() else array[v_gm] end, 'waiting_loan', 'Top-up for the General Manager', public.cost_money(t.amount) || ' more on loan ' || public.loan_no(l) || ' (' || t.number || '). Open Loan, Top-up and Waiving.', t.id);
  return 'Manager';
end $$;

-- Yes: the step of the General Manager. No: also for whoever asked, to take it back before it is approved.
create or replace function public.decide_topup(p_id uuid, p_yes boolean, p_note text default null) returns text language plpgsql security definer set search_path = public as $$
declare t public.loan_topups%rowtype; l public.loans%rowtype; m public.members%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_why text;
begin
  select l2.* into l from public.loans l2 join public.loan_topups x on x.loan_id = l2.id where x.id = p_id for update of l2;
  select * into t from public.loan_topups where id = p_id for update;
  if t.id is null or t.status not in ('Committee', 'Manager') then raise exception 'This top-up is not waiting for a decision' using errcode = '22023'; end if;
  if not public.may_manage_topup(t) and (coalesce(p_yes, false) or t.requested_by is distinct from auth.uid() or not public.can_work_on_loan(t.branch_id)) then
    raise exception '%', case when t.status = 'Committee' then 'The credit committee must approve this top-up first' when t.requested_by = auth.uid() then 'You asked for this top-up, so another person must decide' else 'Only the General Manager of this branch can decide on this step' end using errcode = '42501';
  end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    perform public.refuse_topup(t.id, v_note); return 'Rejected';
  end if;
  -- Things may have changed since the request. The rule about a top-up on its way is about this one, so it is left out.
  if l.status <> 'Active' then v_why := 'This loan is not open any more'; elsif (public.loan_late(l)->>'days')::integer > 0 then v_why := 'The member is late with this loan now. Refuse the top-up, or wait for the payment';
  elsif public.loan_to_come(l) > 0 then v_why := 'A part of this loan is still to be paid out'; elsif exists (select 1 from public.loan_write_offs where loan_id = l.id and status = 'Pending') then v_why := 'A write-off of this loan is waiting for a decision'; end if;
  if v_why is not null then raise exception '%', v_why using errcode = '22023'; end if;
  perform public.accrue_loan(l.id);
  -- What was paid out plus the new money is the approved amount now. Finance pays the rest out like any other part.
  update public.loans set principal = coalesce(paid_out, principal) + t.amount, paid_out = coalesce(paid_out, principal), payout_ended_on = null where id = l.id;
  update public.loan_topups set status = 'Approved', gm_by = auth.uid(), gm_at = now(), note = v_note where id = t.id;
  select * into m from public.members where id = t.member_id;
  perform public.tell_loan_payers(t.branch_id, m.full_name || ', ' || public.cost_money(t.amount) || ' more on loan ' || public.loan_no(l) || ' (' || t.number || '). The General Manager approved it.', t.id);
  if t.requested_by is distinct from auth.uid() then perform public.notify_users(array[t.requested_by], 'result', 'Top-up approved', t.number || '. Finance pays it out now.', t.id); end if;
  perform public.notify_users(array[m.user_id], 'loan', 'More money on your loan is approved', 'Vertex SACCO approved ' || public.cost_money(t.amount) || ' more on loan ' || public.loan_no(l) || '. The money comes to your account next.', l.id);
  return 'Approved';
end $$;

-- Every payout of a loan ends here, whichever screen it comes from.
create or replace function public.check_topup_payer() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.loan_topups where loan_id = new.loan_id and status = 'Approved' and (requested_by = public.second_person() or gm_by = public.second_person())) then
    raise exception 'You asked for or approved this top-up, so another person must pay it out' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists trg_topup_payer on public.loan_payouts;
create trigger trg_topup_payer before insert on public.loan_payouts for each row execute function public.check_topup_payer();

-- The percent charges taken from a top-up that is ready to be paid out: [[code, name, percent]]. Fixed charges were taken once, at the first payout.
create or replace function public.topup_fees(p_loan uuid) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_array(q.code, q.name, q.pct) order by q.code), '[]') from public.loans l cross join lateral (
      select code, name, (data->>'amount')::numeric as pct from public.register_items where kind = 'charge' and status = 'Active' and data->>'at_payout' = 'Yes' and data->>'type' = 'Percentage'
      union all (select 'COMMISSION', 'Loan commission', (data->>'commission')::numeric from public.register_items where kind = 'loan_product' and name = l.product_type and data->>'commission_at_payout' = 'Yes' and data ? 'commission' order by status, code limit 1)) q
  where l.id = p_loan and q.pct > 0 and (select (topup_rules->>'fees')::boolean from public.org_settings where id) and public.may_pay_loan(l.branch_id) and exists (select 1 from public.loan_topups where loan_id = l.id and status = 'Approved');
$$;

create or replace function public.topup_paid_out() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare t public.loan_topups%rowtype; l public.loans%rowtype; a public.accounts%rowtype; f record; v_fee numeric(14,2); v_all numeric := 0; v_fees jsonb := public.topup_fees(new.loan_id);
begin
  select * into t from public.loan_topups where loan_id = new.loan_id and status = 'Approved' for update;
  if t.id is null then return null; end if;
  select * into l from public.loans where id = new.loan_id;
  -- The extra months start with the money, so a top-up that is never paid out changes nothing.
  if t.paid = 0 and t.months > 0 then update public.loans set term_months = term_months + t.months where id = l.id; end if;
  update public.loan_topups set paid = paid + new.amount, status = case when public.loan_to_come(l) = 0 then 'Paid' else status end, closed_by = case when public.loan_to_come(l) = 0 then auth.uid() end, closed_at = case when public.loan_to_come(l) = 0 then now() end where id = t.id;
  if t.paid = 0 then insert into public.loan_steps(loan_id, step, note) values (l.id, 'Top-up of the loan', t.number || case when t.months > 0 then ', ' || t.months || ' months more' else '' end); end if;
  if jsonb_array_length(v_fees) > 0 then
    select * into a from public.accounts where id = l.account_id for update;
    for f in select x->>0 as code, x->>1 as name, (x->>2)::numeric as pct from jsonb_array_elements(v_fees) x loop
      v_fee := round(new.amount * f.pct / 100, 2); continue when v_fee is null or v_fee <= 0;
      v_all := v_all + v_fee; if v_all > new.amount then raise exception 'The charges are higher than the top-up' using errcode = '22023'; end if;
      update public.accounts set balance = balance - v_fee, updated_at = now() where id = a.id;
      insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, status, narration)
      values ('topup:' || t.id || ':' || new.part_no || ':' || f.code, encode(digest(l.id::text || '|topup|' || new.part_no || '|' || f.code || '|' || v_fee::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'FEE-' || upper(substr(gen_random_uuid()::text, 1, 8)),
        'fee', v_fee, a.balance, a.balance - v_fee, 'Internal', auth.uid(), 'Completed', f.name || ', top-up');
      a.balance := a.balance - v_fee;
    end loop;
  end if;
  return null;
end $$;
drop trigger if exists trg_topup_paid on public.loan_payouts;
create trigger trg_topup_paid after insert on public.loan_payouts for each row execute function public.topup_paid_out();

-- The loan is finished, or its payout was ended: a top-up on its way ends too.
create or replace function public.end_topups() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status in ('Closed', 'Written off') then
    update public.loan_topups set status = case when status = 'Approved' then 'Ended' else 'Rejected' end, closed_at = now(), closed_by = auth.uid(), note = coalesce(note, 'The loan is finished') where loan_id = new.id and status in ('Committee', 'Manager', 'Approved');
    update public.loan_waivers set status = 'Rejected', reviewed_at = now(), review_note = 'The loan is finished' where loan_id = new.id and status = 'Pending' and new.status = 'Closed';
  elsif new.payout_ended_on is not null and old.payout_ended_on is null then
    update public.loan_topups set status = 'Ended', closed_at = now(), closed_by = auth.uid(), note = coalesce(note, 'The payout was ended') where loan_id = new.id and status = 'Approved';
  end if;
  return null;
end $$;
drop trigger if exists trg_topups_end on public.loans;
create trigger trg_topups_end after update on public.loans for each row when (old.status is distinct from new.status or old.payout_ended_on is distinct from new.payout_ended_on) execute function public.end_topups();

/* ---------- waiving ---------- */
create or replace function public.request_waiver(p_loan uuid, p_interest numeric, p_penalty numeric, p_reason text) returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; w public.loan_waivers%rowtype; i numeric := round(coalesce(p_interest, 0), 2); f numeric := round(coalesce(p_penalty, 0), 2); v_gm uuid; v_to uuid[];
begin
  select * into l from public.loans where id = p_loan for update;
  if l.id is null or not public.can_work_on_loan(l.branch_id) then raise exception 'Not allowed to work on this loan' using errcode = '42501'; end if;
  if not (select (waive_rules->>'on')::boolean from public.org_settings where id) then raise exception 'Forgiving interest and penalty is switched off in Admin, Transactions' using errcode = '22023'; end if;
  if l.status not in ('Active', 'Written off') then raise exception 'This loan is not open' using errcode = '22023'; end if;
  if exists (select 1 from public.loan_waivers where loan_id = l.id and status = 'Pending') then raise exception 'A request for this loan is already waiting' using errcode = '22023'; end if;
  if i < 0 or f < 0 or i + f <= 0 then raise exception 'Enter how much interest or penalty to forgive' using errcode = '22023'; end if;
  if i > public.loan_interest_due(l) then raise exception 'The member owes only % of interest', public.cost_money(public.loan_interest_due(l)) using errcode = '22023'; end if;
  if f > public.loan_penalty_due(l) then raise exception 'The member owes only % of penalty', public.cost_money(public.loan_penalty_due(l)) using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) not between 10 and 500 then raise exception 'Write the reason, 10 to 500 characters' using errcode = '22023'; end if;
  insert into public.loan_waivers(loan_id, member_id, branch_id, interest, penalty, reason) values (l.id, l.member_id, l.branch_id, i, f, btrim(p_reason)) returning * into w;
  v_gm := public.general_manager_of(l.branch_id);
  v_to := case when i + f > (select (waive_rules->>'gm_above')::numeric from public.org_settings where id) then case when v_gm is null then public.super_admins() else array[v_gm] end else public.staff_who_can('loans.write_off', l.branch_id) end;
  perform public.notify_users(array_remove(v_to, auth.uid()), 'waiting_loan', 'Interest or penalty to forgive', (select full_name from public.members where id = l.member_id) || ', ' || public.cost_money(i + f) || ' on loan ' || public.loan_no(l) || ' (' || w.number || '). Open Loan, Top-up and Waiving.', w.id);
  return jsonb_build_object('id', w.id, 'number', w.number);
end $$;

create or replace function public.decide_waiver(p_id uuid, p_yes boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare w public.loan_waivers%rowtype; l public.loans%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); i numeric(14,2); f numeric(14,2); v_done boolean;
begin
  select l2.* into l from public.loans l2 join public.loan_waivers x on x.loan_id = l2.id where x.id = p_id for update of l2;
  select * into w from public.loan_waivers where id = p_id for update;
  if w.id is null or w.status <> 'Pending' then raise exception 'This request is not waiting for a decision' using errcode = '22023'; end if;
  if not public.may_review_waiver(w) and (coalesce(p_yes, false) or w.requested_by is distinct from auth.uid() or not public.can_work_on_loan(w.branch_id)) then
    raise exception '%', case when w.interest + w.penalty > (select (waive_rules->>'gm_above')::numeric from public.org_settings where id) then 'The General Manager decides on an amount of this size' else 'The branch manager decides on this' end using errcode = '42501';
  end if;
  if length(v_note) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  if not coalesce(p_yes, false) then
    if length(coalesce(v_note, '')) < 5 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
    update public.loan_waivers set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = w.id;
    if w.requested_by is distinct from auth.uid() then perform public.notify_users(array[w.requested_by], 'result', 'Not forgiven', w.number || ': ' || v_note, w.id); end if;
    return jsonb_build_object('status', 'Rejected');
  end if;
  if w.requested_by = public.second_person() then raise exception 'You asked for this, so another person must approve it' using errcode = '42501'; end if;
  if public.own_loan(w.member_id) then raise exception 'This is your own loan, so another person must decide' using errcode = '42501'; end if;
  if l.status not in ('Active', 'Written off') then raise exception 'This loan is not open any more' using errcode = '22023'; end if;
  perform public.accrue_loan(l.id); select * into l from public.loans where id = l.id;
  -- The member may have paid since the request. Only what is still owed can be forgiven.
  i := least(w.interest, l.interest_owed); f := least(w.penalty, l.penalty_owed);
  if i + f <= 0 then raise exception 'The member has paid this in the meantime. Refuse the request' using errcode = '22023'; end if;
  update public.loan_waivers set status = 'Completed', interest = i, penalty = f, reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = w.id;
  v_done := l.outstanding_balance + l.interest_owed - i + l.penalty_owed - f = 0 and public.loan_to_come(l) = 0;
  insert into public.loan_steps(loan_id, step, note) values (l.id, 'Interest or penalty forgiven', w.number || ', ' || public.cost_money(i + f));
  update public.loans set interest_owed = interest_owed - i, penalty_owed = penalty_owed - f, status = case when v_done then 'Closed' else status end where id = l.id;
  if w.requested_by is distinct from auth.uid() then perform public.notify_users(array[w.requested_by], 'result', 'Forgiven', w.number || ', ' || public.cost_money(i + f) || '.', w.id); end if;
  perform public.notify_users(array[(select user_id from public.members where id = w.member_id)], 'loan', case when f > 0 and i > 0 then 'Interest and penalty forgiven' when f > 0 then 'Penalty forgiven' else 'Interest forgiven' end,
    'Vertex SACCO forgave ' || public.cost_money(i + f) || ' on loan ' || public.loan_no(l) || '. You do not need to pay it.' || case when v_done then ' Your loan is fully paid.' else '' end, l.id);
  return jsonb_build_object('status', 'Completed', 'interest', i, 'penalty', f, 'closed', v_done);
end $$;

/* ---------- what the screens show ---------- */
create or replace function public.loan_change_state(p_loan uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype; o public.org_settings%rowtype;
begin
  select * into l from public.loans where id = p_loan;
  if l.id is null or not public.can_work_on_loan(l.branch_id) then raise exception 'Not allowed to work on this loan' using errcode = '42501'; end if;
  select * into o from public.org_settings where id;
  return jsonb_build_object('id', l.id, 'number', public.loan_no(l), 'product', l.product_type, 'member', (select full_name from public.members where id = l.member_id), 'paid_out', coalesce(l.paid_out, l.principal), 'outstanding', l.outstanding_balance, 'term', l.term_months,
    'interest', public.loan_interest_due(l), 'penalty', public.loan_penalty_due(l), 'days', (public.loan_late(l)->>'days')::integer, 'topup_no', public.topup_blocked(l), 'max_months', (o.topup_rules->>'max_months')::integer, 'fees', (o.topup_rules->>'fees')::boolean,
    'waive_no', case when not (o.waive_rules->>'on')::boolean then 'Forgiving interest and penalty is switched off in Admin, Transactions' when l.status not in ('Active', 'Written off') then 'This loan is not open'
      when exists (select 1 from public.loan_waivers where loan_id = l.id and status = 'Pending') then 'A request for this loan is already waiting' when public.loan_interest_due(l) + public.loan_penalty_due(l) <= 0 then 'The member owes no interest or penalty now' end,
    'gm_above', (o.waive_rules->>'gm_above')::numeric);
end $$;

create or replace function public.loan_changes() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; v_super boolean := public.is_super_admin(); v_mine uuid[] := public.my_gm_branches(); v_here boolean;
begin
  select * into me from public.current_active_profile();
  if me.id is null or me.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  v_here := public.has_permission('members.view_branch') or public.has_permission('loans.process_branch') or public.has_permission('loans.extend') or public.has_permission('loans.write_off') or public.has_permission('finance.disburse_loan') or public.has_permission('audit.read_only')
    or exists (select 1 from public.committee_members where user_id = auth.uid() and is_active);
  if not v_super and not v_here and cardinality(v_mine) = 0 then raise exception 'Your access does not include loans' using errcode = '42501'; end if;
  return jsonb_build_object('may_ask', v_super or public.has_permission('loans.process_branch') or public.has_permission('loans.extend'), 'quorum', coalesce((select required_quorum from public.approval_policies where policy_key = 'default_high_value'), 2),
    'topups', (select coalesce(jsonb_agg(x.j order by x.o, x.at desc), '[]') from (select case when t.status in ('Committee', 'Manager', 'Approved') then 0 else 1 end as o, t.requested_at as at, jsonb_build_object('id', t.id, 'number', t.number, 'loan_id', l.id, 'loan', public.loan_no(l), 'product', l.product_type, 'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'branch', b.name,
        'amount', t.amount, 'months', t.months, 'term', l.term_months, 'purpose', t.purpose, 'owed', t.owed, 'owed_now', l.outstanding_balance, 'paid', t.paid, 'rate', l.interest_rate, 'notes', t.policy_notes, 'status', t.status, 'by', p.full_name, 'at', t.requested_at, 'gm', g.full_name, 'gm_at', t.gm_at, 'closed_by', c.full_name, 'closed_at', t.closed_at, 'note', t.note,
        'votes', (select coalesce(jsonb_agg(jsonb_build_object('name', q.full_name, 'vote', v.vote, 'comment', v.comment) order by v.created_at), '[]') from public.loan_topup_votes v join public.profiles q on q.id = v.voter_id where v.topup_id = t.id),
        'can', case t.status when 'Committee' then public.may_vote_topup(t) when 'Manager' then public.may_manage_topup(t) when 'Approved' then public.may_pay_loan(t.branch_id) and coalesce(public.second_person() not in (t.requested_by, t.gm_by), true) else false end,
        'back', t.status in ('Committee', 'Manager') and coalesce(t.requested_by = auth.uid(), false)) as j
      from public.loan_topups t join public.loans l on l.id = t.loan_id join public.members m on m.id = t.member_id join public.branches b on b.id = t.branch_id left join public.profiles p on p.id = t.requested_by left join public.profiles g on g.id = t.gm_by left join public.profiles c on c.id = t.closed_by
      where v_super or t.branch_id = any(v_mine) or (v_here and t.branch_id = me.branch_id) or public.may_pay_loan(t.branch_id) order by 1, 2 desc limit 200) x),
    'waivers', (select coalesce(jsonb_agg(x.j order by x.o, x.at desc), '[]') from (select case when w.status = 'Pending' then 0 else 1 end as o, w.requested_at as at, jsonb_build_object('id', w.id, 'number', w.number, 'loan_id', l.id, 'loan', public.loan_no(l), 'product', l.product_type, 'member', m.full_name, 'member_number', m.member_number, 'phone', m.phone, 'branch', b.name,
        'interest', w.interest, 'penalty', w.penalty, 'interest_now', public.loan_interest_due(l), 'penalty_now', public.loan_penalty_due(l), 'owed_now', l.outstanding_balance, 'reason', w.reason, 'status', w.status, 'by', p.full_name, 'at', w.requested_at, 'reviewer', r.full_name, 'reviewed_at', w.reviewed_at, 'note', w.review_note,
        'can', w.status = 'Pending' and public.may_review_waiver(w), 'own', coalesce(w.requested_by = public.second_person(), false) or public.own_loan(w.member_id), 'back', w.status = 'Pending' and coalesce(w.requested_by = auth.uid(), false)) as j
      from public.loan_waivers w join public.loans l on l.id = w.loan_id join public.members m on m.id = w.member_id join public.branches b on b.id = w.branch_id left join public.profiles p on p.id = w.requested_by left join public.profiles r on r.id = w.reviewed_by
      where v_super or w.branch_id = any(v_mine) or (v_here and w.branch_id = me.branch_id) order by 1, 2 desc limit 200) x));
end $$;

create or replace function public.save_loan_change_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if jsonb_typeof(p->'topup') is distinct from 'boolean' or jsonb_typeof(p->'fees') is distinct from 'boolean' or jsonb_typeof(p->'waive') is distinct from 'boolean' then raise exception 'Choose yes or no' using errcode = '22023'; end if;
  if coalesce(p->>'min_paid', '') !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$' or (p->>'min_paid')::numeric > 100 then raise exception 'The part paid back is between 0 and 100%%' using errcode = '22023'; end if;
  if coalesce(p->>'max_months', '') !~ '^[0-9]{1,3}$' or (p->>'max_months')::integer > 120 then raise exception 'A top-up can add up to 120 months' using errcode = '22023'; end if;
  if coalesce(p->>'gm_above', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then raise exception 'Enter the amount for the General Manager' using errcode = '22023'; end if;
  update public.org_settings set topup_rules = jsonb_build_object('on', p->'topup', 'min_paid', (p->>'min_paid')::numeric, 'max_months', (p->>'max_months')::integer, 'fees', p->'fees'),
    waive_rules = jsonb_build_object('on', p->'waive', 'gm_above', (p->>'gm_above')::numeric), updated_by = auth.uid(), updated_at = now() where id;
end $$;

-- Two reports, in the same form as run_report.
create or replace function public.loan_change_report(p_id text, p_branch uuid default null, p_from date default null, p_to date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); v_to date := coalesce(p_to, public.business_today()); v_from date := coalesce(p_from, date_trunc('month', coalesce(p_to, public.business_today()))::date); a timestamptz; z timestamptz; c jsonb; r jsonb; tot jsonb; n integer;
begin
  if not (public.is_super_admin() or public.has_permission('branch.reports') or public.has_permission('audit.read_only')) then raise exception 'Your access does not include reports' using errcode = '42501'; end if;
  if v_from > v_to then raise exception 'The first date must be before the last date' using errcode = '22023'; end if;
  a := v_from::timestamp at time zone 'Africa/Addis_Ababa'; z := (v_to + 1)::timestamp at time zone 'Africa/Addis_Ababa';
  if p_id = 'loans_topups' then
    c := '[["Approved","time"],["Number","text"],["Loan","text"],["Member","text"],["Branch","text"],["Months more","num"],["Approved (ETB)","money"],["Paid out (ETB)","money"],["Status","text"]]';
    with q as (select t.*, public.loan_no(l) as no, m.full_name, br.name from public.loan_topups t join public.loans l on l.id = t.loan_id join public.members m on m.id = t.member_id join public.branches br on br.id = t.branch_id where t.gm_at >= a and t.gm_at < z and (b is null or t.branch_id = b))
    select (select jsonb_agg(jsonb_build_array(gm_at, number, no, full_name, name, months, amount, paid, case status when 'Approved' then 'To pay out' when 'Paid' then 'Paid out' else status end) order by gm_at desc) from (select * from q order by gm_at desc limit 1001) x), (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(amount), 0), coalesce(sum(paid), 0), '') from q), (select count(*) from q) into r, tot, n;
  elsif p_id = 'loans_waived' then
    c := '[["Forgiven","time"],["Number","text"],["Loan","text"],["Member","text"],["Branch","text"],["Reason","text"],["Interest (ETB)","money"],["Penalty (ETB)","money"],["Together (ETB)","money"]]';
    with q as (select w.*, public.loan_no(l) as no, m.full_name, br.name from public.loan_waivers w join public.loans l on l.id = w.loan_id join public.members m on m.id = w.member_id join public.branches br on br.id = w.branch_id where w.status = 'Completed' and w.reviewed_at >= a and w.reviewed_at < z and (b is null or w.branch_id = b))
    select (select jsonb_agg(jsonb_build_array(reviewed_at, number, no, full_name, name, reason, interest, penalty, interest + penalty) order by reviewed_at desc) from (select * from q order by reviewed_at desc limit 1001) x), (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(interest), 0), coalesce(sum(penalty), 0), coalesce(sum(interest + penalty), 0)) from q), (select count(*) from q) into r, tot, n;
  else raise exception 'Unknown report' using errcode = '22023'; end if;
  return jsonb_build_object('columns', c, 'rows', coalesce(r - 1000, '[]'), 'total', case when r is null then null else tot end, 'from', v_from, 'to', v_to, 'cut', coalesce(n, 0) > 1000);
end $$;

revoke all on function public.loan_no(public.loans), public.own_loan(uuid), public.topup_blocked(public.loans), public.may_vote_topup(public.loan_topups), public.may_manage_topup(public.loan_topups), public.may_review_waiver(public.loan_waivers), public.refuse_topup(uuid, text), public.check_topup_payer(), public.topup_fees(uuid), public.topup_paid_out(), public.end_topups(),
  public.request_topup(uuid, numeric, integer, text, boolean), public.vote_topup(uuid, text, text), public.decide_topup(uuid, boolean, text), public.request_waiver(uuid, numeric, numeric, text), public.decide_waiver(uuid, boolean, text), public.loan_change_state(uuid), public.loan_changes(), public.save_loan_change_rules(jsonb), public.loan_change_report(text, uuid, date, date) from public, anon, authenticated;
grant execute on function public.topup_fees(uuid), public.request_topup(uuid, numeric, integer, text, boolean), public.vote_topup(uuid, text, text), public.decide_topup(uuid, boolean, text), public.request_waiver(uuid, numeric, numeric, text), public.decide_waiver(uuid, boolean, text), public.loan_change_state(uuid), public.loan_changes(), public.save_loan_change_rules(jsonb), public.loan_change_report(text, uuid, date, date) to authenticated;

/* ---------- existing function, with the new work ---------- */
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
