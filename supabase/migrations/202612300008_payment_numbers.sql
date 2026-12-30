-- 1. Every bank and wallet of the app gets a phone or account number. They are sample values that cannot belong to anybody:
--    no phone in Ethiopia starts with 06, and the account numbers are only a 9, zeros and a counter. The real ones are entered in Admin, Transactions.
--    A number that was already entered there is kept.
update public.org_settings o set updated_at = now(), payment_accounts = o.payment_accounts || (
  select coalesce(jsonb_agg(jsonb_build_object('provider', v.code, 'name', 'Vertex SACCO Ltd', 'number', v.number) order by v.pos), '[]')
  from (values (1, 'TB', '0600000001'), (2, 'CBE', '0600000002'), (3, 'AW', '0600000003'), (4, 'AM', '0600000004'),
    (5, 'CB', '9000000000001'), (6, 'BOA', '9000000000002'), (7, 'HB', '9000000000003'), (8, 'ZB', '9000000000004')) v(pos, code, number)
  where not exists (select 1 from jsonb_array_elements(o.payment_accounts) x where x->>'provider' = v.code));

-- 2. A bank or wallet with a number still takes payments inside the app while that switch is on.
-- 3. The staff texts say service fee too.
do $$
declare f record; v_old text; v_new text;
begin
  for f in select p.oid, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f' and (p.proname = 'send_payment_notice' or p.prosrc ilike '%registration fee%') loop
    v_old := pg_get_functiondef(f.oid);
    v_new := replace(replace(v_old, 'registration fee', 'service fee'), 'Registration fee', 'Service fee');
    if f.proname = 'send_payment_notice' then
      v_new := replace(replace(replace(v_new, 'if v_to is null and o.direct_pay and', 'if o.direct_pay and'),
        'v_to := jsonb_build_object(''provider'', p->>''provider'', ''number'', ''Vertex SACCO'')', 'v_to := coalesce(v_to, jsonb_build_object(''provider'', p->>''provider'', ''number'', ''Vertex SACCO''))'),
        '-- The bank or wallet has no account of Vertex yet, so the payment runs inside the app.', '-- The payment runs inside the app while the switch is on.');
      if position('if o.direct_pay and p->>''direct''' in v_new) = 0 or position('coalesce(v_to, jsonb' in v_new) = 0 then raise exception 'send_payment_notice was not changed'; end if;
    end if;
    if v_new <> v_old then execute v_new; end if;
  end loop;
end $$;
