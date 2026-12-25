-- Keeps the full membership application with the member, and gives the mobile app the loan products of the staff portal.

-- What the applicant wrote down. Shares, fee and savings in here are what was asked for, not money that was received.
alter table public.members add column if not exists application jsonb;
alter table public.members drop constraint if exists members_application_check;
alter table public.members add constraint members_application_check
  check (application is null or (jsonb_typeof(application) = 'object' and length(application::text) <= 20000));

-- Active loan products for the app. Products for our own employees are left out; internal notes are not sent.
create or replace function public.loan_catalogue()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_gender text;
begin
  if not exists (select 1 from public.current_active_profile()) then raise exception 'Sign in first' using errcode = '42501'; end if;
  select gender into v_gender from public.members where user_id = auth.uid() limit 1;
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'code', i.code, 'name', i.name, 'category', i.data->>'category', 'used_for', i.data->>'used_for',
      'rate', r.men, 'rate_women', r.women, 'agreed', coalesce(i.data->>'agreed' = 'Yes', false), 'commission', (i.data->>'commission')::numeric,
      -- The rate for this member, as in loan_policy_check: the higher one when the gender is not recorded.
      'my_rate', case v_gender when 'Female' then r.women when 'Male' then r.men else greatest(r.men, r.women) end,
      'gender', v_gender, 'levels', i.data->'levels') order by i.code), '[]')
    from public.register_items i
    cross join lateral (select (i.data->>'rate')::numeric men, coalesce((i.data->>'rate_women')::numeric, (i.data->>'rate')::numeric) women) r
    where i.kind = 'loan_product' and i.status = 'Active' and i.data->>'staff_only' is distinct from 'Yes'
      and r.men is not null and jsonb_typeof(i.data->'levels') = 'array' and i.data->'levels' <> '[]');
end; $$;
revoke all on function public.loan_catalogue() from public, anon;
grant execute on function public.loan_catalogue() to authenticated;
