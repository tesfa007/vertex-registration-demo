-- The name and contact details from Organization settings, for signed-in customers of the mobile app.
-- org_profile() stays for staff only, because it also returns internal rules. Idempotent: safe to re-run.
create or replace function public.org_contact()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'Sign in first' using errcode = '42501'; end if;
  return (select jsonb_build_object('name', name, 'slogan', slogan, 'phones', phones, 'email', email, 'pobox', pobox,
    'subtown', subtown, 'city', city, 'region', region) from public.org_settings where id);
end; $$;
revoke execute on function public.org_contact() from public, anon;
grant execute on function public.org_contact() to authenticated;
