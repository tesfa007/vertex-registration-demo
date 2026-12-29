-- 1. A person can no longer change their own profile row directly. No screen does this:
--    names, staff codes and phones are changed by a Super Admin or by the functions of the system.
drop policy if exists "profiles_update_own_safe" on public.profiles;

-- 2. Indexes for the links that lists, reports and checks look up. They change no data.
create index if not exists idx_tx_branch on public.transactions(branch_id, created_at desc);
create index if not exists idx_tx_maker on public.transactions(maker_id) where maker_id is not null;
create index if not exists idx_tx_checker on public.transactions(checker_id) where checker_id is not null;
create index if not exists idx_loans_account on public.loans(account_id);
create index if not exists idx_loans_requested_by on public.loans(requested_by) where requested_by is not null;
create index if not exists idx_loans_collateral on public.loans(collateral_id) where collateral_id is not null;
create index if not exists idx_shares_account on public.shares(account_id);
create index if not exists idx_shares_request on public.shares(request_id) where request_id is not null;
create index if not exists idx_share_requests_account on public.share_requests(account_id);
create index if not exists idx_share_requests_to_account on public.share_requests(to_account_id) where to_account_id is not null;
create index if not exists idx_share_requests_to_member on public.share_requests(to_member_id) where to_member_id is not null;
create index if not exists idx_guarantees_member on public.loan_guarantees(member_id);
create index if not exists idx_guarantees_item on public.loan_guarantees(item_id) where item_id is not null;
create index if not exists idx_collections_account on public.loan_collections(account_id);
create index if not exists idx_collections_member on public.loan_collections(member_id);
create index if not exists idx_recoveries_member on public.collateral_recoveries(member_id);
create index if not exists idx_write_offs_member on public.loan_write_offs(member_id);
create index if not exists idx_write_offs_account on public.loan_write_offs(account_id);
create index if not exists idx_notices_account on public.payment_notices(account_id);
create index if not exists idx_notices_loan on public.payment_notices(loan_id) where loan_id is not null;
create index if not exists idx_notices_transaction on public.payment_notices(transaction_id) where transaction_id is not null;
create index if not exists idx_posting_lines_account on public.posting_lines(account_id);
create index if not exists idx_customer_messages_member on public.customer_messages(member_id);
create index if not exists idx_chat_threads_branch on public.chat_threads(branch_id);
create index if not exists idx_transfer_lines_from on public.transfer_file_lines(from_id);
create index if not exists idx_transfer_lines_to on public.transfer_file_lines(to_id);
create index if not exists idx_daily_reports_branch on public.daily_reports(branch_id);
