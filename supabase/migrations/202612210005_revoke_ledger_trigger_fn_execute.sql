-- Migration 005: lock down the ledger trigger function.
-- prevent_ledger_mutation() is a SECURITY DEFINER trigger function. Trigger
-- functions fire from the trigger system and need no EXECUTE grant for callers,
-- so nobody should be able to call it through /rest/v1/rpc.
-- Idempotent: safe to re-run.

revoke execute on function public.prevent_ledger_mutation() from public, anon, authenticated;
