-- pgcrypto lives in the "extensions" schema, so digest() was not found by these functions
-- (their search_path was only "public"). Deposits, withdrawals, transfers, share approval and
-- loan disbursement all failed with "function digest(text, unknown) does not exist".
alter function public.post_financial_transaction(text,uuid,text,numeric,text,text) set search_path = public, extensions;
alter function public.transfer_between_accounts(text,uuid,uuid,numeric) set search_path = public, extensions;
alter function public.disburse_approved_loan(text,uuid,text) set search_path = public, extensions;
alter function public.request_withdrawal(text,uuid,numeric,text,text) set search_path = public, extensions;
alter function public.review_share(uuid,text) set search_path = public, extensions;
