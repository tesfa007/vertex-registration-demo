-- The branch manager can enter loan applications, record repayments and pay out approved loans, in the own branch only.
insert into public.role_permissions(role, permission) values ('branch_manager', 'loans.process_branch'), ('branch_manager', 'finance.disburse_loan')
on conflict do nothing;

-- One person can now hold both rights, so whoever entered an application cannot pay it out. Votes on one's own application are already refused.
create or replace function public.check_loan_payer()
returns trigger language plpgsql security definer set search_path = public as $$
declare l public.loans%rowtype;
begin
  if auth.uid() is null or public.is_super_admin() or not exists (select 1 from public.profiles where id = auth.uid() and role <> 'customer') then return new; end if;
  select * into l from public.loans where id = new.loan_id;
  if l.requested_by = auth.uid() then raise exception 'You entered this loan application, so another person must pay it out' using errcode = '42501'; end if;
  if exists (select 1 from public.members where id = l.member_id and user_id = auth.uid()) or exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id = l.member_id) then
    raise exception 'This is your own loan, so another person must pay it out' using errcode = '42501';
  end if;
  return new;
end; $$;
revoke all on function public.check_loan_payer() from public, anon, authenticated;
drop trigger if exists trg_check_loan_payer on public.loan_payouts;
create trigger trg_check_loan_payer before insert on public.loan_payouts for each row execute function public.check_loan_payer();
