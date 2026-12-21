-- Auto-assign a stable member_number (VTX0000000 style) so ids survive reloads.
create sequence if not exists public.member_number_seq start 18100;

create or replace function public.assign_member_number()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.member_number is null or btrim(new.member_number) = '' then
    new.member_number := 'VTX' || lpad(nextval('public.member_number_seq')::text, 7, '0');
  end if;
  return new;
end;
$$;

revoke execute on function public.assign_member_number() from public, anon, authenticated;

drop trigger if exists trg_assign_member_number on public.members;
create trigger trg_assign_member_number
  before insert on public.members
  for each row execute function public.assign_member_number();

-- Backfill existing rows (oldest first).
do $$
declare r record;
begin
  for r in select id from public.members where member_number is null order by created_at loop
    update public.members
       set member_number = 'VTX' || lpad(nextval('public.member_number_seq')::text, 7, '0')
     where id = r.id;
  end loop;
end $$;
