-- Forgot password for staff, without email. The person asks on the sign-in page, the Super Admin is told, makes sure who is asking
-- and sets a first password as before. The page always gives the same answer, so nobody can find out here who has an account.
-- Idempotent: safe to re-run.

create table if not exists public.password_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  asked_at timestamptz not null default now(),
  -- Where the request came from. It helps the Super Admin to notice a request of a stranger.
  label text,
  country text,
  status text not null default 'Waiting' check (status in ('Waiting', 'Done', 'Refused')),
  closed_by uuid references public.profiles(id) on delete set null,
  closed_at timestamptz
);
create unique index if not exists password_requests_once on public.password_requests(user_id) where status = 'Waiting';
create index if not exists idx_password_requests_asked on public.password_requests(asked_at desc);
alter table public.password_requests enable row level security;
revoke all on public.password_requests from public, anon, authenticated;
grant all on public.password_requests to service_role;

alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check check (kind in ('waiting_tx', 'waiting_member', 'waiting_account', 'waiting_loan', 'waiting_report', 'waiting_cost', 'waiting_password', 'my_report', 'result', 'money', 'account', 'loan'));

create or replace function public.save_notification_settings(p_muted text[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'Sign in first' using errcode = '42501'; end if;
  if not coalesce(p_muted, '{}') <@ array['waiting_tx', 'waiting_member', 'waiting_account', 'waiting_loan', 'waiting_report', 'waiting_cost', 'waiting_password', 'my_report', 'result', 'money', 'account', 'loan'] then raise exception 'Unknown choice' using errcode = '22023'; end if;
  insert into public.notification_settings(user_id, muted) values (auth.uid(), coalesce(p_muted, '{}')) on conflict (user_id) do update set muted = excluded.muted, updated_at = now();
end; $$;

-- Open to everybody, so it says nothing back. One request per person waits at a time; after a refusal the next one is possible an hour later.
-- With more than 10 requests in an hour the rest still waits in the list, but the Super Admin is not told about each one.
create or replace function public.ask_staff_password(p_login text, p_label text default null) returns void language plpgsql security definer set search_path = public as $$
declare v text := lower(btrim(coalesce(p_login, ''))); p record; v_id uuid;
begin
  if v = '' or length(v) > 200 then return; end if;
  if position('@' in v) = 0 then v := v || '@staff.vertex.local'; end if;
  select x.id, x.full_name, x.branch_id into p from auth.users a join public.profiles x on x.id = a.id
  where lower(a.email) = v and x.role not in ('customer', 'super_admin') and x.account_status = 'active';
  if not found or exists (select 1 from public.password_requests r where r.user_id = p.id and (r.status = 'Waiting' or (r.status = 'Refused' and r.closed_at > now() - interval '1 hour'))) then return; end if;
  insert into public.password_requests(user_id, label, country)
  values (p.id, nullif(left(btrim(regexp_replace(coalesce(p_label, ''), '[[:cntrl:]<>]', '', 'g')), 80), ''), public.request_country())
  on conflict do nothing returning id into v_id;
  if v_id is null then return; end if;
  insert into public.audit_logs(actor_name, action, entity, record_id, reference, branch_id)
  values ('Sign-in page', 'New password asked for', 'User', p.id::text, p.full_name, p.branch_id);
  if (select count(*) from public.password_requests where asked_at > now() - interval '1 hour') <= 10 then
    perform public.notify_users(array(select id from public.profiles where role = 'super_admin'), 'waiting_password', 'Forgotten password: ' || p.full_name,
      'Somebody asked for a new password for this user on the sign-in page. Talk to the person first, then open Admin, Users.', p.id);
  end if;
end $$;

create or replace function public.staff_password_requests() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can manage staff' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('user_id', r.user_id, 'asked_at', r.asked_at, 'label', r.label, 'country', r.country) order by r.asked_at)
    from public.password_requests r join public.profiles p on p.id = r.user_id where r.status = 'Waiting' and p.account_status = 'active'), '[]');
end $$;

-- After the Super Admin set a password (p_done), or when the person did not ask for one.
create or replace function public.close_password_request(p_user uuid, p_done boolean) returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can manage staff' using errcode = '42501'; end if;
  update public.password_requests set status = case when p_done then 'Done' else 'Refused' end, closed_by = auth.uid(), closed_at = now() where user_id = p_user and status = 'Waiting';
  if not found then return false; end if;
  if not p_done then
    insert into public.audit_logs(actor_id, actor_name, actor_role, action, entity, record_id, reference, branch_id)
    select a.id, a.full_name, a.role, 'Request for a new password refused', 'User', p.id::text, p.full_name, p.branch_id from public.profiles a, public.profiles p where a.id = auth.uid() and p.id = p_user;
  end if;
  return true;
end $$;

-- Called after a staff member chose a password: the first one, or a change by themselves. An open request is not needed any more.
create or replace function public.password_changed() returns void language plpgsql security definer set search_path = public as $$
declare p public.profiles%rowtype;
begin
  select * into p from public.profiles where id = auth.uid();
  if p.id is null or p.role = 'customer' then return; end if;
  update public.staff_settings set must_change_password = false, updated_by = p.id, updated_at = now() where user_id = p.id;
  update public.password_requests set status = 'Done', closed_by = p.id, closed_at = now() where user_id = p.id and status = 'Waiting';
  insert into public.audit_logs(actor_id, actor_name, actor_role, action, entity, record_id, reference, branch_id)
  values (p.id, p.full_name, p.role, 'Own password changed', 'User', p.id::text, p.full_name, p.branch_id);
end $$;

revoke all on function public.ask_staff_password(text, text), public.staff_password_requests(), public.close_password_request(uuid, boolean), public.password_changed() from public, anon, authenticated;
grant execute on function public.ask_staff_password(text, text) to anon, authenticated;
grant execute on function public.staff_password_requests(), public.close_password_request(uuid, boolean), public.password_changed() to authenticated;
