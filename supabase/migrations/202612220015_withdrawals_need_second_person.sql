-- Every withdrawal must start as Pending (request_withdrawal) and be completed by a different
-- person (review_pending_transaction). Before this, post_financial_transaction(..., 'withdrawal', ...)
-- could be called directly and completed a withdrawal with no second approval.
-- Idempotent: safe to re-run.
create or replace function public.enforce_withdrawal_second_person()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.tx_type = 'withdrawal' and new.status <> 'Pending' then
    raise exception 'Withdrawals must be requested and then authorized by a second officer'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke execute on function public.enforce_withdrawal_second_person() from public, anon, authenticated;

drop trigger if exists trg_withdrawal_second_person on public.transactions;
create trigger trg_withdrawal_second_person
  before insert on public.transactions
  for each row execute function public.enforce_withdrawal_second_person();
