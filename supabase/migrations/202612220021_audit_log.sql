-- Audit log, written by the database itself so no screen can skip it. Rows cannot be changed or deleted.
-- Idempotent: safe to re-run.
create table if not exists public.audit_logs (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  actor_id uuid,
  actor_name text not null,
  actor_role text,
  action text not null,
  entity text not null,
  record_id text,
  reference text,
  branch_id uuid,
  changes jsonb not null default '{}'::jsonb,
  search text generated always as (lower(actor_name || ' ' || action || ' ' || coalesce(reference, ''))) stored
);
create index if not exists idx_audit_logs_at on public.audit_logs(at desc);
create index if not exists idx_audit_logs_actor on public.audit_logs(actor_id, at desc);
create index if not exists idx_audit_logs_branch on public.audit_logs(branch_id, at desc);
alter table public.audit_logs enable row level security;
revoke all on public.audit_logs from anon, authenticated, service_role;
grant select on public.audit_logs to authenticated, service_role;
grant insert on public.audit_logs to service_role;
drop policy if exists audit_logs_select on public.audit_logs;
create policy audit_logs_select on public.audit_logs for select to authenticated
  using (actor_id = auth.uid() or public.is_super_admin()
         or (public.has_permission('audit.read_only') and branch_id = (select branch_id from public.current_active_profile())));

create or replace function public.block_log_changes()
returns trigger language plpgsql set search_path = public as $$
begin
  raise exception 'Log records cannot be changed or deleted' using errcode = '42501';
end; $$;
drop trigger if exists trg_audit_logs_locked on public.audit_logs;
create trigger trg_audit_logs_locked before update or delete or truncate on public.audit_logs
  for each statement execute function public.block_log_changes();
drop trigger if exists trg_login_events_locked on public.login_events;
create trigger trg_login_events_locked before update or delete or truncate on public.login_events
  for each statement execute function public.block_log_changes();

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
    and k not in ('id', 'created_at', 'updated_at', 'updated_by', 'request_hash', 'idempotency_key', 'device_hash', 'first_seen', 'last_seen');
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
revoke execute on function public.write_audit_log(), public.block_log_changes() from public, anon, authenticated;

do $$
declare t text[];
begin
  foreach t slice 1 in array array[
    ['members', 'Member', 'insert or update or delete'],
    ['kyc_documents', 'KYC document', 'insert or update or delete'],
    ['accounts', 'Account', 'insert or update of status or delete'],
    ['shares', 'Share request', 'insert or update or delete'],
    ['transactions', 'Transaction', 'insert or update'],
    ['loans', 'Loan', 'insert or update or delete'],
    ['loan_committee_votes', 'Loan vote', 'insert or update or delete'],
    ['branches', 'Branch', 'insert or update or delete'],
    ['profiles', 'User', 'insert or update or delete'],
    ['employee_roles', 'User role', 'insert or delete'],
    ['employee_limits', 'User limits', 'insert or update'],
    ['committee_members', 'Committee membership', 'insert or update or delete'],
    ['staff_settings', 'User settings', 'insert or update or delete'],
    ['user_groups', 'User group', 'insert or update or delete'],
    ['user_group_permissions', 'Group permission', 'insert or delete'],
    ['calendar_rules', 'Calendar rule', 'insert or update or delete'],
    ['calendar_decisions', 'Branch opening decision', 'insert or update'],
    ['staff_devices', 'Device', 'insert or update of status or delete'],
    ['org_settings', 'Security setting', 'update']
  ] loop
    execute format('drop trigger if exists trg_audit on public.%I', t[1]);
    execute format('create trigger trg_audit after %s on public.%I for each row execute function public.write_audit_log(%L)', t[3], t[1], t[2]);
  end loop;
end $$;
