-- Members read "service fee" instead of "registration fee": in the message after the first payment, in their transactions and in one error text.
-- Only these words change in the functions that are in use now. Rights and everything else stay. Running it again changes nothing.
do $$
declare f record; v_old text; v_new text;
begin
  for f in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.prokind = 'f' and p.prosrc ilike '%registration fee%' loop
    v_old := pg_get_functiondef(f.oid);
    v_new := replace(replace(replace(replace(v_old,
      'does not match your shares, the registration fee and', 'does not match your shares, the service fee and'),
      '''the registration fee of ETB ''', '''the service fee of ETB '''),
      '''The registration fee of ETB ''', '''The service fee of ETB '''),
      '''Completed'', ''Registration fee''', '''Completed'', ''Service fee''');
    if v_new <> v_old then execute v_new; end if;
  end loop;
end $$;
