-- Transaction settings: limits per transaction type, second person for large deposits, payment channels,
-- descriptions on ledger rows, and hiding balances from staff who may not see them.
-- With the default settings, posting works exactly as before.
-- Idempotent: safe to re-run.
alter table public.org_settings
  add column if not exists deposit_approval_above numeric(14,2) check (deposit_approval_above >= 0),
  add column if not exists narration_customer boolean not null default false,
  add column if not exists hide_balances boolean not null default false,
  add column if not exists channels text[] not null
    default '{Cash,Telebirr SuperApp,CBE Birr,AwashBirr,Dashen Amole,Chapa Gateway,Bank Transfer}';

create table if not exists public.tx_rules (
  code text primary key check (code in ('deposit', 'withdrawal', 'transfer')),
  enabled boolean not null default true,
  min_amount numeric(14,2) check (min_amount > 0),
  max_amount numeric(14,2) check (max_amount > 0),
  daily_limit numeric(14,2) check (daily_limit > 0),
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now(),
  check (min_amount <= max_amount), check (min_amount <= daily_limit)
);
insert into public.tx_rules(code) values ('deposit'), ('withdrawal'), ('transfer') on conflict do nothing;
alter table public.tx_rules enable row level security;
revoke all on public.tx_rules from anon, authenticated;
grant select, insert, update, delete on public.tx_rules to service_role;
drop trigger if exists trg_audit on public.tx_rules;
create trigger trg_audit after update on public.tx_rules
  for each row execute function public.write_audit_log('Transaction rule');

alter table public.transactions add column if not exists narration text;
alter table public.transactions drop constraint if exists transactions_payment_gateway_check;
alter table public.transactions add constraint transactions_payment_gateway_check check (payment_gateway in
  ('Telebirr SuperApp', 'CBE Birr', 'AwashBirr', 'Dashen Amole', 'Chapa Gateway', 'Cash', 'Internal', 'Bank Transfer'));
create index if not exists idx_transactions_account_day on public.transactions(account_id, created_at);

/* ---------- balances ---------- */
insert into public.permission_catalog (permission, module, label, sort) values
  ('finance.view_balance', 'Payments', 'See account balances while balances are hidden', 24)
on conflict (permission) do update set module = excluded.module, label = excluded.label, sort = excluded.sort;
insert into public.role_permissions (role, permission) values
  ('branch_manager', 'finance.view_balance'), ('branch_admin', 'finance.view_balance'),
  ('finance_officer', 'finance.view_balance'), ('auditor', 'finance.view_balance')
on conflict do nothing;

-- The browser may read every column except the balances; those come only from account_balances().
-- A column added to these tables later needs its own "grant select (column)".
do $$
declare t text; cols text;
begin
  foreach t in array array['accounts', 'transactions'] loop
    select string_agg(quote_ident(column_name), ', ') into cols from information_schema.columns
    where table_schema = 'public' and table_name = t
      and column_name not in ('balance', 'reserved_fund', 'balance_before', 'balance_after');
    execute format('revoke select on public.%I from anon, authenticated', t);
    execute format('grant select (%s) on public.%I to authenticated', cols, t);
  end loop;
end $$;

-- {"<account id>": {"balance": 1, "reserved": 0}}. Accounts whose balance the person may not see are left out.
create or replace function public.account_balances(p_ids uuid[] default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; v_super boolean := public.is_super_admin(); v_staff boolean;
begin
  select * into me from public.current_active_profile();
  if not found then raise exception 'Inactive or unauthorized user' using errcode = '42501'; end if;
  v_staff := public.has_permission('members.view_branch')
    and (not (select hide_balances from public.org_settings where id) or public.has_permission('finance.view_balance'));
  return coalesce((select jsonb_object_agg(a.id, jsonb_build_object('balance', a.balance, 'reserved', a.reserved_fund))
    from public.accounts a
    where (p_ids is null or a.id = any(p_ids))
      and (v_super or (v_staff and a.branch_id = me.branch_id)
           or exists (select 1 from public.members m where m.id = a.member_id and m.user_id = auth.uid()))), '{}'::jsonb);
end; $$;

-- Balances are no longer copied into the audit log, because staff can read their own activity there.
-- They stay on the ledger row itself. The rest of this function is unchanged.
create or replace function public.write_audit_log()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_new jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) else '{}'::jsonb end;
  v_old jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) else '{}'::jsonb end;
  v jsonb := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
  v_diff jsonb; v_actor uuid; v_name text; v_role text; v_branch uuid; v_status text; v_action text;
begin
  select coalesce(jsonb_object_agg(k, jsonb_build_object('from', v_old->k, 'to', v_new->k)), '{}'::jsonb) into v_diff
  from jsonb_object_keys(v_old || v_new) k
  where (v_old->k) is distinct from (v_new->k)
    and coalesce(nullif(v_old->k, 'null'::jsonb), nullif(v_new->k, 'null'::jsonb)) is not null
    and k not in ('id', 'created_at', 'updated_at', 'updated_by', 'request_hash', 'idempotency_key', 'device_hash', 'first_seen', 'last_seen',
              'balance', 'reserved_fund', 'balance_before', 'balance_after');
  if tg_op = 'UPDATE' and v_diff = '{}'::jsonb then return null; end if;

  -- The staff Edge Function has no signed-in user but stores who acted in these columns.
  v_actor := coalesce(auth.uid(), (v_new->>'updated_by')::uuid, (v_new->>'assigned_by')::uuid);
  select full_name, role, branch_id into v_name, v_role, v_branch from public.profiles where id = v_actor;
  if tg_op = 'UPDATE' then
    v_status := coalesce(v_diff->'kyc_status'->>'to', v_diff->'account_status'->>'to', v_diff->'status'->>'to');
  end if;
  v_action := tg_argv[0] || ' ' || case
    when tg_op = 'INSERT' then 'created' when tg_op = 'DELETE' then 'removed'
    when v_status is not null then 'changed to ' || lower(v_status) else 'updated' end;
  insert into public.audit_logs(actor_id, actor_name, actor_role, action, entity, record_id, reference, branch_id, changes)
  values (v_actor, coalesce(v_name, 'System'), v_role, v_action, tg_argv[0],
    coalesce(v->>'id', v->>'user_id', v->>'group_id'),
    coalesce(v->>'tx_ref', v->>'account_number', v->>'member_number', v->>'code', v->>'full_name', v->>'name', v->>'title',
             v->>'login', v->>'device_hint', v->>'permission', v->>'role', v->>'doc_type', v->>'category', v->>'product_type'),
    coalesce((v->>'branch_id')::uuid, v_branch), v_diff);
  return null;
end; $$;

/* ---------- rules on new ledger rows ---------- */
create or replace function public.enforce_tx_rules()
returns trigger language plpgsql security definer set search_path = public as $$
declare r public.tx_rules%rowtype; s record; v_sum numeric; v_note text; v_label text;
  v_in boolean := new.tx_type = 'transfer' and new.balance_after > new.balance_before;
begin
  select deposit_approval_above, narration_customer, channels into s from public.org_settings where id;

  v_note := nullif(btrim(coalesce(new.narration, current_setting('vertex.narration', true), '')), '');
  v_label := case new.tx_type when 'share_purchase' then 'Share purchase' when 'loan_disbursement' then 'Loan disbursement'
    when 'loan_repayment' then 'Loan repayment' when 'transfer' then case when v_in then 'Transfer in' else 'Transfer out' end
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
    select coalesce(sum(amount), 0) into v_sum from public.transactions
    where account_id = new.account_id and tx_type = new.tx_type and status <> 'Rejected'
      and not (tx_type = 'transfer' and balance_after > balance_before)
      and created_at >= public.business_today()::timestamp at time zone 'Africa/Addis_Ababa';
    if v_sum + new.amount > r.daily_limit then
      raise exception 'This account can still use ETB % today (daily % limit ETB %)', greatest(r.daily_limit - v_sum, 0), new.tx_type, r.daily_limit using errcode = '22023';
    end if;
  end if;
  if new.tx_type = 'deposit' and new.status = 'Completed' and new.amount > s.deposit_approval_above then
    raise exception 'Deposits above ETB % must be authorized by a second person', s.deposit_approval_above using errcode = '42501';
  end if;
  return new;
end; $$;
drop trigger if exists trg_tx_rules on public.transactions;
create trigger trg_tx_rules before insert on public.transactions for each row execute function public.enforce_tx_rules();

-- A large deposit waits as Pending. The balance changes only when another person approves it.
create or replace function public.request_deposit(p_idempotency_key text, p_account_id uuid, p_amount numeric, p_gateway text, p_gateway_ref text default null)
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare a public.accounts%rowtype; e record; v_hash text; v_id uuid;
begin
  if coalesce(btrim(p_idempotency_key), '') = '' or p_account_id is null or p_amount is null or p_amount <= 0 then
    raise exception 'Invalid deposit' using errcode = '22023';
  end if;
  if not exists (select 1 from public.current_active_profile()) then raise exception 'Inactive or unauthorized user' using errcode = '42501'; end if;
  v_hash := encode(digest(p_account_id::text || '|deposit|' || p_amount::text || '|' || coalesce(p_gateway, '') || '|' || coalesce(p_gateway_ref, ''), 'sha256'), 'hex');
  select id, request_hash into e from public.transactions where idempotency_key = p_idempotency_key;
  if found then
    if e.request_hash <> v_hash then raise exception 'Idempotency key reused with different parameters' using errcode = '22023'; end if;
    return e.id;
  end if;
  select * into a from public.accounts where id = p_account_id;
  if not found then raise exception 'Account not found'; end if;
  if a.status not in ('Verified', 'Debit Suspension') then raise exception 'Account status (%) does not allow deposits', a.status using errcode = '42501'; end if;
  if not public.is_super_admin() and not (public.has_permission('finance.deposit')
      and a.branch_id = (select branch_id from public.current_active_profile())) then
    raise exception 'Unauthorized financial operation (finance.deposit)' using errcode = '42501';
  end if;
  insert into public.transactions(idempotency_key, request_hash, account_id, member_id, branch_id, tx_ref, tx_type, amount,
    balance_before, balance_after, payment_gateway, gateway_ref, maker_id, status)
  values (p_idempotency_key, v_hash, a.id, a.member_id, a.branch_id, 'TXN-' || upper(substr(gen_random_uuid()::text, 1, 8)), 'deposit', p_amount,
    a.balance, a.balance, p_gateway, p_gateway_ref, auth.uid(), 'Pending') returning id into v_id;
  return v_id;
end; $$;

-- One entry point for the payment screens. It only adds the description and chooses the right existing function;
-- those functions still do every permission, status and balance check.
create or replace function public.record_transaction(p_type text, p_key text, p_account_id uuid, p_amount numeric,
  p_to_account_id uuid default null, p_gateway text default null, p_gateway_ref text default null, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_above numeric;
begin
  if length(p_note) > 200 then raise exception 'The description can have up to 200 characters' using errcode = '22023'; end if;
  perform set_config('vertex.narration', coalesce(p_note, ''), true);
  if p_type = 'deposit' then
    select deposit_approval_above into v_above from public.org_settings where id;
    if p_amount > v_above then v_id := public.request_deposit(p_key, p_account_id, p_amount, p_gateway, p_gateway_ref);
    else v_id := public.post_financial_transaction(p_key, p_account_id, 'deposit', p_amount, p_gateway, p_gateway_ref); end if;
  elsif p_type = 'withdrawal' then v_id := (public.request_withdrawal(p_key, p_account_id, p_amount, p_gateway, p_gateway_ref)->>'id')::uuid;
  elsif p_type = 'transfer' then v_id := public.transfer_between_accounts(p_key, p_account_id, p_to_account_id, p_amount);
  else raise exception 'Unknown transaction type' using errcode = '22023'; end if;
  perform set_config('vertex.narration', '', true);
  return (select jsonb_build_object('id', id, 'tx_ref', tx_ref, 'status', status, 'narration', narration) from public.transactions where id = v_id);
end; $$;

/* ---------- settings ---------- */
create or replace function public.org_profile()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  return (select to_jsonb(o) - 'id' - 'device_approval' - 'updated_by' - 'updated_at' from public.org_settings o)
    || jsonb_build_object('images', coalesce((select jsonb_object_agg(kind, data) from public.org_images), '{}'::jsonb),
      'tx_rules', (select jsonb_object_agg(code, to_jsonb(t) - 'code' - 'updated_by' - 'updated_at') from public.tx_rules t));
end; $$;

create or replace function public.save_transaction_settings(p_data jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare k text; d jsonb; v_channels text[]; v_min numeric; v_max numeric; v_day numeric;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change transaction settings' using errcode = '42501'; end if;
  foreach k in array array['deposit', 'withdrawal', 'transfer'] loop
    d := p_data->'rules'->k;
    if jsonb_typeof(d) is distinct from 'object' or jsonb_typeof(d->'enabled') is distinct from 'boolean' then
      raise exception 'The % rule is missing', k using errcode = '22023';
    end if;
    v_min := nullif(d->>'min_amount', '')::numeric(14,2); v_max := nullif(d->>'max_amount', '')::numeric(14,2); v_day := nullif(d->>'daily_limit', '')::numeric(14,2);
    if least(v_min, v_max, v_day) <= 0 then raise exception 'Limits must be above 0. Leave a box empty for no limit' using errcode = '22023'; end if;
    if v_min > v_max or v_min > v_day then raise exception 'The smallest % cannot be above its other limits', k using errcode = '22023'; end if;
    update public.tx_rules set enabled = (d->>'enabled')::boolean, min_amount = v_min, max_amount = v_max, daily_limit = v_day,
      updated_by = auth.uid(), updated_at = now() where code = k;
  end loop;
  if jsonb_typeof(p_data->'channels') = 'array' then
    select array_agg(distinct c) into v_channels from jsonb_array_elements_text(p_data->'channels') c;
  end if;
  if v_channels is null then raise exception 'Choose at least one payment channel' using errcode = '22023'; end if;
  if not v_channels <@ array['Cash', 'Telebirr SuperApp', 'CBE Birr', 'AwashBirr', 'Dashen Amole', 'Chapa Gateway', 'Bank Transfer'] then
    raise exception 'Unknown payment channel' using errcode = '22023';
  end if;
  if nullif(p_data->>'deposit_approval_above', '')::numeric < 0 then raise exception 'The deposit amount cannot be below 0' using errcode = '22023'; end if;
  update public.org_settings set channels = v_channels, deposit_approval_above = nullif(p_data->>'deposit_approval_above', '')::numeric(14,2),
    narration_customer = coalesce((p_data->>'narration_customer')::boolean, false), hide_balances = coalesce((p_data->>'hide_balances')::boolean, false),
    updated_by = auth.uid(), updated_at = now() where id;
end; $$;

revoke execute on function public.write_audit_log(), public.enforce_tx_rules() from public, anon, authenticated;
revoke execute on function public.account_balances(uuid[]), public.request_deposit(text, uuid, numeric, text, text),
  public.record_transaction(text, text, uuid, numeric, uuid, text, text, text), public.org_profile(), public.save_transaction_settings(jsonb) from public, anon;
grant execute on function public.account_balances(uuid[]), public.request_deposit(text, uuid, numeric, text, text),
  public.record_transaction(text, text, uuid, numeric, uuid, text, text, text), public.org_profile(), public.save_transaction_settings(jsonb) to authenticated;
