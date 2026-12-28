-- The ID check window: who can approve, ask them with a message, and send wrong documents back with a reason.
-- The rule stays: whoever registered a member or changed the details cannot approve that member.

-- Staff who could approve this member now. The person asking is never in the list.
create or replace function public.member_check_people(m public.members)
returns uuid[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(p.id), '{}') from public.profiles p
  where p.id = any(public.staff_who_can('kyc.verify_branch', m.branch_id)) and p.id is distinct from auth.uid()
    and p.id is distinct from m.registered_by and p.id is distinct from m.identity_changed_by and p.id is distinct from m.user_id
    and not exists (select 1 from public.staff_settings s where s.user_id = p.id and s.member_id = m.id)
    and (p.role = 'super_admin' or not coalesce((select ho_verifies_members from public.org_settings where id), false));
$$;
revoke all on function public.member_check_people(public.members) from public, anon, authenticated;

-- p_send false: only says who can approve. p_send true: they also get a message, at most one in 30 minutes.
create or replace function public.ask_member_check(p_member uuid, p_send boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_people uuid[]; v_asked timestamptz; v_me text; v_ho boolean; v_missing text[];
begin
  select * into m from public.members where id = p_member;
  if m.id is null or not (public.is_super_admin() or (m.branch_id = (select branch_id from public.current_active_profile() where role <> 'customer')
      and (public.has_permission('kyc.verify_branch') or public.has_permission('members.create_branch') or public.has_permission('members.update_branch')))) then
    raise exception 'You are not allowed to check this member' using errcode = '42501';
  end if;
  select ho_verifies_members into v_ho from public.org_settings where id;
  v_people := public.member_check_people(m);
  select max(created_at) into v_asked from public.notifications where ref_id = m.id and title = 'Please approve this member' and created_at > now() - interval '30 minutes';
  if p_send then
    if m.kyc_status = 'verified' and m.app_opened_at is null then raise exception 'This member is already approved' using errcode = '22023'; end if;
    v_missing := public.member_missing(m);
    if cardinality(v_missing) > 0 then raise exception 'Not complete yet. Missing: %', array_to_string(v_missing, ', ') using errcode = '22023'; end if;
    if cardinality(v_people) = 0 then raise exception 'Nobody else can approve this member yet. A Super Admin can give another person this right' using errcode = '22023'; end if;
    if v_asked is null then
      select full_name into v_me from public.profiles where id = auth.uid();
      perform public.notify_users(v_people, 'waiting_member', 'Please approve this member', m.full_name || ' (' || coalesce(m.member_number, 'no number') || '). ' || coalesce(v_me, 'A colleague') || ' asks you to check the documents under Registration.', m.id);
    end if;
  end if;
  return jsonb_build_object('head_office', coalesce(v_ho, false) and not public.is_super_admin(), 'asked', v_asked, 'people',
    (select coalesce(jsonb_agg(jsonb_build_object('name', p.full_name, 'role', p.role) order by p.role = 'super_admin', p.full_name), '[]') from public.profiles p where p.id = any(v_people)));
end; $$;
revoke all on function public.ask_member_check(uuid, boolean) from public, anon;
grant execute on function public.ask_member_check(uuid, boolean) to authenticated;

-- Sends documents back. A refused picture counts as missing, so the member (or the officer) adds it again.
create or replace function public.return_member_documents(p_member uuid, p_docs text[], p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_reason text := btrim(coalesce(p_reason, '')); v_names text;
begin
  select * into m from public.members where id = p_member for update;
  if m.id is null or not (public.is_super_admin() or (public.has_permission('kyc.verify_branch') and m.branch_id = (select branch_id from public.current_active_profile() where role <> 'customer'))) then
    raise exception 'You are not allowed to check this member' using errcode = '42501';
  end if;
  if m.user_id = auth.uid() then raise exception 'This is your own membership' using errcode = '42501'; end if;
  if m.kyc_status = 'verified' and m.app_opened_at is null then raise exception 'This member is already approved' using errcode = '22023'; end if;
  if char_length(v_reason) not between 5 and 300 then raise exception 'Write the reason in 5 to 300 letters' using errcode = '22023'; end if;
  select string_agg(l, ', ' order by o) into v_names from (values ('photo', 'photo', 1), ('scan', 'picture of the ID', 2), ('signature', 'signature', 3), ('licence', 'licence', 4), ('tin_certificate', 'TIN certificate', 5),
    ('authority_letter', 'authority letter', 6), ('contact_id', 'ID of the contact person', 7), ('bylaws', 'bylaws', 8)) x(k, l, o) where k = any(coalesce(p_docs, '{}'));
  if v_names is null then raise exception 'Choose what must be added again' using errcode = '22023'; end if;
  update public.kyc_documents set status = 'rejected', reviewed_by = auth.uid(), reviewed_at = now()
    where member_id = m.id and status <> 'rejected' and (doc_type = any(p_docs) or ('scan' = any(p_docs) and m.kind = 'individual' and doc_type not in ('photo', 'signature')));
  perform public.notify_users(array[m.user_id], 'account', 'Please send your ID again', 'Add again: ' || v_names || '. ' || v_reason || case when right(v_reason, 1) in ('.', '!', '?') then '' else '.' end || ' Open the ID check in the app.', m.id);
  perform public.notify_users(array[m.registered_by], 'result', 'Documents sent back', m.full_name || ', add again: ' || v_names || '. ' || v_reason, m.id);
end; $$;
revoke all on function public.return_member_documents(uuid, text[], text) from public, anon;
grant execute on function public.return_member_documents(uuid, text[], text) to authenticated;

-- Same as before, but a member who sends new pictures after a refusal is announced again at once.
create or replace function public.send_my_id()
returns void language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_missing text[];
begin
  perform public.require_customer();
  select * into m from public.members where user_id = auth.uid();
  if not found then raise exception 'Please contact your branch' using errcode = '42501'; end if;
  if m.kyc_status = 'verified' and m.app_opened_at is null then return; end if;
  v_missing := public.member_missing(m);
  if cardinality(v_missing) > 0 then raise exception 'Still missing: %', array_to_string(v_missing, ', ') using errcode = '22023'; end if;
  if exists (select 1 from public.notifications n where n.ref_id = m.id and n.title = 'ID check to do' and n.created_at > now() - interval '1 hour'
      and not exists (select 1 from public.kyc_documents d where d.member_id = m.id and d.status = 'rejected' and d.reviewed_at > n.created_at)) then return; end if;
  perform public.notify_users(public.staff_who_can('kyc.verify_branch', m.branch_id), 'waiting_member', 'ID check to do', m.full_name || ' (' || coalesce(m.member_number, '') || ') sent ID, photo and signature in the app.', m.id);
end; $$;
