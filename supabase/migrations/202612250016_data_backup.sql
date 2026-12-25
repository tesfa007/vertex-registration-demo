-- A copy of all data for a Super Admin to keep. The free plan of the database makes no backups of its own.
-- Every table is included, new ones too, except the one-time codes and the device keys.
create or replace function public.make_backup()
returns jsonb language plpgsql security definer set search_path = public set statement_timeout = '60s' as $$
declare t text; v jsonb; v_tables jsonb := '{}'; v_rows jsonb := '{}'; v_total bigint := 0; v_logins jsonb;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can download a backup' using errcode = '42501'; end if;
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r' and c.relname not in ('member_link_codes', 'member_link_attempts', 'staff_devices') order by 1 loop
    execute format('select coalesce(jsonb_agg(to_jsonb(x)), ''[]'') from public.%I x', t) into v;
    v_tables := v_tables || jsonb_build_object(t, v); v_rows := v_rows || jsonb_build_object(t, jsonb_array_length(v)); v_total := v_total + jsonb_array_length(v);
  end loop;
  -- Who signs in with which email. Passwords stay on the server.
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'email', email)), '[]') into v_logins from auth.users;
  insert into public.audit_logs(actor_id, actor_name, actor_role, action, entity, reference, branch_id, changes)
    select id, full_name, role, 'Backup downloaded', 'Backup', v_total || ' records', branch_id, '{}' from public.profiles where id = auth.uid();
  return jsonb_build_object('kind', 'vertex-backup', 'version', 1, 'made_at', now(), 'records', v_total, 'rows', v_rows, 'logins', v_logins,
    'numbers', (select jsonb_object_agg(sequencename, last_value) from pg_sequences where schemaname = 'public' and last_value is not null), 'tables', v_tables);
end; $$;

create or replace function public.backup_state()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can see the backups' using errcode = '42501'; end if;
  return jsonb_build_object('days', (select public.business_today() - (max(at) at time zone 'Africa/Addis_Ababa')::date from public.audit_logs where entity = 'Backup'),
    'files', (select count(*) from public.kyc_documents),
    'last', (select coalesce(jsonb_agg(to_jsonb(q) order by q.at desc), '[]') from (select at, actor_name as name, reference from public.audit_logs where entity = 'Backup' order by at desc limit 10) q));
end; $$;
create index if not exists idx_audit_logs_backup on public.audit_logs(at desc) where entity = 'Backup';

revoke all on function public.make_backup(), public.backup_state() from public, anon;
grant execute on function public.make_backup(), public.backup_state() to authenticated;
