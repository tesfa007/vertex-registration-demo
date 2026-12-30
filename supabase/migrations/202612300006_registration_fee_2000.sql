-- The registration fee is ETB 2,000 (decision of Vertex). It stays a setting in Admin, Transactions.
-- Only the old value is replaced, so a fee that was chosen later is kept. People who already applied keep the fee of their application.
alter table public.org_settings alter column registration_fee set default 2000;
update public.org_settings set registration_fee = 2000, updated_at = now() where registration_fee = 200;
