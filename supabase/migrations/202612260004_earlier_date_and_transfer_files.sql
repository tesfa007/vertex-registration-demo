-- 1. Entries with an earlier date. 2. Transfers from an Excel file.
--
-- 1. created_at is the day an entry counts for in every list, report, interest and score. An entry with an earlier date
--    gets that day in created_at and the real moment in entered_at. It always waits for a second person, also a deposit.
--    org_settings.back_days says how many days back are possible. It starts at 0, which means switched off: management
--    decides about it. A closed period, and a month whose savings interest is prepared or paid, stays as it is.
-- 2. One person sends the file, another person approves it. All rows are booked together, or none of them.

/* ---------- 1. earlier date ---------- */
alter table public.org_settings add column if not exists back_days integer not null default 0 check (back_days between 0 and 366);
alter table public.transactions add column if not exists entered_at timestamptz;
grant select (entered_at) on public.transactions to authenticated;
create index if not exists idx_transactions_entered on public.transactions(entered_at desc) where entered_at is not null;

create or replace function public.save_back_days(p_days integer)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change these settings' using errcode = '42501'; end if;
  if p_days is null or p_days not between 0 and 366 then raise exception 'Enter 0 to 366 days. 0 switches it off' using errcode = '22023'; end if;
  update public.org_settings set back_days = p_days, updated_by = auth.uid(), updated_at = now() where id;
end; $$;
revoke all on function public.save_back_days(integer) from public, anon;
grant execute on function public.save_back_days(integer) to authenticated;

-- The first day that still takes an earlier entry: after the last closing of the branch or of all branches, and after
-- the last month whose savings interest is prepared or paid. Today when it is switched off.
create or replace function public.first_open_day(p_branch uuid)
returns date language sql stable security definer set search_path = public as $$
  select greatest(public.business_today() - (select back_days from public.org_settings where id),
    (select max(public.closing_end(kind, starts_on)) from public.period_closings where status in ('Pending', 'Completed') and (branch_id is null or branch_id = p_branch)),
    (select max((period + interval '1 month')::date) from public.posting_runs where kind = 'savings_interest' and status <> 'Rejected'));
$$;
revoke all on function public.first_open_day(uuid) from public, anon, authenticated;

-- request_back_dated names the day in vertex.back_day. The checks run when the entry is made and again when it is approved.
create or replace function public.enforce_back_date()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_day date; v_first date; v_opened date; v_bal numeric; v_low numeric;
begin
  if tg_op = 'INSERT' then
    new.entered_at := null;
    if coalesce(current_setting('vertex.back_day', true), '') = '' then return new; end if;
    if new.tx_type not in ('deposit', 'withdrawal') or new.status <> 'Pending' then raise exception 'Only a waiting deposit or withdrawal can have an earlier date' using errcode = '22023'; end if;
    v_day := current_setting('vertex.back_day')::date;
    new.entered_at := now(); new.created_at := (v_day + time '12:00') at time zone 'Africa/Addis_Ababa';
  elsif old.entered_at is null or new.status <> 'Completed' then return new;
  else v_day := (new.created_at at time zone 'Africa/Addis_Ababa')::date; end if;

  -- A closing that starts at the same moment waits for this entry, and the other way round.
  perform pg_advisory_xact_lock_shared(hashtextextended('close:all', 0)); perform pg_advisory_xact_lock_shared(hashtextextended('close:' || new.branch_id, 0));
  v_first := public.first_open_day(new.branch_id);
  if tg_op = 'INSERT' and v_day >= public.business_today() then raise exception 'Choose a day before today' using errcode = '22023'; end if;
  if v_day < v_first then
    raise exception 'This day is closed for new entries. %', case when v_first >= public.business_today() then 'No earlier day is open now' else 'The first open day is ' || to_char(v_first, 'DD Mon YYYY') end using errcode = '22023';
  end if;
  select (created_at at time zone 'Africa/Addis_Ababa')::date, balance + case when tg_op = 'UPDATE' and new.tx_type = 'withdrawal' then new.amount else 0 end into v_opened, v_bal from public.accounts where id = new.account_id;
  if v_day < v_opened then raise exception 'This account was opened on %', to_char(v_opened, 'DD Mon YYYY') using errcode = '22023'; end if;
  if new.tx_type = 'withdrawal' then
    -- The money must have been there on that day and on every day since.
    with later as (select created_at, id, balance_after - balance_before as v from public.transactions where account_id = new.account_id and status = 'Completed' and created_at > new.created_at),
      base as (select v_bal - coalesce(sum(v), 0) as b from later), runs as (select base.b + sum(l.v) over (order by l.created_at, l.id) as r from later l cross join base)
    select least((select b from base), (select min(r) from runs)) into v_low;
    if v_low < new.amount then raise exception 'The account had only ETB % on that day or later', to_char(greatest(v_low, 0), 'FM999,999,999,990.00') using errcode = '22023'; end if;
  end if;
  return new;
end; $$;
revoke all on function public.enforce_back_date() from public, anon, authenticated;
-- The name comes first in the alphabet, so the day is set before the other checks read it.
drop trigger if exists trg_a_back_date on public.transactions;
create trigger trg_a_back_date before insert or update of status on public.transactions for each row execute function public.enforce_back_date();

create or replace function public.request_back_dated(p_type text, p_key text, p_account_id uuid, p_amount numeric, p_day date, p_gateway text, p_gateway_ref text, p_reason text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_reason text := btrim(coalesce(p_reason, ''));
begin
  perform public.require_staff();
  if (select back_days from public.org_settings where id) = 0 then raise exception 'Entries with an earlier date are switched off' using errcode = '42501'; end if;
  if p_type is null or p_type not in ('deposit', 'withdrawal') then raise exception 'Choose deposit or withdrawal' using errcode = '22023'; end if;
  if p_day is null then raise exception 'Choose the day' using errcode = '22023'; end if;
  if length(v_reason) not between 5 and 120 then raise exception 'Write why the date is earlier, 5 to 120 letters' using errcode = '22023'; end if;
  perform set_config('vertex.back_day', p_day::text, true);
  perform set_config('vertex.narration', 'For ' || to_char(p_day, 'DD Mon YYYY') || ', entered ' || to_char(public.business_today(), 'DD Mon YYYY') || '. ' || v_reason, true);
  if p_type = 'deposit' then v_id := public.request_deposit('BACK:' || p_key, p_account_id, round(p_amount, 2), p_gateway, nullif(btrim(p_gateway_ref), ''));
  else v_id := (public.request_withdrawal('BACK:' || p_key, p_account_id, round(p_amount, 2), p_gateway, nullif(btrim(p_gateway_ref), ''))->>'id')::uuid; end if;
  perform set_config('vertex.back_day', '', true); perform set_config('vertex.narration', '', true);
  return (select jsonb_build_object('id', id, 'tx_ref', tx_ref, 'status', status) from public.transactions where id = v_id);
end; $$;
revoke all on function public.request_back_dated(text, text, uuid, numeric, date, text, text, text) from public, anon;
grant execute on function public.request_back_dated(text, text, uuid, numeric, date, text, text, text) to authenticated;

create or replace function public.back_date_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(null);
begin
  return jsonb_build_object('days', (select back_days from public.org_settings where id), 'first', public.first_open_day(b), 'today', public.business_today(),
    'can', public.is_super_admin() or public.has_permission('finance.deposit') or public.has_permission('finance.withdrawal'),
    'rows', coalesce((select jsonb_agg(q.j order by q.entered_at desc) from (select t.entered_at, jsonb_build_object('ref', t.tx_ref, 'type', t.tx_type, 'amount', t.amount, 'day', (t.created_at at time zone 'Africa/Addis_Ababa')::date, 'entered', t.entered_at,
        'member', m.full_name, 'number', m.member_number, 'account', a.account_number, 'branch', br.name, 'channel', t.payment_gateway, 'note', t.narration, 'status', t.status, 'by', p.full_name, 'checker', c.full_name) j
      from public.transactions t join public.members m on m.id = t.member_id join public.accounts a on a.id = t.account_id join public.branches br on br.id = t.branch_id
      left join public.profiles p on p.id = t.maker_id left join public.profiles c on c.id = t.checker_id
      where t.entered_at is not null and (b is null or t.branch_id = b) order by t.entered_at desc limit 200) q), '[]'::jsonb));
end; $$;
revoke all on function public.back_date_list() from public, anon;
grant execute on function public.back_date_list() to authenticated;

/* ---------- 2. transfers from a file ---------- */
create table if not exists public.transfer_files (
  id uuid primary key default gen_random_uuid(),
  no bigint generated always as identity unique,
  key text not null unique,
  branch_id uuid not null references public.branches(id) on delete restrict,
  file_name text not null check (length(file_name) between 1 and 120),
  rows_hash text not null,
  lines integer not null check (lines between 1 and 500),
  total numeric(14,2) not null check (total > 0),
  status text not null default 'Pending' check (status in ('Pending', 'Completed', 'Rejected')),
  prepared_by uuid references public.profiles(id) on delete set null,
  prepared_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  review_note text check (length(review_note) <= 300)
);
create table if not exists public.transfer_file_lines (
  file_id uuid not null references public.transfer_files(id) on delete restrict,
  line integer not null,
  from_id uuid not null references public.accounts(id) on delete restrict,
  to_id uuid not null references public.accounts(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  note text check (length(note) <= 120),
  tx_id uuid references public.transactions(id) on delete restrict,
  primary key (file_id, line)
);
create index if not exists idx_transfer_files_branch on public.transfer_files(branch_id, prepared_at desc);
alter table public.transfer_files enable row level security; alter table public.transfer_file_lines enable row level security;
revoke all on public.transfer_files, public.transfer_file_lines from public, anon, authenticated;
grant select, insert, update, delete on public.transfer_files, public.transfer_file_lines to service_role;
drop trigger if exists trg_audit on public.transfer_files;
create trigger trg_audit after insert or update on public.transfer_files for each row execute function public.write_audit_log('Transfer file');

-- Reads the rows [{line, from, to, amount, note}] with account numbers, and says what is wrong with each. p_branch is the
-- branch that pays; null for head office.
create or replace function public.transfer_rows(p_rows jsonb, p_branch uuid)
returns table(line integer, from_no text, to_no text, from_id uuid, to_id uuid, branch_id uuid, amount numeric, note text, from_name text, to_name text, problem text)
language plpgsql stable security definer set search_path = public as $$
begin
  if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) = 0 then raise exception 'The file has no rows' using errcode = '22023'; end if;
  if jsonb_array_length(p_rows) > 500 then raise exception 'One file can have up to 500 rows. Split it into more files' using errcode = '22023'; end if;
  return query
  with x as (select (i.n)::integer as pos, case when i.r->>'line' ~ '^[0-9]{1,6}$' then (i.r->>'line')::integer else i.n::integer end as line, regexp_replace(coalesce(i.r->>'from', ''), '\s', '', 'g') as f, regexp_replace(coalesce(i.r->>'to', ''), '\s', '', 'g') as t,
      case when coalesce(i.r->>'amount', '') ~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then (i.r->>'amount')::numeric end as amt, nullif(btrim(coalesce(i.r->>'note', '')), '') as note
    from jsonb_array_elements(p_rows) with ordinality i(r, n)),
  y as (select x.*, a.id as fid, a.branch_id as fb, a.status as fs, a.balance, a.reserved_fund, a.matures_on, a.member_id as fm, fm.full_name as fn, fm.kyc_status as fk, fm.user_id as fu,
      c.id as tid, c.status as ts, tm.full_name as tn, tm.kyc_status as tk, tm.user_id as tu, c.member_id as tmid, c.branch_id as tb, tb.name as tbn, sum(x.amt) over (partition by a.id) as out_sum, count(*) over (partition by x.line) as same_line
    from x left join public.accounts a on a.account_number = x.f and (p_branch is null or a.branch_id = p_branch) left join public.members fm on fm.id = a.member_id
      left join public.accounts c on c.account_number = x.t left join public.members tm on tm.id = c.member_id left join public.branches tb on tb.id = c.branch_id)
  select y.line, y.f, y.t, y.fid, y.tid, y.fb, y.amt, y.note, y.fn,
    -- The full name of a receiver in another branch stays with that branch.
    case when p_branch is null or y.tb = p_branch then y.tn else split_part(y.tn, ' ', 1) || ', ' || y.tbn end,
    case when y.f = '' then 'The paying account is missing' when y.t = '' then 'The receiving account is missing' when y.same_line > 1 then 'This row number is there twice'
      when y.fid is null then case when p_branch is null then 'The paying account was not found' else 'The paying account was not found in your branch' end
      when y.tid is null then 'The receiving account was not found' when y.fid = y.tid then 'Both accounts are the same'
      when y.amt is null or y.amt <= 0 then 'The amount is not correct' when y.amt < r.min_amount then 'The smallest transfer is ETB ' || r.min_amount when y.amt > r.max_amount then 'The largest transfer is ETB ' || r.max_amount
      when length(y.note) > 120 then 'The note is too long, up to 120 letters'
      when y.fk <> 'verified' then 'The ID check of the paying member is not done' when y.tk <> 'verified' then 'The ID check of the receiving member is not done'
      when y.fs not in ('Verified', 'Credit Suspension') then 'The paying account is ' || lower(y.fs) when y.ts not in ('Verified', 'Debit Suspension') then 'The receiving account is ' || lower(y.ts)
      when y.matures_on > public.business_today() then 'The paying account is a locked time deposit'
      when auth.uid() in (y.fu, y.tu) or exists (select 1 from public.staff_settings s where s.user_id = auth.uid() and s.member_id in (y.fm, y.tmid)) then 'This is your own account, so another person must do it'
      when y.out_sum > y.balance - coalesce(y.reserved_fund, 0) then 'The paying account does not have enough money for all its rows' end
  from y cross join (select t.min_amount, t.max_amount from public.tx_rules t where t.code = 'transfer') r order by y.pos;
end; $$;
revoke all on function public.transfer_rows(jsonb, uuid) from public, anon, authenticated;

create or replace function public.may_send_transfer_file()
returns uuid language plpgsql stable security definer set search_path = public as $$
begin
  if public.is_super_admin() then return null; end if;
  if not public.has_permission('finance.transfer') or public.my_branch() is null then raise exception 'Your access does not include transfers' using errcode = '42501'; end if;
  return public.my_branch();
end; $$;
revoke all on function public.may_send_transfer_file() from public, anon, authenticated;

create or replace function public.check_transfer_file(p_rows jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.may_send_transfer_file();
begin
  return (select jsonb_build_object('total', coalesce(sum(r.amount), 0), 'bad', count(r.problem), 'branches', count(distinct r.branch_id),
    'rows', jsonb_agg(jsonb_build_object('line', r.line, 'from', r.from_no, 'to', r.to_no, 'from_name', r.from_name, 'to_name', r.to_name, 'amount', r.amount, 'note', r.note, 'problem', r.problem) order by r.line)) from public.transfer_rows(p_rows, b) r);
end; $$;

create or replace function public.send_transfer_file(p_key text, p_file text, p_rows jsonb, p_again boolean default false)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare b uuid := public.may_send_transfer_file(); f public.transfer_files%rowtype; v_hash text; v_bad record; v_n integer; v_sum numeric; v_branches integer; v_branch uuid;
begin
  if coalesce(btrim(p_key), '') = '' then raise exception 'Invalid request' using errcode = '22023'; end if;
  select * into f from public.transfer_files where key = p_key and prepared_by = auth.uid();
  if found then return jsonb_build_object('id', f.id, 'number', 'MT-' || f.no); end if;
  if not (select enabled from public.tx_rules where code = 'transfer') then raise exception 'Transfers are switched off' using errcode = '42501'; end if;
  select r.line, r.problem into v_bad from public.transfer_rows(p_rows, b) r where r.problem is not null limit 1;
  if found then raise exception 'Row %: %', v_bad.line, v_bad.problem using errcode = '22023'; end if;
  select count(*), sum(r.amount), count(distinct r.branch_id), min(r.branch_id::text)::uuid, encode(digest(string_agg(r.from_id || '|' || r.to_id || '|' || r.amount::numeric(14,2), ',' order by r.from_id, r.to_id, r.amount), 'sha256'), 'hex')
    into v_n, v_sum, v_branches, v_branch, v_hash from public.transfer_rows(p_rows, b) r;
  if v_branches > 1 then raise exception 'All paying accounts of one file must be in the same branch' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('transfers:' || v_hash, 0));
  select * into f from public.transfer_files where rows_hash = v_hash and status <> 'Rejected' and prepared_at > now() - interval '7 days' order by prepared_at desc limit 1;
  if found and not coalesce(p_again, false) then
    raise exception 'The same transfers were already sent as MT-% on %. Tick the box if you want to send them again', f.no, to_char(f.prepared_at at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY') using errcode = '22023';
  end if;
  insert into public.transfer_files(key, branch_id, file_name, rows_hash, lines, total, prepared_by) values (p_key, v_branch, left(coalesce(nullif(btrim(p_file), ''), 'file'), 120), v_hash, v_n, v_sum, auth.uid()) returning * into f;
  insert into public.transfer_file_lines(file_id, line, from_id, to_id, amount, note) select f.id, r.line, r.from_id, r.to_id, r.amount, r.note from public.transfer_rows(p_rows, b) r;
  perform public.notify_users(public.staff_who_can('branch.approve', v_branch), 'waiting_tx', 'Transfer file to approve', 'MT-' || f.no || ', ' || v_n || ' transfers, ETB ' || to_char(v_sum, 'FM999,999,999,990.00') || '.', f.id);
  return jsonb_build_object('id', f.id, 'number', 'MT-' || f.no);
end; $$;

create or replace function public.review_transfer_file(p_id uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare f public.transfer_files%rowtype; l record; a public.accounts%rowtype; c public.accounts%rowtype; v_rows jsonb; v_bad record; v_hash text; v_dr uuid; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  perform public.require_staff();
  select * into f from public.transfer_files where id = p_id for update;
  if not found then raise exception 'This file was not found' using errcode = '22023'; end if;
  if f.status <> 'Pending' then raise exception 'This file was already decided' using errcode = '22023'; end if;
  if p_approve is null then raise exception 'Approve or refuse the file' using errcode = '22023'; end if;
  if not (not p_approve and f.prepared_by = auth.uid()) then
    if not public.is_super_admin() and not (public.has_permission('branch.approve') and public.my_branch() is not distinct from f.branch_id) then raise exception 'You cannot approve transfers of this branch' using errcode = '42501'; end if;
    if f.prepared_by = auth.uid() then raise exception 'You sent this file, so another person must approve it' using errcode = '42501'; end if;
  end if;
  if not p_approve then
    if length(coalesce(v_note, '')) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.transfer_files set status = 'Rejected', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = f.id;
    perform public.notify_users(array[f.prepared_by], 'result', 'Transfer file refused', 'MT-' || f.no || '. ' || v_note, f.id);
    return;
  end if;
  perform public.assert_within_approval_limit('tx', f.total);
  -- All accounts are locked in one order, then every row is checked again with the balances of now.
  perform 1 from public.accounts where id in (select from_id from public.transfer_file_lines where file_id = f.id union select to_id from public.transfer_file_lines where file_id = f.id) order by id for update;
  select jsonb_agg(jsonb_build_object('line', x.line, 'from', s.account_number, 'to', t.account_number, 'amount', x.amount::text, 'note', x.note) order by x.line) into v_rows
    from public.transfer_file_lines x join public.accounts s on s.id = x.from_id join public.accounts t on t.id = x.to_id where x.file_id = f.id;
  select r.line, r.problem into v_bad from public.transfer_rows(v_rows, f.branch_id) r where r.problem is not null limit 1;
  if found then raise exception 'Row %: %. Nothing was booked', v_bad.line, v_bad.problem using errcode = '22023'; end if;
  for l in select * from public.transfer_file_lines where file_id = f.id order by line loop
    begin
      select * into a from public.accounts where id = l.from_id;
      v_hash := encode(digest(l.from_id::text || '|' || l.to_id::text || '|' || l.amount::text, 'sha256'), 'hex');
      update public.accounts set balance = a.balance - l.amount, updated_at = now() where id = a.id;
      select * into c from public.accounts where id = l.to_id;
      update public.accounts set balance = c.balance + l.amount, updated_at = now() where id = c.id;
      insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, checker_id, status, narration)
      values ('MASS:' || f.id || ':' || l.line || ':dr', v_hash, a.id, a.member_id, a.branch_id, 'TRF-DR-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'transfer', l.amount, a.balance, a.balance - l.amount, 'Internal', f.prepared_by, auth.uid(), 'Completed', coalesce(l.note, 'Transfer') || ' (MT-' || f.no || ')')
      returning id into v_dr;
      insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount, balance_before, balance_after, payment_gateway, maker_id, checker_id, status, narration)
      values ('MASS:' || f.id || ':' || l.line || ':cr', v_hash, c.id, c.member_id, c.branch_id, 'TRF-CR-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'transfer', l.amount, c.balance, c.balance + l.amount, 'Internal', f.prepared_by, auth.uid(), 'Completed', coalesce(l.note, 'Transfer') || ' (MT-' || f.no || ')');
      update public.transfer_file_lines set tx_id = v_dr where file_id = f.id and line = l.line;
    exception when others then raise exception 'Row %: %. Nothing was booked', l.line, sqlerrm using errcode = '22023';
    end;
  end loop;
  update public.transfer_files set status = 'Completed', reviewed_by = auth.uid(), reviewed_at = now(), review_note = v_note where id = f.id;
  perform public.notify_users(array[f.prepared_by], 'result', 'Transfer file approved', 'MT-' || f.no || ', ' || f.lines || ' transfers, ETB ' || to_char(f.total, 'FM999,999,999,990.00') || '.', f.id);
end; $$;

create or replace function public.transfer_file_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(null);
begin
  return jsonb_build_object('can_send', public.is_super_admin() or public.has_permission('finance.transfer'), 'rows', coalesce((select jsonb_agg(q.j order by q.w desc, q.prepared_at desc) from (
    select f.status = 'Pending' as w, f.prepared_at, jsonb_build_object('id', f.id, 'number', 'MT-' || f.no, 'file', f.file_name, 'lines', f.lines, 'total', f.total, 'status', f.status, 'branch', br.name, 'by', p.full_name, 'at', f.prepared_at,
      'reviewer', r.full_name, 'reviewed_at', f.reviewed_at, 'note', f.review_note, 'own', f.prepared_by = auth.uid(), 'can', f.status = 'Pending' and (public.is_super_admin() or public.has_permission('branch.approve'))) j
    from public.transfer_files f join public.branches br on br.id = f.branch_id left join public.profiles p on p.id = f.prepared_by left join public.profiles r on r.id = f.reviewed_by
    where b is null or f.branch_id = b order by (f.status = 'Pending') desc, f.prepared_at desc limit 200) q), '[]'::jsonb));
end; $$;

create or replace function public.transfer_file_rows(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(null); f public.transfer_files%rowtype;
begin
  select * into f from public.transfer_files where id = p_id and (b is null or branch_id = b);
  if not found then raise exception 'This file was not found' using errcode = '22023'; end if;
  return (select jsonb_agg(jsonb_build_object('line', l.line, 'from', s.account_number, 'from_name', sm.full_name, 'to', t.account_number,
      'to_name', case when b is null or t.branch_id = b then tm.full_name else split_part(tm.full_name, ' ', 1) || ', ' || tb.name end, 'amount', l.amount, 'note', l.note, 'ref', x.tx_ref) order by l.line)
    from public.transfer_file_lines l join public.accounts s on s.id = l.from_id join public.members sm on sm.id = s.member_id join public.accounts t on t.id = l.to_id join public.members tm on tm.id = t.member_id
      join public.branches tb on tb.id = t.branch_id left join public.transactions x on x.id = l.tx_id where l.file_id = f.id);
end; $$;
revoke all on function public.check_transfer_file(jsonb), public.send_transfer_file(text, text, jsonb, boolean), public.review_transfer_file(uuid, boolean, text), public.transfer_file_list(), public.transfer_file_rows(uuid) from public, anon;
grant execute on function public.check_transfer_file(jsonb), public.send_transfer_file(text, text, jsonb, boolean), public.review_transfer_file(uuid, boolean, text), public.transfer_file_list(), public.transfer_file_rows(uuid) to authenticated;

/* ---------- existing parts, extended ---------- */
create or replace function public.prevent_ledger_mutation()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Posted ledger transactions cannot be deleted' using errcode = '42501';
  end if;
  if old.status <> 'Pending' or new.status not in ('Completed', 'Rejected') then
    raise exception 'Only Pending transactions can transition to Completed or Rejected' using errcode = '42501';
  end if;
  if new.idempotency_key is distinct from old.idempotency_key
     or new.request_hash is distinct from old.request_hash
     or new.account_id is distinct from old.account_id
     or new.member_id is distinct from old.member_id
     or new.branch_id is distinct from old.branch_id
     or new.tx_ref is distinct from old.tx_ref
     or new.tx_type is distinct from old.tx_type
     or new.amount is distinct from old.amount
     or new.reverses is distinct from old.reverses
     or (new.balance_before is distinct from old.balance_before and new.status <> 'Completed')
     or new.created_at is distinct from old.created_at
     or new.entered_at is distinct from old.entered_at
     or new.maker_id is distinct from old.maker_id then
    raise exception 'Financial ledger fields are immutable' using errcode = '42501';
  end if;
  return new;
end;
$$;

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

create or replace function public.work_waiting()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return '{}'::jsonb; end if;
  b := public.report_scope(null);
  return jsonb_build_object(
    'transactions', (select count(*) from public.transactions where status = 'Pending' and (b is null or branch_id = b)),
    'members', (select count(*) from public.members where kyc_status in ('pending', 'kyc_waiting') and (b is null or branch_id = b)),
    'accounts', (select count(*) from public.accounts where status in ('New', 'Pending') and (b is null or branch_id = b)),
    'shares', (select count(*) from public.shares where status = 'Pending' and (b is null or branch_id = b))
      + (select count(*) from public.share_requests where status = 'Pending' and pay_from <= public.business_today() and (b is null or branch_id = b)),
    'notices', (select count(*) from public.payment_notices where status = 'waiting' and (b is null or branch_id = b)),
    'transfers', (select count(*) from public.transfer_files where status = 'Pending' and (b is null or branch_id = b)),
    'loans_committee', (select count(*) from public.loans where status = 'Pending' and (b is null or branch_id = b)),
    'write_offs', (select count(*) from public.loan_write_offs where status = 'Pending' and (b is null or branch_id = b)),
    -- Not a task of today, so it is shown but does not light the menu.
    'loans_parts', (select count(*) from public.loans l where l.status = 'Active' and public.loan_to_come(l) > 0 and (b is null or l.branch_id = b)),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and (b is null or branch_id = b)));
end; $$;

