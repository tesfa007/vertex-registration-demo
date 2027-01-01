-- The screen closes when nobody uses it. The Super Admin sets one time for all staff, and how the warning works.
do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'org_settings' and column_name = 'idle_rules') then
    alter table public.org_settings add column idle_rules jsonb not null default '{"warn": 60, "show": true, "groups": false}'::jsonb;
    -- Only once: a later "never" stays as it is.
    update public.org_settings set idle_minutes = 20 where id and idle_minutes is null;
  end if;
end $$;

-- What counts for the person who asks. Small, because every open screen asks again now and then.
create or replace function public.my_screen_time() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.org_settings%rowtype; g integer;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then raise exception 'Staff account required' using errcode = '42501'; end if;
  select * into o from public.org_settings where id;
  if coalesce((o.idle_rules->>'groups')::boolean, false) then
    select ug.idle_minutes into g from public.staff_settings s join public.user_groups ug on ug.id = s.group_id where s.user_id = auth.uid();
  end if;
  return jsonb_build_object('minutes', coalesce(g, o.idle_minutes), 'warn', coalesce((o.idle_rules->>'warn')::integer, 60), 'show', coalesce((o.idle_rules->>'show')::boolean, true));
end $$;

create or replace function public.save_idle_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare m integer;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can change when screens close' using errcode = '42501'; end if;
  if coalesce(p->>'on', '') not in ('true', 'false') or coalesce(p->>'show', '') not in ('true', 'false') or coalesce(p->>'groups', '') not in ('true', 'false') then raise exception 'Choose one of the answers' using errcode = '22023'; end if;
  if (p->>'on')::boolean then
    if coalesce(p->>'minutes', '') !~ '^[0-9]{1,3}$' or (p->>'minutes')::integer not between 1 and 480 then raise exception 'The time is 1 to 480 minutes' using errcode = '22023'; end if;
    m := (p->>'minutes')::integer;
  end if;
  if coalesce(p->>'warn', '') !~ '^[0-9]{1,3}$' or (p->>'warn')::integer not between 10 and 300 then raise exception 'The warning comes 10 to 300 seconds before' using errcode = '22023'; end if;
  if m is not null and (p->>'warn')::integer >= m * 60 then raise exception 'The warning must be shorter than the whole time' using errcode = '22023'; end if;
  update public.org_settings set idle_minutes = m, idle_rules = jsonb_build_object('warn', (p->>'warn')::integer, 'show', (p->>'show')::boolean, 'groups', (p->>'groups')::boolean),
    updated_by = auth.uid(), updated_at = now() where id;
end $$;

revoke all on function public.my_screen_time(), public.save_idle_rules(jsonb) from public, anon, authenticated;
grant execute on function public.my_screen_time(), public.save_idle_rules(jsonb) to authenticated, service_role;
notify pgrst, 'reload schema';
