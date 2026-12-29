-- A loan that is not repaid: Vertex uses savings for it. First the savings of the borrower (loan policy: "Offset from savings and shares"
-- after 90 days), then the savings of the members who guarantee, up to the amount they guaranteed.
-- The branch asks, the member gets a message with the day and the amount, the General Manager of the branch decides from that day on.

-- days: how late a loan must be. notice: days between the message and the first day the money can be taken.
alter table public.org_settings add column if not exists loan_collect jsonb not null default '{"days": 90, "notice": 14}';
alter table public.loan_guarantees add column if not exists collected numeric(14,2) not null default 0 check (collected >= 0);

create table if not exists public.loan_collections (
  id uuid primary key default gen_random_uuid(),
  loan_id uuid not null references public.loans(id) on delete restrict,
  branch_id uuid references public.branches(id) on delete set null,
  -- Null: the savings of the borrower.
  guarantee_id uuid references public.loan_guarantees(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  account_id uuid not null references public.accounts(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  reason text not null,
  take_from date not null,
  status text not null default 'Waiting' check (status in ('Waiting', 'Taken', 'Refused', 'Ended', 'Taken back')),
  taken numeric(14,2) check (taken > 0),
  transfer_id uuid references public.transactions(id) on delete restrict,
  asked_by uuid references public.profiles(id) on delete set null,
  asked_at timestamptz not null default now(),
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  note text
);
create index if not exists loan_collections_loan on public.loan_collections(loan_id);
create index if not exists loan_collections_transfer on public.loan_collections(transfer_id) where transfer_id is not null;
create unique index if not exists loan_collections_once on public.loan_collections(loan_id, account_id) where status = 'Waiting';
alter table public.loan_collections enable row level security;
revoke all on public.loan_collections from public, anon, authenticated;
grant all on public.loan_collections to service_role;
drop trigger if exists trg_audit on public.loan_collections;
create trigger trg_audit after insert or update on public.loan_collections for each row execute function public.write_audit_log('Loan collection');

-- The General Manager of the branch decides. A Super Admin can too.
create or replace function public.may_decide_collection(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or p_branch = any(public.my_gm_branches());
$$;

-- What was already collected is no longer guaranteed.
create or replace function public.guarantee_room(p_member uuid, p_except uuid default null) returns numeric language sql stable security definer set search_path = public as $$
  with g as (select x.kind, x.loan_id, least(x.amount - x.collected, public.loan_owed(l)) as v from public.loan_guarantees x join public.loans l on l.id = x.loan_id where x.guarantor_id = p_member and x.status = 'Accepted' and x.id is distinct from p_except)
  select greatest(0, floor(coalesce(public.member_funds(p_member) * public.member_guarantee_percent() / 100, 0)
    - coalesce((select sum(greatest(0, public.loan_owed(l) - coalesce((select sum(v) from g where g.loan_id = l.id and g.kind = 'own'), 0))) from public.loans l where l.member_id = p_member and l.status in ('Approved', 'Active', 'Written off')), 0)
    - coalesce((select sum(v) from g), 0)));
$$;
create or replace function public.guarantee_hold(p_member uuid) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(least(x.amount - x.collected, public.loan_owed(l))), 0) from public.loan_guarantees x join public.loans l on l.id = x.loan_id
  where x.guarantor_id = p_member and x.status = 'Accepted' and l.status in ('Approved', 'Active', 'Written off');
$$;
create or replace function public.guarantee_cover(g public.loan_guarantees) returns numeric language plpgsql stable security definer set search_path = public as $$
declare v_status text; i public.register_items%rowtype; v numeric;
begin
  if g.status <> 'Accepted' then return 0; end if;
  select status into v_status from public.loans where id = g.loan_id;
  if g.kind <> 'collateral' then return case when v_status = 'Pending' then least(g.amount, public.guarantee_room(g.guarantor_id, g.id)) else g.amount - g.collected end; end if;
  select * into i from public.register_items where id = g.item_id;
  if i.status <> 'Active' then return 0; end if;
  v := public.collateral_cover(i.data->>'category', (i.data->>'estimated')::numeric);
  -- The same property covers another loan only with what the open loans leave free.
  return round(greatest(0, v - coalesce((select sum(least(v, public.loan_owed(l))) from public.loan_guarantees o join public.loans l on l.id = o.loan_id
    where o.item_id = g.item_id and o.status = 'Accepted' and o.loan_id <> g.loan_id and l.status in ('Approved', 'Active', 'Written off')), 0)), 2);
end $$;
create or replace function public.my_guarantees() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; v_pct numeric := public.member_guarantee_percent();
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid();
  if not found then return null; end if;
  return jsonb_build_object('on', v_pct is not null, 'percent', v_pct, 'room', public.guarantee_room(m.id), 'held', public.guarantee_hold(m.id), 'member_id', m.id, 'name', m.full_name, 'kinds', public.guarantee_kinds(),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'amount', l.principal, 'months', l.term_months, 'open', l.status = 'Pending', 'cover', least(l.principal, public.loan_cover(l.id)),
        'list', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'kind', g.kind, 'name', case g.kind when 'collateral' then coalesce(i.name, g.data->>'name') when 'own' then 'My savings and shares' else x.full_name end, 'type', coalesce(i.data->>'category', g.data->>'category'),
            'amount', case g.kind when 'collateral' then coalesce((i.data->>'estimated')::numeric, (g.data->>'value')::numeric) else g.amount end, 'cover', public.guarantee_cover(g), 'status', g.status, 'note', case when g.status = 'Refused' then g.note end) order by g.created_at)
          from public.loan_guarantees g left join public.register_items i on i.id = g.item_id left join public.members x on x.id = g.guarantor_id where g.loan_id = l.id and g.status <> 'Withdrawn'), '[]')) order by l.status <> 'Pending', l.created_at desc)
      from public.loans l where l.member_id = m.id and l.product_type <> 'Instant Credit' and l.status in ('Pending', 'Approved', 'Active')), '[]'),
    'asked', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'from', b.full_name, 'number', b.member_number, 'amount', g.amount, 'product', l.product_type, 'loan', l.principal, 'months', l.term_months, 'purpose', l.purpose) order by g.created_at)
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members b on b.id = g.member_id where g.guarantor_id = m.id and g.kind = 'member' and g.status = 'Asked' and l.status = 'Pending'), '[]'),
    'given', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'from', b.full_name, 'amount', g.amount, 'left', least(g.amount - g.collected, public.loan_owed(l)), 'taken', g.collected,
        'plan', (select jsonb_build_object('amount', c.amount, 'from', c.take_from) from public.loan_collections c where c.guarantee_id = g.id and c.status = 'Waiting' order by c.take_from limit 1), 'back', l.status = 'Pending', 'started', l.status <> 'Pending') order by g.created_at)
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members b on b.id = g.member_id where g.guarantor_id = m.id and g.kind = 'member' and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off')), '[]'));
end $$;

-- An approved collection passes the hold it is taken from, the transfer limits and the transfer permission. All other checks stay.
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

  if v_in and a.status not in ('Verified', 'Debit Suspension') then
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
create or replace function public.enforce_tx_rules()
returns trigger language plpgsql security definer set search_path = public as $$
declare r public.tx_rules%rowtype; s record; v_sum numeric; v_note text; v_label text;
  v_in boolean := new.tx_type = 'transfer' and new.balance_after > new.balance_before;
begin
  select deposit_approval_above, narration_customer, channels into s from public.org_settings where id;

  v_note := nullif(btrim(coalesce(new.narration, current_setting('vertex.narration', true), '')), '');
  v_label := case new.tx_type when 'share_purchase' then 'Share purchase' when 'loan_disbursement' then 'Loan disbursement'
    when 'loan_repayment' then 'Loan repayment' when 'loan_interest' then 'Loan interest' when 'savings_interest' then 'Savings interest' when 'transfer' then case when v_in then 'Transfer in' else 'Transfer out' end
    else initcap(new.tx_type) end;
  new.narration := left(coalesce(v_note, v_label), 200)
    || case when s.narration_customer then ' - ' || (select full_name from public.members where id = new.member_id) else '' end;

  if auth.uid() is null or new.tx_type not in ('deposit', 'withdrawal', 'transfer') then return new; end if;
  if new.tx_type = 'transfer' and coalesce(current_setting('vertex.collect', true), '') <> '' then return new; end if;
  select * into r from public.tx_rules where code = new.tx_type;
  if not r.enabled then raise exception '%s are switched off', initcap(new.tx_type) using errcode = '42501'; end if;
  if new.tx_type <> 'transfer' and new.payment_gateway <> 'Internal' and new.payment_gateway <> all(s.channels) then
    raise exception 'The payment channel % is switched off', new.payment_gateway using errcode = '22023';
  end if;
  if new.amount < r.min_amount then raise exception 'The smallest % is ETB %', new.tx_type, r.min_amount using errcode = '22023'; end if;
  if new.amount > r.max_amount then raise exception 'The largest % is ETB %', new.tx_type, r.max_amount using errcode = '22023'; end if;
  if r.daily_limit is not null and not v_in then
    -- Wait for any other entry on this account, so two at the same moment cannot both pass.
    perform 1 from public.accounts where id = new.account_id for update;
    select coalesce(sum(amount), 0) into v_sum from public.counted_transactions
    where account_id = new.account_id and tx_type = new.tx_type and status <> 'Rejected'
      and not (tx_type = 'transfer' and balance_after > balance_before)
      -- The day of this entry, which is an earlier one for an entry with an earlier date.
      and (created_at at time zone 'Africa/Addis_Ababa')::date = (new.created_at at time zone 'Africa/Addis_Ababa')::date;
    if v_sum + new.amount > r.daily_limit then
      raise exception 'This account can still use ETB % % (daily % limit ETB %)', greatest(r.daily_limit - v_sum, 0), case when new.entered_at is null then 'today' else 'on that day' end, new.tx_type, r.daily_limit using errcode = '22023';
    end if;
  end if;
  if new.tx_type = 'deposit' and new.status = 'Completed' and new.amount > s.deposit_approval_above then
    raise exception 'Deposits above ETB % must be authorized by a second person', s.deposit_approval_above using errcode = '42501';
  end if;
  return new;
end; $$;

CREATE OR REPLACE FUNCTION public.work_waiting()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid; v_mine uuid[] := public.my_gm_branches(); v_steps jsonb;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  v_steps := jsonb_build_object(
    'collections', (select count(*) from public.loan_collections c where c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)),
    'guarantees', (select count(*) from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.status = 'Offered' and l.status = 'Pending' and public.may_enter_guarantee(g.branch_id)),
    'loans_manager', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is null and (branch_id = any(v_mine) or public.super_stands_in())),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is not null and public.may_pay_loan(branch_id)),
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when branch_approved_at is null then public.super_stands_in() or public.decides_for_branch(branch_id)
      when gm_needed and gm_approved_at is null then branch_id = any(v_mine) or public.super_stands_in() else public.may_pay_loan(branch_id) end));
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return case when cardinality(v_mine) > 0 then v_steps else '{}'::jsonb end; end if;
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

-- What can be taken from this account for this loan. Savings that guarantee another loan are left alone.
create or replace function public.collectable(p_loan uuid, a public.accounts) returns numeric language sql stable security definer set search_path = public as $$
  select case when a.status not in ('Verified', 'Credit Suspension') or a.matures_on > public.business_today() then 0 else
    greatest(0, round(least(a.balance - a.reserved_fund, public.member_funds(a.member_id) - coalesce((select sum(least(x.amount - x.collected, public.loan_owed(l))) from public.loan_guarantees x join public.loans l on l.id = x.loan_id
      where x.guarantor_id = a.member_id and x.status = 'Accepted' and l.id <> p_loan and l.status in ('Approved', 'Active', 'Written off')), 0) * 100 / greatest(coalesce(public.member_guarantee_percent(), 100), 1)), 2)) end;
$$;
create or replace function public.loan_all_owed(l public.loans) returns numeric language sql stable security definer set search_path = public as $$
  select case when l.status = 'Active' then l.outstanding_balance + public.loan_interest_due(l) + public.loan_penalty_due(l) when l.status = 'Written off' then l.outstanding_balance + l.interest_owed + l.penalty_owed else 0 end;
$$;

-- For the form: what is owed, and which savings can be used.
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
    'sources', coalesce((select jsonb_agg(jsonb_build_object('member', m.full_name, 'number', m.member_number, 'guarantee', s.g, 'left', s.v_left, 'waiting', s.v_wait, 'accounts',
        coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'number', a.account_number, 'category', a.category, 'free', least(public.collectable(l.id, a), coalesce(s.v_left - s.v_wait, 999999999999)),
            'locked', a.matures_on > public.business_today(), 'asked', exists (select 1 from public.loan_collections c where c.loan_id = l.id and c.account_id = a.id and c.status = 'Waiting')) order by a.created_at)
          from public.accounts a where a.member_id = m.id and a.status <> 'Closed'), '[]')) order by s.g is not null, m.full_name)
      from (select l.member_id as who, null::uuid as g, null::numeric as v_left, 0::numeric as v_wait
        union all select x.guarantor_id, x.id, x.amount - x.collected, coalesce((select sum(c.amount) from public.loan_collections c where c.guarantee_id = x.id and c.status = 'Waiting'), 0)
          from public.loan_guarantees x where x.loan_id = l.id and x.kind = 'member' and x.status = 'Accepted' and x.amount > x.collected) s join public.members m on m.id = s.who), '[]'));
end $$;

create or replace function public.ask_collection(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; a public.accounts%rowtype; g public.loan_guarantees%rowtype; m public.members%rowtype; r jsonb; v_amount numeric; v_reason text := btrim(coalesce(p->>'reason', '')); v_left numeric; v_from date; v_id uuid; v_no text; v_who text;
begin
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
  if exists (select 1 from public.loan_collections where loan_id = l.id and account_id = a.id and status = 'Waiting') then raise exception 'A request for this account is already waiting' using errcode = '22023'; end if;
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

-- Yes: the money goes to the loan account of the borrower and pays the loan at once. No: nothing moves.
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
    perform public.tell_member(v_user, 'loan', 'Your savings are not used', 'The money for loan ' || v_no || ' will not be taken from your account now.', l.id);
    if c.asked_by <> auth.uid() then perform public.notify_users(array[c.asked_by], 'result', 'Savings are not used', v_no || '. ' || v_note, l.id); end if;
    return jsonb_build_object('status', 'Refused');
  end if;
  if c.asked_by = public.second_person() then raise exception 'You asked for this, so another person must approve it' using errcode = '42501'; end if;
  if c.take_from > public.business_today() then raise exception 'The member has time until %. You can approve from that day on', to_char(c.take_from, 'DD Mon YYYY') using errcode = '22023'; end if;
  if l.status not in ('Active', 'Written off') then raise exception 'This loan is not open any more' using errcode = '22023'; end if;
  if l.status = 'Active' then
    if (public.loan_late(l)->>'days')::integer < 1 then raise exception 'This loan is not late any more. Refuse the request' using errcode = '22023'; end if;
    perform public.accrue_loan(l.id); select * into l from public.loans where id = l.id;
  end if;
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
      'free', case when c.status = 'Waiting' then public.collectable(l.id, a) end, 'owed', public.loan_all_owed(l), 'late', l.status = 'Written off' or (public.loan_late(l)->>'days')::integer > 0, 'by', p1.full_name, 'at', c.asked_at, 'decided_by', p2.full_name, 'decided_at', c.decided_at,
      'can', c.status = 'Waiting' and public.may_decide_collection(c.branch_id), 'mine', c.asked_by = public.second_person(), 'own', c.asked_by = auth.uid()) as j
    from public.loan_collections c join public.loans l on l.id = c.loan_id join public.members b on b.id = l.member_id join public.members m on m.id = c.member_id join public.accounts a on a.id = c.account_id
      left join public.profiles p1 on p1.id = c.asked_by left join public.profiles p2 on p2.id = c.decided_by
    where v_super or c.branch_id = any(v_mine) or public.can_ask_write_off(c.branch_id) order by (c.status = 'Waiting') desc, c.asked_at desc limit 200) q), '[]');
end $$;

create or replace function public.save_loan_collect(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'days', '') !~ '^[0-9]{1,4}$' or (p->>'days')::integer < 1 then raise exception 'Enter how many days late the loan must be, 1 or more' using errcode = '22023'; end if;
  if coalesce(p->>'notice', '') !~ '^[0-9]{1,3}$' or (p->>'notice')::integer > 365 then raise exception 'The notice can be 0 to 365 days' using errcode = '22023'; end if;
  update public.org_settings set loan_collect = jsonb_build_object('days', (p->>'days')::integer, 'notice', (p->>'notice')::integer), updated_by = auth.uid(), updated_at = now() where id;
end $$;

-- A loan that is repaid or released ends the requests that wait.
create or replace function public.collections_follow_loan() returns trigger language plpgsql security definer set search_path = public as $$
declare c record;
begin
  for c in update public.loan_collections set status = 'Ended', note = 'The loan is repaid', decided_at = now() where loan_id = new.id and status = 'Waiting' returning member_id loop
    perform public.tell_member((select user_id from public.members where id = c.member_id), 'loan', 'Your savings are not used', 'The loan is repaid, so no money is taken from your account.', new.id);
  end loop;
  return null;
end $$;
drop trigger if exists trg_collections_status on public.loans;
create trigger trg_collections_status after update of status on public.loans for each row when (old.status is distinct from new.status and new.status = 'Closed') execute function public.collections_follow_loan();
create or replace function public.collections_follow_guarantee() returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.loan_collections set status = 'Ended', note = 'The guarantee was released', decided_at = now() where guarantee_id = new.id and status = 'Waiting';
  return null;
end $$;
drop trigger if exists trg_collections_guarantee on public.loan_guarantees;
create trigger trg_collections_guarantee after update of status on public.loan_guarantees for each row when (old.status = 'Accepted' and new.status <> 'Accepted') execute function public.collections_follow_guarantee();

-- When the transfer is reversed, the guarantee counts again.
create or replace function public.collections_follow_reversal() returns trigger language plpgsql security definer set search_path = public as $$
declare c public.loan_collections%rowtype;
begin
  update public.loan_collections set status = 'Taken back' where transfer_id = new.reverses and status = 'Taken' returning * into c;
  if c.guarantee_id is not null then update public.loan_guarantees set collected = greatest(0, collected - c.taken) where id = c.guarantee_id; end if;
  return null;
end $$;
drop trigger if exists trg_collections_reversal on public.transactions;
create trigger trg_collections_reversal after insert or update of status on public.transactions for each row when (new.tx_type = 'reversal' and new.status = 'Completed') execute function public.collections_follow_reversal();

revoke all on function public.may_decide_collection(uuid), public.collectable(uuid, public.accounts), public.loan_all_owed(public.loans), public.collect_options(uuid), public.ask_collection(jsonb), public.decide_collection(uuid, boolean, text), public.collection_list(),
  public.save_loan_collect(jsonb), public.collections_follow_loan(), public.collections_follow_guarantee(), public.collections_follow_reversal() from public, anon, authenticated;
grant execute on function public.collect_options(uuid), public.ask_collection(jsonb), public.decide_collection(uuid, boolean, text), public.collection_list(), public.save_loan_collect(jsonb) to authenticated;
