-- Messages: notices to staff (delivered inside the portal) and a queue of customer SMS.
-- Nothing sends the SMS yet: rows wait as Queued until an SMS provider is connected.
-- Idempotent: safe to re-run.
create table if not exists public.staff_notices (
  id uuid primary key default gen_random_uuid(),
  title text not null check (btrim(title) <> ''),
  body text not null check (btrim(body) <> ''),
  audience text not null check (audience in ('all', 'branch', 'group', 'user')),
  target_id uuid,
  urgent boolean not null default false,
  sender_id uuid references public.profiles(id) on delete set null,
  sender_name text not null,
  branch_id uuid,
  created_at timestamptz not null default now(),
  check ((audience = 'all') = (target_id is null))
);
create table if not exists public.staff_notice_reads (
  notice_id uuid not null references public.staff_notices(id) on delete cascade,
  user_id uuid not null,
  read_at timestamptz not null default now(),
  primary key (notice_id, user_id)
);
create table if not exists public.message_templates (
  id uuid primary key default gen_random_uuid(),
  name text not null unique check (btrim(name) <> ''),
  body text not null check (btrim(body) <> ''),
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);
create table if not exists public.customer_messages (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members(id) on delete cascade,
  branch_id uuid not null,
  phone text not null,
  body text not null,
  status text not null default 'Queued' check (status in ('Queued', 'Sent', 'Failed', 'Cancelled')),
  provider text,
  error text,
  sent_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  updated_by uuid,
  created_at timestamptz not null default now()
);
create index if not exists idx_customer_messages_at on public.customer_messages(created_at desc);
insert into public.message_templates(name, body) values
  ('Welcome', 'Dear {name}, welcome to Vertex SACCO. Your member number is {member_number}.'),
  ('Branch closed', 'Dear {name}, our branch will be closed for the holiday. We will serve you on the next working day.')
on conflict (name) do nothing;

alter table public.staff_notices enable row level security;
alter table public.staff_notice_reads enable row level security;
alter table public.message_templates enable row level security;
alter table public.customer_messages enable row level security;
revoke all on public.staff_notices, public.staff_notice_reads, public.message_templates, public.customer_messages from anon, authenticated;
grant select on public.staff_notices, public.staff_notice_reads, public.message_templates, public.customer_messages to authenticated;
grant select, insert, update, delete on public.staff_notices, public.staff_notice_reads, public.message_templates, public.customer_messages to service_role;

create or replace function public.my_group_id()
returns uuid language sql stable security definer set search_path = public as $$
  select group_id from public.staff_settings where user_id = auth.uid();
$$;
drop policy if exists staff_notices_select on public.staff_notices;
create policy staff_notices_select on public.staff_notices for select to authenticated using (
  exists (select 1 from public.current_active_profile() cp where cp.role <> 'customer'
    and (audience = 'all' or sender_id = auth.uid() or cp.role = 'super_admin'
      or (audience = 'user' and target_id = auth.uid())
      or (audience = 'branch' and target_id = cp.branch_id)
      or (audience = 'group' and target_id = public.my_group_id()))));
drop policy if exists staff_notice_reads_select on public.staff_notice_reads;
create policy staff_notice_reads_select on public.staff_notice_reads for select to authenticated using (user_id = auth.uid());
drop policy if exists message_templates_select on public.message_templates;
create policy message_templates_select on public.message_templates for select to authenticated
  using (public.is_super_admin() or public.has_permission('messages.send'));
drop policy if exists customer_messages_select on public.customer_messages;
create policy customer_messages_select on public.customer_messages for select to authenticated
  using (public.is_super_admin() or (public.has_permission('messages.send')
         and branch_id = (select branch_id from public.current_active_profile())));

create or replace function public.send_staff_notice(p_audience text, p_target uuid, p_title text, p_body text, p_urgent boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_branch uuid; v_name text;
begin
  select branch_id, full_name into v_branch, v_name from public.profiles where id = auth.uid();
  if not public.is_super_admin() then
    if not public.has_permission('messages.send') then raise exception 'You do not have permission to send messages' using errcode = '42501'; end if;
    if not ((p_audience = 'branch' and p_target = v_branch)
        or (p_audience = 'user' and exists (select 1 from public.profiles where id = p_target and branch_id = v_branch))) then
      raise exception 'You can only send notices inside your own branch' using errcode = '42501';
    end if;
  end if;
  insert into public.staff_notices(title, body, audience, target_id, urgent, sender_id, sender_name, branch_id)
  values (btrim(p_title), btrim(p_body), p_audience, p_target, coalesce(p_urgent, false), auth.uid(), v_name, v_branch)
  returning id into v_id;
  return v_id;
end; $$;

create or replace function public.mark_notices_read(p_ids uuid[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile() where role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  insert into public.staff_notice_reads(notice_id, user_id)
  select id, auth.uid() from public.staff_notices where id = any(p_ids) on conflict do nothing;
end; $$;

create or replace function public.save_message_template(p_id uuid, p_name text, p_body text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := p_id;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can edit templates' using errcode = '42501'; end if;
  if p_id is null then
    insert into public.message_templates(name, body, updated_by) values (btrim(p_name), btrim(p_body), auth.uid()) returning id into v_id;
  else
    update public.message_templates set name = btrim(p_name), body = btrim(p_body), updated_by = auth.uid(), updated_at = now() where id = p_id;
  end if;
  return v_id;
end; $$;

create or replace function public.queue_customer_messages(p_audience text, p_target uuid, p_body text)
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer; v_super boolean := public.is_super_admin(); v_branch uuid;
begin
  if not (v_super or public.has_permission('messages.send')) then raise exception 'You do not have permission to send messages' using errcode = '42501'; end if;
  if p_audience not in ('all', 'branch', 'member') or (p_audience <> 'all' and p_target is null) then
    raise exception 'Choose who should receive the message' using errcode = '22023';
  end if;
  if coalesce(btrim(p_body), '') = '' or length(p_body) > 480 then
    raise exception 'The message must have 1 to 480 characters' using errcode = '22023';
  end if;
  select branch_id into v_branch from public.current_active_profile();
  insert into public.customer_messages(member_id, branch_id, phone, body, created_by)
  select m.id, m.branch_id, m.phone,
    replace(replace(btrim(p_body), '{name}', m.full_name), '{member_number}', coalesce(m.member_number, '')), auth.uid()
  from public.members m
  where (v_super or m.branch_id = v_branch)
    and (p_audience = 'all' or (p_audience = 'branch' and m.branch_id = p_target) or (p_audience = 'member' and m.id = p_target));
  get diagnostics v_count = row_count;
  if v_count = 0 then raise exception 'No customers match, or they are outside your branch' using errcode = '22023'; end if;
  return v_count;
end; $$;

create or replace function public.cancel_customer_message(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.customer_messages set status = 'Cancelled', updated_by = auth.uid()
  where id = p_id and status = 'Queued'
    and (public.is_super_admin() or (public.has_permission('messages.send')
         and branch_id = (select branch_id from public.current_active_profile())));
  if not found then raise exception 'Only a waiting message of your branch can be cancelled' using errcode = '42501'; end if;
end; $$;

revoke execute on function public.my_group_id(), public.send_staff_notice(text, uuid, text, text, boolean), public.mark_notices_read(uuid[]),
  public.save_message_template(uuid, text, text), public.queue_customer_messages(text, uuid, text),
  public.cancel_customer_message(uuid) from public, anon;
grant execute on function public.my_group_id(), public.send_staff_notice(text, uuid, text, text, boolean), public.mark_notices_read(uuid[]),
  public.save_message_template(uuid, text, text), public.queue_customer_messages(text, uuid, text),
  public.cancel_customer_message(uuid) to authenticated;

do $$
declare t text[];
begin
  foreach t slice 1 in array array[['staff_notices', 'Staff notice'], ['message_templates', 'Message template'], ['customer_messages', 'Customer SMS']] loop
    execute format('drop trigger if exists trg_audit on public.%I', t[1]);
    execute format('create trigger trg_audit after insert or update or delete on public.%I for each row execute function public.write_audit_log(%L)', t[1], t[2]);
  end loop;
end $$;
