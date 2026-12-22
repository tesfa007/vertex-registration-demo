-- Enforce the approval limits saved on staff (employee_limits), which nothing checked before.
-- A personal limit above 0 is used as is. If it is blank or 0, the institution's
-- 'default_high_value' threshold (approval_policies, 50,000 ETB) applies. Super Admin has no limit.
-- Covers withdrawal/transaction authorization, share approval and committee "approve" votes.
-- Rejecting is never limited. Idempotent: safe to re-run.
create or replace function public.assert_within_approval_limit(p_kind text, p_amount numeric)
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_limit numeric(14,2);
begin
  if auth.uid() is null or public.is_super_admin() then
    return;
  end if;
  select case when p_kind = 'loan' then loan_approval_limit else tx_approval_limit end
    into v_limit from public.employee_limits where user_id = auth.uid();
  if coalesce(v_limit, 0) = 0 then
    select threshold_amount into v_limit from public.approval_policies where policy_key = 'default_high_value';
    v_limit := coalesce(v_limit, 50000);
  end if;
  if p_amount > v_limit then
    raise exception 'ETB % is above your approval limit of ETB %', p_amount, v_limit using errcode = '42501';
  end if;
end;
$$;

create or replace function public.enforce_approval_limit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_table_name = 'transactions' then
    if old.status = 'Pending' and new.status = 'Completed' then
      perform public.assert_within_approval_limit('tx', new.amount);
    end if;
  elsif tg_table_name = 'shares' then
    if old.status = 'Pending' and new.status = 'Verified' then
      -- total_amount is a generated column, so read it from the stored row.
      perform public.assert_within_approval_limit('tx', old.total_amount);
    end if;
  elsif tg_table_name = 'loan_committee_votes' then
    if new.vote = 'approve' then
      perform public.assert_within_approval_limit('loan',
        (select principal from public.loans where id = new.loan_id));
    end if;
  end if;
  return new;
end;
$$;

revoke execute on function public.assert_within_approval_limit(text, numeric) from public, anon, authenticated;
revoke execute on function public.enforce_approval_limit() from public, anon, authenticated;

drop trigger if exists trg_tx_approval_limit on public.transactions;
create trigger trg_tx_approval_limit before update on public.transactions
  for each row execute function public.enforce_approval_limit();

drop trigger if exists trg_share_approval_limit on public.shares;
create trigger trg_share_approval_limit before update on public.shares
  for each row execute function public.enforce_approval_limit();

drop trigger if exists trg_loan_vote_limit on public.loan_committee_votes;
create trigger trg_loan_vote_limit before insert on public.loan_committee_votes
  for each row execute function public.enforce_approval_limit();
