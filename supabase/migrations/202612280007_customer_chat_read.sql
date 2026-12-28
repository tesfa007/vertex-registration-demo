-- A message of a customer is new until this person opens it. Before, it stayed marked until somebody answered.
-- Each staff member has an own mark, so a colleague who opened it does not hide it from the others.
create table if not exists public.chat_seen (
  thread_id uuid not null references public.chat_threads(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  seen_at timestamptz not null default clock_timestamp(),
  primary key (thread_id, user_id)
);
alter table public.chat_seen enable row level security;
revoke all on public.chat_seen from anon, authenticated;
grant select, insert, update, delete on public.chat_seen to service_role;

CREATE OR REPLACE FUNCTION public.chat_open(p_thread uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a text := public.chat_access(p_thread);
begin
  if a is null then raise exception 'This conversation is not open to you' using errcode = '42501'; end if;
  update public.chat_participants set last_read_at = clock_timestamp() where thread_id = p_thread and user_id = auth.uid();
  if a = 'desk' then
    insert into public.chat_seen(thread_id, user_id) values (p_thread, auth.uid())
    on conflict (thread_id, user_id) do update set seen_at = clock_timestamp()
      where chat_seen.seen_at < (select last_at from public.chat_threads where id = p_thread);
  end if;
  -- A customer sees "Your branch", not the name of the officer.
  return jsonb_build_object('people', case when a = 'staff' then (select jsonb_agg(p.full_name order by p.full_name) from public.chat_participants c join public.profiles p on p.id = c.user_id where c.thread_id = p_thread) end,
    'messages', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'mine', x.sender_id is not distinct from auth.uid(), 'from', case when a = 'customer' and x.sender_id is distinct from auth.uid() then 'Your branch' else x.sender_name end, 'body', x.body, 'at', x.created_at) order by x.created_at)
      from (select * from public.chat_messages where thread_id = p_thread order by created_at desc limit 300) x), '[]'::jsonb));
end; $function$;

CREATE OR REPLACE FUNCTION public.chat_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me record; v_super boolean := public.is_super_admin(); v_desk boolean;
begin
  perform public.require_staff();
  select * into me from public.current_active_profile();
  v_desk := v_super or public.has_permission('messages.customers');
  return coalesce((select jsonb_agg(q order by q.last_at desc) from (
    select t.id, t.last_at, t.member_id is not null as customer, l.body as last, l.sender_name as last_from, l.sender_id is not distinct from auth.uid() as last_mine, not t.needs_reply as last_ours,
      case when t.member_id is not null then m.full_name || coalesce(' (' || m.member_number || ')', '') else coalesce(t.subject, (select string_agg(p.full_name, ', ' order by p.full_name)
        from public.chat_participants c join public.profiles p on p.id = c.user_id where c.thread_id = t.id and c.user_id <> auth.uid()), 'Conversation') end as title,
      case when t.member_id is not null then t.needs_reply and t.last_at > coalesce((select s.seen_at from public.chat_seen s where s.thread_id = t.id and s.user_id = auth.uid()), '-infinity') else l.created_at > cp.last_read_at and l.sender_id is distinct from auth.uid() end as unread
    from public.chat_threads t left join public.chat_participants cp on cp.thread_id = t.id and cp.user_id = auth.uid() left join public.members m on m.id = t.member_id
      cross join lateral (select body, sender_name, sender_id, created_at from public.chat_messages where thread_id = t.id order by created_at desc limit 1) l
    where (t.member_id is null and cp.user_id is not null) or (t.member_id is not null and v_desk and (v_super or t.branch_id = me.branch_id))
    order by t.last_at desc limit 200) q), '[]'::jsonb);
end; $function$;

CREATE OR REPLACE FUNCTION public.inbox_counts()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    'customers', case when v_desk then (select count(*) from public.chat_threads t where t.member_id is not null and t.needs_reply and t.last_at > coalesce((select s.seen_at from public.chat_seen s where s.thread_id = t.id and s.user_id = auth.uid()), '-infinity') and (v_super or t.branch_id = me.branch_id)) else 0 end,
    'latest', (select jsonb_build_object('id', id, 'title', title, 'body', body) from public.notifications where user_id = auth.uid() and read_at is null order by created_at desc limit 1));
end; $function$;
