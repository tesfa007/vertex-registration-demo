-- Collateral of a loan that is not repaid. The system never sells anything: people of Vertex sell the property outside the system.
-- Here is only the record: the branch asks, the member gets notice, the General Manager agrees with a lowest price, the property is sold
-- outside, and Finance records the money that came in. That money pays the loan. What is left over belongs to the owner of the property.

-- days: how late the loan must be. notice: days between the message and the first day of a decision. lowest: percent of the estimated value.
alter table public.org_settings add column if not exists collateral_recovery jsonb not null default '{"on": true, "days": 90, "notice": 30, "lowest": 80}';

create table if not exists public.collateral_recoveries (
  id uuid primary key default gen_random_uuid(),
  loan_id uuid not null references public.loans(id) on delete restrict,
  branch_id uuid references public.branches(id) on delete set null,
  guarantee_id uuid not null references public.loan_guarantees(id) on delete restrict,
  item_id uuid not null references public.register_items(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  value numeric(14,2) not null check (value > 0),
  lowest numeric(14,2) not null check (lowest >= 0),
  reason text not null,
  take_from date not null,
  -- Approved: people may sell it outside the system. Done: the money is recorded.
  status text not null default 'Waiting' check (status in ('Waiting', 'Approved', 'Refused', 'Ended', 'Done')),
  asked_by uuid references public.profiles(id) on delete set null,
  asked_at timestamptz not null default now(),
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  note text,
  sold_on date,
  price numeric(14,2) check (price > 0),
  costs numeric(14,2) check (costs >= 0),
  loan_paid numeric(14,2),
  rest numeric(14,2),
  rest_to text check (rest_to in ('account', 'owner')),
  buyer text,
  paper text,
  rest_paper text,
  channel text,
  tx_id uuid references public.transactions(id) on delete restrict,
  done_by uuid references public.profiles(id) on delete set null,
  done_at timestamptz
);
create index if not exists collateral_recoveries_loan on public.collateral_recoveries(loan_id);
create unique index if not exists collateral_recoveries_once on public.collateral_recoveries(item_id) where status in ('Waiting', 'Approved', 'Done');
alter table public.collateral_recoveries enable row level security;
revoke all on public.collateral_recoveries from public, anon, authenticated;
grant all on public.collateral_recoveries to service_role;
drop trigger if exists trg_audit on public.collateral_recoveries;
create trigger trg_audit after insert or update on public.collateral_recoveries for each row execute function public.write_audit_log('Collateral recovery');

create or replace function public.recovery_money(v numeric) returns text language sql immutable set search_path = public as $$ select 'ETB ' || to_char(v, 'FM999,999,999,990.00') $$;
create or replace function public.owner_is_borrower(p_item uuid, p_member uuid) returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select lower(regexp_replace(btrim(i.data->>'owner'), '\s+', ' ', 'g')) = lower(regexp_replace(btrim(m.full_name), '\s+', ' ', 'g')) from public.register_items i, public.members m where i.id = p_item and m.id = p_member), false);
$$;
-- What the savings and shares of the borrower can still pay. They come first.
create or replace function public.before_collateral(l public.loans) returns numeric language sql stable security definer set search_path = public as $$
  select (s->>'savings')::numeric + (s->>'worth')::numeric from (select public.shares_to_use(l, false) as s) q;
$$;
create or replace function public.other_loans_of(p_item uuid, p_loan uuid) returns text language sql stable security definer set search_path = public as $$
  select string_agg(coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), ', ') from public.loan_guarantees g join public.loans l on l.id = g.loan_id
  where g.item_id = p_item and g.status = 'Accepted' and l.id <> p_loan and l.status in ('Pending', 'Approved', 'Active', 'Written off');
$$;

-- For the form.
create or replace function public.recovery_options(p_loan uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.loans%rowtype; r jsonb; v_days integer;
begin
  perform public.require_staff();
  select * into l from public.loans where id = p_loan;
  if not found or not public.can_ask_write_off(l.branch_id) then raise exception 'This loan is not in your branch' using errcode = '42501'; end if;
  select collateral_recovery into r from public.org_settings where id; v_days := (public.loan_late(l)->>'days')::integer;
  return jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', (select full_name from public.members where id = l.member_id), 'owed', public.loan_all_owed(l), 'late', v_days,
    'on', (r->>'on')::boolean, 'days', (r->>'days')::integer, 'notice', (r->>'notice')::integer, 'percent', (r->>'lowest')::numeric, 'from', public.business_today() + (r->>'notice')::integer,
    'ready', l.status = 'Written off' or (l.status = 'Active' and v_days >= (r->>'days')::integer), 'first', public.before_collateral(l),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'code', i.code, 'name', i.name, 'category', i.data->>'category', 'owner', i.data->>'owner', 'own', public.owner_is_borrower(i.id, l.member_id), 'value', (i.data->>'estimated')::numeric,
        'lowest', round((i.data->>'estimated')::numeric * (r->>'lowest')::numeric / 100, 2), 'others', public.other_loans_of(i.id, l.id), 'asked', exists (select 1 from public.collateral_recoveries c where c.item_id = i.id and c.status in ('Waiting', 'Approved'))) order by i.code)
      from public.loan_guarantees g join public.register_items i on i.id = g.item_id where g.loan_id = l.id and g.kind = 'collateral' and g.status = 'Accepted' and i.status = 'Active'), '[]'));
end $$;

create or replace function public.ask_recovery(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype; g public.loan_guarantees%rowtype; i public.register_items%rowtype; m public.members%rowtype; r jsonb; v_reason text := btrim(coalesce(p->>'reason', '')); v_others text; v_from date; v_id uuid; v_no text; v_value numeric;
begin
  perform public.require_staff();
  select * into l from public.loans where id = nullif(p->>'loan', '')::uuid for update;
  if not found or not public.can_ask_write_off(l.branch_id) then raise exception 'This loan is not in your branch' using errcode = '42501'; end if;
  if l.status not in ('Active', 'Written off') then raise exception 'This loan is not open any more' using errcode = '22023'; end if;
  select collateral_recovery into r from public.org_settings where id;
  if not (r->>'on')::boolean then raise exception 'Using collateral for late loans is switched off' using errcode = '42501'; end if;
  if l.status = 'Active' and (public.loan_late(l)->>'days')::integer < (r->>'days')::integer then
    raise exception 'Collateral can be used when the loan is % days late. It is % days late now', r->>'days', public.loan_late(l)->>'days' using errcode = '22023'; end if;
  perform public.not_my_guarantee(array[l.member_id]);
  select * into g from public.loan_guarantees where id = nullif(p->>'item', '')::uuid and loan_id = l.id and kind = 'collateral' and status = 'Accepted' for update;
  if not found then raise exception 'Choose the collateral of this loan' using errcode = '22023'; end if;
  select * into i from public.register_items where id = g.item_id for update; v_value := (i.data->>'estimated')::numeric;
  if i.status <> 'Active' then raise exception 'This collateral is switched off' using errcode = '22023'; end if;
  if coalesce(v_value, 0) <= 0 then raise exception 'Write the estimated value of this collateral first, under Collateral Management' using errcode = '22023'; end if;
  if length(v_reason) not between 10 and 500 then raise exception 'Write what was tried to collect the money, 10 letters or more' using errcode = '22023'; end if;
  if exists (select 1 from public.collateral_recoveries where item_id = i.id and status in ('Waiting', 'Approved')) then raise exception 'A request for this collateral is already open' using errcode = '22023'; end if;
  v_others := public.other_loans_of(i.id, l.id);
  if v_others is not null then raise exception 'This collateral also covers %. It must be released there first', v_others using errcode = '22023'; end if;
  if public.before_collateral(l) >= public.loan_all_owed(l) then raise exception 'The savings and shares of the borrower cover what is owed. Use them first' using errcode = '22023'; end if;
  v_from := public.business_today() + (r->>'notice')::integer; v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8)));
  insert into public.collateral_recoveries(loan_id, branch_id, guarantee_id, item_id, member_id, value, lowest, reason, take_from, asked_by)
  values (l.id, l.branch_id, g.id, i.id, l.member_id, v_value, round(v_value * (r->>'lowest')::numeric / 100, 2), v_reason, v_from, auth.uid()) returning id into v_id;
  select * into m from public.members where id = l.member_id;
  perform public.tell_member(m.user_id, 'loan', 'Your collateral may be used for your loan', 'Loan ' || v_no || ' is not repaid. From ' || to_char(v_from, 'DD Mon YYYY') || ' on, Vertex can decide to sell ' || i.name || ' to pay it. This does not happen if the late payments are made before that day. Your branch can answer questions.', l.id);
  perform public.notify_users(case when public.general_manager_of(l.branch_id) is null then array(select id from public.profiles where role = 'super_admin' and account_status = 'active') else array[public.general_manager_of(l.branch_id)] end,
    'waiting_loan', 'Collateral to use for a late loan', v_no || ', ' || m.full_name || ': ' || i.name || ', value ' || public.recovery_money(v_value) || '. You can decide from ' || to_char(v_from, 'DD Mon YYYY') || ' on.', l.id);
  return jsonb_build_object('id', v_id, 'from', v_from, 'app', m.user_id is not null, 'phone', m.phone, 'name', m.full_name, 'owner', i.data->>'owner', 'own', public.owner_is_borrower(i.id, m.id));
end $$;

-- The General Manager agrees, changes the lowest price later, or stops it. The one who asked can take the request back while it waits.
create or replace function public.decide_recovery(p_id uuid, p_yes boolean, p_note text default null, p_lowest text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare c public.collateral_recoveries%rowtype; l public.loans%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_no text; v_name text; v_user uuid; v_low numeric; v_others text; v_new boolean;
begin
  perform public.require_staff();
  select x.* into l from public.loans x join public.collateral_recoveries y on y.loan_id = x.id where y.id = p_id for update of x;
  select * into c from public.collateral_recoveries where id = p_id for update;
  if c.id is null or not (public.may_decide_collection(c.branch_id) or (p_yes is false and c.status = 'Waiting' and c.asked_by = auth.uid())) then raise exception 'The General Manager of the branch decides about this' using errcode = '42501'; end if;
  if c.status not in ('Waiting', 'Approved') then raise exception 'This was already decided' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Agree or refuse' using errcode = '22023'; end if;
  if length(v_note) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  perform public.not_my_guarantee(array[c.member_id]);
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); select user_id into v_user from public.members where id = c.member_id; select name into v_name from public.register_items where id = c.item_id;
  if not p_yes then
    if coalesce(length(v_note), 0) < 5 then raise exception 'Write why, 5 letters or more' using errcode = '22023'; end if;
    update public.collateral_recoveries set status = 'Refused', decided_by = auth.uid(), decided_at = now(), note = v_note where id = c.id;
    perform public.tell_member(v_user, 'loan', 'Your collateral is not used', v_name || ' will not be sold for loan ' || v_no || ' now.', l.id);
    perform public.notify_users(case c.status when 'Approved' then public.loan_payers(c.branch_id) else '{}' end || c.asked_by, 'result', 'Collateral is not used', v_no || ', ' || v_name || ': do not sell it. ' || v_note, l.id);
    return jsonb_build_object('status', 'Refused');
  end if;
  if c.asked_by = public.second_person() then raise exception 'You asked for this, so another person must agree' using errcode = '42501'; end if;
  if c.take_from > public.business_today() then raise exception 'The member has time until %. You can decide from that day on', to_char(c.take_from, 'DD Mon YYYY') using errcode = '22023'; end if;
  if l.status not in ('Active', 'Written off') then raise exception 'This loan is not open any more' using errcode = '22023'; end if;
  if coalesce(btrim(p_lowest), '') <> '' and btrim(p_lowest) !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception 'Enter the lowest price' using errcode = '22023'; end if;
  v_low := coalesce(nullif(btrim(p_lowest), '')::numeric, c.lowest); v_new := c.status = 'Waiting';
  if v_low < c.lowest and coalesce(length(v_note), 0) < 5 then raise exception 'Write why the lowest price goes down, 5 letters or more' using errcode = '22023'; end if;
  if v_new then
    if l.status = 'Active' and (public.loan_late(l)->>'days')::integer < 1 then raise exception 'This loan is not late any more. Refuse the request' using errcode = '22023'; end if;
    if public.before_collateral(l) >= public.loan_all_owed(l) then raise exception 'The savings and shares of the borrower cover what is owed now. Use them first' using errcode = '22023'; end if;
    v_others := public.other_loans_of(c.item_id, l.id);
    if v_others is not null then raise exception 'This collateral also covers %. It must be released there first', v_others using errcode = '22023'; end if;
  end if;
  update public.collateral_recoveries set status = 'Approved', lowest = v_low, decided_by = auth.uid(), decided_at = now(), note = v_note where id = c.id;
  if v_new then
    perform public.tell_member(v_user, 'loan', 'Your collateral will be used for your loan', 'Loan ' || v_no || ' is not repaid, so ' || v_name || ' can now be sold by Vertex staff. The money pays the loan, and what is left over goes back to the owner. If you pay the loan before the sale, nothing is sold.', l.id);
    perform public.notify_users(public.loan_payers(c.branch_id), 'waiting_loan', 'Collateral: record the money after the sale', v_no || ', ' || v_name || '. Lowest price ' || public.recovery_money(v_low) || '.', l.id);
  end if;
  perform public.notify_users(array[c.asked_by], 'result', case when v_new then 'Collateral can be used' else 'New lowest price' end, v_no || ', ' || v_name || '. Lowest price ' || public.recovery_money(v_low) || '. The sale is made outside the system.', l.id);
  return jsonb_build_object('status', 'Approved', 'lowest', v_low);
end $$;

-- After the sale outside the system: Finance records the money that came in.
create or replace function public.record_recovery(p jsonb) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.collateral_recoveries%rowtype; l public.loans%rowtype; a public.accounts%rowtype; i public.register_items%rowtype; m public.members%rowtype; v_price numeric(14,2); v_costs numeric(14,2); v_day date; v_net numeric(14,2); v_pay numeric(14,2); v_rest numeric(14,2); v_in numeric(14,2);
  v_buyer text := btrim(coalesce(p->>'buyer', '')); v_paper text := btrim(coalesce(p->>'paper', '')); v_rp text := btrim(coalesce(p->>'rest_paper', '')); v_to text := nullif(p->>'rest', ''); v_ch text := p->>'channel'; v_key text; v_tx uuid; v_no text;
begin
  perform public.require_staff();
  select x.* into l from public.loans x join public.collateral_recoveries y on y.loan_id = x.id where y.id = nullif(p->>'id', '')::uuid for update of x;
  select * into c from public.collateral_recoveries where id = nullif(p->>'id', '')::uuid for update;
  if c.id is null or not public.may_pay_loan(c.branch_id) then raise exception 'Finance records the money of a sale' using errcode = '42501'; end if;
  if c.status <> 'Approved' then raise exception '%', case c.status when 'Waiting' then 'The General Manager has not agreed yet' else 'This is already closed' end using errcode = '22023'; end if;
  if c.decided_by = public.second_person() then raise exception 'You agreed to this, so another person must record the money' using errcode = '42501'; end if;
  if l.status not in ('Active', 'Written off') then raise exception 'This loan is not open any more' using errcode = '22023'; end if;
  perform public.not_my_guarantee(array[c.member_id]);
  if coalesce(p->>'price', '') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' or (p->>'price')::numeric <= 0 then raise exception 'Enter the price' using errcode = '22023'; end if;
  if coalesce(nullif(p->>'costs', ''), '0') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception 'Enter the costs of the sale, or 0' using errcode = '22023'; end if;
  v_price := (p->>'price')::numeric; v_costs := coalesce(nullif(p->>'costs', ''), '0')::numeric; v_net := v_price - v_costs;
  if v_price < c.lowest then raise exception 'The lowest price is %. The General Manager can change it', public.recovery_money(c.lowest) using errcode = '22023'; end if;
  if v_net <= 0 then raise exception 'The costs must be smaller than the price' using errcode = '22023'; end if;
  if coalesce(p->>'day', '') !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Enter the day of the sale' using errcode = '22023'; end if;
  v_day := (p->>'day')::date;
  if v_day > public.business_today() or v_day < c.take_from then raise exception 'The day of the sale must be from % to today', to_char(c.take_from, 'DD Mon YYYY') using errcode = '22023'; end if;
  if length(v_buyer) not between 3 and 100 then raise exception 'Write the name of the buyer' using errcode = '22023'; end if;
  if length(v_paper) not between 2 and 60 then raise exception 'Write the number of the sale paper' using errcode = '22023'; end if;
  if v_ch is null or not exists (select 1 from public.org_settings where id and v_ch = any(channels)) then raise exception 'Choose how the money came in' using errcode = '22023'; end if;
  if l.status = 'Active' then perform public.accrue_loan(l.id); select * into l from public.loans where id = l.id; end if;
  v_pay := least(v_net, l.outstanding_balance + l.interest_owed + l.penalty_owed); v_rest := v_net - v_pay;
  if v_rest = 0 then v_to := null; v_rp := '';
  elsif v_to is null or v_to not in ('account', 'owner') then raise exception '% is left over. Choose how the owner gets it', public.recovery_money(v_rest) using errcode = '22023';
  elsif v_to = 'account' and not public.owner_is_borrower(c.item_id, c.member_id) then raise exception 'The owner of the property is not the borrower, so the rest cannot go into this account' using errcode = '22023';
  elsif v_to = 'owner' and length(v_rp) not between 2 and 60 then raise exception 'Write the number of the paper the owner signed for the rest' using errcode = '22023'; end if;
  select * into a from public.accounts where id = l.account_id for update; select * into m from public.members where id = c.member_id; select * into i from public.register_items where id = c.item_id for update;
  if a.status not in ('Verified', 'Debit Suspension') then raise exception 'Account % cannot receive money now', a.account_number using errcode = '22023'; end if;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); v_in := v_pay + case when v_to = 'account' then v_rest else 0 end; v_key := 'recover:' || gen_random_uuid();
  perform set_config('vertex.collect', c.id::text, true);
  update public.accounts set balance = a.balance + v_in, updated_at = now() where id = a.id;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, checker_id, status, narration)
  values (v_key, encode(digest(c.id::text || '|' || v_in::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'COL-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'deposit', v_in, a.balance, a.balance + v_in, v_ch, v_paper, auth.uid(), c.decided_by, 'Completed', 'Collateral ' || i.code || ' for loan ' || v_no) returning id into v_tx;
  perform set_config('vertex.collect', '', true);
  update public.collateral_recoveries set status = 'Done', sold_on = v_day, price = v_price, costs = v_costs, loan_paid = v_pay, rest = v_rest, rest_to = v_to, buyer = v_buyer, paper = v_paper, rest_paper = nullif(v_rp, ''), channel = v_ch, tx_id = v_tx, done_by = auth.uid(), done_at = now() where id = c.id;
  update public.register_items set status = 'Inactive', updated_by = auth.uid(), updated_at = now() where id = i.id;
  perform public.post_loan_repayment(v_key || ':loan', l.id, v_pay, auth.uid());
  select * into l from public.loans where id = l.id;
  perform public.tell_member(m.user_id, 'loan', 'Your collateral paid your loan', i.name || ' was sold for ' || public.recovery_money(v_price) || case when v_costs > 0 then ', less ' || public.recovery_money(v_costs) || ' costs' else '' end || '. ' || public.recovery_money(v_pay) || ' paid loan ' || v_no || '.'
    || case when v_rest = 0 then '' when v_to = 'account' then ' ' || public.recovery_money(v_rest) || ' is left over and is in account ' || a.account_number || '.' else ' ' || public.recovery_money(v_rest) || ' is left over and was given to the owner.' end
    || case when l.status = 'Closed' then ' The loan is repaid.' else ' ' || public.recovery_money(public.loan_all_owed(l)) || ' is still owed.' end, l.id);
  perform public.notify_users(array_remove(array[c.asked_by, c.decided_by], null), 'result', 'Collateral paid a late loan', v_no || ', ' || i.name || ': ' || public.recovery_money(v_pay), l.id);
  return jsonb_build_object('status', 'Done', 'paid', v_pay, 'rest', v_rest, 'rest_to', v_to, 'loan', l.status, 'left', public.loan_all_owed(l));
end $$;

create or replace function public.recovery_list() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_super boolean := public.is_super_admin(); v_mine uuid[] := public.my_gm_branches();
begin
  perform public.require_staff();
  return coalesce((select jsonb_agg(q.j order by q.w desc, q.at desc) from (select c.status in ('Waiting', 'Approved') as w, c.asked_at as at, jsonb_build_object('id', c.id, 'loan_id', l.id, 'loan', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', m.full_name, 'number', m.member_number, 'phone', m.phone, 'app', m.user_id is not null,
      'code', i.code, 'name', i.name, 'category', i.data->>'category', 'owner', i.data->>'owner', 'own', public.owner_is_borrower(i.id, m.id), 'value', c.value, 'lowest', c.lowest, 'reason', c.reason, 'from', c.take_from, 'due', c.take_from <= public.business_today(), 'status', c.status, 'note', c.note, 'owed', public.loan_all_owed(l),
      'late', l.status = 'Written off' or (public.loan_late(l)->>'days')::integer > 0, 'first', c.status = 'Waiting' and public.before_collateral(l) >= public.loan_all_owed(l), 'sold_on', c.sold_on, 'price', c.price, 'costs', c.costs, 'paid', c.loan_paid, 'rest', c.rest, 'rest_to', c.rest_to, 'buyer', c.buyer, 'paper', c.paper, 'rest_paper', c.rest_paper, 'channel', c.channel,
      'by', p1.full_name, 'at', c.asked_at, 'decided_by', p2.full_name, 'decided_at', c.decided_at, 'done_by', p3.full_name, 'done_at', c.done_at,
      'can', c.status in ('Waiting', 'Approved') and public.may_decide_collection(c.branch_id), 'mine', c.asked_by = public.second_person(), 'own_request', c.status = 'Waiting' and c.asked_by = auth.uid(),
      'can_record', c.status = 'Approved' and public.may_pay_loan(c.branch_id), 'agreed_by_me', c.decided_by = public.second_person()) as j
    from public.collateral_recoveries c join public.loans l on l.id = c.loan_id join public.members m on m.id = c.member_id join public.register_items i on i.id = c.item_id
      left join public.profiles p1 on p1.id = c.asked_by left join public.profiles p2 on p2.id = c.decided_by left join public.profiles p3 on p3.id = c.done_by
    where v_super or c.branch_id = any(v_mine) or public.can_ask_write_off(c.branch_id) or public.may_pay_loan(c.branch_id) order by (c.status in ('Waiting', 'Approved')) desc, c.asked_at desc limit 200) q), '[]');
end $$;

create or replace function public.save_recovery_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'days', '') !~ '^[0-9]{1,4}$' or (p->>'days')::integer < 1 then raise exception 'Enter how many days late the loan must be, 1 or more' using errcode = '22023'; end if;
  if coalesce(p->>'notice', '') !~ '^[0-9]{1,3}$' or (p->>'notice')::integer > 365 then raise exception 'The notice can be 0 to 365 days' using errcode = '22023'; end if;
  if coalesce(p->>'lowest', '') !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$' or (p->>'lowest')::numeric > 100 then raise exception 'The lowest price can be 0 to 100 percent of the value' using errcode = '22023'; end if;
  update public.org_settings set collateral_recovery = jsonb_build_object('on', coalesce((p->>'on')::boolean, true), 'days', (p->>'days')::integer, 'notice', (p->>'notice')::integer, 'lowest', (p->>'lowest')::numeric), updated_by = auth.uid(), updated_at = now() where id;
end $$;

-- A loan that is repaid, or collateral that is released, ends what is open. Everybody hears that nothing may be sold.
create or replace function public.end_recoveries(p_loan uuid, p_guarantee uuid, p_note text) returns void language plpgsql security definer set search_path = public as $$
declare c public.collateral_recoveries%rowtype; v_name text;
begin
  for c in select * from public.collateral_recoveries where status in ('Waiting', 'Approved') and (loan_id = p_loan or guarantee_id = p_guarantee) for update loop
    update public.collateral_recoveries set status = 'Ended', note = p_note where id = c.id;
    select name into v_name from public.register_items where id = c.item_id;
    perform public.tell_member((select user_id from public.members where id = c.member_id), 'loan', 'Your collateral is not used', p_note || ', so ' || v_name || ' is not sold.', c.loan_id);
    perform public.notify_users(case c.status when 'Approved' then public.loan_payers(c.branch_id) else '{}' end || array_remove(array[c.asked_by, c.decided_by], null), 'result', 'Collateral: do not sell', v_name || '. ' || p_note || '.', c.loan_id);
  end loop;
end $$;
create or replace function public.recoveries_follow() returns trigger language plpgsql security definer set search_path = public as $$
declare c public.collateral_recoveries%rowtype;
begin
  if tg_table_name = 'loans' then perform public.end_recoveries(new.id, null, 'The loan is repaid');
  elsif tg_table_name = 'loan_guarantees' then perform public.end_recoveries(null, new.id, 'The collateral was released');
  else
    -- The entry was a mistake and is reversed: Finance can record the money again. The audit log keeps the first entry.
    select * into c from public.collateral_recoveries where tx_id = new.reverses and status = 'Done' for update;
    if found then
      update public.collateral_recoveries set status = 'Approved', note = 'The entry was reversed', sold_on = null, price = null, costs = null, loan_paid = null, rest = null, rest_to = null, buyer = null, paper = null, rest_paper = null, channel = null, tx_id = null, done_by = null, done_at = null where id = c.id;
      update public.register_items set status = 'Active', updated_at = now() where id = c.item_id;
    end if;
  end if;
  return null;
end $$;
drop trigger if exists trg_recoveries_loan on public.loans;
create trigger trg_recoveries_loan after update of status on public.loans for each row when (old.status is distinct from new.status and new.status = 'Closed') execute function public.recoveries_follow();
drop trigger if exists trg_recoveries_guarantee on public.loan_guarantees;
create trigger trg_recoveries_guarantee after update of status on public.loan_guarantees for each row when (old.status = 'Accepted' and new.status <> 'Accepted') execute function public.recoveries_follow();
drop trigger if exists trg_recoveries_reversal on public.transactions;
create trigger trg_recoveries_reversal after insert or update of status on public.transactions for each row when (new.tx_type = 'reversal' and new.status = 'Completed') execute function public.recoveries_follow();

-- Collateral that is used for a late loan covers no other loan. Collateral that is gone stays switched off.
create or replace function public.guard_recovered() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'register_items' then
    if exists (select 1 from public.collateral_recoveries where item_id = new.id and status = 'Done') then raise exception 'This collateral was sold, so it stays off' using errcode = '22023'; end if;
  elsif exists (select 1 from public.collateral_recoveries where item_id = new.item_id and status in ('Waiting', 'Approved', 'Done') and loan_id <> new.loan_id) then
    raise exception 'This collateral is used for another late loan' using errcode = '22023';
  end if;
  return new;
end $$;
drop trigger if exists trg_guard_recovered on public.register_items;
create trigger trg_guard_recovered before update of status on public.register_items for each row when (new.kind = 'collateral' and old.status = 'Inactive' and new.status = 'Active') execute function public.guard_recovered();
drop trigger if exists trg_guard_recovered on public.loan_guarantees;
create trigger trg_guard_recovered before insert or update of status, item_id on public.loan_guarantees for each row when (new.item_id is not null and new.status = 'Accepted') execute function public.guard_recovered();

/* ---------- earlier functions, with this step added ---------- */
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
  if new.tx_type in ('transfer', 'deposit') and coalesce(current_setting('vertex.collect', true), '') <> '' then return new; end if;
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

create or replace function public.late_loans()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'member', m.full_name,
      'member_number', m.member_number, 'phone', m.phone, 'outstanding', l.outstanding_balance, 'penalty', public.loan_penalty_due(l), 'extensions', l.extensions, 'collateral', exists (select 1 from public.loan_guarantees g join public.register_items i on i.id = g.item_id where g.loan_id = l.id and g.kind = 'collateral' and g.status = 'Accepted' and i.status = 'Active'), 'late', q.late,
      'steps', coalesce((select jsonb_agg(jsonb_build_object('step', s.step, 'note', s.note, 'at', s.created_at, 'by', p.full_name) order by s.created_at)
        from public.loan_steps s left join public.profiles p on p.id = s.created_by where s.loan_id = l.id), '[]')) order by (q.late->>'days')::integer desc)
    from public.loans l join public.members m on m.id = l.member_id cross join lateral (select public.loan_late(l) late) q
    where l.status = 'Active' and (public.can_ask_write_off(l.branch_id) or l.branch_id = any((select public.my_gm_branches())::uuid[])) and (q.late->>'days')::integer > 0), '[]');
end; $$;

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
    'recoveries', (select count(*) from public.collateral_recoveries c where (c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)) or (c.status = 'Approved' and public.may_pay_loan(c.branch_id))),
    'guarantees', (select count(*) from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.status = 'Offered' and l.status = 'Pending' and public.may_enter_guarantee(g.branch_id)),
    'loans_manager', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is null and (branch_id = any(v_mine) or public.super_stands_in())),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is not null and public.may_pay_loan(branch_id)),
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when branch_approved_at is null then public.super_stands_in() or public.decides_for_branch(branch_id)
      when gm_needed and gm_approved_at is null then branch_id = any(v_mine) or public.super_stands_in() else public.may_pay_loan(branch_id) end));
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return case when cardinality(v_mine) > 0 then v_steps else v_reports end; end if;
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

create or replace function public.my_guarantees() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; v_pct numeric := public.member_guarantee_percent();
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid();
  if not found then return null; end if;
  return jsonb_build_object('on', v_pct is not null, 'percent', v_pct, 'room', public.guarantee_room(m.id), 'held', public.guarantee_hold(m.id), 'member_id', m.id, 'name', m.full_name, 'kinds', public.guarantee_kinds(),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'product', l.product_type, 'amount', l.principal, 'months', l.term_months, 'open', l.status = 'Pending', 'cover', least(l.principal, public.loan_cover(l.id)),
        'list', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'kind', g.kind, 'name', case g.kind when 'collateral' then coalesce(i.name, g.data->>'name') when 'own' then 'My savings and shares' else x.full_name end, 'type', coalesce(i.data->>'category', g.data->>'category'),
            'amount', case g.kind when 'collateral' then coalesce((i.data->>'estimated')::numeric, (g.data->>'value')::numeric) else g.amount end, 'cover', public.guarantee_cover(g), 'status', g.status,
            'recovery', (select jsonb_build_object('status', c.status, 'from', c.take_from) from public.collateral_recoveries c where c.guarantee_id = g.id and c.status in ('Waiting', 'Approved', 'Done') limit 1), 'note', case when g.status = 'Refused' then g.note end) order by g.created_at)
          from public.loan_guarantees g left join public.register_items i on i.id = g.item_id left join public.members x on x.id = g.guarantor_id where g.loan_id = l.id and g.status <> 'Withdrawn'), '[]')) order by l.status <> 'Pending', l.created_at desc)
      from public.loans l where l.member_id = m.id and l.product_type <> 'Instant Credit' and l.status in ('Pending', 'Approved', 'Active')), '[]'),
    'asked', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'from', b.full_name, 'number', b.member_number, 'amount', g.amount, 'product', l.product_type, 'loan', l.principal, 'months', l.term_months, 'purpose', l.purpose) order by g.created_at)
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members b on b.id = g.member_id where g.guarantor_id = m.id and g.kind = 'member' and g.status = 'Asked' and l.status = 'Pending'), '[]'),
    'given', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'from', b.full_name, 'amount', g.amount, 'left', least(g.amount - g.collected, public.loan_owed(l)), 'taken', g.collected,
        'plan', (select jsonb_build_object('amount', c.amount, 'from', c.take_from) from public.loan_collections c where c.guarantee_id = g.id and c.status = 'Waiting' order by c.take_from limit 1), 'back', l.status = 'Pending', 'started', l.status <> 'Pending') order by g.created_at)
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members b on b.id = g.member_id where g.guarantor_id = m.id and g.kind = 'member' and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off')), '[]'));
end $$;

create or replace function public.collateral_desk() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; v_super boolean := public.is_super_admin(); v_edit boolean;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' or not (v_super or public.has_permission('members.view_branch') or public.has_permission('loans.process_branch')) then raise exception 'Your access does not include loans' using errcode = '42501'; end if;
  v_edit := v_super or public.has_permission('loans.process_branch');
  return jsonb_build_object('edit', v_edit, 'kinds', public.guarantee_kinds(),
    'offers', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'at', g.created_at, 'data', g.data, 'loan', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'amount', l.principal, 'member_id', m.id, 'member', m.full_name || ' (' || m.member_number || ')', 'branch', b.name) order by g.created_at)
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members m on m.id = g.member_id left join public.branches b on b.id = g.branch_id where g.status = 'Offered' and l.status = 'Pending' and (v_super or g.branch_id = me.branch_id)), '[]'),
    'items', coalesce((select jsonb_agg(x.j order by x.on_top desc, x.at desc) from (select i.status = 'Active' as on_top, i.created_at as at, jsonb_build_object('id', i.id, 'code', i.code, 'name', i.name, 'status', i.status, 'sold', exists (select 1 from public.collateral_recoveries c where c.item_id = i.id and c.status = 'Done'), 'data', i.data, 'branch', b.name, 'branch_id', i.branch_id,
        'member', (select full_name || ' (' || member_number || ')' from public.members where id = nullif(i.data->>'member_id', '')::uuid), 'cover', round(public.collateral_cover(i.data->>'category', (i.data->>'estimated')::numeric), 2),
        'loans', coalesce((select jsonb_agg(jsonb_build_object('number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', m.full_name, 'status', l.status, 'owed', public.loan_owed(l)) order by l.created_at) from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members m on m.id = l.member_id
          where g.item_id = i.id and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off')), '[]')) as j
      from public.register_items i left join public.branches b on b.id = i.branch_id where i.kind = 'collateral' and (v_super or i.branch_id = me.branch_id) order by i.status, i.created_at desc limit 500) x), '[]'),
    'loans', case when v_edit then coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', m.full_name, 'member_id', m.id, 'amount', l.principal, 'cover', least(l.principal, public.loan_cover(l.id))) order by l.created_at)
      from public.loans l join public.members m on m.id = l.member_id where l.status = 'Pending' and l.product_type <> 'Instant Credit' and (v_super or l.branch_id = me.branch_id)), '[]') else '[]'::jsonb end);
end $$;

revoke all on function public.recovery_money(numeric), public.owner_is_borrower(uuid, uuid), public.before_collateral(public.loans), public.other_loans_of(uuid, uuid), public.recovery_options(uuid), public.ask_recovery(jsonb), public.decide_recovery(uuid, boolean, text, text), public.record_recovery(jsonb),
  public.recovery_list(), public.save_recovery_rules(jsonb), public.end_recoveries(uuid, uuid, text), public.recoveries_follow(), public.guard_recovered() from public, anon, authenticated;
grant execute on function public.recovery_options(uuid), public.ask_recovery(jsonb), public.decide_recovery(uuid, boolean, text, text), public.record_recovery(jsonb), public.recovery_list(), public.save_recovery_rules(jsonb) to authenticated;
