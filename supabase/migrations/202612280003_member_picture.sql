-- The picture a member chooses for the app profile. It is kept in the database, so it is the same on every phone.
-- It does not replace the photo of the ID check: staff keep comparing the ID with that one.
create table if not exists public.member_pictures (
  member_id uuid primary key references public.members(id) on delete cascade,
  photo text not null check (length(photo) <= 150000 and photo ~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+=*$'),
  updated_at timestamptz not null default now()
);
alter table public.member_pictures enable row level security;
revoke all on public.member_pictures from public, anon, authenticated;
grant all on public.member_pictures to service_role;

create or replace function public.save_my_picture(p_photo text)
returns void language plpgsql security definer set search_path = public as $$
declare v_member uuid;
begin
  perform public.require_customer();
  select id into v_member from public.members where user_id = auth.uid();
  if v_member is null then raise exception 'Connect your membership first' using errcode = '42501'; end if;
  if coalesce(length(p_photo), 0) > 150000 then raise exception 'This picture is too large. Choose another one' using errcode = '22023'; end if;
  if p_photo is null or p_photo !~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+=*$' then raise exception 'This picture cannot be used. Choose a JPG or PNG picture' using errcode = '22023'; end if;
  insert into public.member_pictures(member_id, photo) values (v_member, p_photo)
  on conflict (member_id) do update set photo = excluded.photo, updated_at = now();
end; $$;

create or replace function public.my_picture()
returns text language sql stable security definer set search_path = public as $$
  select x.photo from public.member_pictures x join public.members m on m.id = x.member_id
  where m.user_id = auth.uid() and exists (select 1 from public.current_active_profile());
$$;
revoke all on function public.save_my_picture(text), public.my_picture() from public, anon;
grant execute on function public.save_my_picture(text), public.my_picture() to authenticated;
