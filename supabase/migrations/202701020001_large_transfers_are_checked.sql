-- Large transfers and bank or wallet payments are found too (until now a single payment was only checked when it was cash).
-- Money that a new member receives by transfer counts as paid in. The checks run every minute instead of every ten minutes.
alter table public.aml_rules drop constraint if exists aml_rules_code_check;
alter table public.aml_rules add constraint aml_rules_code_check check (code in ('large_cash', 'large_move', 'many_cash', 'cash_total', 'in_out', 'woke', 'new_member'));
insert into public.aml_rules(code, name, amount, times, days, percent, sort) values ('large_move', 'Large transfer, bank or wallet payment', 500000, null, null, null, 2) on conflict (code) do nothing;
update public.aml_rules r set sort = v.n from (values ('large_cash', 1), ('large_move', 2), ('many_cash', 3), ('cash_total', 4), ('in_out', 5), ('woke', 6), ('new_member', 7)) v(c, n) where r.code = v.c and r.sort <> v.n;

create or replace function public.aml_scan() returns integer language plpgsql security definer set search_path = public as $$
declare q record; r public.aml_rules%rowtype; v_sum numeric; v_out numeric; v_n integer; v_ids uuid[]; v_new integer := 0; v_from date; v_money text := 'FM999,999,999,990.00'; v_id uuid; v_made uuid[] := '{}'; x record;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('aml-scan', 0)) then return 0; end if;
  for q in select t.*, (t.created_at at time zone 'Africa/Addis_Ababa')::date as day, coalesce(t.payment_gateway, 'Cash') = 'Cash' and t.tx_type in ('deposit', 'withdrawal') as cash, t.tx_type = 'deposit' or (t.tx_type = 'transfer' and t.balance_after > t.balance_before) as money_in, a.awake_at, m.created_at as joined, k.tx_id
      from public.aml_queue k join public.transactions t on t.id = k.tx_id join public.accounts a on a.id = t.account_id join public.members m on m.id = t.member_id order by k.at, k.tx_id limit 1000 for update of k skip locked loop
    delete from public.aml_queue where tx_id = q.tx_id;
    continue when q.status <> 'Completed' or exists (select 1 from public.transactions v where v.reverses = q.id and v.status = 'Completed');
    for r in select * from public.aml_rules where is_on order by sort loop
      v_id := null; v_from := q.day - coalesce(r.days, 1) + 1;
      if r.code = 'large_cash' and q.cash and q.amount >= r.amount then
        insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'large_cash:' || q.id, q.member_id, q.branch_id, q.day, q.amount, array[q.id], 'Cash ' || q.tx_type || ' of ETB ' || to_char(q.amount, v_money)) on conflict (key) do nothing returning id into v_id;
      elsif r.code = 'large_move' and not q.cash and q.amount >= r.amount and not (q.tx_type = 'transfer' and (q.money_in or q.idempotency_key like 'collect:%')) then
        -- A transfer has two sides and gets one case, for the member who sends. Between the own accounts of a member nothing is reported.
        if q.tx_type <> 'transfer' or not exists (select 1 from public.transactions o where o.member_id = q.member_id and o.id <> q.id and o.idempotency_key = case when q.idempotency_key like '%:dr' then regexp_replace(q.idempotency_key, ':dr$', ':cr') else regexp_replace(q.idempotency_key, ':cr$', ':dr') end) then
          v_ids := array[q.id];
          if q.tx_type = 'transfer' then v_ids := v_ids || coalesce((select array_agg(o.id) from public.transactions o where q.idempotency_key like '%:dr' and o.idempotency_key = regexp_replace(q.idempotency_key, ':dr$', ':cr')), '{}'); end if;
          insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'large_move:' || q.id, q.member_id, q.branch_id, q.day, q.amount, v_ids, case when q.tx_type = 'transfer' then 'Transfer' else initcap(q.tx_type) || ' through ' || q.payment_gateway end || ' of ETB ' || to_char(q.amount, v_money)) on conflict (key) do nothing returning id into v_id;
        end if;
      elsif r.code = 'many_cash' and q.cash and q.tx_type = 'deposit' then
        select count(*), sum(amount), array_agg(id order by created_at) into v_n, v_sum, v_ids from public.counted_transactions where member_id = q.member_id and status = 'Completed' and tx_type = 'deposit' and coalesce(payment_gateway, 'Cash') = 'Cash' and (created_at at time zone 'Africa/Addis_Ababa')::date between v_from and q.day;
        if v_n >= r.times and v_sum >= r.amount then
          -- One case for the same days; more deposits are added while nobody has worked on it.
          select id into v_id from public.aml_cases where rule = r.code and member_id = q.member_id and day > q.day - r.days and day <= q.day + r.days - 1 order by day desc limit 1;
          if v_id is not null then update public.aml_cases set tx_ids = v_ids, amount = v_sum, day = greatest(day, q.day), facts = v_n || ' cash deposits, together ETB ' || to_char(v_sum, v_money) where id = v_id and status = 'New'; v_id := null;
          else insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'many_cash:' || q.member_id || ':' || q.day, q.member_id, q.branch_id, q.day, v_sum, v_ids, v_n || ' cash deposits, together ETB ' || to_char(v_sum, v_money)) on conflict (key) do nothing returning id into v_id; end if;
        end if;
      elsif r.code = 'cash_total' and q.cash then
        select sum(amount), array_agg(id order by created_at) into v_sum, v_ids from public.counted_transactions where member_id = q.member_id and status = 'Completed' and tx_type in ('deposit', 'withdrawal') and coalesce(payment_gateway, 'Cash') = 'Cash' and (created_at at time zone 'Africa/Addis_Ababa')::date between v_from and q.day;
        if v_sum >= r.amount and not exists (select 1 from public.aml_cases where rule = r.code and member_id = q.member_id and day > q.day - r.days) then
          insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'cash_total:' || q.member_id || ':' || q.day, q.member_id, q.branch_id, q.day, v_sum, v_ids, 'ETB ' || to_char(v_sum, v_money) || ' in cash within ' || r.days || ' days') on conflict (key) do nothing returning id into v_id;
        end if;
      elsif r.code = 'in_out' and not q.money_in then
        -- Transfers between the own accounts are not money in or out.
        select coalesce(sum(t.amount) filter (where t.v > 0), 0), coalesce(sum(t.amount) filter (where t.v < 0), 0), array_agg(t.id order by t.created_at) into v_sum, v_out, v_ids from (select c.id, c.amount, c.created_at, case when c.tx_type = 'deposit' or (c.tx_type = 'transfer' and c.balance_after > c.balance_before) then 1 else -1 end as v
          from public.counted_transactions c where c.member_id = q.member_id and c.status = 'Completed' and c.tx_type in ('deposit', 'withdrawal', 'transfer') and (c.created_at at time zone 'Africa/Addis_Ababa')::date between v_from and q.day
            and not (c.tx_type = 'transfer' and exists (select 1 from public.transactions o where o.member_id = c.member_id and o.id <> c.id and o.idempotency_key = case when c.idempotency_key like '%:dr' then regexp_replace(c.idempotency_key, ':dr$', ':cr') else regexp_replace(c.idempotency_key, ':cr$', ':dr') end))) t;
        if v_sum >= r.amount and v_out >= v_sum * r.percent / 100 and not exists (select 1 from public.aml_cases where rule = r.code and member_id = q.member_id and day > q.day - r.days) then
          insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'in_out:' || q.member_id || ':' || q.day, q.member_id, q.branch_id, q.day, v_sum, v_ids, 'ETB ' || to_char(v_sum, v_money) || ' came in and ETB ' || to_char(v_out, v_money) || ' went out within ' || r.days || case when r.days = 1 then ' day' else ' days' end) on conflict (key) do nothing returning id into v_id;
        end if;
      elsif r.code = 'woke' and q.awake_at is not null and q.created_at >= q.awake_at and q.created_at < q.awake_at + make_interval(days => r.days) and q.amount >= r.amount then
        insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'woke:' || q.id, q.member_id, q.branch_id, q.day, q.amount, array[q.id], initcap(q.tx_type) || ' of ETB ' || to_char(q.amount, v_money) || '. The account was dormant until ' || to_char(q.awake_at at time zone 'Africa/Addis_Ababa', 'FMDD Mon YYYY')) on conflict (key) do nothing returning id into v_id;
      elsif r.code = 'new_member' and q.money_in and q.created_at < q.joined + make_interval(days => r.days) then
        select sum(amount), array_agg(id order by created_at) into v_sum, v_ids from public.counted_transactions c where c.member_id = q.member_id and c.status = 'Completed' and (c.tx_type = 'deposit' or (c.tx_type = 'transfer' and c.balance_after > c.balance_before and not exists (select 1 from public.transactions o where o.member_id = c.member_id and o.id <> c.id and o.idempotency_key = case when c.idempotency_key like '%:dr' then regexp_replace(c.idempotency_key, ':dr$', ':cr') else regexp_replace(c.idempotency_key, ':cr$', ':dr') end))) and c.created_at < q.joined + make_interval(days => r.days);
        if v_sum >= r.amount then insert into public.aml_cases(rule, key, member_id, branch_id, day, amount, tx_ids, facts) values (r.code, 'new_member:' || q.member_id, q.member_id, q.branch_id, q.day, v_sum, v_ids, 'ETB ' || to_char(v_sum, v_money) || ' paid in within ' || r.days || ' days after joining') on conflict (key) do nothing returning id into v_id; end if;
      end if;
      if v_id is not null then v_new := v_new + 1; v_made := v_made || v_id; insert into public.aml_steps(case_id, by_id, action) values (v_id, null, 'Found by the system'); end if;
    end loop;
  end loop;
  for x in select c.branch_id, count(*) as n from public.aml_cases c where c.id = any(v_made) group by 1 loop
    perform public.notify_users(public.staff_who_can('aml.check', x.branch_id), 'waiting_tx', 'Payments to look at', x.n || case when x.n = 1 then ' new case' else ' new cases' end || '. Open Auditing, Money Laundering.', null);
  end loop;
  return v_new;
end $$;
revoke all on function public.aml_scan() from public, anon, authenticated;

do $$
begin
  perform cron.schedule('vertex-payment-checks', '* * * * *', $c$select public.aml_scan()$c$);
exception when others then raise notice 'The database clock is not available: %', sqlerrm;
end $$;
