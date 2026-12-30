-- Limits how often one visitor or one user can call the database through the website address (API).
-- PostgREST runs api_guard() before every request. Too many requests get the answer 429 and nothing is done.
-- Counted are the calls that can change something (POST, PATCH, PUT, DELETE). Reading is limited by the access rules.
-- To switch the limits off: alter role authenticator reset pgrst.db_pre_request; notify pgrst, 'reload config';

-- Its own closed schema: the API cannot reach it, and the addresses of visitors are not in the backup file.
create schema if not exists api_private;
revoke all on schema api_private from public, anon, authenticated;
create unlogged table if not exists api_private.hits (key text not null, at timestamptz not null default clock_timestamp());
create index if not exists hits_key_at on api_private.hits(key, at);
create index if not exists hits_at on api_private.hits(at);
alter table api_private.hits enable row level security;
revoke all on api_private.hits from public, anon, authenticated;

create or replace function public.api_guard() returns void language plpgsql security definer set search_path = public as $$
declare v_role text := current_setting('role', true); v_path text := coalesce(current_setting('request.path', true), ''); v_ip text; v_key text; v_max int; v_for interval; v_n int;
begin
  -- Functions that only read run in a read-only transaction. Nothing can be written there.
  if coalesce(current_setting('request.method', true), 'GET') in ('GET', 'HEAD', 'OPTIONS') or current_setting('transaction_read_only') = 'on' or v_role is null or v_role not in ('anon', 'authenticated') then return; end if;
  begin
    if v_role = 'authenticated' then
      v_key := 'u:' || coalesce(auth.uid()::text, ''); v_max := 600; v_for := interval '1 minute';
      if v_key = 'u:' then return; end if;
    else
      v_ip := coalesce(public.request_header('cf-connecting-ip'), btrim(split_part(coalesce(public.request_header('x-forwarded-for'), ''), ',', 1)));
      -- Without an address nobody is counted, so all visitors together can never be shut out.
      if coalesce(v_ip, '') = '' then return; end if;
      -- One connection owns many IPv6 addresses, so its whole network counts as one.
      if position(':' in v_ip) > 0 then v_ip := host(network(set_masklen(v_ip::inet, 64))); else v_ip := host(v_ip::inet); end if;
      -- Many phones share one address at the mobile companies and in a branch, so the limits are not too small.
      if v_path in ('/rpc/pin_sign_in', '/rpc/pin_from_code') then v_key := 'pin:' || v_ip; v_max := 40;
      elsif v_path = '/rpc/ask_staff_password' then v_key := 'ask:' || v_ip; v_max := 10;
      else v_key := 'ip:' || v_ip; v_max := 300; end if;
      v_for := interval '10 minutes';
    end if;
    select count(*) into v_n from (select 1 from api_private.hits where key = v_key and at > clock_timestamp() - v_for limit v_max) q;
    if v_n < v_max then
      insert into api_private.hits(key) values (v_key);
      if random() < 0.01 then delete from api_private.hits where ctid in (select ctid from api_private.hits where at < clock_timestamp() - interval '15 minutes' limit 5000 for update skip locked); end if;
      return;
    end if;
  exception when others then
    -- A fault in the counting must never stop the work of Vertex.
    raise warning 'api_guard: %', sqlerrm; return;
  end;
  raise sqlstate 'PT429' using message = 'Too many tries. Please wait a few minutes.';
end $$;
revoke all on function public.api_guard() from public;
grant execute on function public.api_guard() to anon, authenticated, service_role;

do $$ begin
  if exists (select 1 from pg_roles where rolname = 'authenticator') then
    alter role authenticator set pgrst.db_pre_request = 'public.api_guard';
    notify pgrst, 'reload config';
  end if;
end $$;
