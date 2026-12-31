-- The profile of a member on one page: details, accounts, shares, loans, collateral, files and changes.
-- member_profile() also says what the signed-in person may change, so the page shows only buttons that work. Every change is still checked by its own function.
-- New here: other files of a member (contracts, letters, certificates), and property a member brings before there is a loan.
-- Idempotent: safe to re-run.

create table if not exists public.member_files (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members(id) on delete cascade,
  kind text not null check (kind in ('Contract', 'Letter', 'Certificate', 'Salary letter', 'Court or family paper', 'Tax paper', 'Property paper', 'Other')),
  title text not null check (length(btrim(title)) between 3 and 80),
  storage_path text not null unique,
  added_by uuid references public.profiles(id) on delete set null,
  added_at timestamptz not null default now(),
  -- A removed file is not shown any more, but it stays on record.
  removed_by uuid references public.profiles(id) on delete set null,
  removed_at timestamptz,
  removed_why text
);
create index if not exists idx_member_files_member on public.member_files(member_id) where removed_at is null;
create table if not exists public.member_collateral (
  item_id uuid primary key references public.register_items(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  added_by uuid references public.profiles(id) on delete set null default auth.uid(),
  added_at timestamptz not null default now()
);
create index if not exists idx_member_collateral_member on public.member_collateral(member_id);
do $$ declare t text; begin
  foreach t in array array['member_files', 'member_collateral'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
    execute format('drop trigger if exists trg_audit on public.%I', t);
  end loop;
end $$;
create trigger trg_audit after insert or update on public.member_files for each row execute function public.write_audit_log('Member file');
create index if not exists idx_audit_logs_record on public.audit_logs(record_id);

-- Papers are often PDF files. Pictures stay possible, and the size stays at 5 MB.
update storage.buckets set allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'] where id = 'member-docs';

/* ---------- who may do what ---------- */
create or replace function public.may_see_member(m public.members) returns boolean language sql stable security definer set search_path = public as $$
  select m.id is not null and (public.is_super_admin() or coalesce(m.branch_id = any(public.my_gm_branches()), false) or (m.branch_id = public.my_branch() and (public.has_permission('members.view_branch') or public.has_permission('audit.read_only'))));
$$;
create or replace function public.is_own_member(p_member uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members where id = p_member and user_id = auth.uid()) or exists (select 1 from public.staff_settings where user_id = auth.uid() and member_id = p_member);
$$;
create or replace function public.member_rights(m public.members) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s boolean := public.is_super_admin(); h boolean := coalesce(m.branch_id = public.my_branch(), false); o boolean := public.is_own_member(m.id); x boolean := m.left_at is null;
begin
  return jsonb_build_object(
    'edit', x and not o and (s or (h and public.has_permission('members.update_branch'))),
    'check', x and (s or (h and public.has_permission('kyc.verify_branch'))),
    'docs', x and (s or (h and (public.has_permission('members.create_branch') or public.has_permission('members.update_branch') or public.has_permission('kyc.verify_branch')))),
    'remove_file', s or (h and public.has_permission('members.update_branch')),
    'collateral', x and (s or (h and public.has_permission('loans.process_branch'))),
    'new_account', x and m.kyc_status = 'verified' and (s or (h and public.has_permission('members.create_branch'))),
    'account_status', s or (h and public.has_permission('branch.approve')),
    'account_end', public.may_decide_exit(m.branch_id),
    'deposit', x and (s or (h and public.has_permission('finance.deposit'))),
    'withdraw', x and (s or (h and public.has_permission('finance.withdrawal'))),
    'transfer', x and (s or (h and public.has_permission('finance.transfer'))),
    'loan', x and m.kyc_status = 'verified' and (s or (h and public.has_permission('loans.process_branch'))),
    'app', s or (h and public.has_permission('members.app_access')),
    'changes', s or (h and (public.has_permission('audit.read_only') or public.has_permission('branch.approve') or public.has_permission('members.update_branch'))));
end $$;

/* ---------- the page ---------- */
create or replace function public.member_profile(p_member uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.members%rowtype; v_bal boolean := public.balances_visible(); r jsonb; a jsonb;
begin
  perform public.require_staff();
  select * into m from public.members where id = p_member;
  if not public.may_see_member(m) then raise exception 'Your access does not include this member' using errcode = '42501'; end if;
  r := public.member_rights(m); a := coalesce(m.application, '{}');
  return jsonb_build_object('id', m.id, 'rights', r, 'own', public.is_own_member(m.id), 'balances', v_bal, 'name', m.full_name, 'number', m.member_number, 'kind', m.kind, 'status', m.kyc_status, 'to_check', m.app_opened_at is not null, 'left_at', m.left_at, 'left_how', m.left_how,
    'branch', (select name from public.branches where id = m.branch_id), 'channel', m.channel, 'joined', m.created_at, 'app', m.user_id is not null, 'by', (select full_name from public.profiles where id = m.registered_by),
    'phone', m.phone, 'gender', m.gender, 'born', m.date_of_birth, 'id_type', m.id_type, 'id_number', coalesce(m.fan, m.fin, m.id_number), 'occupation', m.occupation, 'city', m.city, 'subcity', m.subcity, 'woreda', m.woreda,
    'employer', (select i.full_name from public.members i where i.id = m.employer_id), 'institution', case when m.kind <> 'individual' then m.institution end,
    'more', jsonb_strip_nulls(jsonb_build_object('work', a->>'work', 'edu', a->>'edu', 'mar', a->>'mar', 'kebele', a->>'kebele', 'house', a->>'house', 'email', a->>'email', 'pobox', a->>'pobox', 'issue', a->>'issue', 'expiry', a->>'expiry',
      'sos', nullif(concat_ws(' ', a->>'efn', a->>'efa', a->>'egf'), ''), 'sos_phone', a->>'ephone', 'sos_city', a->>'ecity')),
    'heirs', case when jsonb_typeof(a->'heirs') = 'array' and jsonb_array_length(a->'heirs') > 0 then a->'heirs' when coalesce(m.nominee_name, 'Not given') <> 'Not given' then jsonb_build_array(jsonb_build_object('name', m.nominee_name, 'rel', m.nominee_relationship, 'phone', nullif(m.nominee_phone, 'Not given'))) else '[]' end,
    'accounts', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'number', c.account_number, 'category', c.category, 'type', c.account_type, 'status', c.status, 'rate', c.interest_rate, 'opened', c.created_at, 'matures', c.matures_on,
        'balance', case when v_bal then c.balance end, 'reserved', case when v_bal then c.reserved_fund end) order by c.status = 'Closed', c.created_at), '[]') from public.accounts c where c.member_id = m.id),
    'shares', (select coalesce(jsonb_agg(jsonb_build_object('count', s.shares_count, 'price', s.unit_price, 'total', s.total_amount, 'category', s.category, 'status', s.status, 'at', s.created_at) order by s.created_at desc), '[]') from public.shares s where s.member_id = m.id),
    'loans', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'number', public.loan_no(l), 'product', l.product_type, 'amount', l.principal, 'owed', case when l.status in ('Active', 'Written off') then l.outstanding_balance + public.loan_interest_due(l) + public.loan_penalty_due(l) else 0 end, 'status', l.status, 'at', l.created_at, 'months', l.term_months,
        'late', case when l.status = 'Active' then (public.loan_late(l)->>'days')::integer else 0 end) order by l.created_at desc), '[]') from public.loans l where l.member_id = m.id),
    'collateral', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'code', i.code, 'name', i.name, 'category', i.data->>'category', 'owner', i.data->>'owner', 'value', (i.data->>'estimated')::numeric, 'insurance', i.data->>'insurance', 'status', i.status,
        'loans', (select coalesce(jsonb_agg(distinct public.loan_no(l)), '[]') from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.item_id = i.id and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off'))) order by i.created_at desc), '[]')
      from public.register_items i where i.kind = 'collateral' and (exists (select 1 from public.member_collateral c where c.item_id = i.id and c.member_id = m.id) or exists (select 1 from public.loan_guarantees g where g.item_id = i.id and g.member_id = m.id) or exists (select 1 from public.loans l where l.collateral_id = i.id and l.member_id = m.id))),
    'guarantees', (select coalesce(jsonb_agg(jsonb_build_object('mine', g.member_id = m.id, 'kind', g.kind, 'loan_id', l.id, 'loan', public.loan_no(l), 'loan_status', l.status, 'who', case when g.kind = 'collateral' then coalesce(i.name, g.data->>'name', 'Collateral') when g.kind = 'own' then 'Own savings and shares' when g.member_id = m.id then q.full_name else b.full_name end, 'amount', g.amount, 'status', g.status, 'at', g.created_at) order by g.created_at desc), '[]')
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members b on b.id = g.member_id left join public.members q on q.id = g.guarantor_id left join public.register_items i on i.id = g.item_id where g.member_id = m.id or (g.guarantor_id = m.id and g.kind = 'member')),
    'docs', (select coalesce(jsonb_agg(jsonb_build_object('type', k.doc_type, 'path', k.storage_path, 'status', k.status, 'at', k.created_at) order by k.created_at desc), '[]') from public.kyc_documents k where k.member_id = m.id),
    'files', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'kind', f.kind, 'title', f.title, 'path', f.storage_path, 'at', f.added_at, 'by', p.full_name) order by f.added_at desc), '[]') from public.member_files f left join public.profiles p on p.id = f.added_by where f.member_id = m.id and f.removed_at is null),
    'changes', case when (r->>'changes')::boolean then (select coalesce(jsonb_agg(jsonb_build_object('at', q.at, 'who', q.actor_name, 'what', q.action, 'fields', (select coalesce(jsonb_agg(f), '[]') from (select f from jsonb_object_keys(q.changes) f order by 1 limit 12) y)) order by q.at desc), '[]')
      from (select * from public.audit_logs g where g.record_id = m.id::text or g.record_id in (select c.id::text from public.accounts c where c.member_id = m.id) or g.record_id in (select f.id::text from public.member_files f where f.member_id = m.id) order by g.at desc limit 60) q) end);
end $$;

-- What happened on one account in a period, with the balance before and after.
create or replace function public.account_statement(p_account uuid, p_from date default null, p_to date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare c public.accounts%rowtype; m public.members%rowtype; v_to date := coalesce(p_to, public.business_today()); v_from date := coalesce(p_from, (v_to - interval '3 months')::date); a timestamptz; z timestamptz; v_start numeric; v_rows jsonb; v_in numeric; v_out numeric; v_n integer;
begin
  perform public.require_staff();
  select * into c from public.accounts where id = p_account; select * into m from public.members where id = c.member_id;
  if not public.may_see_member(m) then raise exception 'Your access does not include this account' using errcode = '42501'; end if;
  if not public.balances_visible() then raise exception 'Balances are hidden for your access' using errcode = '42501'; end if;
  if v_from > v_to then raise exception 'The first date must be before the last date' using errcode = '22023'; end if;
  a := v_from::timestamp at time zone 'Africa/Addis_Ababa'; z := (v_to + 1)::timestamp at time zone 'Africa/Addis_Ababa';
  -- Counted back from the balance of today, so an entry for an earlier day is in its place too.
  select c.balance - coalesce(sum(balance_after - balance_before), 0) into v_start from public.transactions where account_id = c.id and status = 'Completed' and created_at >= a;
  with t as (select *, balance_after - balance_before as v from public.transactions where account_id = c.id and status = 'Completed' and created_at >= a and created_at < z),
    w as (select *, v_start + sum(v) over (order by created_at, tx_ref) as now from t)
  select coalesce((select jsonb_agg(jsonb_build_object('at', created_at, 'ref', tx_ref, 'type', tx_type, 'text', narration, 'channel', payment_gateway, 'in', case when v > 0 then v end, 'out', case when v < 0 then -v end, 'balance', now) order by created_at desc, tx_ref desc) from (select * from w order by created_at desc, tx_ref desc limit 1000) x), '[]'),
    coalesce(sum(v) filter (where v > 0), 0), coalesce(-sum(v) filter (where v < 0), 0), count(*) into v_rows, v_in, v_out, v_n from w;
  return jsonb_build_object('number', c.account_number, 'category', c.category, 'member', m.full_name, 'from', v_from, 'to', v_to, 'start', v_start, 'in', v_in, 'out', v_out, 'end', v_start + v_in - v_out, 'rows', v_rows, 'count', v_n);
end $$;

/* ---------- files ---------- */
create or replace function public.member_file_start(p_member uuid, p_ext text) returns text language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_path text;
begin
  select * into m from public.members where id = p_member;
  if not public.may_see_member(m) or not (public.member_rights(m)->>'docs')::boolean then raise exception 'Your access does not include adding files to this member' using errcode = '42501'; end if;
  if coalesce(p_ext, '') not in ('jpg', 'pdf') then raise exception 'Choose a picture or a PDF file' using errcode = '22023'; end if;
  if (select count(*) from public.member_files where member_id = m.id and removed_at is null) >= 100 then raise exception 'This member already has 100 files. Remove one first' using errcode = '22023'; end if;
  v_path := m.id || '/file-' || (extract(epoch from clock_timestamp()) * 1000)::bigint || '-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8) || '.' || p_ext;
  insert into public.member_doc_tickets(path, member_id, user_id, doc_type) values (v_path, m.id, auth.uid(), 'file');
  return v_path;
end $$;
create or replace function public.member_file_save(p_path text, p_kind text, p_title text) returns uuid language plpgsql security definer set search_path = public as $$
declare t public.member_doc_tickets%rowtype; v_id uuid;
begin
  if p_kind is null or p_kind not in ('Contract', 'Letter', 'Certificate', 'Salary letter', 'Court or family paper', 'Tax paper', 'Property paper', 'Other') then raise exception 'Choose the kind of file' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_title, ''))) not between 3 and 80 then raise exception 'Write what the file is, 3 to 80 characters' using errcode = '22023'; end if;
  if not exists (select 1 from storage.objects where bucket_id = 'member-docs' and name = p_path) then raise exception 'The file did not arrive. Choose it again' using errcode = '22023'; end if;
  delete from public.member_doc_tickets where path = p_path and doc_type = 'file' and user_id = auth.uid() and created_at > now() - interval '15 minutes' returning * into t;
  if t.path is null then raise exception 'This took too long. Choose the file again' using errcode = '22023'; end if;
  insert into public.member_files(member_id, kind, title, storage_path, added_by) values (t.member_id, p_kind, btrim(p_title), t.path, auth.uid()) returning id into v_id;
  return v_id;
end $$;
create or replace function public.member_file_remove(p_id uuid, p_why text) returns void language plpgsql security definer set search_path = public as $$
declare f public.member_files%rowtype; m public.members%rowtype;
begin
  select * into f from public.member_files where id = p_id for update; select * into m from public.members where id = f.member_id;
  if not public.may_see_member(m) or not (public.member_rights(m)->>'remove_file')::boolean then raise exception 'Your access does not include removing this file' using errcode = '42501'; end if;
  if f.removed_at is not null then raise exception 'This file is already removed' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_why, ''))) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  update public.member_files set removed_by = auth.uid(), removed_at = now(), removed_why = btrim(p_why) where id = f.id;
end $$;

/* ---------- collateral of a member, also before there is a loan ---------- */
create or replace function public.save_member_collateral(p_member uuid, p_item uuid, p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_id uuid; d jsonb;
begin
  select * into m from public.members where id = p_member;
  if not public.may_see_member(m) or not (public.member_rights(m)->>'collateral')::boolean then raise exception 'Your access does not include collateral of this member' using errcode = '42501'; end if;
  if p_item is not null and not exists (select 1 from public.member_collateral where item_id = p_item and member_id = m.id) then raise exception 'Change this collateral under Loan, Collateral Management' using errcode = '22023'; end if;
  if not exists (select 1 from public.register_items where kind = 'collateral_category' and status = 'Active' and code <> 'GT01' and name = p->>'category') then raise exception 'Choose the kind of collateral' using errcode = '22023'; end if;
  if p_item is not null and exists (select 1 from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.item_id = p_item and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off')) and (p->>'estimated')::numeric < (select (data->>'estimated')::numeric from public.register_items where id = p_item) then
    raise exception 'This collateral covers an open loan, so its value cannot be lowered here' using errcode = '22023'; end if;
  d := jsonb_build_object('name', p->>'name', 'category', p->>'category', 'owner', p->>'owner', 'estimated', p->>'estimated', 'insurance', p->>'insurance', 'branch_id', m.branch_id);
  if p_item is null then d := d || jsonb_build_object('code', 'COL-' || upper(substr(gen_random_uuid()::text, 1, 8))); end if;
  v_id := public.save_register_item(p_item, 'collateral', d);
  insert into public.member_collateral(item_id, member_id) values (v_id, m.id) on conflict (item_id) do nothing;
  return v_id;
end $$;

revoke all on function public.may_see_member(public.members), public.is_own_member(uuid), public.member_rights(public.members), public.member_profile(uuid), public.account_statement(uuid, date, date), public.member_file_start(uuid, text), public.member_file_save(text, text, text), public.member_file_remove(uuid, text), public.save_member_collateral(uuid, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.member_profile(uuid), public.account_statement(uuid, date, date), public.member_file_start(uuid, text), public.member_file_save(text, text, text), public.member_file_remove(uuid, text), public.save_member_collateral(uuid, uuid, jsonb) to authenticated;
