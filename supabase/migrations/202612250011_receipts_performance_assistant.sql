-- Receipts for finished payments, the performance figures of members, and the product facts the assistant may use.
-- Nothing here changes money. Idempotent: safe to re-run.

/* ---------- receipt: only for a payment that is finished, only for people who may see that payment ---------- */
create or replace function public.payment_receipt(p_ref text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare t public.transactions%rowtype; o public.org_settings%rowtype; me record; x public.transactions%rowtype; v_member public.members%rowtype; v_other jsonb; v_lines jsonb := '[]'; v_total numeric; v_kind text;
  v_loan text; v_reversed boolean; v_staff boolean; v_label text;
begin
  select * into me from public.current_active_profile();
  if not found then raise exception 'Sign in first' using errcode = '42501'; end if;
  v_staff := me.role <> 'customer';
  if p_ref ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then select * into t from public.transactions where id = p_ref::uuid;
  else select * into t from public.transactions where tx_ref = btrim(p_ref); end if;
  -- The same rule as the list of transactions. The answer is the same when it does not exist.
  if t.id is null or not (public.is_super_admin()
      or (not v_staff and exists (select 1 from public.members where id = t.member_id and user_id = auth.uid()))
      or (v_staff and public.has_permission('members.view_branch') and t.branch_id = me.branch_id)) then
    raise exception 'Payment not found' using errcode = 'P0002';
  end if;
  if t.status <> 'Completed' then raise exception 'There is no receipt yet, because this payment is not completed' using errcode = '22023'; end if;

  v_kind := t.tx_type; v_total := t.amount;
  if t.tx_type in ('loan_repayment', 'loan_interest') or (t.tx_type = 'fee' and t.tx_ref like 'PEN-%') then
    -- One repayment is written in up to three lines at the same moment. The member gets one receipt for all of it.
    v_kind := 'loan_repayment';
    select jsonb_agg(jsonb_build_object('label', case q.tx_type when 'loan_repayment' then 'Loan' when 'loan_interest' then 'Interest' else 'Late payment penalty' end, 'amount', q.amount, 'ref', q.tx_ref)
        order by array_position(array['loan_repayment', 'loan_interest', 'fee'], q.tx_type)), sum(q.amount)
      into v_lines, v_total from public.transactions q
      where q.account_id = t.account_id and q.created_at = t.created_at and q.status = 'Completed'
        and (q.tx_type in ('loan_repayment', 'loan_interest') or (q.tx_type = 'fee' and q.tx_ref like 'PEN-%'));
    for x in select * from public.transactions q where q.account_id = t.account_id and q.created_at = t.created_at and q.tx_type in ('loan_repayment', 'loan_interest') order by q.tx_type desc loop
      t := case when x.tx_type = 'loan_repayment' or t.tx_type = 'fee' then x else t end;
      select coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))) into v_loan from public.loans l where l.id = public.repaid_loan(x);
      exit when v_loan is not null;
    end loop;
  elsif t.tx_type = 'loan_disbursement' then
    select coalesce(jsonb_agg(jsonb_build_object('label', coalesce(q.narration, 'Fee'), 'amount', -q.amount, 'ref', q.tx_ref) order by q.tx_ref), '[]'), t.amount - coalesce(sum(q.amount), 0)
      into v_lines, v_total from public.transactions q
      where q.account_id = t.account_id and q.created_at = t.created_at and q.status = 'Completed' and q.tx_type = 'fee' and q.tx_ref like 'FEE-%';
  elsif t.tx_type = 'transfer' then
    -- The other person of a transfer: the name and the last four digits of the account, nothing else.
    select jsonb_build_object('name', m.full_name, 'account', '****' || right(a.account_number, 4)) into v_other
      from public.transactions q join public.members m on m.id = q.member_id join public.accounts a on a.id = q.account_id
      where q.id <> t.id and q.request_hash = t.request_hash
        and q.idempotency_key in (regexp_replace(t.idempotency_key, ':cr$', ':dr'), regexp_replace(t.idempotency_key, ':dr$', ':cr'), regexp_replace(t.idempotency_key, ':cr$', ''), t.idempotency_key || ':cr') limit 1;
  end if;

  v_reversed := exists (select 1 from public.transactions r where r.status = 'Completed' and r.reverses in
    (select q.id from public.transactions q where q.id = t.id or (v_kind = 'loan_repayment' and q.account_id = t.account_id and q.created_at = t.created_at)));
  select * into o from public.org_settings where id;
  select * into v_member from public.members where id = t.member_id;
  select case t.payment_gateway when 'Cash' then 'Branch cash desk' when 'Internal' then 'Vertex account' else coalesce(t.payment_gateway, 'Vertex account') end into v_label;
  return jsonb_build_object(
    'ref', t.tx_ref, 'kind', v_kind, 'in', t.balance_after > t.balance_before, 'at', t.created_at, 'amount', t.amount, 'total', v_total, 'lines', v_lines, 'other', v_other,
    'loan', v_loan, 'channel', v_label, 'channel_ref', nullif(btrim(t.gateway_ref), ''), 'note', nullif(btrim(t.narration), ''), 'reversed', v_reversed,
    'account', (select account_number from public.accounts where id = t.account_id), 'account_type', (select category from public.accounts where id = t.account_id),
    'member', v_member.full_name, 'number', v_member.member_number, 'branch', (select name from public.branches where id = t.branch_id),
    'served_by', case when v_staff then (select full_name from public.profiles where id = t.maker_id) end,
    'approved_by', case when v_staff then (select full_name from public.profiles where id = t.checker_id) end,
    'org', jsonb_build_object('name', o.name, 'short_name', o.short_name, 'slogan', o.slogan, 'city', o.city, 'address', nullif(concat_ws(', ', nullif(btrim(o.subtown), ''), nullif(btrim(o.kebele), '')), ''),
      'pobox', o.pobox, 'phones', o.phones, 'email', o.email, 'tin', o.tin, 'vat', o.vat, 'color', o.primary_color,
      'logo', (select data from public.org_images where kind in ('slip_logo', 'logo') order by kind = 'slip_logo' desc limit 1), 'stamp', (select data from public.org_images where kind = 'stamp')));
end; $$;

/* ---------- performance of members: savings, shares and loans of today ---------- */
create or replace function public.member_performance(p_branch uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b uuid := public.report_scope(p_branch); d date := public.business_today(); m0 timestamptz := date_trunc('month', d)::timestamp at time zone 'Africa/Addis_Ababa';
begin
  if not public.balances_visible() then raise exception 'Balances are hidden for your access' using errcode = '42501'; end if;
  return (
    with who as (select m.id, m.full_name, m.member_number, m.phone, br.name as branch from public.members m join public.branches br on br.id = m.branch_id
        where (b is null or m.branch_id = b) and exists (select 1 from public.accounts a where a.member_id = m.id and a.status not in ('New', 'Pending', 'Closed'))),
      sav as (select a.member_id, sum(a.balance) as balance from public.accounts a join who on who.id = a.member_id where a.status <> 'Closed' group by 1),
      shr as (select s.member_id, sum(s.shares_count) as n, sum(s.total_amount) as amount from public.shares s join who on who.id = s.member_id where s.status = 'Verified' group by 1),
      lo as (select l.member_id, sum(l.outstanding_balance) as owed, sum((k.late->>'overdue')::numeric) as overdue, max((k.late->>'days')::integer) as days
        from public.loans l join who on who.id = l.member_id cross join lateral (select public.loan_late(l) as late) k where l.status = 'Active' group by 1),
      dep as (select t.member_id, sum(t.amount) filter (where t.created_at >= m0) as month, sum(t.amount) as year, max(t.created_at) as last
        from public.counted_transactions t join who on who.id = t.member_id where t.tx_type = 'deposit' and t.status = 'Completed' and t.created_at >= m0 - interval '11 months' group by 1),
      st as (select * from public.saving_status(b, null)),
      r as materialized (select who.*, coalesce(sav.balance, 0) as savings, coalesce(shr.n, 0) as shares, coalesce(shr.amount, 0) as share_amount, coalesce(lo.owed, 0) as owed, coalesce(lo.overdue, 0) as overdue,
          coalesce(lo.days, 0) as late_days, coalesce(dep.month, 0) as month, coalesce(dep.year, 0) as year, dep.last, coalesce(st.monthly, 0) as monthly, coalesce(st.behind, 0) as behind,
          case when coalesce(lo.overdue, 0) > 0 then 'loan' when coalesce(st.behind, 0) > 0 then 'saving' when coalesce(sav.balance, 0) = 0 then 'empty' else 'good' end as state
        from who left join sav on sav.member_id = who.id left join shr on shr.member_id = who.id left join lo on lo.member_id = who.id left join dep on dep.member_id = who.id left join st on st.member_id = who.id)
    select jsonb_build_object('today', d, 'cut', count(*) > 1000,
      'totals', jsonb_build_object('members', count(*), 'savings', coalesce(sum(r.savings), 0), 'average', coalesce(round(avg(r.savings), 2), 0), 'saved_members', count(*) filter (where r.month > 0), 'saved_month', coalesce(sum(r.month), 0),
        'planned', count(*) filter (where r.monthly > 0 or r.behind > 0), 'on_time', count(*) filter (where (r.monthly > 0 or r.behind > 0) and r.behind = 0), 'behind', coalesce(sum(r.behind), 0),
        'shares', coalesce(sum(r.shares), 0), 'share_amount', coalesce(sum(r.share_amount), 0), 'owed', coalesce(sum(r.owed), 0), 'borrowers', count(*) filter (where r.owed > 0), 'overdue', coalesce(sum(r.overdue), 0), 'late', count(*) filter (where r.overdue > 0)),
      'rows', coalesce((select jsonb_agg(to_jsonb(q) order by q.savings desc, q.full_name) from (select * from r order by r.savings desc, r.full_name limit 1000) q), '[]'),
      -- The balance at the end of a month is the balance of today without everything that was posted after it.
      'months', (select jsonb_agg(jsonb_build_object('at', g::date, 'savings', (select coalesce(sum(a.balance), 0) from public.accounts a where b is null or a.branch_id = b)
            - coalesce((select sum(t.balance_after - t.balance_before) from public.transactions t join public.accounts a on a.id = t.account_id
              where t.status = 'Completed' and (b is null or a.branch_id = b) and t.created_at >= (g + interval '1 month')::timestamp at time zone 'Africa/Addis_Ababa'), 0)) order by g)
        from generate_series(date_trunc('month', d)::timestamp - interval '11 months', date_trunc('month', d)::timestamp, interval '1 month') g))
    from r);
end; $$;

/* ---------- assistant: public product facts from the settings. No member, balance or payment can come out of this ---------- */
create or replace function public.assistant_facts()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; o public.org_settings%rowtype;
begin
  select * into me from public.current_active_profile();
  if not found then raise exception 'Sign in first' using errcode = '42501'; end if;
  select * into o from public.org_settings where id;
  return jsonb_build_object('role', me.role, 'name', o.name, 'phones', o.phones, 'email', o.email, 'share_price', o.share_price, 'min_shares', o.min_shares, 'savings_rates', o.savings_rates,
    'monthly_minimum', (select amount from public.saving_plans where member_id is null and starts_on <= public.business_today() order by starts_on desc limit 1),
    'share_rules', o.share_rules, 'time_deposit_months', o.time_deposit_months,
    'loans', coalesce((select jsonb_agg(jsonb_build_object('name', i.name, 'used_for', i.data->>'used_for', 'rate', i.data->>'rate', 'rate_women', i.data->>'rate_women') order by i.code)
      from public.register_items i where i.kind = 'loan_product' and i.status = 'Active' and i.data ? 'rate' and (me.role <> 'customer' or i.data->>'staff_only' is distinct from 'Yes')), '[]'));
end; $$;

revoke all on function public.payment_receipt(text), public.member_performance(uuid), public.assistant_facts() from public, anon;
grant execute on function public.payment_receipt(text), public.member_performance(uuid), public.assistant_facts() to authenticated;
