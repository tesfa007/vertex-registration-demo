-- Migration 006: table privileges for members and kyc_documents.
-- RLS policies on these tables already exist (members_*_scoped, kyc_docs_*_scoped)
-- but the `authenticated` role had no table-level privileges, so every
-- browser read/insert/update failed with "permission denied". RLS still decides
-- which rows each user can see or change. No DELETE and no anon access is granted.
-- Idempotent: safe to re-run.

grant select, insert, update on public.members to authenticated;
grant select, insert, update on public.kyc_documents to authenticated;
