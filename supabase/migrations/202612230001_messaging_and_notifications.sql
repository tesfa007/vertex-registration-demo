-- Customer SMS (events, templates, queue, attempts, providers), conversations and notifications for every role.
-- No SMS leaves the system until a provider is connected and switched on. Automatic messages start switched off.
-- Provider passwords are never stored here: they belong in the Edge Function secrets. Idempotent: safe to re-run.

/* ---------- permission ---------- */
insert into public.permission_catalog (permission, module, label, sort) values
  ('messages.customers', 'Messages', 'Read and answer messages from customers of the branch', 81)
on conflict (permission) do update set module = excluded.module, label = excluded.label, sort = excluded.sort;
insert into public.role_permissions (role, permission) values
  ('staff_officer', 'messages.customers'), ('customer_service_officer', 'messages.customers'), ('branch_manager', 'messages.customers')
on conflict do nothing;

/* ---------- SMS tables ---------- */
create table if not exists public.sms_events (
  event text primary key,
  category text not null, kind text not null, step text not null,
  label text not null,
  fields text[] not null,
  enabled boolean not null default false,
  sort integer not null default 0,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);
insert into public.sms_events(event, category, kind, step, label, fields, sort) values
  ('transaction.deposit.completed',    'Transaction', 'Deposit',    'Completed', 'Deposit received',      '{amount,account_number,balance,reference,date}', 1),
  ('transaction.withdrawal.completed', 'Transaction', 'Withdrawal', 'Completed', 'Withdrawal paid',       '{amount,account_number,balance,reference,date}', 2),
  ('transaction.transfer.sent',        'Transaction', 'Transfer',   'Sent',      'Transfer sent',         '{amount,account_number,balance,reference,date}', 3),
  ('transaction.transfer.received',    'Transaction', 'Transfer',   'Received',  'Transfer received',     '{amount,account_number,balance,reference,date}', 4),
  ('transaction.shares.purchased',     'Transaction', 'Shares',     'Purchased', 'Shares bought',         '{amount,account_number,balance,reference,date}', 5),
  ('loan.request.approved',            'Loan',        'Request',    'Approved',  'Loan approved',         '{amount,loan_number,date}', 6),
  ('loan.request.rejected',            'Loan',        'Request',    'Rejected',  'Loan not approved',     '{amount,loan_number,date}', 7),
  ('loan.payout.completed',            'Loan',        'Payout',     'Completed', 'Loan paid out',         '{amount,account_number,balance,reference,date}', 8),
  ('loan.repayment.completed',         'Loan',        'Repayment',  'Completed', 'Loan repayment received', '{amount,account_number,balance,reference,date}', 9),
  ('member.registration.verified',     'Member',      'Registration', 'Verified', 'Member verified',      '{date}', 10),
  ('member.account.opened',            'Member',      'Account',    'Opened',    'Account opened',        '{account_number,date}', 11)
on conflict (event) do update set category = excluded.category, kind = excluded.kind, step = excluded.step, label = excluded.label,
  fields = excluded.fields, sort = excluded.sort;

alter table public.message_templates
  add column if not exists description text,
  add column if not exists event text references public.sms_events(event) on delete restrict,
  add column if not exists status text not null default 'Active',
  add column if not exists is_default boolean not null default false,
  add column if not exists created_by uuid references public.profiles(id) on delete set null,
  add column if not exists created_at timestamptz not null default now();
alter table public.message_templates drop constraint if exists message_templates_status_check;
alter table public.message_templates add constraint message_templates_status_check check (status in ('Active', 'Inactive'));
create unique index if not exists idx_message_templates_default on public.message_templates(event) where is_default;

insert into public.message_templates(name, body, event, is_default) values
  ('Deposit received', 'Dear {name}, ETB {amount} was deposited to your account {account_number} on {date}. Ref {reference}. {organization}', 'transaction.deposit.completed', true),
  ('Withdrawal paid', 'Dear {name}, ETB {amount} was withdrawn from your account {account_number} on {date}. Ref {reference}. {organization}', 'transaction.withdrawal.completed', true),
  ('Transfer sent', 'Dear {name}, ETB {amount} was transferred from your account {account_number} on {date}. Ref {reference}. {organization}', 'transaction.transfer.sent', true),
  ('Transfer received', 'Dear {name}, ETB {amount} was transferred to your account {account_number} on {date}. Ref {reference}. {organization}', 'transaction.transfer.received', true),
  ('Shares bought', 'Dear {name}, you bought shares for ETB {amount} on {date}. Ref {reference}. {organization}', 'transaction.shares.purchased', true),
  ('Loan approved', 'Dear {name}, your loan request {loan_number} of ETB {amount} was approved. {organization}', 'loan.request.approved', true),
  ('Loan not approved', 'Dear {name}, your loan request {loan_number} was not approved. Please contact {branch}. {organization}', 'loan.request.rejected', true),
  ('Loan paid out', 'Dear {name}, your loan of ETB {amount} was paid to your account {account_number} on {date}. Ref {reference}. {organization}', 'loan.payout.completed', true),
  ('Loan repayment received', 'Dear {name}, we received your loan repayment of ETB {amount} on {date}. Ref {reference}. {organization}', 'loan.repayment.completed', true),
  ('Member verified', 'Dear {name}, your membership is verified. Your member number is {member_number}. {organization}', 'member.registration.verified', true),
  ('Account opened', 'Dear {name}, your account {account_number} is open. {organization}', 'member.account.opened', true)
on conflict do nothing;

create table if not exists public.sms_batches (
  id uuid primary key default gen_random_uuid(),
  audience text not null, target_id uuid, body text not null,
  recipients integer not null default 0,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.customer_messages
  add column if not exists event text references public.sms_events(event) on delete restrict,
  add column if not exists source_id uuid,
  add column if not exists batch_id uuid references public.sms_batches(id) on delete set null,
  add column if not exists safe_body text,
  add column if not exists priority text not null default 'Normal',
  add column if not exists attempts integer not null default 0,
  add column if not exists next_retry_at timestamptz,
  add column if not exists provider_message_id text,
  add column if not exists queued_at timestamptz not null default now(),
  add column if not exists claimed_at timestamptz;
alter table public.customer_messages drop constraint if exists customer_messages_status_check;
alter table public.customer_messages add constraint customer_messages_status_check check (status in ('Queued', 'Processing', 'Sent', 'Failed', 'Cancelled'));
alter table public.customer_messages drop constraint if exists customer_messages_priority_check;
alter table public.customer_messages add constraint customer_messages_priority_check check (priority in ('High', 'Normal', 'Low'));
create unique index if not exists idx_customer_messages_once on public.customer_messages(event, source_id) where source_id is not null;
create index if not exists idx_customer_messages_status on public.customer_messages(status, queued_at);

create table if not exists public.sms_attempts (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null references public.customer_messages(id) on delete cascade,
  branch_id uuid not null,
  provider text not null,
  accepted boolean not null,
  reason text,
  provider_message_id text,
  created_at timestamptz not null default now()
);
create index if not exists idx_sms_attempts_at on public.sms_attempts(created_at desc);
create index if not exists idx_sms_attempts_message on public.sms_attempts(message_id);

create table if not exists public.sms_providers (
  id uuid primary key default gen_random_uuid(),
  name text not null unique check (btrim(name) <> ''),
  code text not null unique check (code ~ '^[a-z0-9_-]{2,30}$'),
  sender_name text check (length(sender_name) <= 20),
  notes text,
  is_active boolean not null default false,
  updated_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists idx_sms_providers_one_active on public.sms_providers(is_active) where is_active;

alter table public.sms_events enable row level security;
alter table public.sms_batches enable row level security;
alter table public.sms_attempts enable row level security;
alter table public.sms_providers enable row level security;
revoke all on public.sms_events, public.sms_batches, public.sms_attempts, public.sms_providers from anon, authenticated;
grant select on public.sms_events, public.sms_providers to authenticated;
grant select, insert, update, delete on public.sms_events, public.sms_batches, public.sms_attempts, public.sms_providers to service_role;
drop policy if exists sms_events_select on public.sms_events;
create policy sms_events_select on public.sms_events for select to authenticated using (public.is_super_admin() or public.has_permission('messages.send'));
drop policy if exists sms_providers_select on public.sms_providers;
create policy sms_providers_select on public.sms_providers for select to authenticated using (public.is_super_admin() or public.has_permission('messages.send'));
-- A message may hold a balance, so the browser reads messages only through sms_list, which hides it when it must.
revoke select on public.customer_messages from authenticated;
-- One audit line per action instead of one per recipient, and no message with a balance in the audit log.
drop trigger if exists trg_audit on public.customer_messages;
drop trigger if exists trg_audit on public.sms_providers;
create trigger trg_audit after insert or update or delete on public.sms_providers for each row execute function public.write_audit_log('SMS provider');
drop trigger if exists trg_audit on public.sms_events;
create trigger trg_audit after update of enabled on public.sms_events for each row execute function public.write_audit_log('Automatic SMS');

/* ---------- SMS helpers (not callable from the browser) ---------- */
-- Ethiopian mobile number as +2519XXXXXXXX or +2517XXXXXXXX, or null when it cannot be one.
create or replace function public.sms_phone(p text)
returns text language sql immutable set search_path = public as $$
  select '+251' || (regexp_match(regexp_replace(coalesce(p, ''), '[\s().-]', '', 'g'), '^(?:\+?251|00251|0)?([79][0-9]{8})$'))[1];
$$;
create or replace function public.sms_render(p_body text, p_values jsonb)
returns text language plpgsql immutable set search_path = public as $$
declare v text := btrim(p_body); k text;
begin
  -- The name goes in last, so a name that looks like a field is never filled in.
  for k in select key from jsonb_object_keys(p_values) key order by key = 'name', key loop
    v := replace(v, '{' || k || '}', coalesce(p_values->>k, ''));
  end loop;
  return v;
end; $$;
create or replace function public.sms_check_fields(p_body text, p_allowed text[])
returns void language plpgsql immutable set search_path = public as $$
declare v_bad text;
begin
  if coalesce(btrim(p_body), '') = '' or length(p_body) > 480 then
    raise exception 'The message must have 1 to 480 characters' using errcode = '22023';
  end if;
  select string_agg(distinct m[1], ', ') into v_bad from regexp_matches(p_body, '(\{[^{}]*\})', 'g') m
  where m[1] <> all(select '{' || f || '}' from unnest(p_allowed) f);
  if v_bad is not null then
    raise exception 'These fields cannot be filled in: %. You can use %', v_bad, (select string_agg('{' || f || '}', ' ') from unnest(p_allowed) f) using errcode = '22023';
  end if;
  if regexp_replace(p_body, '\{[^{}]*\}', '', 'g') ~ '[{}]' then raise exception 'A { or } is missing in the message' using errcode = '22023'; end if;
end; $$;
create or replace function public.sms_member_values(p_member uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('name', m.full_name, 'member_number', coalesce(m.member_number, ''), 'branch', b.name,
    'organization', (select coalesce(nullif(short_name, ''), name) from public.org_settings where id))
  from public.members m join public.branches b on b.id = m.branch_id where m.id = p_member;
$$;
create or replace function public.log_sms(p_action text, p_reference text, p_branch uuid, p_changes jsonb default '{}'::jsonb)
returns void language sql security definer set search_path = public as $$
  insert into public.audit_logs(actor_id, actor_name, actor_role, action, entity, reference, branch_id, changes)
  select id, full_name, role, p_action, 'Customer SMS', p_reference, coalesce(p_branch, branch_id), p_changes from public.profiles where id = auth.uid();
$$;
-- null = every branch (Super Admin). Raises when the person may not use customer SMS.
create or replace function public.sms_scope()
returns uuid language plpgsql stable security definer set search_path = public as $$
declare v uuid;
begin
  if public.is_super_admin() then return null; end if;
  if not public.has_permission('messages.send') then raise exception 'You do not have permission to send messages' using errcode = '42501'; end if;
  select branch_id into v from public.current_active_profile();
  if v is null then raise exception 'You have no branch' using errcode = '42501'; end if;
  return v;
end; $$;
-- Puts one automatic message in the queue, when the event is switched on. A wrong phone number is recorded as failed.
create or replace function public.queue_event_sms(p_event text, p_member uuid, p_branch uuid, p_source uuid, p_values jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_tpl text; v_raw text; v_phone text; v jsonb; v_has boolean;
begin
  select t.body into v_tpl from public.sms_events e join public.message_templates t on t.event = e.event and t.is_default and t.status = 'Active'
  where e.event = p_event and e.enabled;
  if v_tpl is null then return; end if;
  select phone into v_raw from public.members where id = p_member;
  v_phone := public.sms_phone(v_raw); v := public.sms_member_values(p_member) || p_values;
  v_has := position('{balance}' in v_tpl) > 0;
  insert into public.customer_messages(member_id, branch_id, phone, body, safe_body, event, source_id, priority, status, error)
  values (p_member, p_branch, coalesce(v_phone, v_raw), public.sms_render(v_tpl, v),
    case when v_has then public.sms_render(v_tpl, v || '{"balance": "(hidden)"}') end, p_event, p_source, 'High',
    case when v_phone is null then 'Failed' else 'Queued' end, case when v_phone is null then 'The phone number is not a valid mobile number' end)
  on conflict do nothing;
end; $$;

/* ---------- SMS: templates, events, providers ---------- */
drop function if exists public.save_message_template(uuid, text, text);
create or replace function public.save_message_template(p_id uuid, p_data jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := p_id; v_event text := nullif(p_data->>'event', ''); v_fields text[] := '{name,member_number,branch,organization}'; v_extra text[]; o record;
  v_status text := coalesce(p_data->>'status', 'Active'); v_default boolean := coalesce((p_data->>'is_default')::boolean, false);
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can edit templates' using errcode = '42501'; end if;
  if coalesce(btrim(p_data->>'name'), '') = '' then raise exception 'The template needs a name' using errcode = '22023'; end if;
  if v_event is not null then
    select fields into v_extra from public.sms_events where event = v_event;
    if not found then raise exception 'Unknown event' using errcode = '22023'; end if;
  elsif v_default then raise exception 'Only a template for an automatic message can be the default' using errcode = '22023'; end if;
  if v_default and v_status <> 'Active' then raise exception 'The default template must be active' using errcode = '22023'; end if;
  perform public.sms_check_fields(p_data->>'body', v_fields || coalesce(v_extra, '{}'));
  if p_id is not null then
    select t.event, t.is_default, e.enabled into o from public.message_templates t left join public.sms_events e on e.event = t.event where t.id = p_id for update of t;
    if not found then raise exception 'Template not found' using errcode = '22023'; end if;
    if o.is_default and o.enabled and (not v_default or v_event is distinct from o.event) then
      raise exception 'This template is in use. Switch the automatic message off, or make another template the default first' using errcode = '22023';
    end if;
  end if;
  if exists (select 1 from public.message_templates where lower(name) = lower(btrim(p_data->>'name')) and id is distinct from p_id) then
    raise exception 'Another template already has this name' using errcode = '22023';
  end if;
  if v_default then update public.message_templates set is_default = false where event = v_event and is_default and id is distinct from p_id; end if;
  if p_id is null then
    insert into public.message_templates(name, body, created_by) values (btrim(p_data->>'name'), btrim(p_data->>'body'), auth.uid()) returning id into v_id;
  end if;
  update public.message_templates set name = btrim(p_data->>'name'), body = btrim(p_data->>'body'), description = nullif(btrim(coalesce(p_data->>'description', '')), ''),
    event = v_event, status = v_status, is_default = v_default, updated_by = auth.uid(), updated_at = now() where id = v_id;
  return v_id;
end; $$;

create or replace function public.set_sms_event(p_event text, p_enabled boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can switch automatic messages' using errcode = '42501'; end if;
  if p_enabled and not exists (select 1 from public.message_templates where event = p_event and is_default and status = 'Active') then
    raise exception 'Choose a default template for this message first' using errcode = '22023';
  end if;
  update public.sms_events set enabled = coalesce(p_enabled, false), updated_by = auth.uid(), updated_at = now() where event = p_event;
  if not found then raise exception 'Unknown event' using errcode = '22023'; end if;
end; $$;

create or replace function public.save_sms_provider(p_id uuid, p_data jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := p_id; v_active boolean := coalesce((p_data->>'is_active')::boolean, false);
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can manage SMS providers' using errcode = '42501'; end if;
  if coalesce(btrim(p_data->>'name'), '') = '' then raise exception 'The provider needs a name' using errcode = '22023'; end if;
  if coalesce(lower(btrim(p_data->>'code')), '') !~ '^[a-z0-9_-]{2,30}$' then raise exception 'The code must have 2 to 30 small letters, numbers or dashes' using errcode = '22023'; end if;
  if length(btrim(p_data->>'sender_name')) > 20 then raise exception 'The sender name can have up to 20 characters' using errcode = '22023'; end if;
  if v_active then update public.sms_providers set is_active = false, updated_by = auth.uid(), updated_at = now() where is_active and id is distinct from p_id; end if;
  if p_id is null then
    insert into public.sms_providers(name, code, updated_by) values (btrim(p_data->>'name'), lower(btrim(p_data->>'code')), auth.uid()) returning id into v_id;
  end if;
  update public.sms_providers set name = btrim(p_data->>'name'), code = lower(btrim(p_data->>'code')), sender_name = nullif(btrim(coalesce(p_data->>'sender_name', '')), ''),
    notes = nullif(btrim(coalesce(p_data->>'notes', '')), ''), is_active = v_active, updated_by = auth.uid(), updated_at = now() where id = v_id;
  if not found then raise exception 'Provider not found' using errcode = '22023'; end if;
  return v_id;
end; $$;

/* ---------- SMS: write and review ---------- */
create or replace function public.sms_audience(p_audience text, p_target uuid)
returns table (id uuid, branch_id uuid, full_name text, member_number text, phone text)
language plpgsql stable security definer set search_path = public as $$
declare v_scope uuid := public.sms_scope();
begin
  if p_audience not in ('all', 'branch', 'member') or (p_audience <> 'all' and p_target is null) then
    raise exception 'Choose who should receive the message' using errcode = '22023';
  end if;
  return query select m.id, m.branch_id, m.full_name, m.member_number, m.phone from public.members m
  where (v_scope is null or m.branch_id = v_scope) and m.kyc_status <> 'rejected'
    and (p_audience = 'all' or (p_audience = 'branch' and m.branch_id = p_target) or (p_audience = 'member' and m.id = p_target));
end; $$;

create or replace function public.preview_customer_messages(p_audience text, p_target uuid, p_body text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.sms_scope();
  perform public.sms_check_fields(p_body, '{name,member_number,branch,organization}');
  return (with a as (select x.*, public.sms_phone(x.phone) as mobile from public.sms_audience(p_audience, p_target) x),
    r as (select a.*, public.sms_render(p_body, public.sms_member_values(a.id)) as text from a where mobile is not null)
    select jsonb_build_object('count', (select count(*) from r), 'longest', (select max(length(text)) from r),
      'bad_phone', (select count(*) from a where mobile is null),
      'bad', coalesce((select jsonb_agg(jsonb_build_object('name', full_name, 'member_number', member_number, 'phone', phone)) from (select * from a where mobile is null order by full_name limit 20) q), '[]'::jsonb),
      'sample', coalesce((select jsonb_agg(jsonb_build_object('name', full_name, 'member_number', member_number, 'phone', mobile, 'text', text)) from (select * from r order by full_name limit 5) q), '[]'::jsonb),
      'rejected', (select count(*) from public.members m where m.kyc_status = 'rejected' and (public.sms_scope() is null or m.branch_id = public.sms_scope())
        and (p_audience = 'all' or (p_audience = 'branch' and m.branch_id = p_target) or (p_audience = 'member' and m.id = p_target))),
      'repeated_at', (select max(created_at) from public.sms_batches b where b.body = btrim(p_body) and b.audience = p_audience
        and b.target_id is not distinct from p_target and b.created_at > now() - interval '24 hours')));
end; $$;

drop function if exists public.queue_customer_messages(text, uuid, text);
create or replace function public.queue_customer_messages(p_audience text, p_target uuid, p_body text, p_priority text default 'Normal', p_repeat boolean default false)
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer; v_scope uuid := public.sms_scope(); v_batch uuid; v_last timestamptz; v_long integer;
begin
  perform public.sms_check_fields(p_body, '{name,member_number,branch,organization}');
  -- Two clicks at the same moment wait for each other here.
  perform pg_advisory_xact_lock(hashtextextended(p_audience || coalesce(p_target::text, '') || btrim(p_body), 0));
  select max(created_at) into v_last from public.sms_batches
  where body = btrim(p_body) and audience = p_audience and target_id is not distinct from p_target and created_at > now() - interval '24 hours';
  if v_last is not null and not coalesce(p_repeat, false) then
    raise exception 'The same message was already queued for the same customers in the last 24 hours' using errcode = '23505';
  end if;
  insert into public.sms_batches(audience, target_id, body, created_by) values (p_audience, p_target, btrim(p_body), auth.uid()) returning id into v_batch;
  insert into public.customer_messages(member_id, branch_id, phone, body, created_by, batch_id, priority)
  select a.id, a.branch_id, public.sms_phone(a.phone), public.sms_render(p_body, public.sms_member_values(a.id)), auth.uid(), v_batch, coalesce(p_priority, 'Normal')
  from public.sms_audience(p_audience, p_target) a where public.sms_phone(a.phone) is not null;
  get diagnostics v_count = row_count;
  if v_count = 0 then raise exception 'No customer can receive this message. Check the branch, the ID check and the phone number' using errcode = '22023'; end if;
  select max(length(body)) into v_long from public.customer_messages where batch_id = v_batch;
  if v_long > 480 then raise exception 'With the names filled in, the message is too long (% characters, 480 allowed)', v_long using errcode = '22023'; end if;
  update public.sms_batches set recipients = v_count where id = v_batch;
  perform public.log_sms('Customer SMS created', case p_audience when 'all' then 'All customers' when 'branch' then (select name from public.branches where id = p_target)
    else (select coalesce(member_number, full_name) from public.members where id = p_target) end, v_scope,
    jsonb_build_object('recipients', jsonb_build_object('from', null, 'to', v_count), 'message', jsonb_build_object('from', null, 'to', btrim(p_body))));
  return v_count;
end; $$;

create or replace function public.cancel_customer_message(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_scope uuid := public.sms_scope(); m record;
begin
  update public.customer_messages set status = 'Cancelled', updated_by = auth.uid(), next_retry_at = null
  where id = p_id and status = 'Queued' and (v_scope is null or branch_id = v_scope) returning phone, branch_id into m;
  if not found then raise exception 'Only a waiting message of your branch can be cancelled' using errcode = '42501'; end if;
  perform public.log_sms('Customer SMS changed to cancelled', m.phone, m.branch_id);
end; $$;
create or replace function public.cancel_waiting_messages()
returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can cancel every waiting message' using errcode = '42501'; end if;
  update public.customer_messages set status = 'Cancelled', updated_by = auth.uid(), next_retry_at = null where status = 'Queued';
  get diagnostics n = row_count;
  if n > 0 then perform public.log_sms('Customer SMS changed to cancelled', n || ' waiting messages', null); end if;
  return n;
end; $$;
create or replace function public.retry_customer_message(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_scope uuid := public.sms_scope(); m record; v_phone text;
begin
  select c.id, c.branch_id, x.phone into m from public.customer_messages c join public.members x on x.id = c.member_id
  where c.id = p_id and c.status = 'Failed' and (v_scope is null or c.branch_id = v_scope) for update of c;
  if not found then raise exception 'Only a failed message of your branch can be sent again' using errcode = '42501'; end if;
  -- The number may have been corrected since.
  v_phone := public.sms_phone(m.phone);
  if v_phone is null then raise exception 'The phone number of this customer is still not a valid mobile number (%)', m.phone using errcode = '22023'; end if;
  update public.customer_messages set status = 'Queued', phone = v_phone, attempts = 0, error = null, next_retry_at = null, queued_at = now(), updated_by = auth.uid() where id = p_id;
  perform public.log_sms('Customer SMS changed to queued', v_phone, m.branch_id);
end; $$;

/* ---------- SMS: monitoring ---------- */
create or replace function public.sms_overview(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.sms_scope(); v_a timestamptz; v_z timestamptz;
begin
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from > 366 then raise exception 'Choose a period of up to one year' using errcode = '22023'; end if;
  v_a := p_from::timestamp at time zone 'Africa/Addis_Ababa'; v_z := (p_to + 1)::timestamp at time zone 'Africa/Addis_Ababa';
  return (with t as (select a.*, (a.created_at at time zone 'Africa/Addis_Ababa')::date as day from public.sms_attempts a
      where a.created_at >= v_a and a.created_at < v_z and (b is null or a.branch_id = b))
    select jsonb_build_object('attempts', (select count(*) from t), 'accepted', (select count(*) from t where accepted), 'failed', (select count(*) from t where not accepted),
      'days', (select jsonb_agg(jsonb_build_object('day', d::date, 'accepted', coalesce(q.a, 0), 'failed', coalesce(q.f, 0)) order by d)
        from generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') d
        left join (select day, count(*) filter (where accepted) a, count(*) filter (where not accepted) f from t group by day) q on q.day = d::date),
      'providers', coalesce((select jsonb_agg(q order by q.provider) from (select provider, count(*) filter (where accepted) accepted, count(*) filter (where not accepted) failed from t group by provider) q), '[]'::jsonb),
      'recent', coalesce((select jsonb_agg(q order by q.at desc) from (select t.created_at at, m.event, m.phone, t.accepted, t.reason, t.provider, t.provider_message_id
        from t join public.customer_messages m on m.id = t.message_id order by t.created_at desc limit 20) q), '[]'::jsonb),
      'queue', (select jsonb_build_object('waiting', count(*) filter (where status = 'Queued'), 'processing', count(*) filter (where status = 'Processing'), 'failed', count(*) filter (where status = 'Failed'),
        'oldest', min(queued_at) filter (where status = 'Queued')) from public.customer_messages where b is null or branch_id = b),
      'provider', (select name from public.sms_providers where is_active),
      'last_accepted', (select max(created_at) from public.sms_attempts where accepted),
      'events_on', (select count(*) from public.sms_events where enabled)));
end; $$;

-- p_filter: phone, event ('custom' = written by staff), status, priority, from, to, limit, offset
create or replace function public.sms_list(p_kind text, p_filter jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.sms_scope(); v_bal boolean := public.balances_visible(); f jsonb := coalesce(p_filter, '{}'::jsonb); v_phone text := nullif(btrim(f->>'phone'), '');
  v_a timestamptz := (nullif(f->>'from', '')::date)::timestamp at time zone 'Africa/Addis_Ababa'; v_z timestamptz := (nullif(f->>'to', '')::date + 1)::timestamp at time zone 'Africa/Addis_Ababa';
begin
  if p_kind not in ('sent', 'failed', 'queue') then raise exception 'Unknown list' using errcode = '22023'; end if;
  return (with q as (select m.*, case p_kind when 'sent' then m.sent_at when 'queue' then m.queued_at else coalesce((select max(created_at) from public.sms_attempts s where s.message_id = m.id), m.queued_at) end as at
      from public.customer_messages m
      where (b is null or m.branch_id = b)
        and (case p_kind when 'sent' then m.status = 'Sent' when 'failed' then m.status = 'Failed' else m.status in ('Queued', 'Processing', 'Cancelled') end)
        and (v_phone is null or m.phone = coalesce(public.sms_phone(v_phone), v_phone))
        and (nullif(f->>'event', '') is null or coalesce(m.event, 'custom') = f->>'event')
        and (nullif(f->>'status', '') is null or m.status = f->>'status')
        and (nullif(f->>'priority', '') is null or m.priority = f->>'priority')),
    r as (select * from q where (v_a is null or at >= v_a) and (v_z is null or at < v_z))
    select jsonb_build_object('total', (select count(*) from r), 'rows', coalesce((select jsonb_agg(to_jsonb(p) order by p.at desc, p.id) from (
      select r.id, r.at, r.phone, case when v_bal then r.body else coalesce(r.safe_body, r.body) end as body, coalesce(r.event, 'custom') as event, r.status, r.priority, r.attempts,
        r.next_retry_at, r.error, r.provider, r.provider_message_id, r.created_at, c.full_name as member, c.member_number, coalesce(u.full_name, 'System') as created_by,
        coalesce((select jsonb_agg(jsonb_build_object('at', s.created_at, 'accepted', s.accepted, 'reason', s.reason, 'provider', s.provider) order by s.created_at) from public.sms_attempts s where s.message_id = r.id), '[]'::jsonb) as tries
      from r join public.members c on c.id = r.member_id left join public.profiles u on u.id = r.created_by
      order by r.at desc, r.id limit least(coalesce((f->>'limit')::int, 25), 1000) offset coalesce((f->>'offset')::int, 0)) p), '[]'::jsonb)));
end; $$;

/* ---------- SMS: the only two functions a provider connection needs (server key only) ---------- */
-- Hands out waiting messages. Two workers never get the same message. Returns nothing while no provider is switched on.
create or replace function public.sms_claim(p_limit integer default 50)
returns jsonb language plpgsql security definer set search_path = public as $$
declare p public.sms_providers%rowtype; v jsonb;
begin
  -- A worker that stopped half-way may have sent the message, so a person decides if it goes again.
  update public.customer_messages set status = 'Failed', error = 'Sending was interrupted. The customer may already have received it' where status = 'Processing' and claimed_at < now() - interval '10 minutes';
  update public.customer_messages set status = 'Failed', error = 'Too old to send: waited more than 24 hours', next_retry_at = null
  where status = 'Queued' and event is not null and queued_at < now() - interval '24 hours';
  update public.customer_messages set status = 'Failed', error = 'The phone number is not a valid mobile number', next_retry_at = null where status = 'Queued' and public.sms_phone(phone) is null;
  select * into p from public.sms_providers where is_active;
  if not found then return '[]'::jsonb; end if;
  with c as (select id from public.customer_messages where status = 'Queued' and (next_retry_at is null or next_retry_at <= now())
      order by case priority when 'High' then 0 when 'Normal' then 1 else 2 end, queued_at limit least(greatest(coalesce(p_limit, 50), 1), 200) for update skip locked),
    u as (update public.customer_messages m set status = 'Processing', claimed_at = now(), provider = p.name from c where m.id = c.id returning m.id, public.sms_phone(m.phone) as phone, m.body)
  select jsonb_agg(jsonb_build_object('id', id, 'phone', phone, 'body', body, 'provider', p.code, 'sender', p.sender_name)) into v from u;
  return coalesce(v, '[]'::jsonb);
end; $$;
-- Records what the provider answered. A failure is tried three times in all, with longer waits.
create or replace function public.sms_result(p_id uuid, p_accepted boolean, p_provider_message_id text default null, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare m public.customer_messages%rowtype;
begin
  select * into m from public.customer_messages where id = p_id and status = 'Processing' for update;
  if not found then raise exception 'This message is not being sent' using errcode = '22023'; end if;
  insert into public.sms_attempts(message_id, branch_id, provider, accepted, reason, provider_message_id)
  values (m.id, m.branch_id, coalesce(m.provider, 'Unknown'), p_accepted, case when not p_accepted then left(coalesce(p_reason, 'No reason given'), 300) end, p_provider_message_id);
  update public.customer_messages set attempts = m.attempts + 1, claimed_at = null, provider_message_id = p_provider_message_id,
    status = case when p_accepted then 'Sent' when m.attempts + 1 >= 3 then 'Failed' else 'Queued' end,
    sent_at = case when p_accepted then now() end, error = case when not p_accepted then left(coalesce(p_reason, 'No reason given'), 300) end,
    next_retry_at = case when not p_accepted and m.attempts + 1 < 3 then now() + (m.attempts + 1) * interval '5 minutes' end
  where id = p_id;
end; $$;

/* ---------- notifications ---------- */
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('waiting_tx', 'waiting_member', 'waiting_account', 'waiting_loan', 'result', 'money', 'account', 'loan')),
  title text not null, body text not null,
  ref_id uuid,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists idx_notifications_user on public.notifications(user_id, created_at desc);
create table if not exists public.notification_settings (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  muted text[] not null default '{}',
  updated_at timestamptz not null default now()
);
alter table public.loans add column if not exists requested_by uuid references public.profiles(id) on delete set null;
alter table public.loans alter column requested_by set default auth.uid();

create or replace function public.notify_users(p_users uuid[], p_kind text, p_title text, p_body text, p_ref uuid)
returns void language sql security definer set search_path = public as $$
  insert into public.notifications(user_id, kind, title, body, ref_id)
  select p.id, p_kind, p_title, p_body, p_ref from public.profiles p left join public.notification_settings s on s.user_id = p.id
  where p.id = any(p_users) and p.id is distinct from auth.uid() and p.account_status = 'active' and not (p_kind = any(coalesce(s.muted, '{}')));
$$;
-- People of the branch who can do the work, and every Super Admin.
create or replace function public.staff_who_can(p_perm text, p_branch uuid)
returns uuid[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(id), '{}') from public.profiles where account_status = 'active' and role <> 'customer'
    and (role = 'super_admin' or (branch_id = p_branch and public.staff_base_permission(id, p_perm)));
$$;

-- Runs after the money or the record is already saved. A fault here is only logged, it never stops the work itself.
create or replace function public.tell_people()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_name text; v_login uuid; v_event text; v_title text; v_text text; v_acc text; v_day text := to_char(now() at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI'); v_amt text; v_old text; v_no text;
begin
  if tg_op = 'UPDATE' then v_old := case when tg_table_name = 'members' then to_jsonb(old)->>'kyc_status' else to_jsonb(old)->>'status' end; end if;
  if tg_table_name = 'members' then
    if tg_op = 'INSERT' and new.kyc_status in ('pending', 'kyc_waiting') then
      perform public.notify_users(public.staff_who_can('kyc.verify_branch', new.branch_id), 'waiting_member', 'New member to verify', new.full_name || ' waits for the ID check.', new.id);
    elsif tg_op = 'UPDATE' and new.kyc_status is distinct from v_old and new.kyc_status in ('verified', 'rejected') then
      perform public.notify_users(array[new.registered_by], 'result', case new.kyc_status when 'verified' then 'Member verified' else 'Member rejected' end, new.full_name || case new.kyc_status when 'verified' then ' passed the ID check.' else ' did not pass the ID check.' end, new.id);
      perform public.notify_users(array[new.user_id], 'account', case new.kyc_status when 'verified' then 'You are verified' else 'Your ID check was not accepted' end, case new.kyc_status when 'verified' then 'Your membership is active. Member number ' || coalesce(new.member_number, '') || '.' else 'Please contact your branch.' end, new.id);
      if new.kyc_status = 'verified' then perform public.queue_event_sms('member.registration.verified', new.id, new.branch_id, new.id, jsonb_build_object('date', v_day)); end if;
    end if;
    return null;
  end if;

  select full_name, user_id into v_name, v_login from public.members where id = new.member_id;
  if tg_table_name = 'accounts' then
    v_acc := '****' || right(new.account_number, 4);
    if tg_op = 'INSERT' and new.status in ('New', 'Pending') then
      perform public.notify_users(public.staff_who_can('branch.approve', new.branch_id), 'waiting_account', 'New account to approve', v_name || ', ' || new.category || '.', new.id);
    elsif new.status = 'Verified' and v_old in ('New', 'Pending') then
      perform public.notify_users(array[v_login], 'account', 'Your account is open', new.category || ' account ' || v_acc || ' is ready to use.', new.id);
      perform public.queue_event_sms('member.account.opened', new.member_id, new.branch_id, new.id, jsonb_build_object('account_number', v_acc, 'date', v_day));
    end if;
  elsif tg_table_name = 'shares' then
    v_amt := to_char(new.total_amount, 'FM999,999,999,990.00');
    if tg_op = 'INSERT' and new.status = 'Pending' then
      perform public.notify_users(public.staff_who_can('branch.approve', new.branch_id), 'waiting_account', 'Share request to approve', v_name || ', ETB ' || v_amt || '.', new.id);
    elsif tg_op = 'UPDATE' and v_old = 'Pending' and new.status in ('Verified', 'Rejected') then
      perform public.notify_users(array[new.registered_by], 'result', case new.status when 'Verified' then 'Share request approved' else 'Share request rejected' end, v_name || ', ETB ' || v_amt || '.', new.id);
    end if;
  elsif tg_table_name = 'loans' then
    v_amt := to_char(new.principal, 'FM999,999,999,990.00'); v_no := coalesce(new.loan_number, 'LN-' || upper(left(new.id::text, 8)));
    if tg_op = 'INSERT' and new.status = 'Pending' then
      perform public.notify_users((select coalesce(array_agg(user_id), '{}') from public.committee_members where is_active and branch_id = new.branch_id) || public.staff_who_can('-', new.branch_id),
        'waiting_loan', 'Loan request for the committee', v_name || ', ETB ' || v_amt || ' (' || v_no || ').', new.id);
    elsif tg_op = 'UPDATE' and v_old = 'Pending' and new.status in ('Approved', 'Rejected') then
      if new.status = 'Approved' then
        perform public.notify_users(public.staff_who_can('finance.disburse_loan', new.branch_id), 'waiting_loan', 'Loan ready to pay out', v_name || ', ETB ' || v_amt || ' (' || v_no || ').', new.id);
      end if;
      perform public.notify_users(array[new.requested_by], 'result', case new.status when 'Approved' then 'Loan approved' else 'Loan rejected' end, v_name || ', ETB ' || v_amt || ' (' || v_no || ').', new.id);
      perform public.notify_users(array[v_login], 'loan', case new.status when 'Approved' then 'Your loan was approved' else 'Your loan was not approved' end, 'Request ' || v_no || ' of ETB ' || v_amt || '.', new.id);
      perform public.queue_event_sms('loan.request.' || lower(new.status), new.member_id, new.branch_id, new.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', v_day));
    end if;
  else -- transactions
    v_amt := to_char(new.amount, 'FM999,999,999,990.00');
    if new.status = 'Pending' and tg_op = 'INSERT' then
      perform public.notify_users(public.staff_who_can('branch.approve', new.branch_id), 'waiting_tx', initcap(replace(new.tx_type, '_', ' ')) || ' to authorize', v_name || ', ETB ' || v_amt || ' (' || new.tx_ref || ').', new.id);
    elsif tg_op = 'UPDATE' and v_old = 'Pending' and new.status in ('Completed', 'Rejected') then
      perform public.notify_users(array[new.maker_id], 'result', initcap(replace(new.tx_type, '_', ' ')) || case new.status when 'Completed' then ' approved' else ' rejected' end, v_name || ', ETB ' || v_amt || ' (' || new.tx_ref || ').', new.id);
    end if;
    if new.status = 'Completed' and (tg_op = 'INSERT' or v_old = 'Pending') then
      select '****' || right(account_number, 4) into v_acc from public.accounts where id = new.account_id;
      select e, t into v_event, v_title from (values ('deposit', 'transaction.deposit.completed', 'Deposit received'), ('withdrawal', 'transaction.withdrawal.completed', 'Withdrawal paid'),
        ('share_purchase', 'transaction.shares.purchased', 'Shares bought'), ('loan_disbursement', 'loan.payout.completed', 'Loan paid to your account'), ('loan_repayment', 'loan.repayment.completed', 'Loan repayment received'),
        ('fee', null, 'Fee charged')) x(k, e, t) where k = new.tx_type;
      if new.tx_type = 'transfer' then
        v_event := case when new.balance_after > new.balance_before then 'transaction.transfer.received' else 'transaction.transfer.sent' end;
        v_title := case when new.balance_after > new.balance_before then 'Transfer received' else 'Transfer sent' end;
      end if;
      perform public.notify_users(array[v_login], case when new.tx_type like 'loan%' then 'loan' else 'money' end, v_title, 'ETB ' || v_amt || ', account ' || v_acc || '. Ref ' || new.tx_ref || '.', new.id);
      if v_event is not null then
        perform public.queue_event_sms(v_event, new.member_id, new.branch_id, new.id, jsonb_build_object('amount', v_amt, 'account_number', v_acc,
          'balance', to_char(new.balance_after, 'FM999,999,999,990.00'), 'reference', new.tx_ref, 'date', v_day));
      end if;
    end if;
  end if;
  return null;
exception when others then
  raise warning 'Notification not created for % %: %', tg_table_name, new.id, sqlerrm;
  return null;
end; $$;
do $$
declare t text[];
begin
  foreach t slice 1 in array array[['members', 'kyc_status'], ['accounts', 'status'], ['shares', 'status'], ['loans', 'status'], ['transactions', 'status']] loop
    execute format('drop trigger if exists trg_tell_people on public.%I', t[1]);
    execute format('create trigger trg_tell_people after insert or update of %I on public.%I for each row execute function public.tell_people()', t[2], t[1]);
  end loop;
end $$;

create or replace function public.my_notifications(p_limit integer default 50)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'Sign in first' using errcode = '42501'; end if;
  return jsonb_build_object('muted', coalesce((select muted from public.notification_settings where user_id = auth.uid()), '{}'),
    'list', coalesce((select jsonb_agg(to_jsonb(n) - 'user_id' order by n.created_at desc) from (select * from public.notifications where user_id = auth.uid() order by created_at desc limit least(p_limit, 200)) n), '[]'::jsonb));
end; $$;
create or replace function public.mark_notifications_read(p_ids uuid[] default null)
returns void language sql security definer set search_path = public as $$
  update public.notifications set read_at = now() where user_id = auth.uid() and read_at is null and (p_ids is null or id = any(p_ids));
$$;
create or replace function public.save_notification_settings(p_muted text[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'Sign in first' using errcode = '42501'; end if;
  if not coalesce(p_muted, '{}') <@ array['waiting_tx', 'waiting_member', 'waiting_account', 'waiting_loan', 'result', 'money', 'account', 'loan'] then raise exception 'Unknown choice' using errcode = '22023'; end if;
  insert into public.notification_settings(user_id, muted) values (auth.uid(), coalesce(p_muted, '{}')) on conflict (user_id) do update set muted = excluded.muted, updated_at = now();
end; $$;

/* ---------- conversations ---------- */
create table if not exists public.chat_threads (
  id uuid primary key default gen_random_uuid(),
  subject text,
  direct_key text unique,
  member_id uuid unique references public.members(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete cascade,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  last_at timestamptz not null default now(),
  needs_reply boolean not null default false,
  check ((member_id is null) = (branch_id is null))
);
create table if not exists public.chat_participants (
  thread_id uuid not null references public.chat_threads(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  last_read_at timestamptz not null default '-infinity',
  primary key (thread_id, user_id)
);
create index if not exists idx_chat_participants_user on public.chat_participants(user_id);
create table if not exists public.chat_messages (
  id uuid primary key default gen_random_uuid(),
  thread_id uuid not null references public.chat_threads(id) on delete cascade,
  sender_id uuid references public.profiles(id) on delete set null,
  sender_name text not null,
  body text not null check (btrim(body) <> '' and length(body) <= 2000),
  created_at timestamptz not null default clock_timestamp()
);
create index if not exists idx_chat_messages_thread on public.chat_messages(thread_id, created_at);
-- The browser never reads these tables: only the functions below, which check who is asking.
do $$ declare t text; begin
  foreach t in array array['notifications', 'notification_settings', 'chat_threads', 'chat_participants', 'chat_messages'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
  end loop;
end $$;

-- 'staff' = in the conversation, 'desk' = may answer this customer, 'customer' = the customer's own. Null = no access.
create or replace function public.chat_access(p_thread uuid)
returns text language plpgsql stable security definer set search_path = public as $$
declare me record; t public.chat_threads%rowtype;
begin
  select * into me from public.current_active_profile();
  if not found then return null; end if;
  select * into t from public.chat_threads where id = p_thread;
  if not found then return null; end if;
  if t.member_id is null then
    return case when me.role <> 'customer' and exists (select 1 from public.chat_participants where thread_id = p_thread and user_id = auth.uid()) then 'staff' end;
  end if;
  if exists (select 1 from public.members where id = t.member_id and user_id = auth.uid()) then return 'customer'; end if;
  if public.is_super_admin() or (public.has_permission('messages.customers') and t.branch_id = me.branch_id) then return 'desk'; end if;
  return null;
end; $$;
create or replace function public.require_staff()
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
end; $$;
create or replace function public.message_directory()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_staff();
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'role', p.role, 'branch_id', p.branch_id, 'branch', coalesce(b.name, 'Head office')) order by p.full_name)
    from public.profiles p left join public.branches b on b.id = p.branch_id where p.role <> 'customer' and p.account_status = 'active' and p.id <> auth.uid()), '[]'::jsonb);
end; $$;

create or replace function public.chat_add(p_thread uuid, p_body text)
returns void language plpgsql security definer set search_path = public as $$
declare v_name text; v_customer boolean;
begin
  if coalesce(btrim(p_body), '') = '' or length(p_body) > 2000 then raise exception 'Write a message of 1 to 2,000 characters' using errcode = '22023'; end if;
  select full_name into v_name from public.profiles where id = auth.uid();
  select exists (select 1 from public.chat_threads t join public.members m on m.id = t.member_id where t.id = p_thread and m.user_id = auth.uid()) into v_customer;
  if (select count(*) from public.chat_messages where sender_id = auth.uid() and created_at > now() - interval '1 hour') >= (case when v_customer then 30 else 300 end) then
    raise exception 'You sent many messages in the last hour. Please wait a little' using errcode = '22023';
  end if;
  insert into public.chat_messages(thread_id, sender_id, sender_name, body) values (p_thread, auth.uid(), v_name, btrim(p_body));
  update public.chat_threads set last_at = clock_timestamp(), needs_reply = v_customer where id = p_thread;
  update public.chat_participants set last_read_at = clock_timestamp() where thread_id = p_thread and user_id = auth.uid();
end; $$;
create or replace function public.start_chat(p_users uuid[], p_subject text, p_body text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_ids uuid[]; v_id uuid; v_key text; v_subject text := nullif(btrim(coalesce(p_subject, '')), '');
begin
  perform public.require_staff();
  select array_agg(id) into v_ids from public.profiles where id = any(p_users) and id <> auth.uid() and role <> 'customer' and account_status = 'active';
  if v_ids is null then raise exception 'Choose at least one colleague' using errcode = '22023'; end if;
  if cardinality(v_ids) > 50 then raise exception 'A conversation can have up to 50 people. Use a staff notice for more' using errcode = '22023'; end if;
  if length(v_subject) > 120 then raise exception 'The subject can have up to 120 characters' using errcode = '22023'; end if;
  if cardinality(v_ids) = 1 and v_subject is null then
    v_key := least(v_ids[1], auth.uid())::text || ':' || greatest(v_ids[1], auth.uid())::text;
  end if;
  insert into public.chat_threads(subject, direct_key, created_by) values (v_subject, v_key, auth.uid())
  on conflict (direct_key) do update set last_at = clock_timestamp() returning id into v_id;
  insert into public.chat_participants(thread_id, user_id) select v_id, x from unnest(v_ids || auth.uid()) x on conflict do nothing;
  perform public.chat_add(v_id, p_body);
  return v_id;
end; $$;
create or replace function public.message_customer(p_member uuid, p_body text)
returns uuid language plpgsql security definer set search_path = public as $$
declare m record; v_id uuid;
begin
  perform public.require_staff();
  select id, branch_id, user_id into m from public.members where id = p_member;
  if not found or not (public.is_super_admin() or (public.has_permission('messages.customers') and m.branch_id = (select branch_id from public.current_active_profile()))) then
    raise exception 'You can only write to customers of your own branch' using errcode = '42501';
  end if;
  if m.user_id is null then raise exception 'This customer has no sign-in for the mobile app, so they cannot read it. Send an SMS instead' using errcode = '22023'; end if;
  insert into public.chat_threads(member_id, branch_id, created_by) values (m.id, m.branch_id, auth.uid())
  on conflict (member_id) do update set branch_id = excluded.branch_id returning id into v_id;
  insert into public.chat_participants(thread_id, user_id) values (v_id, m.user_id) on conflict do nothing;
  perform public.chat_add(v_id, p_body);
  return v_id;
end; $$;
create or replace function public.write_to_branch(p_body text)
returns uuid language plpgsql security definer set search_path = public as $$
declare m record; v_id uuid;
begin
  select x.id, x.branch_id into m from public.members x where x.user_id = auth.uid() and exists (select 1 from public.current_active_profile());
  if not found then raise exception 'Your sign-in is not linked to a member record yet. Please contact your branch' using errcode = '42501'; end if;
  insert into public.chat_threads(member_id, branch_id, created_by) values (m.id, m.branch_id, auth.uid())
  on conflict (member_id) do update set branch_id = excluded.branch_id returning id into v_id;
  insert into public.chat_participants(thread_id, user_id) values (v_id, auth.uid()) on conflict do nothing;
  perform public.chat_add(v_id, p_body);
  return v_id;
end; $$;
create or replace function public.chat_send(p_thread uuid, p_body text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.chat_access(p_thread) is null then raise exception 'This conversation is not open to you' using errcode = '42501'; end if;
  perform public.chat_add(p_thread, p_body);
end; $$;
create or replace function public.chat_open(p_thread uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a text := public.chat_access(p_thread);
begin
  if a is null then raise exception 'This conversation is not open to you' using errcode = '42501'; end if;
  update public.chat_participants set last_read_at = clock_timestamp() where thread_id = p_thread and user_id = auth.uid();
  -- A customer sees "Your branch", not the name of the officer.
  return jsonb_build_object('people', case when a = 'staff' then (select jsonb_agg(p.full_name order by p.full_name) from public.chat_participants c join public.profiles p on p.id = c.user_id where c.thread_id = p_thread) end,
    'messages', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'mine', x.sender_id is not distinct from auth.uid(), 'from', case when a = 'customer' and x.sender_id is distinct from auth.uid() then 'Your branch' else x.sender_name end, 'body', x.body, 'at', x.created_at) order by x.created_at)
      from (select * from public.chat_messages where thread_id = p_thread order by created_at desc limit 300) x), '[]'::jsonb));
end; $$;
create or replace function public.chat_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; v_super boolean := public.is_super_admin(); v_desk boolean;
begin
  perform public.require_staff();
  select * into me from public.current_active_profile();
  v_desk := v_super or public.has_permission('messages.customers');
  return coalesce((select jsonb_agg(q order by q.last_at desc) from (
    select t.id, t.last_at, t.member_id is not null as customer, l.body as last, l.sender_name as last_from,
      case when t.member_id is not null then m.full_name || coalesce(' (' || m.member_number || ')', '') else coalesce(t.subject, (select string_agg(p.full_name, ', ' order by p.full_name)
        from public.chat_participants c join public.profiles p on p.id = c.user_id where c.thread_id = t.id and c.user_id <> auth.uid()), 'Conversation') end as title,
      case when t.member_id is not null then t.needs_reply else l.created_at > cp.last_read_at and l.sender_id is distinct from auth.uid() end as unread
    from public.chat_threads t left join public.chat_participants cp on cp.thread_id = t.id and cp.user_id = auth.uid() left join public.members m on m.id = t.member_id
      cross join lateral (select body, sender_name, sender_id, created_at from public.chat_messages where thread_id = t.id order by created_at desc limit 1) l
    where (t.member_id is null and cp.user_id is not null) or (t.member_id is not null and v_desk and (v_super or t.branch_id = me.branch_id))
    order by t.last_at desc limit 200) q), '[]'::jsonb);
end; $$;
create or replace function public.my_branch_chat()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid; m record;
begin
  select x.id, b.name into m from public.members x join public.branches b on b.id = x.branch_id where x.user_id = auth.uid() and exists (select 1 from public.current_active_profile());
  if not found then return jsonb_build_object('linked', false, 'messages', '[]'::jsonb); end if;
  select id into v_id from public.chat_threads where member_id = m.id;
  return jsonb_build_object('linked', true, 'branch', m.name) || case when v_id is null then '{"messages": []}'::jsonb else public.chat_open(v_id) end;
end; $$;
-- One small question the screens can ask often.
create or replace function public.inbox_counts()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; v_super boolean := public.is_super_admin(); v_desk boolean; v_n integer;
begin
  select * into me from public.current_active_profile();
  if not found then return '{}'::jsonb; end if;
  select count(*) into v_n from public.notifications where user_id = auth.uid() and read_at is null;
  if me.role = 'customer' then
    return jsonb_build_object('notifications', v_n, 'chats', (select count(*) from public.chat_participants c join public.members m on m.user_id = c.user_id join public.chat_threads t on t.member_id = m.id and t.id = c.thread_id
      where c.user_id = auth.uid() and exists (select 1 from public.chat_messages x where x.thread_id = t.id and x.created_at > c.last_read_at and x.sender_id is distinct from auth.uid())));
  end if;
  v_desk := v_super or public.has_permission('messages.customers');
  return jsonb_build_object('notifications', v_n,
    'chats', (select count(*) from public.chat_participants c join public.chat_threads t on t.id = c.thread_id and t.member_id is null where c.user_id = auth.uid()
      and exists (select 1 from public.chat_messages x where x.thread_id = c.thread_id and x.created_at > c.last_read_at and x.sender_id is distinct from auth.uid())),
    'customers', case when v_desk then (select count(*) from public.chat_threads where member_id is not null and needs_reply and (v_super or branch_id = me.branch_id)) else 0 end,
    'latest', (select jsonb_build_object('id', id, 'title', title, 'body', body) from public.notifications where user_id = auth.uid() and read_at is null order by created_at desc limit 1));
end; $$;

/* ---------- who may call what ---------- */
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in
    ('sms_phone', 'sms_render', 'sms_check_fields', 'sms_member_values', 'log_sms', 'sms_scope', 'queue_event_sms', 'sms_audience', 'sms_claim', 'sms_result', 'notify_users', 'staff_who_can', 'tell_people', 'chat_access', 'chat_add', 'require_staff',
     'save_message_template', 'set_sms_event', 'save_sms_provider', 'preview_customer_messages', 'queue_customer_messages', 'cancel_customer_message', 'cancel_waiting_messages', 'retry_customer_message', 'sms_overview', 'sms_list',
     'my_notifications', 'mark_notifications_read', 'save_notification_settings', 'message_directory', 'start_chat', 'message_customer', 'write_to_branch', 'chat_send', 'chat_open', 'chat_list', 'my_branch_chat', 'inbox_counts') loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    if f.proname in ('sms_claim', 'sms_result') then execute format('grant execute on function %s to service_role', f.sig);
    elsif f.proname not in ('sms_phone', 'sms_render', 'sms_check_fields', 'sms_member_values', 'log_sms', 'sms_scope', 'queue_event_sms', 'sms_audience', 'notify_users', 'staff_who_can', 'tell_people', 'chat_access', 'chat_add', 'require_staff') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
  end loop;
end $$;
