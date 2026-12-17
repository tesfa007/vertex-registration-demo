# Vertex-CBS Project Structure & Code Organization

## 1. Root HTML Entry Points
- `index.html` — Portal launcher (Customer Mobile App vs. Branch Staff CBS)
- `customer-registration.html` — Customer self-registration, payment gateway, & member dashboard
- `member-registration.html` — Branch Staff CBS Portal (Staff Officer, Branch Manager, Super Admin)
- `vertex-assistant.html` — System Guide & Role-Based Chatbot + Request Desk
- `supabase-test.html` — Read-only Supabase connection smoke test

## 2. Stylesheets (`assets/css/`)
- `customer-portal.css` — Customer mobile app & dashboard styles
- `branch-portal.css` — Branch Staff CBS layout, sidebar, & dashboard styles
- `branch-portal-addon.css` — Advanced filters, modals, & accessible button states
- `assistant.css` — Standalone chatbot & request desk styles

## 3. JavaScript Modules (`assets/js/`)
- `supabase-client.js` — Shared `window.vertexSupabase` client initialization
- `auth-rbac.js` — Supabase Auth login, session restoration, role/branch UI enforcement, & member persistence
- `customer-portal.js` — Customer onboarding, payment gateway, & mobile dashboard logic
- `branch-portal.js` — Staff CBS core dashboard, reports, finance, loan, & auditing UI
- `branch-portal-addon.js` — Member Management (Registration, Accounts, Shares, Suspension) & CSV export
- `assistant.js` — Role-based system navigator & support request handler

## 4. Database Migrations (`supabase/migrations/`)
- `202612140001_core_branches_profiles_members_kyc.sql` — `branches`, `profiles`, `role_permissions`, `members`, `kyc_documents`
- `202612140002_rls_policies.sql` — Granular RLS policies, `SECURITY DEFINER` triggers, & `EXECUTE` restrictions
- `202612160003_financial_ledger_and_rls.sql` — `accounts`, `shares`, `transactions`, `loans`, & atomic `post_financial_transaction` RPC

