-- Private bucket for member photos/signatures/ID scans.
-- Object path convention: <member_uuid>/<doc_type>-<timestamp>.<ext>
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('member-docs', 'member-docs', false, 5242880,
        array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
  set public = false, file_size_limit = 5242880,
      allowed_mime_types = array['image/jpeg','image/png','image/webp'];

create or replace function public.can_access_member_doc(p_path text, p_write boolean)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_member uuid;
  m record;
  cp record;
begin
  begin
    v_member := (split_part(p_path, '/', 1))::uuid;
  exception when others then
    return false;
  end;
  select branch_id, user_id into m from public.members where id = v_member;
  if not found then return false; end if;
  if public.is_super_admin() then return true; end if;
  if m.user_id is not null and m.user_id = auth.uid() then return true; end if;
  select branch_id into cp from public.current_active_profile();
  if cp.branch_id is not null and cp.branch_id = m.branch_id then
    if p_write then
      return public.has_permission('members.create_branch');
    else
      return public.has_permission('members.view_branch')
          or public.has_permission('members.create_branch');
    end if;
  end if;
  return false;
end;
$$;

revoke execute on function public.can_access_member_doc(text, boolean) from public, anon;
grant execute on function public.can_access_member_doc(text, boolean) to authenticated;

drop policy if exists member_docs_select on storage.objects;
create policy member_docs_select on storage.objects for select to authenticated
  using (bucket_id = 'member-docs' and public.can_access_member_doc(name, false));

drop policy if exists member_docs_insert on storage.objects;
create policy member_docs_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'member-docs' and public.can_access_member_doc(name, true));

drop policy if exists member_docs_update on storage.objects;
create policy member_docs_update on storage.objects for update to authenticated
  using (bucket_id = 'member-docs' and public.can_access_member_doc(name, true))
  with check (bucket_id = 'member-docs' and public.can_access_member_doc(name, true));
