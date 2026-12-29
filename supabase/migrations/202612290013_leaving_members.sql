-- Leaving members: a member ends the membership, Vertex ends it, or a member died and the heirs are paid.
-- Several people share it: the branch records it, others check savings, loans and money, the General Manager decides, and Finance pays.
-- The member becomes inactive. Nothing is deleted: the details, accounts, transactions, shares and loans stay for later.
-- Sample rules, all of them settings: 30 days notice, no fee, and three checks before the decision.
alter table public.org_settings add column if not exists exit_rules jsonb not null default '{"notice":30,"fee":0,"checks":["savings","loans","money"]}'::jsonb;
alter table public.members add column if not exists left_at timestamptz;
alter table public.members add column if not exists left_how text;
alter table public.members drop constraint if exists members_left_check;
alter table public.members add constraint members_left_check check ((left_at is null and left_how is null) or (left_at is not null and left_how in ('left', 'died', 'removed')));
create index if not exists idx_members_left on public.members(left_at) where left_at is not null;

create table if not exists public.member_exits (
  id uuid primary key default gen_random_uuid(),
  number text not null unique default 'LEV-' || upper(substr(gen_random_uuid()::text, 1, 8)),
  member_id uuid not null references public.members(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  kind text not null check (kind in ('left', 'died', 'removed')),
  reason text not null,
  -- Only after a death: the day, and the number of the death certificate or court paper.
  died_on date,
  paper text,
  from_app boolean not null default false,
  wish text,
  pay_from date not null,
  -- Paying: the accounts are settled, and at least one heir has not been paid yet.
  status text not null default 'Waiting' check (status in ('Waiting', 'Approved', 'Paying', 'Done', 'Refused', 'Taken back')),
  -- Who gets the money: name, rel, share, amount, and after the payment id_paper, channel, reference, tx, at, by.
  heirs jsonb not null default '[]'::jsonb,
  figures jsonb,
  -- Who checked what: {savings: {ok, note, by, at}, loans: ..., money: ...}
  checks jsonb not null default '{}'::jsonb,
  account_id uuid references public.accounts(id) on delete restrict,
  asked_by uuid references public.profiles(id) on delete set null,
  asked_at timestamptz not null default now(),
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  note text,
  settled_by uuid references public.profiles(id) on delete set null,
  settled_at timestamptz,
  done_at timestamptz,
  returned_by uuid references public.profiles(id) on delete set null,
  returned_at timestamptz,
  return_note text
);
create unique index if not exists member_exits_one_open on public.member_exits(member_id) where status in ('Waiting', 'Approved', 'Paying');
create index if not exists idx_member_exits_branch on public.member_exits(branch_id, status);
create index if not exists idx_member_exits_member on public.member_exits(member_id);
create index if not exists idx_member_exits_account on public.member_exits(account_id);
alter table public.member_exits enable row level security;
revoke all on public.member_exits from public, anon, authenticated;
grant all on public.member_exits to service_role;
drop trigger if exists trg_audit on public.member_exits;
create trigger trg_audit after insert or update on public.member_exits for each row execute function public.write_audit_log('Leaving member');

-- Rights for the user groups. Groups and roles that already do this kind of work get the checks. The decision is given to nobody here:
-- the General Manager of a branch has it, and a Super Admin can give it to a group.
do $$
begin
  if not exists (select 1 from public.permission_catalog where permission = 'exit.decide') then
    insert into public.permission_catalog (permission, module, label, sort) values
      ('exit.check_savings', 'Leaving members', 'Check the person, savings and deposits of a leaving member', 90),
      ('exit.check_loans', 'Leaving members', 'Check the loans and guarantees of a leaving member', 91),
      ('exit.check_money', 'Leaving members', 'Check the shares and the money to pay out to a leaving member', 92),
      ('exit.decide', 'Leaving members', 'General Manager: decide who leaves or comes back, and close accounts for good', 93);
    insert into public.role_permissions (role, permission) values ('branch_manager', 'exit.check_savings'), ('customer_service_officer', 'exit.check_savings'), ('loan_officer', 'exit.check_loans'), ('finance_officer', 'exit.check_money') on conflict do nothing;
    insert into public.user_group_permissions (group_id, permission)
      select distinct g.group_id, x.new from public.user_group_permissions g join (values ('members.update_branch', 'exit.check_savings'), ('branch.approve', 'exit.check_savings'), ('loans.process_branch', 'exit.check_loans'), ('finance.disburse_loan', 'exit.check_money')) x(old, new) on x.old = g.permission on conflict do nothing;
  end if;
end $$;

-- 1. After a member has left, and as soon as a death is recorded, nothing new starts for that person.
create or replace function public.guard_left_member() returns trigger language plpgsql security definer set search_path = public as $$
declare v_member uuid := new.member_id; m record; v_type text;
begin
  if coalesce(current_setting('vertex.exit', true), '') = v_member::text then return new; end if;
  select left_at, exists (select 1 from public.member_exits x where x.member_id = q.id and x.kind = 'died' and x.status in ('Waiting', 'Approved', 'Paying')) as died into m from public.members q where q.id = v_member;
  if m.left_at is null and not coalesce(m.died, false) then return new; end if;
  if tg_table_name = 'transactions' then
    if new.status = 'Rejected' then return new; end if;
    v_type := new.tx_type;
    if m.left_at is null and not (v_type in ('withdrawal', 'share_purchase', 'loan_disbursement') or (v_type = 'transfer' and new.balance_after < new.balance_before and coalesce(current_setting('vertex.collect', true), '') = '')) then return new; end if;
  end if;
  raise exception '%', case when m.left_at is null then 'The death of this member is recorded. The money goes to the heirs in Leaving Members' else 'This member has left Vertex' end using errcode = '42501';
end $$;
drop trigger if exists trg_left_member on public.transactions;
create trigger trg_left_member before insert or update of status on public.transactions for each row execute function public.guard_left_member();
drop trigger if exists trg_left_member on public.accounts;
create trigger trg_left_member before insert on public.accounts for each row execute function public.guard_left_member();
drop trigger if exists trg_left_member on public.shares;
create trigger trg_left_member before insert on public.shares for each row execute function public.guard_left_member();
drop trigger if exists trg_left_member on public.loans;
create trigger trg_left_member before insert on public.loans for each row execute function public.guard_left_member();

-- Only the functions below change these two columns, and the details of a member who left stay as they were.
create or replace function public.keep_left_member() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or coalesce(current_setting('vertex.exit', true), '') = new.id::text then return new; end if;
  if tg_op = 'INSERT' then new.left_at := null; new.left_how := null; return new; end if;
  if old.left_at is not null then raise exception 'This member has left Vertex, so the details stay as they were' using errcode = '42501'; end if;
  new.left_at := old.left_at; new.left_how := old.left_how;
  return new;
end $$;
drop trigger if exists trg_keep_left_member on public.members;
create trigger trg_keep_left_member before insert or update on public.members for each row execute function public.keep_left_member();

-- A withdrawal still needs two people. For a leaving member the first one is who approved the request, and the trigger checks that itself.
create or replace function public.enforce_withdrawal_second_person() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.tx_type = 'withdrawal' and new.status <> 'Pending' and not (coalesce(current_setting('vertex.exit', true), '') = new.member_id::text
     and exists (select 1 from public.member_exits e where e.member_id = new.member_id and e.status in ('Approved', 'Paying') and e.decided_by = new.checker_id and new.maker_id = auth.uid() and e.decided_by is distinct from public.second_person())) then
    raise exception 'Withdrawals must be requested and then authorized by a second officer' using errcode = '42501';
  end if;
  return new;
end $$;

-- 2. Rights.
create or replace function public.may_ask_exit(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or (p_branch = public.my_branch() and (public.has_permission('members.create_branch') or public.has_permission('members.update_branch') or public.has_permission('branch.approve')));
$$;
-- Who has a right for this branch. A branch without such a person is served by the head office.
create or replace function public.exit_people(p_perm text, p_branch uuid) returns uuid[] language sql stable security definer set search_path = public as $$
  with f as (select p.id, p.branch_id = p_branch as here, b.office_type = 'Head Office' as head from public.profiles p left join public.branches b on b.id = p.branch_id
    where p.account_status = 'active' and p.role not in ('customer', 'super_admin') and public.staff_base_permission(p.id, p_perm))
  select coalesce(array_agg(id), '{}') from f where here or (head and not exists (select 1 from f x where x.here));
$$;
create or replace function public.exit_deciders(p_branch uuid) returns uuid[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(distinct x), '{}') from unnest(public.exit_people('exit.decide', p_branch) || public.general_manager_of(p_branch)) x where x is not null;
$$;
-- The Super Admin stands in while that switch is on, and where nobody else can do the step.
create or replace function public.may_check_exit(p_part text, p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.super_stands_in() or (public.has_permission('exit.check_' || p_part) and auth.uid() = any(public.exit_people('exit.check_' || p_part, p_branch)))
    or (public.is_super_admin() and cardinality(public.exit_people('exit.check_' || p_part, p_branch)) = 0);
$$;
create or replace function public.may_decide_exit(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.super_stands_in() or p_branch = any(public.my_gm_branches()) or (public.has_permission('exit.decide') and auth.uid() = any(public.exit_people('exit.decide', p_branch)))
    or (public.is_super_admin() and cardinality(public.exit_deciders(p_branch)) = 0);
$$;
create or replace function public.exit_part_name(p text) returns text language sql immutable as $$
  select case p when 'savings' then 'Person, savings and deposits' when 'loans' then 'Loans and guarantees' when 'money' then 'Shares and money to pay out' end;
$$;
-- The checks that are asked for, in the same order everywhere.
create or replace function public.exit_parts() returns text[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(p order by n), '{}') from public.org_settings o, unnest(array['savings', 'loans', 'money']) with ordinality z(p, n) where o.id and o.exit_rules->'checks' ? p;
$$;
create or replace function public.exit_unchecked(e public.member_exits) returns text[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(p order by n), '{}') from unnest(public.exit_parts()) with ordinality z(p, n) where not coalesce((e.checks->p->>'ok')::boolean, false);
$$;
-- One person does one thing: who recorded the request does not check it, one person gives one check, and who checked does not decide.
create or replace function public.exit_took_part(e public.member_exits, p_part text default null) returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.second_person() is not null and (e.asked_by = public.second_person() or exists (select 1 from jsonb_each(e.checks) c where c.key is distinct from p_part and (c.value->>'by')::uuid = public.second_person())), false);
$$;
-- What the signed-in person can do now: check, decide, pay or nothing.
create or replace function public.exit_step(e public.member_exits) returns text language plpgsql stable security definer set search_path = public as $$
declare v_open text[];
begin
  if e.status in ('Approved', 'Paying') then return case when e.pay_from <= public.business_today() and public.may_pay_loan(e.branch_id) and e.decided_by is distinct from public.second_person() then 'pay' end; end if;
  if e.status <> 'Waiting' then return null; end if;
  v_open := public.exit_unchecked(e);
  if cardinality(v_open) = 0 then return case when not public.exit_took_part(e) and public.may_decide_exit(e.branch_id) then 'decide' end; end if;
  return case when exists (select 1 from unnest(v_open) p where not public.exit_took_part(e, p) and public.may_check_exit(p, e.branch_id)) then 'check' end;
end $$;

-- 3. The figures and what must be settled first.
-- Interest of the months that no list has paid yet, up to yesterday. Same rule as the monthly list.
create or replace function public.exit_interest(a public.accounts) returns numeric language plpgsql stable security definer set search_path = public as $$
declare v_from date; v_to date := public.business_today(); v_start timestamptz; v_days numeric;
begin
  if a.status <> 'Verified' or coalesce(a.interest_rate, 0) <= 0 then return 0; end if;
  select coalesce(max(coalesce(period_end, (period + interval '1 month')::date)) filter (where status = 'Completed'), min(period) filter (where status = 'Pending'), date_trunc('month', v_to)::date) into v_from from public.posting_runs where kind = 'savings_interest';
  if v_from >= v_to then return 0; end if;
  v_start := v_from::timestamp at time zone 'Africa/Addis_Ababa';
  select a.balance * (v_to - v_from) - coalesce(sum(case side when 'Credit' then amount else -amount end * (day - v_from)), 0) into v_days from public.ledger_lines where account_id = a.id and class = 'Liability' and created_at >= v_start;
  return greatest(round(v_days * a.interest_rate / 100 / 365, 2), 0);
end $$;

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

-- Who hears about a request: first the people who check, and after the last check who decides.
create or replace function public.exit_tell_next(e public.member_exits) returns void language plpgsql security definer set search_path = public as $$
declare v_open text[] := public.exit_unchecked(e); v_who uuid[]; p text; v_name text := (select full_name from public.members where id = e.member_id); v_what text := case e.kind when 'died' then ' died' when 'removed' then ': Vertex ends the membership' else ' wants to leave' end || ' (' || e.number || ').';
begin
  if cardinality(v_open) = 0 then
    v_who := public.exit_deciders(e.branch_id);
    perform public.notify_users(case when cardinality(v_who) = 0 then public.super_admins() else v_who end, 'waiting_member', 'Leaving member to decide', v_name || v_what || ' Every check is done. Open Member Management, Leaving Members.', e.id);
    return;
  end if;
  foreach p in array v_open loop
    v_who := public.exit_people('exit.check_' || p, e.branch_id);
    perform public.notify_users(case when cardinality(v_who) = 0 then public.super_admins() else array_remove(v_who, e.asked_by) end, 'waiting_member', 'Leaving member to check', v_name || v_what || ' To check: ' || lower(public.exit_part_name(p)) || '. Open Member Management, Leaving Members.', e.id);
  end loop;
end $$;

-- 4. Asking.
create or replace function public.exit_check(p_member uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; v_rules jsonb := (select exit_rules from public.org_settings where id);
begin
  perform public.require_staff();
  select * into m from public.members where id = p_member;
  if m.id is null or not public.may_ask_exit(m.branch_id) then raise exception 'The branch of the member does this' using errcode = '42501'; end if;
  return jsonb_build_object('id', m.id, 'name', m.full_name, 'number', m.member_number, 'person', m.kind = 'individual', 'left_at', m.left_at, 'open', exists (select 1 from public.member_exits where member_id = m.id and status in ('Waiting', 'Approved', 'Paying')),
    'left', public.exit_facts(m.id, 'left'), 'died', public.exit_facts(m.id, 'died'), 'removed', public.exit_facts(m.id, 'removed'), 'notice', (v_rules->>'notice')::integer, 'today', public.business_today(),
    'heirs', case when jsonb_typeof(m.application->'heirs') = 'array' and jsonb_array_length(m.application->'heirs') > 0 then (select jsonb_agg(jsonb_build_object('name', h->>'name', 'rel', h->>'rel', 'share', h->>'share')) from jsonb_array_elements(m.application->'heirs') h)
      when coalesce(m.nominee_name, 'Not given') <> 'Not given' then jsonb_build_array(jsonb_build_object('name', m.nominee_name, 'rel', m.nominee_relationship, 'share', '100')) else '[]' end);
end $$;

create or replace function public.ask_exit(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; e public.member_exits%rowtype; v_kind text := p->>'kind'; v_why text := btrim(coalesce(p->>'reason', '')); v_day date; v_paper text; v_heirs jsonb := '[]'; h jsonb; v_sum numeric := 0; f jsonb; v_today date := public.business_today();
begin
  perform public.require_staff();
  select * into m from public.members where id = nullif(p->>'member', '')::uuid for update;
  if m.id is null or not public.may_ask_exit(m.branch_id) then raise exception 'The branch of the member does this' using errcode = '42501'; end if;
  if m.left_at is not null then raise exception 'This member has already left' using errcode = '22023'; end if;
  if exists (select 1 from public.member_exits where member_id = m.id and status in ('Waiting', 'Approved', 'Paying')) then raise exception 'There is already an open request for this member' using errcode = '22023'; end if;
  if v_kind is null or v_kind not in ('left', 'died', 'removed') then raise exception 'Choose why the membership ends' using errcode = '22023'; end if;
  if v_kind = 'died' then
    if m.kind <> 'individual' then raise exception 'This is only for a person' using errcode = '22023'; end if;
    if coalesce(p->>'died_on', '') !~ '^\d{4}-\d\d-\d\d$' then raise exception 'Enter the day of the death' using errcode = '22023'; end if;
    v_day := (p->>'died_on')::date; if v_day > v_today or v_day < v_today - 7300 then raise exception 'Check the day of the death' using errcode = '22023'; end if;
    v_paper := btrim(coalesce(p->>'paper', '')); if length(v_paper) not between 2 and 60 then raise exception 'Enter the number of the death certificate or court paper' using errcode = '22023'; end if;
    if jsonb_typeof(p->'heirs') is distinct from 'array' or jsonb_array_length(p->'heirs') not between 1 and 10 then raise exception 'Add the heirs, up to 10' using errcode = '22023'; end if;
    for h in select * from jsonb_array_elements(p->'heirs') loop
      if length(btrim(coalesce(h->>'name', ''))) not between 3 and 100 then raise exception 'Write the full name of every heir' using errcode = '22023'; end if;
      if coalesce(h->>'share', '') !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$' or (h->>'share')::numeric not between 0.01 and 100 then raise exception 'Enter the part of % in percent', btrim(h->>'name') using errcode = '22023'; end if;
      v_sum := v_sum + (h->>'share')::numeric;
      v_heirs := v_heirs || jsonb_build_object('name', btrim(h->>'name'), 'rel', left(btrim(coalesce(h->>'rel', '')), 60), 'share', (h->>'share')::numeric);
    end loop;
    if v_sum <> 100 then raise exception 'The parts of the heirs make % percent. They must make 100', trim_scale(v_sum) using errcode = '22023'; end if;
    if v_why = '' then v_why := 'The member died'; end if;
  else v_heirs := jsonb_build_array(jsonb_build_object('name', m.full_name, 'rel', '', 'share', 100)); end if;
  if length(v_why) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  insert into public.member_exits(member_id, branch_id, kind, reason, died_on, paper, pay_from, heirs, asked_by)
  values (m.id, m.branch_id, v_kind, v_why, v_day, v_paper, v_today + case v_kind when 'died' then 0 else (select (exit_rules->>'notice')::integer from public.org_settings where id) end, v_heirs, auth.uid()) returning * into e;
  f := public.exit_facts(m.id, v_kind);
  perform public.exit_tell_next(e);
  if v_kind = 'left' then perform public.tell_member(m.user_id, 'account', 'Your request to leave is recorded', 'Your branch recorded that you want to leave Vertex SACCO. You get an answer here.', e.id); end if;
  return jsonb_build_object('id', e.id, 'number', e.number, 'pay_from', e.pay_from, 'checks', cardinality(public.exit_unchecked(e)), 'blockers', f->'blockers');
end $$;

-- In the app.
create or replace function public.my_exit() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; e public.member_exits%rowtype; o record;
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid();
  if m.id is null then raise exception 'You are not a member yet' using errcode = '22023'; end if;
  select * into e from public.member_exits where member_id = m.id order by asked_at desc limit 1;
  select exit_rules, channels into o from public.org_settings where id;
  return public.exit_facts(m.id, 'left') - 'parts' || jsonb_build_object('notice', (o.exit_rules->>'notice')::integer, 'channels', to_jsonb(o.channels),
    'request', case when e.id is not null and e.kind = 'left' then jsonb_build_object('id', e.id, 'status', e.status, 'at', e.asked_at, 'pay_from', e.pay_from, 'note', case when e.status = 'Refused' then e.note end) end);
end $$;

create or replace function public.ask_my_exit(p_reason text, p_wish text) returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; e public.member_exits%rowtype; v_why text := btrim(coalesce(p_reason, '')); v_wish text := nullif(btrim(coalesce(p_wish, '')), '');
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid() for update;
  if m.id is null then raise exception 'You are not a member yet' using errcode = '22023'; end if;
  if m.left_at is not null then raise exception 'You have already left' using errcode = '22023'; end if;
  if exists (select 1 from public.member_exits where member_id = m.id and status in ('Waiting', 'Approved', 'Paying')) then raise exception 'Your request is already with your branch' using errcode = '22023'; end if;
  if length(v_why) not between 5 and 300 then raise exception 'Write a short reason' using errcode = '22023'; end if;
  if length(v_wish) > 120 then raise exception 'Write a shorter answer' using errcode = '22023'; end if;
  insert into public.member_exits(member_id, branch_id, kind, reason, wish, from_app, pay_from, heirs)
  values (m.id, m.branch_id, 'left', v_why, v_wish, true, public.business_today() + (select (exit_rules->>'notice')::integer from public.org_settings where id), jsonb_build_array(jsonb_build_object('name', m.full_name, 'rel', '', 'share', 100))) returning * into e;
  perform public.exit_tell_next(e);
  return public.my_exit();
end $$;

-- 5a. One check. A problem can be written down, and the same part is checked again after it is solved.
create or replace function public.check_exit(p_id uuid, p_part text, p_ok boolean, p_note text default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.member_exits%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); f jsonb; v_name text; v_left text[];
begin
  perform public.require_staff();
  select * into e from public.member_exits where id = p_id for update;
  if e.id is null then raise exception 'This request was not found' using errcode = '22023'; end if;
  if p_part is null or not p_part = any(public.exit_parts()) then raise exception 'This check is not asked for' using errcode = '22023'; end if;
  if not public.may_check_exit(p_part, e.branch_id) then raise exception 'Your user group does not have the right for this check' using errcode = '42501'; end if;
  if e.status <> 'Waiting' then raise exception 'This request is not waiting for a check' using errcode = '22023'; end if;
  perform public.not_my_guarantee(array[e.member_id]);
  if e.asked_by = public.second_person() then raise exception 'You recorded this request, so another person must check it' using errcode = '42501'; end if;
  if public.exit_took_part(e, p_part) then raise exception 'You already did another check of this request, so another person must do this one' using errcode = '42501'; end if;
  if length(v_note) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  if coalesce(p_ok, false) then
    f := public.exit_facts(e.member_id, e.kind)->'parts'->p_part;
    if jsonb_array_length(f) > 0 then raise exception '%', f->>0 using errcode = '22023'; end if;
  elsif v_note is null or length(v_note) < 5 then raise exception 'Write what is wrong' using errcode = '22023'; end if;
  update public.member_exits set checks = checks || jsonb_build_object(p_part, jsonb_build_object('ok', coalesce(p_ok, false), 'note', v_note, 'by', auth.uid(), 'at', now())) where id = e.id returning * into e;
  select full_name into v_name from public.members where id = e.member_id;
  v_left := public.exit_unchecked(e);
  if not coalesce(p_ok, false) then
    perform public.notify_users(array_remove(case when e.asked_by is null then public.exit_people('exit.check_savings', e.branch_id) else array[e.asked_by] end, auth.uid()), 'result', 'Problem with a leaving member', v_name || ' (' || e.number || '), ' || lower(public.exit_part_name(p_part)) || ': ' || v_note || '. Open Member Management, Leaving Members.', e.id);
  elsif cardinality(v_left) = 0 then perform public.exit_tell_next(e); end if;
  return jsonb_build_object('left', cardinality(v_left));
end $$;

-- 5. Deciding, refusing and taking back. An approved request can still be stopped until the money is settled.
create or replace function public.review_exit(p_id uuid, p_yes boolean, p_note text default null, p_from date default null) returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.member_exits%rowtype; m public.members%rowtype; f jsonb; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_own boolean; v_from date; v_today date := public.business_today();
begin
  perform public.require_staff();
  select * into e from public.member_exits where id = p_id for update;
  if e.id is null then raise exception 'This request was not found' using errcode = '22023'; end if;
  select * into m from public.members where id = e.member_id for update; f := public.exit_facts(m.id, e.kind);
  v_own := e.asked_by = auth.uid() and e.status = 'Waiting';
  if not (public.may_decide_exit(e.branch_id) or (v_own and not coalesce(p_yes, false))) then raise exception 'The General Manager decides about this' using errcode = '42501'; end if;
  perform public.not_my_guarantee(array[m.id]);
  if e.status not in ('Waiting', 'Approved') or (p_yes and e.status <> 'Waiting') then raise exception 'This request is not waiting for a decision' using errcode = '22023'; end if;
  if length(v_note) > 300 then raise exception 'The note can have up to 300 characters' using errcode = '22023'; end if;
  if not coalesce(p_yes, false) then
    if v_note is null or length(v_note) < 5 then raise exception 'Write the reason' using errcode = '22023'; end if;
    update public.member_exits set status = case when v_own then 'Taken back' else 'Refused' end, decided_by = auth.uid(), decided_at = now(), note = v_note where id = e.id returning * into e;
    if e.kind = 'left' then perform public.tell_member(m.user_id, 'account', case when v_own then 'Your request to leave was taken back' else 'You stay a member for now' end, case when v_own then 'Your branch took the request back. ' else 'Your request to leave was not approved. ' end || v_note, e.id); end if;
    if e.asked_by is distinct from auth.uid() then perform public.notify_users(array_remove(array[e.asked_by], null), 'result', 'Leaving member refused', m.full_name || ' (' || e.number || '): ' || v_note, e.id); end if;
    return jsonb_build_object('status', e.status);
  end if;
  if public.exit_took_part(e) then raise exception 'You recorded or checked this request, so another person must approve it' using errcode = '42501'; end if;
  if cardinality(public.exit_unchecked(e)) > 0 then raise exception 'Not checked yet: %', (select string_agg(lower(public.exit_part_name(p)), '; ') from unnest(public.exit_unchecked(e)) p) using errcode = '22023'; end if;
  if jsonb_array_length(f->'blockers') > 0 then raise exception '%', f->'blockers'->>0 using errcode = '22023'; end if;
  v_from := coalesce(p_from, e.pay_from, v_today);
  if v_from < v_today then v_from := v_today; end if;
  if v_from > v_today + 730 then raise exception 'Choose a day within two years' using errcode = '22023'; end if;
  update public.member_exits set status = 'Approved', decided_by = auth.uid(), decided_at = now(), note = v_note, pay_from = v_from where id = e.id returning * into e;
  if e.kind <> 'died' then perform public.tell_member(m.user_id, 'account', case e.kind when 'left' then 'Your request to leave is approved' else 'Your membership ends' end, 'About ETB ' || to_char((f->>'pays')::numeric, 'FM999,999,999,990.00') || ' can be paid to you from ' || to_char(v_from, 'DD Mon YYYY') || '. Your branch tells you how.', e.id); end if;
  perform public.notify_users(array_remove(public.loan_payers(e.branch_id), auth.uid()), 'waiting_member', 'Leaving member to pay', m.full_name || ', about ETB ' || to_char((f->>'pays')::numeric, 'FM999,999,999,990.00') || ' from ' || to_char(v_from, 'DD Mon YYYY') || ' (' || e.number || '). Open Member Management, Leaving Members.', e.id);
  if e.asked_by is distinct from auth.uid() then perform public.notify_users(array_remove(array[e.asked_by], null), 'result', 'Leaving member approved', m.full_name || ' (' || e.number || ')', e.id); end if;
  return jsonb_build_object('status', e.status, 'pay_from', v_from);
end $$;

create or replace function public.take_back_my_exit() returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.member_exits%rowtype;
begin
  perform public.require_customer();
  select x.* into e from public.member_exits x join public.members m on m.id = x.member_id where m.user_id = auth.uid() and x.kind = 'left' and x.status in ('Waiting', 'Approved') for update of x;
  if e.id is null then raise exception 'There is no open request' using errcode = '22023'; end if;
  update public.member_exits set status = 'Taken back', note = 'The member stays', done_at = now() where id = e.id;
  perform public.notify_users(array_remove(array[e.asked_by, e.decided_by], null), 'result', 'A member stays', (select full_name from public.members where id = e.member_id) || ' took the request to leave back (' || e.number || ')', e.id);
  return public.my_exit();
end $$;

-- 6. The money. exit_entry writes one entry and moves the balance; the caller has already checked everything.
create or replace function public.exit_entry(e public.member_exits, p_account uuid, p_type text, p_in boolean, p_amount numeric, p_step text, p_channel text, p_ref text, p_text text) returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare a public.accounts%rowtype; v_new numeric(14,2); v_id uuid; v_key text := 'EXIT:' || e.id || ':' || p_step;
begin
  select * into a from public.accounts where id = p_account for update;
  v_new := a.balance + case when p_in then p_amount else -p_amount end;
  if v_new < 0 then raise exception 'Account % has only ETB %', a.account_number, a.balance using errcode = '22023'; end if;
  update public.accounts set balance = v_new, updated_at = now() where id = a.id;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, gateway_ref, maker_id, checker_id, status, narration)
  values (v_key, encode(digest(e.id::text || '|' || p_amount::text, 'sha256'), 'hex'), a.id, a.member_id, a.branch_id, 'LEV-' || upper(substr(gen_random_uuid()::text, 1, 8)), p_type, p_amount, a.balance, v_new, p_channel, p_ref, auth.uid(), e.decided_by, 'Completed', p_text) returning id into v_id;
  return v_id;
end $$;
create or replace function public.exit_move(e public.member_exits, p_from uuid, p_to uuid, p_amount numeric, p_step text) returns void language plpgsql security definer set search_path = public as $$
begin
  if p_from = p_to or p_amount <= 0 then return; end if;
  perform public.exit_entry(e, p_from, 'transfer', false, p_amount, p_step || ':dr', 'Internal', e.number, 'Accounts put together, the membership ends');
  perform public.exit_entry(e, p_to, 'transfer', true, p_amount, p_step || ':cr', 'Internal', e.number, 'Accounts put together, the membership ends');
end $$;

create or replace function public.pay_exit(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.member_exits%rowtype; m public.members%rowtype; f jsonb; a public.accounts%rowtype; r record; l jsonb; h jsonb; v_i integer; v_n integer; v_main uuid; v_amt numeric(14,2); v_total numeric(14,2); v_sum numeric(14,2) := 0; v_paid numeric(14,2) := 0; v_cash numeric(14,2) := 0; v_have numeric; v_lines jsonb := coalesce(p->'lines', '[]'); v_open integer; v_seen integer[] := '{}'; v_tx uuid;
begin
  perform public.require_staff();
  select * into e from public.member_exits where id = nullif(p->>'id', '')::uuid for update;
  if e.id is null or not public.may_pay_loan(e.branch_id) then raise exception 'Finance pays the money out' using errcode = '42501'; end if;
  if e.status not in ('Approved', 'Paying') then raise exception '%', case e.status when 'Waiting' then 'This is not approved yet' else 'This is already closed' end using errcode = '22023'; end if;
  if e.pay_from > public.business_today() then raise exception 'The money can be paid from %', to_char(e.pay_from, 'DD Mon YYYY') using errcode = '22023'; end if;
  if e.decided_by = public.second_person() then raise exception 'You agreed to this, so another person must pay the money out' using errcode = '42501'; end if;
  select * into m from public.members where id = e.member_id for update;
  perform public.not_my_guarantee(array[m.id]);
  perform 1 from public.accounts where member_id = m.id order by id for update;
  perform 1 from public.loans where member_id = m.id order by id for update;
  if jsonb_typeof(v_lines) <> 'array' then raise exception 'Choose who is paid' using errcode = '22023'; end if;
  perform set_config('vertex.exit', m.id::text, true); perform set_config('vertex.collect', e.id::text, true);

  if e.status = 'Approved' then
    f := public.exit_facts(m.id, e.kind);
    if jsonb_array_length(f->'blockers') > 0 then raise exception '%', f->'blockers'->>0 using errcode = '22023'; end if;
    select x.id into v_main from public.accounts x where x.member_id = m.id and x.status = 'Verified'
      order by exists (select 1 from public.loans q where q.account_id = x.id and q.status in ('Active', 'Written off')) desc, x.category = 'Time Deposit', x.created_at, x.id limit 1;
    if v_main is null and (f->>'savings')::numeric + (f->>'share_amount')::numeric > 0 then raise exception 'This member has no open account' using errcode = '22023'; end if;
    -- The lock of a time deposit and reserved money end with the membership.
    for a in select * from public.accounts where member_id = m.id and status = 'Verified' order by id loop
      v_amt := public.exit_interest(a);
      if a.matures_on > public.business_today() or a.reserved_fund > 0 then update public.accounts set matures_on = least(matures_on, public.business_today()), reserved_fund = 0 where id = a.id; end if;
      if v_amt > 0 then perform public.exit_entry(e, a.id, 'savings_interest', true, v_amt, 'int:' || a.id, 'Internal', e.number, 'Savings interest up to the last day'); end if;
    end loop;
    v_n := public.shares_held(m.id); v_amt := 0;
    if v_n > 0 then
      for r in select * from public.share_lots(m.id, v_n) loop
        insert into public.shares(member_id, account_id, branch_id, category, shares_count, unit_price, status, registered_by) values (m.id, r.account_id, m.branch_id, r.category, -r.take, r.unit_price, 'Verified', auth.uid());
        v_amt := v_amt + r.take * r.unit_price;
      end loop;
      perform public.exit_entry(e, v_main, 'share_refund', true, v_amt, 'shares', 'Internal', e.number, v_n || case v_n when 1 then ' share' else ' shares' end || ' paid back, the membership ends');
    end if;
    for a in select * from public.accounts where member_id = m.id and status = 'Verified' and id <> v_main and balance > 0 order by id loop perform public.exit_move(e, a.id, v_main, a.balance, 'in:' || a.id); end loop;
    for r in select * from public.loans where member_id = m.id and status in ('Active', 'Written off') order by id loop
      perform public.accrue_loan(r.id) where r.status = 'Active';
      select outstanding_balance + interest_owed + penalty_owed into v_amt from public.loans where id = r.id;
      if v_amt > 0 then
        perform public.exit_move(e, v_main, r.account_id, v_amt, 'loan:' || r.id);
        perform public.post_loan_repayment('EXIT:' || e.id || ':pay:' || r.id, r.id, v_amt, auth.uid());
      end if;
    end loop;
    if (f->>'fee')::numeric > 0 then perform public.exit_entry(e, v_main, 'fee', false, (f->>'fee')::numeric, 'fee', 'Internal', e.number, 'Fee for ending the membership'); end if;
    v_total := coalesce((select balance from public.accounts where id = v_main), 0);
    v_n := jsonb_array_length(e.heirs);
    for v_i in 0 .. v_n - 1 loop
      v_amt := case when v_i = v_n - 1 then v_total - v_sum else round(v_total * (e.heirs->v_i->>'share')::numeric / 100, 2) end; v_sum := v_sum + v_amt;
      e.heirs := jsonb_set(e.heirs, array[v_i::text, 'amount'], to_jsonb(v_amt));
    end loop;
    update public.accounts set status = 'Closed', updated_at = now() where member_id = m.id and id is distinct from v_main and status <> 'Closed';
    update public.loan_guarantees set status = 'Withdrawn', note = 'The member leaves', decided_at = now() where guarantor_id = m.id and member_id <> m.id and status = 'Asked';
    e.account_id := v_main; e.settled_by := auth.uid(); e.settled_at := now(); e.figures := f - 'blockers' - 'parts' || jsonb_build_object('pays', v_total); e.status := 'Paying';
    update public.members set left_at = now(), left_how = e.kind where id = m.id;
  end if;

  select * into a from public.accounts where id = e.account_id;
  for l in select * from jsonb_array_elements(v_lines) loop
    if coalesce(l->>'i', '') !~ '^[0-9]$' or (l->>'i')::integer >= jsonb_array_length(e.heirs) or (l->>'i')::integer = any(v_seen) then raise exception 'Choose who is paid' using errcode = '22023'; end if;
    v_i := (l->>'i')::integer; v_seen := v_seen || v_i; h := e.heirs->v_i; v_amt := (h->>'amount')::numeric;
    if h ? 'at' then raise exception '% is already paid', h->>'name' using errcode = '22023'; end if;
    if v_amt <= 0 then continue; end if;
    if e.kind = 'died' and length(btrim(coalesce(l->>'id_paper', ''))) not between 3 and 60 then raise exception 'Enter the ID number of %', h->>'name' using errcode = '22023'; end if;
    if l->>'channel' is null or not exists (select 1 from public.org_settings where id and l->>'channel' = any(channels)) then raise exception 'Choose how % is paid', h->>'name' using errcode = '22023'; end if;
    if length(btrim(coalesce(l->>'reference', ''))) not between 2 and 60 then raise exception 'Enter the receipt or bank number of the payment to %', h->>'name' using errcode = '22023'; end if;
    if l->>'channel' = 'Cash' then
      if v_cash = 0 then perform pg_advisory_xact_lock(hashtextextended('cash:' || a.branch_id, 0)); v_have := public.branch_cash(a.branch_id, public.business_today()); end if;
      v_cash := v_cash + v_amt;
      if v_cash > v_have then raise exception 'The branch has only ETB % in cash', to_char(greatest(v_have, 0), 'FM999,999,999,990.00') using errcode = '22023'; end if;
    end if;
    v_tx := public.exit_entry(e, a.id, 'withdrawal', false, v_amt, 'out:' || v_i, l->>'channel', btrim(l->>'reference'), case e.kind when 'died' then 'Paid to the heir ' || (h->>'name') else 'Paid to the member, the membership ends' end);
    v_paid := v_paid + v_amt;
    e.heirs := jsonb_set(e.heirs, array[v_i::text], h || jsonb_strip_nulls(jsonb_build_object('id_paper', nullif(btrim(coalesce(l->>'id_paper', '')), ''), 'channel', l->>'channel', 'reference', btrim(l->>'reference'), 'tx', v_tx, 'by', auth.uid(), 'at', now())));
  end loop;
  select count(*) into v_open from jsonb_array_elements(e.heirs) x where not (x ? 'at') and (x->>'amount')::numeric > 0;
  if e.kind <> 'died' and v_open > 0 then raise exception 'Enter how the member is paid' using errcode = '22023'; end if;
  if v_open > 0 and cardinality(v_seen) = 0 then raise exception 'Choose who is paid' using errcode = '22023'; end if;
  if v_open = 0 then
    update public.accounts set status = 'Closed', updated_at = now() where id = e.account_id and status <> 'Closed';
    e.status := 'Done'; e.done_at := now();
  end if;
  update public.member_exits set status = e.status, heirs = e.heirs, figures = e.figures, account_id = e.account_id, settled_by = e.settled_by, settled_at = e.settled_at, done_at = e.done_at where id = e.id;
  perform set_config('vertex.exit', '', true); perform set_config('vertex.collect', '', true);
  if e.status = 'Done' then perform public.notify_users(array_remove(array_remove(array[e.asked_by, e.decided_by], null), auth.uid()), 'result', 'A member has left', m.full_name || ' (' || e.number || '). Everything is paid and the accounts are closed.', e.id); end if;
  return jsonb_build_object('status', e.status, 'paid', v_paid, 'open', v_open, 'figures', e.figures);
end $$;

-- 7. A person who left can come back with the same member number. A new account and new shares follow the normal way.
create or replace function public.return_member(p_id uuid, p_note text) returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.member_exits%rowtype; m public.members%rowtype; v_note text := btrim(coalesce(p_note, ''));
begin
  perform public.require_staff();
  select * into e from public.member_exits where id = p_id for update;
  if e.id is null or not public.may_decide_exit(e.branch_id) then raise exception 'The General Manager decides who comes back' using errcode = '42501'; end if;
  select * into m from public.members where id = e.member_id for update;
  if e.kind = 'died' or e.status <> 'Done' or e.returned_at is not null or m.left_at is null then raise exception 'Only a member who left can come back' using errcode = '22023'; end if;
  perform public.not_my_guarantee(array[m.id]);
  if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  perform set_config('vertex.exit', m.id::text, true);
  update public.members set left_at = null, left_how = null where id = m.id;
  perform set_config('vertex.exit', '', true);
  update public.member_exits set returned_by = auth.uid(), returned_at = now(), return_note = v_note where id = e.id;
  perform public.tell_member(m.user_id, 'account', 'Welcome back', 'You are a member of Vertex SACCO again. Your branch opens a new account for you.', e.id);
  return jsonb_build_object('name', m.full_name, 'number', m.member_number);
end $$;

-- 8. The list for the screen.
create or replace function public.exit_list(p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := p_branch; v_mine uuid[] := public.my_gm_branches(); v_super boolean := public.is_super_admin(); v_my uuid := public.my_branch(); v_see boolean; v_today date := public.business_today(); v_me uuid := public.second_person(); v_year date := public.report_start('year', public.business_today()); r jsonb; o record;
begin
  perform public.require_staff();
  v_see := public.has_permission('members.view_branch') or public.has_permission('finance.disburse_loan') or public.has_permission('exit.decide') or public.has_permission('exit.check_savings') or public.has_permission('exit.check_loans') or public.has_permission('exit.check_money');
  if not (v_super or v_see or cardinality(v_mine) > 0) then raise exception 'Your access does not include members' using errcode = '42501'; end if;
  select exit_rules, channels into o from public.org_settings where id;
  with q as (select e.*, e as x, public.exit_step(e) as step, public.may_decide_exit(e.branch_id) as rules_it, m.full_name, m.member_number, m.phone, m.left_at as m_left, m.user_id as m_user, br.name as branch, case when e.status in ('Waiting', 'Approved') then public.exit_facts(e.member_id, e.kind) else e.figures end as f, public.may_pay_loan(e.branch_id) as pays
      from public.member_exits e join public.members m on m.id = e.member_id join public.branches br on br.id = e.branch_id
      where (b is null or e.branch_id = b) and (v_super or (v_see and e.branch_id = v_my) or e.branch_id = any(v_mine) or public.may_pay_loan(e.branch_id) or public.may_decide_exit(e.branch_id) or public.exit_step(e) is not null))
  select jsonb_build_object('rows', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'number', q.number, 'member_id', q.member_id, 'name', q.full_name, 'member', q.member_number, 'phone', q.phone, 'branch', q.branch, 'kind', q.kind, 'reason', q.reason, 'died_on', q.died_on, 'paper', q.paper, 'wish', q.wish, 'app', q.from_app,
        'status', q.status, 'pay_from', q.pay_from, 'ready', q.pay_from <= v_today, 'at', q.asked_at, 'by', a.full_name, 'decided_at', q.decided_at, 'decider', d.full_name, 'note', q.note, 'done_at', q.done_at, 'payer', s.full_name, 'returned_at', q.returned_at, 'return_note', q.return_note, 'facts', q.f,
        'heirs', (select jsonb_agg(h - 'tx' - 'by' order by n) from jsonb_array_elements(q.heirs) with ordinality z(h, n)),
        'own', q.asked_by = auth.uid(), 'blocked', case when q.status = 'Waiting' then public.exit_took_part(q.x) else q.decided_by = v_me end, 'step', q.step,
        'checks', (select jsonb_agg(jsonb_build_object('part', p, 'name', public.exit_part_name(p), 'ok', q.checks->p->'ok', 'note', q.checks->p->>'note', 'at', q.checks->p->>'at', 'by', (select full_name from public.profiles where id = (q.checks->p->>'by')::uuid), 'stops', case when q.status = 'Waiting' then q.f->'parts'->p end,
            'can', q.status = 'Waiting' and not coalesce((q.checks->p->>'ok')::boolean, false) and not public.exit_took_part(q.x, p) and public.may_check_exit(p, q.branch_id)) order by n)
          from unnest(array['savings', 'loans', 'money']) with ordinality c(p, n) where q.checks ? p or (q.status = 'Waiting' and p = any(public.exit_parts()))),
        'deciders', case when q.status = 'Waiting' then (select string_agg(full_name, ', ' order by full_name) from public.profiles where id = any(public.exit_deciders(q.branch_id))) end,
        'can_decide', q.status in ('Waiting', 'Approved') and q.rules_it, 'can_pay', q.status in ('Approved', 'Paying') and q.pays,
        'can_return', q.kind <> 'died' and q.status = 'Done' and q.returned_at is null and q.m_left is not null and q.rules_it) order by q.status in ('Waiting', 'Approved', 'Paying') desc, q.asked_at desc)
      from q left join public.profiles a on a.id = q.asked_by left join public.profiles d on d.id = q.decided_by left join public.profiles s on s.id = q.settled_by), '[]'),
    'left_year', (select count(*) from q where kind <> 'died' and settled_at >= v_year and returned_at is null), 'died_year', (select count(*) from q where kind = 'died' and settled_at >= v_year),
    'paid_year', (select coalesce(sum((h->>'amount')::numeric), 0) from q, jsonb_array_elements(q.heirs) h where h ? 'at' and (h->>'at')::timestamptz >= v_year)) into r;
  return r || jsonb_build_object('can_ask', v_super or public.may_ask_exit(v_my), 'can_choose', v_super or cardinality(v_mine) > 1, 'today', v_today, 'rules', o.exit_rules, 'channels', to_jsonb(o.channels));
end $$;

create or replace function public.save_exit_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if coalesce(p->>'notice', '') !~ '^[0-9]{1,3}$' or (p->>'notice')::integer > 365 then raise exception 'The notice can be 0 to 365 days' using errcode = '22023'; end if;
  if jsonb_typeof(p->'checks') is distinct from 'array' or exists (select 1 from jsonb_array_elements_text(p->'checks') x where x not in ('savings', 'loans', 'money')) then raise exception 'Choose the checks' using errcode = '22023'; end if;
  if coalesce(p->>'fee', '') !~ '^[0-9]{1,7}(\.[0-9]{1,2})?$' then raise exception 'Enter the fee, 0 or more' using errcode = '22023'; end if;
  update public.org_settings set exit_rules = jsonb_build_object('notice', (p->>'notice')::integer, 'fee', (p->>'fee')::numeric, 'checks', p->'checks'), updated_by = auth.uid(), updated_at = now() where id;
end $$;

-- For the screen: may the signed-in person end memberships and accounts?
create or replace function public.ends_for_good() returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.branches where public.may_decide_exit(id));
$$;
-- Everything that is stored about one member, for a later question, an investigation or a return.
create or replace function public.member_history(p_member uuid, p_max integer default 200) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; v_max integer := least(greatest(coalesce(p_max, 200), 1), 20000);
begin
  perform public.require_staff();
  select * into m from public.members where id = p_member;
  if m.id is null or not (public.is_super_admin() or m.branch_id = any(public.my_gm_branches()) or (m.branch_id = public.my_branch() and (public.has_permission('members.view_branch') or public.has_permission('audit.read_only')))
     or public.may_decide_exit(m.branch_id) or public.may_check_exit('savings', m.branch_id) or public.may_check_exit('loans', m.branch_id) or public.may_check_exit('money', m.branch_id)) then raise exception 'Your access does not include this member' using errcode = '42501'; end if;
  return jsonb_build_object('name', m.full_name, 'number', m.member_number, 'phone', m.phone, 'joined', m.created_at, 'left_at', m.left_at, 'left_how', m.left_how, 'branch', (select name from public.branches where id = m.branch_id),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('number', account_number, 'category', category, 'status', status, 'balance', balance, 'opened', created_at) order by created_at, account_number) from public.accounts where member_id = m.id), '[]'),
    'loans', coalesce((select jsonb_agg(jsonb_build_object('number', coalesce(loan_number, 'LN-' || upper(left(id::text, 8))), 'product', product_type, 'amount', principal, 'owed', outstanding_balance, 'status', status, 'at', created_at) order by created_at) from public.loans where member_id = m.id), '[]'),
    'shares', coalesce((select jsonb_agg(jsonb_build_object('count', shares_count, 'price', unit_price, 'status', status, 'at', created_at) order by created_at, id) from public.shares where member_id = m.id), '[]'),
    'requests', coalesce((select jsonb_agg(jsonb_build_object('number', number, 'kind', kind, 'status', status, 'reason', reason, 'at', asked_at, 'settled_at', settled_at, 'returned_at', returned_at) order by asked_at) from public.member_exits where member_id = m.id), '[]'),
    'count', (select count(*) from public.transactions where member_id = m.id),
    'transactions', coalesce((select jsonb_agg(jsonb_build_object('at', t.created_at, 'ref', t.tx_ref, 'account', t.account_number, 'type', t.tx_type, 'amount', t.amount, 'before', t.balance_before, 'after', t.balance_after, 'status', t.status, 'channel', t.payment_gateway, 'text', t.narration) order by t.created_at desc, t.tx_ref)
      from (select x.*, a.account_number from public.transactions x left join public.accounts a on a.id = x.account_id where x.member_id = m.id order by x.created_at desc, x.tx_ref limit v_max) t), '[]'));
end $$;

-- Closing an account that was in use is for good, so the General Manager decides, and only when it is empty. Refusing a new account stays with the branch.
create or replace function public.manage_account_status(p_account_id uuid, p_new_status text) returns void language plpgsql security definer set search_path = public as $$
declare a public.accounts%rowtype; v_end boolean;
begin
  select * into a from public.accounts where id = p_account_id for update;
  v_end := p_new_status = 'Closed' and a.status not in ('New', 'Pending', 'Closed');
  if not (public.is_super_admin() or public.has_permission('branch.approve') or (coalesce(v_end, false) and public.may_decide_exit(a.branch_id))) then raise exception 'Insufficient permissions to change account status' using errcode = '42501'; end if;
  if a.id is null then raise exception 'Account not found'; end if;
  if v_end then
    if not public.may_decide_exit(a.branch_id) then raise exception 'The General Manager decides about closing an account for good' using errcode = '42501'; end if;
    perform public.not_my_guarantee(array[a.member_id]);
    if a.balance <> 0 then raise exception 'Account % still has ETB %. Pay it out or move it first', a.account_number, to_char(a.balance, 'FM999,999,999,990.00') using errcode = '22023'; end if;
    if exists (select 1 from public.loans where account_id = a.id and status in ('Pending', 'Approved', 'Active', 'Written off')) then raise exception 'A loan still uses account %', a.account_number using errcode = '22023'; end if;
    if exists (select 1 from public.transactions where account_id = a.id and status = 'Pending') then raise exception 'A payment on account % is still waiting for a decision', a.account_number using errcode = '22023'; end if;
  elsif not public.is_super_admin() and a.branch_id is distinct from (select branch_id from public.current_active_profile()) then raise exception 'Cross-branch account modification denied' using errcode = '42501'; end if;
  if a.status = 'Closed' and p_new_status <> 'Closed' then raise exception 'Closed accounts cannot be reopened' using errcode = '22023'; end if;
  update public.accounts set status = p_new_status, approved_by = case when p_new_status = 'Verified' then auth.uid() else approved_by end, updated_at = now() where id = a.id;
end $$;

-- 9. Older functions that must know about members who left.
-- The app of a member who left is closed. The profile itself is not changed.
create or replace function public.current_active_profile()
returns table (role text, branch_id uuid)
language sql stable security definer set search_path = public as $$
  select p.role, p.branch_id
  from public.profiles p
  where p.id = auth.uid()
    and p.account_status = 'active'
    and not (p.role = 'customer' and exists (select 1 from public.members m where m.user_id = p.id and m.left_at is not null))
    and (p.role in ('super_admin', 'customer')
         or (select s.mode from public.staff_access_state(p.id) s) <> 'blocked');
$$;

create or replace function public.pin_sign_in(p_login text, p_pin text) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_user uuid := public.pin_user(p_login); v text; v_email text; v_now text; v_pass text; v_hash text;
begin
  v := case when v_user is null then 'wrong' else public.pin_try(v_user, p_pin) end;
  if v <> 'ok' then return jsonb_build_object('ok', false, 'state', v); end if;
  if not exists (select 1 from public.profiles where id = v_user and role = 'customer' and account_status = 'active') or exists (select 1 from public.members where user_id = v_user and left_at is not null) then return jsonb_build_object('ok', false, 'state', 'off'); end if;
  select email, encrypted_password into v_email, v_now from auth.users where id = v_user for update;
  v_pass := encode(gen_random_bytes(24), 'hex'); v_hash := crypt(v_pass, gen_salt('bf', 10));
  update public.member_pins set kept_password = case when pass_hash is not null and pass_hash = v_now then kept_password else v_now end, pass_hash = v_hash where user_id = v_user;
  update auth.users set encrypted_password = v_hash where id = v_user;
  return jsonb_build_object('ok', true, 'email', v_email, 'pass', v_pass);
end $$;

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
  -- The money of a member who leaves goes out in one piece, agreed and paid by different people.
  if coalesce(current_setting('vertex.exit', true), '') = new.member_id::text then return new; end if;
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
      from public.accounts x join public.members mm on mm.id = x.member_id and mm.kyc_status = 'verified' and mm.left_at is null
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
    join public.members mm on mm.id = s.member_id and mm.kyc_status = 'verified' and mm.left_at is null
    where s.status = 'Verified' and s.created_at < z group by s.account_id having round(sum(s.total_amount) * p_rate / 100, 2) > 0;
  end if;
  if not found then raise exception 'There is nothing to pay for this period' using errcode = '22023'; end if;
  update public.posting_runs set (members, total) = (select count(*), sum(amount) from public.posting_lines where run_id = v_id) where id = v_id;
  if p_kind = 'dividend' then perform public.assert_dividend_room(v_id); end if;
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
  if r.kind = 'dividend' then perform pg_advisory_xact_lock(hashtext('vertex.dividend')); perform public.assert_dividend_room(r.id); end if;
  for l in select * from public.posting_lines where run_id = r.id order by account_id loop
    select * into a from public.accounts where id = l.account_id for update;
    -- An account that was suspended or closed after the list was made is left out and counted.
    if a.status not in ('Verified', 'Debit Suspension') or not exists (select 1 from public.members where id = a.member_id and kyc_status = 'verified' and left_at is null) then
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
      perform public.tell_member(x.user_id, 'loan', public.batch_fill(w->>'title', v), public.batch_fill(w->>'text', v), x.id);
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

create or replace function public.live_summary(p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); v_bal boolean := public.balances_visible(); d date := public.business_today(); m0 date := date_trunc('month', d)::date;
begin
  return jsonb_build_object('today', d, 'balances', v_bal, 'waiting', public.work_waiting(),
    'members', (select jsonb_build_object('total', count(*), 'verified', count(*) filter (where kyc_status = 'verified'),
        'pending', count(*) filter (where kyc_status = 'pending'), 'kyc_waiting', count(*) filter (where kyc_status = 'kyc_waiting'),
        'rejected', count(*) filter (where kyc_status = 'rejected'),
        'today', count(*) filter (where x.day = d), 'today_fayda', count(*) filter (where x.day = d and channel = 'fayda'),
        'today_phone', count(*) filter (where x.day = d and channel = 'phone'), 'today_manual', count(*) filter (where x.day = d and channel = 'manual'),
        'fayda', count(*) filter (where channel = 'fayda'), 'phone', count(*) filter (where channel = 'phone'), 'manual', count(*) filter (where channel = 'manual'),
        'login', count(user_id),
        'no_photo', count(*) filter (where not exists (select 1 from public.kyc_documents k where k.member_id = x.id and k.doc_type = 'photo')),
        'no_signature', count(*) filter (where not exists (select 1 from public.kyc_documents k where k.member_id = x.id and k.doc_type = 'signature')))
      from (select mm.*, (mm.created_at at time zone 'Africa/Addis_Ababa')::date as day from public.members mm where (b is null or mm.branch_id = b) and mm.left_at is null) x),
    'accounts', coalesce((select jsonb_agg(to_jsonb(q) order by q.category, q.status) from (select category, status, count(*) as n,
        case when v_bal then sum(balance) end as balance from public.accounts where b is null or branch_id = b group by 1, 2) q), '[]'),
    'shares', coalesce((select jsonb_agg(to_jsonb(q) order by q.category, q.status) from (select category, status, count(*) as n, sum(shares_count) as shares,
        sum(total_amount) as amount, coalesce(sum(total_amount) filter (where created_at >= m0::timestamp at time zone 'Africa/Addis_Ababa'), 0) as this_month
        from public.shares where b is null or branch_id = b group by 1, 2) q), '[]'),
    'loans', coalesce((select jsonb_agg(to_jsonb(q) order by q.product, q.status) from (select product_type as product, status, count(*) as n,
        sum(principal) as principal, sum(outstanding_balance) as outstanding, sum(public.loan_to_come(l)) as to_come from public.loans l where b is null or branch_id = b group by 1, 2) q), '[]'),
    -- A transfer has two ledger rows; it is counted once, on the sending side.
    'transactions', coalesce((select jsonb_agg(to_jsonb(q) order by q.type, q.status, q.channel) from (select tx_type as type, status, coalesce(payment_gateway, 'Internal') as channel,
        count(*) as n, sum(amount) as amount, count(*) filter (where day = d) as n_today, coalesce(sum(amount) filter (where day = d), 0) as today
        from (select t.*, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day from public.counted_transactions t
          where (b is null or t.branch_id = b) and not (t.tx_type = 'transfer' and t.balance_after > t.balance_before) and t.idempotency_key not like 'REV:%:dr') t group by 1, 2, 3) q), '[]'),
    'days', (select jsonb_agg(to_jsonb(q) order by q.at) from (select g::date as at,
        (select count(*) from public.members m where (b is null or m.branch_id = b) and (m.created_at at time zone 'Africa/Addis_Ababa')::date = g::date) as members, t.dep, t.wd
        from generate_series(d - 6, d, interval '1 day') g cross join lateral (select coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as dep,
          coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as wd from public.counted_transactions x where status = 'Completed' and (b is null or branch_id = b)
          and created_at >= g::timestamp at time zone 'Africa/Addis_Ababa' and created_at < (g + interval '1 day')::timestamp at time zone 'Africa/Addis_Ababa') t) q),
    'months', (select jsonb_agg(to_jsonb(q) order by q.at) from (select g::date as at,
        (select count(*) from public.members m where (b is null or m.branch_id = b) and m.created_at >= g::timestamp at time zone 'Africa/Addis_Ababa'
          and m.created_at < (g + interval '1 month')::timestamp at time zone 'Africa/Addis_Ababa') as members, t.dep, t.wd
        from generate_series(m0 - interval '11 months', m0, interval '1 month') g cross join lateral (select coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as dep,
          coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as wd from public.counted_transactions x where status = 'Completed' and (b is null or branch_id = b)
          and created_at >= g::timestamp at time zone 'Africa/Addis_Ababa' and created_at < (g + interval '1 month')::timestamp at time zone 'Africa/Addis_Ababa') t) q),
    'branches', coalesce((select jsonb_agg(to_jsonb(q) order by q.members desc, q.name) from (select br.name, br.code,
        (select count(*) from public.members m where m.branch_id = br.id and m.left_at is null) as members,
        (select count(*) from public.members m where m.branch_id = br.id and m.left_at is null and m.kyc_status = 'verified') as verified
        from public.branches br where br.is_active and (b is null or br.id = b)) q), '[]'),
    'recent', coalesce((select jsonb_agg(to_jsonb(q) order by q.created_at desc) from (select m.member_number as number, m.full_name as name, m.phone, m.channel, m.kyc_status as status,
        m.created_at, br.name as branch from public.members m join public.branches br on br.id = m.branch_id where b is null or m.branch_id = b order by m.created_at desc limit 10) q), '[]'),
    'committee', jsonb_build_object('quorum', coalesce((select required_quorum from public.approval_policies where policy_key = 'default_high_value'), 2),
      'people', coalesce((select jsonb_agg(p.full_name order by p.full_name) from public.committee_members c join public.profiles p on p.id = c.user_id
        where c.is_active and (b is null or c.branch_id is null or c.branch_id = b)), '[]')));
end; $$;

create or replace function public.run_report(p_id text, p_branch uuid default null, p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); v_to date := coalesce(p_to, public.business_today()); v_from date := coalesce(p_from, date_trunc('month', coalesce(p_to, public.business_today()))::date);
  a timestamptz; z timestamptz; c jsonb; r jsonb; tot jsonb; v_full boolean := public.is_super_admin() or public.has_permission('branch.reports') or public.has_permission('audit.read_only'); v_max constant integer := 1000;
begin
  if not v_full and not (p_id = 'cash_officer' and (public.has_permission('finance.deposit') or public.has_permission('finance.withdrawal'))) then
    raise exception 'Your access does not include reports' using errcode = '42501';
  end if;
  if v_from > v_to then raise exception 'The first date must be before the last date' using errcode = '22023'; end if;
  if p_id in ('trial', 'savings', 'top_savers', 'branches') and not public.balances_visible() then
    raise exception 'Balances are hidden for your access' using errcode = '42501';
  end if;
  a := v_from::timestamp at time zone 'Africa/Addis_Ababa'; z := (v_to + 1)::timestamp at time zone 'Africa/Addis_Ababa';

  if p_id = 'trial' then
    c := '[["Account","text"],["Group","text"],["Debit (ETB)","money"],["Credit (ETB)","money"]]';
    with q as (select head, class, sum(case side when 'Debit' then amount else -amount end) as net from public.ledger_lines
      where created_at < z and (b is null or branch_id = b) group by 1, 2)
    select jsonb_agg(jsonb_build_array(head, class, greatest(net, 0), greatest(-net, 0)) order by class, head), jsonb_build_array('Total', '', sum(greatest(net, 0)), sum(greatest(-net, 0)))
      into r, tot from q where net <> 0;
  elsif p_id = 'movement' then
    c := '[["Date","date"],["Account","text"],["Group","text"],["Debit (ETB)","money"],["Credit (ETB)","money"]]';
    with q as (select day, head, class, coalesce(sum(amount) filter (where side = 'Debit'), 0) as dr, coalesce(sum(amount) filter (where side = 'Credit'), 0) as cr
      from public.ledger_lines where created_at >= a and created_at < z and (b is null or branch_id = b) group by 1, 2, 3)
    select (select jsonb_agg(jsonb_build_array(day, head, class, dr, cr) order by day desc, class, head) from (select * from q order by day desc, class, head limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', coalesce(sum(dr), 0), coalesce(sum(cr), 0)) from q) into r, tot;
  elsif p_id = 'journal' then
    c := '[["Time","time"],["Reference","text"],["Account","text"],["Member","text"],["Branch","text"],["Debit (ETB)","money"],["Credit (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(created_at, tx_ref, head, full_name, name, dr, cr) order by created_at desc, tx_ref, dr desc nulls last) into r from (
      select l.created_at, l.tx_ref, l.head, m.full_name, br.name, case side when 'Debit' then amount end as dr, case side when 'Credit' then amount end as cr
      from public.ledger_lines l left join public.members m on m.id = l.member_id join public.branches br on br.id = l.branch_id
      where l.created_at >= a and l.created_at < z and (b is null or l.branch_id = b) order by l.created_at desc, l.tx_ref limit v_max + 1) q;
  elsif p_id = 'cash_channel' then
    c := '[["Channel","text"],["Before (ETB)","money"],["Money in (ETB)","money"],["Money out (ETB)","money"],["Now (ETB)","money"]]';
    with q as (select head, coalesce(sum(case side when 'Debit' then amount else -amount end) filter (where created_at < a), 0) as o,
        coalesce(sum(amount) filter (where created_at >= a and side = 'Debit'), 0) as i, coalesce(sum(amount) filter (where created_at >= a and side = 'Credit'), 0) as w
      from public.ledger_lines where kind in ('deposit', 'withdrawal', 'settlement', 'cost') and class = 'Asset' and created_at < z and (b is null or branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(head, o, i, w, o + i - w) order by head), jsonb_build_array('Total', sum(o), sum(i), sum(w), sum(o + i - w)) into r, tot from q;
  elsif p_id = 'cash_officer' then
    c := '[["Officer","text"],["Branch","text"],["Cash deposits","num"],["Cash in (ETB)","money"],["Cash withdrawals","num"],["Cash out (ETB)","money"],["Corrections (ETB)","money"],["Net cash (ETB)","money"]]';
    with q as (select coalesce(p.full_name, 'Not recorded') as who, br.name, count(*) filter (where tx_type = 'deposit') as dn, coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as d,
        count(*) filter (where tx_type = 'withdrawal') as wn, coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as w,
        coalesce(sum(case when t.balance_after > t.balance_before then amount else -amount end) filter (where tx_type = 'reversal'), 0) as v
      from public.transactions t left join public.profiles p on p.id = t.maker_id join public.branches br on br.id = t.branch_id
      where t.status = 'Completed' and t.payment_gateway = 'Cash' and t.tx_type in ('deposit', 'withdrawal', 'reversal') and t.created_at >= a and t.created_at < z
        and (b is null or t.branch_id = b) and (v_full or t.maker_id = auth.uid()) group by t.maker_id, 1, 2)
    select jsonb_agg(jsonb_build_array(who, name, dn, d, wn, w, v, d - w + v) order by who), jsonb_build_array('Total', '', sum(dn), sum(d), sum(wn), sum(w), sum(v), sum(d - w + v)) into r, tot from q;
  elsif p_id = 'income' then
    c := '[["Month","month"],["Income","text"],["Entries","num"],["Amount (ETB)","money"]]';
    with q as (select date_trunc('month', day)::date as mon, head, count(*) as n, sum(case side when 'Credit' then amount else -amount end) as amt from public.ledger_lines
      where class = 'Income' and created_at >= a and created_at < z and (b is null or branch_id = b) group by 1, 2)
    select jsonb_agg(jsonb_build_array(mon, head, n, amt) order by mon desc, head), jsonb_build_array('Total', '', sum(n), sum(amt)) into r, tot from q;
  elsif p_id = 'profit' then
    c := '[["Group","text"],["Account","text"],["Amount (ETB)","money"]]';
    with q as (select class, head, sum(case when (side = 'Credit') = (class = 'Income') then amount else -amount end) as amt from public.ledger_lines
      where class in ('Income', 'Expense') and created_at >= a and created_at < z and (b is null or branch_id = b) group by 1, 2),
    s as (select coalesce(sum(amt) filter (where class = 'Income'), 0) as i, coalesce(sum(amt) filter (where class = 'Expense'), 0) as e from q),
    l as (select 1 as o, 'Income' as g, head, amt from q where class = 'Income' and amt <> 0 union all select 2, 'Income', 'All income', i from s where i <> 0
      union all select 3, 'Costs', head, amt from q where class = 'Expense' and amt <> 0 union all select 4, 'Costs', 'All costs', e from s where e <> 0)
    select (select jsonb_agg(jsonb_build_array(g, head, amt) order by o, amt desc, head) from l), (select jsonb_build_array(case when i < e then 'Loss' else 'Profit' end, '', abs(i - e)) from s) into r, tot;
  elsif p_id = 'costs' then
    c := '[["Paid on","date"],["Number","text"],["Kind of cost","text"],["Paid to","text"],["Branch","text"],["Paid with","text"],["Receipt","text"],["Status","text"],["Amount (ETB)","money"]]';
    with q as (select x.paid_on, x.number, x.type_name, x.payee, br.name, x.method, x.reference, x.status, x.amount from public.branch_costs x join public.branches br on br.id = x.branch_id
      where x.status in ('Completed', 'Cancelled') and x.paid_on between v_from and v_to and (b is null or x.branch_id = b))
    select (select jsonb_agg(jsonb_build_array(paid_on, number, type_name, payee, name, method, reference, case status when 'Completed' then 'Approved' else status end, amount) order by paid_on desc, number) from (select * from q order by paid_on desc, number limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', '', '', coalesce(sum(amount) filter (where status = 'Completed'), 0)) from q) into r, tot;
  elsif p_id = 'savings' then
    c := '[["Account category","text"],["Accounts","num"],["Active","num"],["Balance (ETB)","money"]]';
    with q as (select category, count(*) as n, count(*) filter (where status = 'Verified') as v, sum(balance) as bal from public.accounts where b is null or branch_id = b group by 1)
    select jsonb_agg(jsonb_build_array(category, n, v, bal) order by category), jsonb_build_array('Total', sum(n), sum(v), sum(bal)) into r, tot from q;
  elsif p_id = 'top_savers' then
    c := '[["Account","text"],["Member","text"],["Member number","text"],["Category","text"],["Status","text"],["Reserved (ETB)","money"],["Balance (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(account_number, full_name, member_number, category, status, reserved_fund, balance) order by balance desc) into r from (
      select x.account_number, m.full_name, m.member_number, x.category, x.status, x.reserved_fund, x.balance from public.accounts x join public.members m on m.id = x.member_id
      where b is null or x.branch_id = b order by x.balance desc limit v_max + 1) q;
  elsif p_id = 'branches' then
    c := '[["Branch","text"],["Members","num"],["Verified","num"],["Accounts","num"],["Savings (ETB)","money"],["Share capital (ETB)","money"],["Loans outstanding (ETB)","money"]]';
    with q as (select br.name, (select count(*) from public.members m where m.branch_id = br.id and m.left_at is null) as m, (select count(*) from public.members m where m.branch_id = br.id and m.left_at is null and m.kyc_status = 'verified') as v,
        x.n, x.s, (select coalesce(sum(total_amount), 0) from public.shares s where s.branch_id = br.id and s.status = 'Verified') as sh,
        (select coalesce(sum(outstanding_balance), 0) from public.loans l where l.branch_id = br.id and l.status = 'Active') as l
      from public.branches br cross join lateral (select count(*) as n, coalesce(sum(balance), 0) as s from public.accounts y where y.branch_id = br.id) x where b is null or br.id = b)
    select jsonb_agg(jsonb_build_array(name, m, v, n, s, sh, l) order by name), jsonb_build_array('Total', sum(m), sum(v), sum(n), sum(s), sum(sh), sum(l)) into r, tot from q;
  elsif p_id in ('loan_status', 'loan_product', 'loan_gender') then
    c := jsonb_build_array(jsonb_build_array(case p_id when 'loan_status' then 'Status' when 'loan_product' then 'Product' else 'Gender' end, 'text'),
      '["Loans","num"]'::jsonb, '["Requested (ETB)","money"]'::jsonb, '["Paid out (ETB)","money"]'::jsonb, '["Outstanding (ETB)","money"]'::jsonb);
    with q as (select case p_id when 'loan_status' then l.status when 'loan_product' then l.product_type else coalesce(m.gender, case when m.kind = 'individual' then 'Not recorded' else 'Institution' end) end as k, count(*) as n, sum(l.principal) as p,
        coalesce(sum(l.paid_out) filter (where l.status in ('Active', 'Closed', 'Written off')), 0) as d, coalesce(sum(l.outstanding_balance) filter (where l.status = 'Active'), 0) as o
      from public.loans l join public.members m on m.id = l.member_id where l.created_at < z and (b is null or l.branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(k, n, p, d, o) order by k), jsonb_build_array('Total', sum(n), sum(p), sum(d), sum(o)) into r, tot from q;
  elsif p_id in ('loans_active', 'loans_closed', 'loans_past_term') then
    c := '[["Loan","text"],["Member","text"],["Product","text"],["Applied","date"],["Term (months)","num"],["End of term","date"],["Amount (ETB)","money"],["Repaid (ETB)","money"],["Outstanding (ETB)","money"]]';
    with q as (select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, (l.created_at at time zone 'Africa/Addis_Ababa')::date as d, l.term_months as t,
        ((l.created_at at time zone 'Africa/Addis_Ababa')::date + make_interval(months => l.term_months))::date as e, l.paid_out as p, l.outstanding_balance as o
      from public.loans l join public.members m on m.id = l.member_id where (b is null or l.branch_id = b) and l.status = case p_id when 'loans_closed' then 'Closed' else 'Active' end)
    select (select jsonb_agg(jsonb_build_array(no, full_name, product_type, d, t, e, p, p - o, o) order by e) from (select * from q where p_id <> 'loans_past_term' or e < v_to order by e limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(p), 0), coalesce(sum(p - o), 0), coalesce(sum(o), 0)) from q where p_id <> 'loans_past_term' or e < v_to) into r, tot;
  elsif p_id = 'loans_parts' then
    c := '[["Loan","text"],["Member","text"],["Product","text"],["First part","date"],["Last part","date"],["Parts","num"],["Approved (ETB)","money"],["Paid out (ETB)","money"],["Still to pay out (ETB)","money"]]';
    with q as (select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, min(p.paid_on) as f, max(p.paid_on) as u, count(p.id) as n, l.principal as x, l.paid_out as y, public.loan_to_come(l) as o
      from public.loans l join public.members m on m.id = l.member_id left join public.loan_payouts p on p.loan_id = l.id
      where l.status = 'Active' and public.loan_to_come(l) > 0 and (b is null or l.branch_id = b) group by l.id, m.full_name)
    select (select jsonb_agg(jsonb_build_array(no, full_name, product_type, f, u, n, x, y, o) order by u, no) from (select * from q order by u, no limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', coalesce(sum(n), 0), coalesce(sum(x), 0), coalesce(sum(y), 0), coalesce(sum(o), 0)) from q) into r, tot;
  elsif p_id = 'loans_written_off' then
    c := '[["Written off on","date"],["Loan","text"],["Member","text"],["Product","text"],["Reason","text"],["Approved by","text"],["Written off (ETB)","money"],["Recovered (ETB)","money"],["Still owed (ETB)","money"]]';
    with q as (select (w.reviewed_at at time zone 'Africa/Addis_Ababa')::date as d, coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) as no, m.full_name, l.product_type, w.reason, p.full_name as who, w.amount as x, w.amount - l.outstanding_balance as y, l.outstanding_balance as o
      from public.loan_write_offs w join public.loans l on l.id = w.loan_id join public.members m on m.id = w.member_id left join public.profiles p on p.id = w.reviewed_by
      where w.status = 'Completed' and w.reviewed_at >= a and w.reviewed_at < z and (b is null or w.branch_id = b))
    select (select jsonb_agg(jsonb_build_array(d, no, full_name, product_type, reason, who, x, y, o) order by d desc, no) from (select * from q order by d desc, no limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(x), 0), coalesce(sum(y), 0), coalesce(sum(o), 0)) from q) into r, tot;
  elsif p_id = 'top_borrowers' then
    c := '[["Member","text"],["Member number","text"],["Active loans","num"],["Borrowed (ETB)","money"],["Outstanding (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(full_name, member_number, n, p, o) order by o desc) into r from (select m.full_name, m.member_number, count(*) as n, sum(paid_out) as p, sum(outstanding_balance) as o
      from public.loans l join public.members m on m.id = l.member_id where l.status = 'Active' and (b is null or l.branch_id = b) group by m.id order by 5 desc limit 50) q;
  elsif p_id in ('tx_deposit', 'tx_withdrawal', 'tx_transfer', 'tx_loan_disbursement', 'tx_loan_repayment', 'tx_share_purchase', 'tx_share_refund', 'tx_fee', 'tx_loan_interest', 'tx_savings_interest', 'tx_dividend', 'tx_reversal', 'tx_not_posted', 'large_cash') then
    c := '[["Time","time"],["Reference","text"],["Member","text"],["Account","text"],["Branch","text"],["Channel","text"],["Status","text"],["Amount (ETB)","money"]]';
    with q as (select t.created_at, t.tx_ref, m.full_name, x.account_number, br.name, t.payment_gateway,
        case when exists (select 1 from public.transactions v where v.reverses = t.id and v.status = 'Completed') then 'Reversed' else t.status end as status, t.amount
      from public.transactions t join public.members m on m.id = t.member_id join public.accounts x on x.id = t.account_id join public.branches br on br.id = t.branch_id
      where t.created_at >= a and t.created_at < z and (b is null or t.branch_id = b) and not (t.tx_type = 'transfer' and t.balance_after > t.balance_before)
        and case p_id when 'tx_not_posted' then t.status <> 'Completed' when 'large_cash' then t.status = 'Completed' and t.payment_gateway = 'Cash' and t.amount >= 100000
          else t.status = 'Completed' and t.tx_type = substr(p_id, 4) end)
    select (select jsonb_agg(jsonb_build_array(created_at, tx_ref, full_name, account_number, name, payment_gateway, status, amount) order by created_at desc) from (select * from q order by created_at desc limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', count(*) filter (where status <> 'Reversed'), coalesce(sum(amount) filter (where status <> 'Reversed'), 0)) from q) into r, tot;
  elsif p_id = 'many_cash' then
    c := '[["Date","date"],["Member","text"],["Member number","text"],["Cash deposits","num"],["Together (ETB)","money"]]';
    select jsonb_agg(jsonb_build_array(day, full_name, member_number, n, s) order by day desc, s desc) into r from (select (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, m.full_name, m.member_number, count(*) as n, sum(amount) as s
      from public.counted_transactions t join public.members m on m.id = t.member_id where t.status = 'Completed' and t.tx_type = 'deposit' and t.payment_gateway = 'Cash' and t.created_at >= a and t.created_at < z
        and (b is null or t.branch_id = b) group by 1, m.id having count(*) >= 3 order by 1 desc limit v_max + 1) q;
  elsif p_id = 'tx_member' then
    c := '[["Member","text"],["Member number","text"],["Deposits (ETB)","money"],["Withdrawals (ETB)","money"],["Loan repayments (ETB)","money"],["Entries","num"]]';
    select jsonb_agg(jsonb_build_array(full_name, member_number, d, w, l, n) order by d desc, full_name) into r from (select m.full_name, m.member_number, coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as d,
        coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as w, coalesce(sum(amount) filter (where tx_type = 'loan_repayment'), 0) as l, count(*) as n
      from public.counted_transactions t join public.members m on m.id = t.member_id where t.status = 'Completed' and t.tx_type <> 'reversal' and t.created_at >= a and t.created_at < z and (b is null or t.branch_id = b) group by m.id order by 3 desc limit v_max + 1) q;
  elsif p_id = 'tx_day' then
    c := '[["Date","date"],["Deposits","num"],["Deposited (ETB)","money"],["Average deposit (ETB)","money"],["Withdrawals","num"],["Withdrawn (ETB)","money"],["Average withdrawal (ETB)","money"]]';
    with q as (select (created_at at time zone 'Africa/Addis_Ababa')::date as day, count(*) filter (where tx_type = 'deposit') as dn, coalesce(sum(amount) filter (where tx_type = 'deposit'), 0) as d,
        count(*) filter (where tx_type = 'withdrawal') as wn, coalesce(sum(amount) filter (where tx_type = 'withdrawal'), 0) as w from public.counted_transactions
      where status = 'Completed' and tx_type in ('deposit', 'withdrawal') and created_at >= a and created_at < z and (b is null or branch_id = b) group by 1)
    select jsonb_agg(jsonb_build_array(day, dn, d, round(d / nullif(dn, 0), 2), wn, w, round(w / nullif(wn, 0), 2)) order by day desc),
      jsonb_build_array('Total', sum(dn), sum(d), round(sum(d) / nullif(sum(dn), 0), 2), sum(wn), sum(w), round(sum(w) / nullif(sum(wn), 0), 2)) into r, tot from q;
  elsif p_id in ('member_gender', 'member_kind', 'member_month', 'member_channel') then
    c := jsonb_build_array(case p_id when 'member_gender' then '["Gender","text"]'::jsonb when 'member_kind' then '["Kind of member","text"]'::jsonb when 'member_month' then '["Month","month"]'::jsonb else '["Registered through","text"]'::jsonb end,
      '["Members","num"]'::jsonb, '["Verified","num"]'::jsonb, '["Waiting for KYC","num"]'::jsonb, '["With mobile login","num"]'::jsonb);
    with q as (select case p_id when 'member_gender' then coalesce(gender, case when kind = 'individual' then 'Not recorded' else 'Institution' end) when 'member_kind' then case kind when 'individual' then case when employer_id is null then 'Person' else 'Person, worker of a member institution' end when 'institution' then 'Institution' else 'Mini-SACCO' end when 'member_month' then to_char(created_at at time zone 'Africa/Addis_Ababa', 'YYYY-MM') || '-01'
          else case channel when 'fayda' then 'Fayda ID' when 'phone' then 'Mobile app' else 'Branch, manual documents' end end as k,
        count(*) as n, count(*) filter (where kyc_status = 'verified') as v, count(*) filter (where kyc_status in ('pending', 'kyc_waiting')) as w, count(user_id) as u
      from public.members where (b is null or branch_id = b) and (left_at is null or p_id = 'member_month') group by 1)
    select jsonb_agg(jsonb_build_array(k, n, v, w, u) order by k desc), jsonb_build_array('Total', sum(n), sum(v), sum(w), sum(u)) into r, tot from q;
  elsif p_id = 'members_left' then
    c := '[["Left on","date"],["Number","text"],["Member","text"],["Member number","text"],["Branch","text"],["Why","text"],["Savings and shares (ETB)","money"],["Loans repaid (ETB)","money"],["Fee (ETB)","money"],["For the member or heirs (ETB)","money"],["Paid so far (ETB)","money"]]';
    with q as (select (e.settled_at at time zone 'Africa/Addis_Ababa')::date as day, e.number, m.full_name, m.member_number, br.name, case when e.kind = 'died' then 'Died' when e.returned_at is not null then 'Left, came back' when e.kind = 'removed' then 'Ended by Vertex' else 'Left' end as why,
        (e.figures->>'savings')::numeric + (e.figures->>'interest')::numeric + (e.figures->>'share_amount')::numeric as had, (e.figures->>'owed')::numeric as owed, (e.figures->>'fee')::numeric as fee, (e.figures->>'pays')::numeric as pays,
        (select coalesce(sum((h->>'amount')::numeric), 0) from jsonb_array_elements(e.heirs) h where h ? 'at') as paid
      from public.member_exits e join public.members m on m.id = e.member_id join public.branches br on br.id = e.branch_id where e.settled_at >= a and e.settled_at < z and (b is null or e.branch_id = b))
    select (select jsonb_agg(jsonb_build_array(day, number, full_name, member_number, name, why, had, owed, fee, pays, paid) order by day desc, number) from (select * from q order by day desc, number limit v_max + 1) l),
      (select jsonb_build_array('Total', '', '', '', '', '', coalesce(sum(had), 0), coalesce(sum(owed), 0), coalesce(sum(fee), 0), coalesce(sum(pays), 0), coalesce(sum(paid), 0)) from q) into r, tot;
  elsif p_id = 'shareholders' then
    c := '[["Member","text"],["Member number","text"],["Shares","num"],["Share capital (ETB)","money"],["Dividend recorded (ETB)","money"]]';
    with q as (select m.full_name, m.member_number, sum(s.shares_count) as n, sum(s.total_amount) as t, sum(s.dividend_earned) as d
      from public.shares s join public.members m on m.id = s.member_id where s.status = 'Verified' and (b is null or s.branch_id = b) group by m.id having sum(s.shares_count) <> 0)
    select (select jsonb_agg(jsonb_build_array(full_name, member_number, n, t, d) order by t desc) from (select * from q order by t desc limit v_max + 1) l),
      (select jsonb_build_array('Total', '', sum(n), sum(t), sum(d)) from q) into r, tot;
  elsif p_id = 'unchecked_accounts' then
    c := '[["Member","text"],["Member number","text"],["Branch","text"],["ID check","text"],["Account","text"],["Account status","text"],["Opened","time"]]';
    select jsonb_agg(jsonb_build_array(full_name, member_number, name, kyc, account_number, status, created_at) order by created_at) into r from (
      select m.full_name, m.member_number, br.name, case m.kyc_status when 'pending' then 'Waiting' when 'kyc_waiting' then 'Waiting' when 'rejected' then 'Rejected' else coalesce(m.kyc_status, 'None') end as kyc, x.account_number, x.status, x.created_at
      from public.accounts x join public.members m on m.id = x.member_id join public.branches br on br.id = x.branch_id
      where m.kyc_status is distinct from 'verified' and x.status <> 'Closed' and (b is null or x.branch_id = b) order by x.created_at limit v_max + 1) q;
  else
    raise exception 'Unknown report' using errcode = '22023';
  end if;
  r := coalesce(r, '[]');
  return jsonb_build_object('columns', c, 'rows', case when jsonb_array_length(r) > v_max then r - v_max else r end, 'total', case when jsonb_array_length(r) > 0 then tot end,
    'cut', jsonb_array_length(r) > v_max, 'from', v_from, 'to', v_to);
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
    'exits', (select count(*) from public.member_exits e where e.status in ('Waiting', 'Approved', 'Paying') and public.exit_step(e) is not null),
    'costs', (select count(*) from public.branch_costs c where (c.status = 'Pending' or (c.status = 'Completed' and c.cancel_at is not null)) and public.may_review_cost(c.branch_id, c.amount)),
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

revoke all on function public.guard_left_member(), public.keep_left_member(), public.may_ask_exit(uuid), public.may_decide_exit(uuid), public.exit_people(text, uuid), public.exit_deciders(uuid), public.may_check_exit(text, uuid), public.exit_part_name(text), public.exit_parts(), public.exit_unchecked(public.member_exits), public.exit_took_part(public.member_exits, text), public.exit_step(public.member_exits), public.check_exit(uuid, text, boolean, text), public.member_history(uuid, integer), public.ends_for_good(), public.exit_interest(public.accounts), public.exit_facts(uuid, text), public.exit_tell_next(public.member_exits), public.exit_check(uuid), public.ask_exit(jsonb), public.my_exit(), public.ask_my_exit(text, text), public.review_exit(uuid, boolean, text, date), public.take_back_my_exit(),
  public.exit_entry(public.member_exits, uuid, text, boolean, numeric, text, text, text, text), public.exit_move(public.member_exits, uuid, uuid, numeric, text), public.pay_exit(jsonb), public.return_member(uuid, text), public.exit_list(uuid), public.save_exit_rules(jsonb) from public, anon, authenticated;
grant execute on function public.check_exit(uuid, text, boolean, text), public.member_history(uuid, integer), public.ends_for_good(), public.exit_check(uuid), public.ask_exit(jsonb), public.my_exit(), public.ask_my_exit(text, text), public.review_exit(uuid, boolean, text, date), public.take_back_my_exit(), public.pay_exit(jsonb), public.return_member(uuid, text), public.exit_list(uuid), public.save_exit_rules(jsonb) to authenticated;
