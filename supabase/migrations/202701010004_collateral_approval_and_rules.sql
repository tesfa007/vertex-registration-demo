-- Collateral is approved by people who are responsible, its papers must be there before a loan is approved,
-- and the Head Office sets the limits for all branches.
--   * Branch Manager: approves collateral of the own branch up to a value. General Manager: any value, and exceptions.
--   * Head Office (right collateral.rules) or Super Admin: needed papers, kinds and number of files, amounts.

/* ---------- rules and rights ---------- */
-- papers: stop or warn. manager_max: the largest value a Branch Manager approves. waive: who may allow a missing paper.
-- files: both, pdf or picture. pages and mb: for one paper. common: papers of every type. owner_letter: when the owner is another person.
alter table public.org_settings add column if not exists collateral_rules jsonb not null default
  '{"papers": "stop", "manager_max": 1000000, "waive": "gm", "files": "both", "pages": 10, "mb": 5, "common": "ID of the owner, front\nID of the owner, back", "owner_letter": true}';
do $$ begin
  if not exists (select 1 from public.permission_catalog where permission = 'collateral.approve') then
    insert into public.permission_catalog (permission, module, label, sort) values
      ('collateral.approve', 'Loan', 'Approve collateral of the branch', 44), ('collateral.rules', 'Loan', 'Set the collateral rules (Head Office only)', 45);
    insert into public.role_permissions (role, permission) values ('branch_manager', 'collateral.approve') on conflict do nothing;
    insert into public.user_group_permissions (group_id, permission) select distinct group_id, 'collateral.approve' from public.user_group_permissions where permission = 'branch.approve' on conflict do nothing;
    -- This paper is only needed for married people.
    update public.register_items set data = data || jsonb_build_object('papers', E'Salary letter\nEmployment letter', 'papers_more', 'Agreement of the husband or wife')
      where kind = 'collateral_category' and code = 'GT02' and data->>'papers' = E'Salary letter\nEmployment letter\nAgreement of the husband or wife';
  end if;
end $$;
create or replace function public.may_set_collateral_rules() returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or (public.has_permission('collateral.rules') and exists (select 1 from public.branches where id = public.my_branch() and office_type = 'Head Office'));
$$;
create or replace function public.may_approve_collateral(p_branch uuid, p_value numeric) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or coalesce(p_branch = any(public.my_gm_branches()), false)
    or coalesce(p_branch = public.my_branch() and public.has_permission('collateral.approve') and p_value <= (select (collateral_rules->>'manager_max')::numeric from public.org_settings where id), false);
$$;
create or replace function public.may_waive_papers(p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select case (select collateral_rules->>'waive' from public.org_settings where id) when 'nobody' then false
    when 'manager' then public.is_super_admin() or coalesce(p_branch = any(public.my_gm_branches()), false) or coalesce(p_branch = public.my_branch() and public.has_permission('collateral.approve'), false)
    else public.is_super_admin() or coalesce(p_branch = any(public.my_gm_branches()), false) end;
$$;

/* ---------- the approval of each collateral ---------- */
create table if not exists public.collateral_checks (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null unique references public.register_items(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete set null,
  code text,
  status text not null default 'Waiting' check (status in ('Waiting', 'Approved', 'Refused')),
  asked_by uuid references public.profiles(id) on delete set null,
  asked_at timestamptz not null default now(),
  told boolean not null default false,
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  note text,
  -- Papers that the loan may go on without, and who allowed it.
  waived jsonb not null default '[]',
  waived_by uuid references public.profiles(id) on delete set null,
  waived_at timestamptz,
  waive_note text
);
create index if not exists idx_collateral_checks_waiting on public.collateral_checks(branch_id) where status = 'Waiting';
alter table public.collateral_checks enable row level security;
revoke all on public.collateral_checks from public, anon, authenticated;
grant select, insert, update, delete on public.collateral_checks to service_role;
drop trigger if exists trg_audit on public.collateral_checks;
create trigger trg_audit after insert or update on public.collateral_checks for each row execute function public.write_audit_log('Approval of collateral');

-- Collateral of loans that already run was accepted under the old rules. Everything else is approved now.
insert into public.collateral_checks(item_id, branch_id, code, status, asked_by, asked_at, decided_at, note)
select i.id, i.branch_id, i.code, case when u.yes then 'Approved' else 'Waiting' end, i.created_by, i.created_at, case when u.yes then now() end, case when u.yes then 'Accepted before this rule' end
from public.register_items i cross join lateral (select exists (select 1 from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.item_id = i.id and g.status = 'Accepted' and l.status in ('Active', 'Written off')) as yes) u
where i.kind = 'collateral' on conflict (item_id) do nothing;

/* ---------- papers ---------- */
create or replace function public.paper_lines(p text) returns jsonb language sql immutable set search_path = public as $$
  select coalesce(jsonb_agg(x order by n), '[]') from (select btrim(v) as x, min(o) as n from regexp_split_to_table(coalesce(p, ''), '\n') with ordinality t(v, o) where btrim(v) <> '' group by 1) q;
$$;
-- Every paper that can be added to a type, the needed ones first.
create or replace function public.collateral_papers(p_category text) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by n), '[]') from (select x, min(n) as n from (
    select x, 1000 + o as n from public.register_items c, jsonb_array_elements_text(public.paper_lines(c.data->>'papers')) with ordinality t(x, o) where c.kind = 'collateral_category' and c.name = p_category
    union all select x, 2000 + o from public.org_settings s, jsonb_array_elements_text(public.paper_lines(s.collateral_rules->>'common')) with ordinality t(x, o) where s.id
    union all select 'Letter of the owner', 3000 from public.org_settings s where s.id and (s.collateral_rules->>'owner_letter')::boolean
    union all select x, 4000 + o from public.register_items c, jsonb_array_elements_text(public.paper_lines(c.data->>'papers_more')) with ordinality t(x, o) where c.kind = 'collateral_category' and c.name = p_category) a group by x) b;
$$;
create or replace function public.collateral_needed(i public.register_items) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by n), '[]') from (select x, min(n) as n from (
    select x, 1000 + o as n from public.register_items c, jsonb_array_elements_text(public.paper_lines(c.data->>'papers')) with ordinality t(x, o) where c.kind = 'collateral_category' and c.name = i.data->>'category'
    union all select x, 2000 + o from public.org_settings s, jsonb_array_elements_text(public.paper_lines(s.collateral_rules->>'common')) with ordinality t(x, o) where s.id
    union all select 'Letter of the owner', 3000 from public.org_settings s join public.members m on m.id = nullif(i.data->>'member_id', '')::uuid
      where s.id and (s.collateral_rules->>'owner_letter')::boolean and lower(regexp_replace(btrim(coalesce(i.data->>'owner', '')), '\s+', ' ', 'g')) <> lower(regexp_replace(btrim(m.full_name), '\s+', ' ', 'g'))) a group by x) b;
$$;
-- What is still missing, without the papers that an exception covers.
create or replace function public.collateral_missing(i public.register_items) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by n), '[]') from jsonb_array_elements_text(public.collateral_needed(i)) with ordinality t(x, n)
  where not exists (select 1 from public.member_files f where f.item_id = i.id and f.removed_at is null and f.paper = x)
    and not coalesce((select c.waived ? x from public.collateral_checks c where c.item_id = i.id), false);
$$;
create or replace function public.collateral_state(i public.register_items) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare c public.collateral_checks%rowtype; v_miss jsonb := public.collateral_missing(i); v_value numeric := coalesce((i.data->>'estimated')::numeric, 0); r jsonb := (select collateral_rules from public.org_settings where id); v_mine boolean;
begin
  select * into c from public.collateral_checks where item_id = i.id;
  v_mine := coalesce(c.asked_by = public.second_person(), false) or coalesce(public.own_loan(nullif(i.data->>'member_id', '')::uuid), false);
  return jsonb_build_object('status', coalesce(c.status, 'Waiting'), 'needed', public.collateral_needed(i), 'missing', v_miss, 'stops', r->>'papers' = 'stop', 'ready', v_miss = '[]' or r->>'papers' <> 'stop',
    'by', (select full_name from public.profiles where id = c.decided_by), 'at', c.decided_at, 'note', c.note, 'asked_by', (select full_name from public.profiles where id = c.asked_by),
    'waived', coalesce(c.waived, '[]'), 'waive_note', c.waive_note, 'waived_by', (select full_name from public.profiles where id = c.waived_by),
    'who', case when v_value <= (r->>'manager_max')::numeric then 'Branch Manager' else 'General Manager' end, 'mine', v_mine,
    'can_review', i.status = 'Active' and coalesce(c.status, 'Waiting') = 'Waiting' and not v_mine and public.may_approve_collateral(i.branch_id, v_value),
    'can_waive', i.status = 'Active' and not v_mine and public.may_waive_papers(i.branch_id));
end $$;

/* ---------- what stops a loan ---------- */
-- p_stop: only what stops it. Without it also papers that are only a warning.
create or replace function public.loan_collateral_notes(p_loan uuid, p_stop boolean) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare i public.register_items%rowtype; s jsonb; n jsonb := '[]'; v_name text;
begin
  for i in select r.* from public.loan_guarantees g join public.register_items r on r.id = g.item_id where g.loan_id = p_loan and g.kind = 'collateral' and g.status = 'Accepted' order by r.code loop
    s := public.collateral_state(i); v_name := 'Collateral ' || i.name || ' (' || i.code || ')';
    if s->'missing' <> '[]' and ((s->>'stops')::boolean or not p_stop) then
      n := n || to_jsonb(v_name || ': papers are missing: ' || (select string_agg(x, '; ') from jsonb_array_elements_text(s->'missing') x));
    end if;
    if s->>'status' = 'Refused' then n := n || to_jsonb(v_name || ' was refused. ' || coalesce(s->>'note', ''));
    elsif s->>'status' = 'Waiting' then n := n || to_jsonb(v_name || ' waits for the approval of the ' || (s->>'who')); end if;
  end loop;
  return n;
end $$;
create or replace function public.loan_collateral_ready(p_loan uuid) returns void language plpgsql stable security definer set search_path = public as $$
declare n jsonb := public.loan_collateral_notes(p_loan, true);
begin
  if n <> '[]' then raise exception 'This loan cannot be approved yet. %', (select string_agg(x, '. ') from jsonb_array_elements_text(n) x) using errcode = '22023'; end if;
end $$;

/* ---------- asking, approving, exceptions ---------- */
create or replace function public.tell_collateral_approvers(p_item uuid) returns void language plpgsql security definer set search_path = public as $$
declare i public.register_items%rowtype; s jsonb; v_to uuid[];
begin
  select * into i from public.register_items where id = p_item; s := public.collateral_state(i);
  if i.status <> 'Active' or s->>'status' <> 'Waiting' or not (s->>'ready')::boolean then return; end if;
  update public.collateral_checks set told = true where item_id = p_item and not told; if not found then return; end if;
  v_to := case when s->>'who' = 'Branch Manager' then public.staff_who_can('collateral.approve', i.branch_id) else array[public.general_manager_of(i.branch_id)] end;
  perform public.notify_users(v_to, 'waiting_loan', 'Collateral to approve', i.name || ' (' || i.code || '), ETB ' || to_char((i.data->>'estimated')::numeric, 'FM999,999,999,990.00') || '. Open Loan, Collateral Management.', i.id);
end $$;
-- New collateral, or a change of what it is or what it is worth, needs an approval.
create or replace function public.collateral_needs_check() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and new.name = old.name and new.data->'category' is not distinct from old.data->'category' and new.data->'estimated' is not distinct from old.data->'estimated'
    and new.data->'owner' is not distinct from old.data->'owner' and new.data->'details' is not distinct from old.data->'details' then return null; end if;
  insert into public.collateral_checks(item_id, branch_id, code, asked_by) values (new.id, new.branch_id, new.code, auth.uid())
  on conflict (item_id) do update set status = 'Waiting', asked_by = auth.uid(), asked_at = now(), told = false, decided_by = null, decided_at = null, note = null,
    waived = case when tg_op = 'UPDATE' and new.data->'category' is distinct from old.data->'category' then '[]' else public.collateral_checks.waived end;
  perform public.tell_collateral_approvers(new.id);
  return null;
end $$;
drop trigger if exists trg_collateral_check on public.register_items;
create trigger trg_collateral_check after insert or update on public.register_items for each row when (new.kind = 'collateral') execute function public.collateral_needs_check();

create or replace function public.review_collateral(p_item uuid, p_yes boolean, p_note text default null) returns text language plpgsql security definer set search_path = public as $$
declare i public.register_items%rowtype; c public.collateral_checks%rowtype; s jsonb; v_note text := btrim(coalesce(p_note, '')); v_value numeric;
begin
  perform public.require_staff();
  select * into i from public.register_items where id = p_item and kind = 'collateral' for update; v_value := coalesce((i.data->>'estimated')::numeric, 0);
  if i.id is null or not (public.may_approve_collateral(i.branch_id, v_value) or public.may_approve_collateral(i.branch_id, 0)) then raise exception 'Your access does not include approving this collateral' using errcode = '42501'; end if;
  if not public.may_approve_collateral(i.branch_id, v_value) then raise exception 'The General Manager approves collateral above ETB %', to_char((select (collateral_rules->>'manager_max')::numeric from public.org_settings where id), 'FM999,999,999,990') using errcode = '42501'; end if;
  select * into c from public.collateral_checks where item_id = i.id for update;
  if c.asked_by = public.second_person() then raise exception 'You entered this collateral, so another person must decide' using errcode = '42501'; end if;
  if nullif(i.data->>'member_id', '') is not null then perform public.not_my_guarantee(array[(i.data->>'member_id')::uuid]); end if;
  if p_yes is null then raise exception 'Approve or refuse the collateral' using errcode = '22023'; end if;
  if i.status <> 'Active' then raise exception 'This collateral is switched off' using errcode = '22023'; end if;
  if c.status <> 'Waiting' then raise exception 'This collateral is already decided' using errcode = '22023'; end if;
  if length(v_note) > 300 or (not p_yes and length(v_note) < 5) then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  s := public.collateral_state(i);
  if p_yes and not (s->>'ready')::boolean then raise exception 'Papers are missing: %', (select string_agg(x, '; ') from jsonb_array_elements_text(s->'missing') x) using errcode = '22023'; end if;
  update public.collateral_checks set status = case when p_yes then 'Approved' else 'Refused' end, decided_by = auth.uid(), decided_at = now(), note = nullif(v_note, '') where id = c.id;
  perform public.notify_users(array[c.asked_by], 'result', case when p_yes then 'Collateral approved' else 'Collateral refused' end, i.name || ' (' || i.code || ')' || case when v_note <> '' then '. ' || v_note else '' end, i.id);
  return case when p_yes then 'Approved' else 'Refused' end;
end $$;
-- The list replaces the one from before. An empty list takes the exception back.
create or replace function public.waive_collateral_papers(p_item uuid, p_papers jsonb, p_note text) returns void language plpgsql security definer set search_path = public as $$
declare i public.register_items%rowtype; c public.collateral_checks%rowtype; v_note text := btrim(coalesce(p_note, '')); v_need jsonb; x text;
begin
  perform public.require_staff();
  select * into i from public.register_items where id = p_item and kind = 'collateral' for update;
  if i.id is null or not public.may_waive_papers(i.branch_id) then raise exception 'Your access does not include exceptions for missing papers' using errcode = '42501'; end if;
  select * into c from public.collateral_checks where item_id = i.id for update;
  if c.asked_by = public.second_person() then raise exception 'You entered this collateral, so another person must decide' using errcode = '42501'; end if;
  if nullif(i.data->>'member_id', '') is not null then perform public.not_my_guarantee(array[(i.data->>'member_id')::uuid]); end if;
  if jsonb_typeof(coalesce(p_papers, 'null')) <> 'array' then raise exception 'Choose the papers' using errcode = '22023'; end if;
  if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 to 300 characters' using errcode = '22023'; end if;
  v_need := public.collateral_needed(i);
  for x in select jsonb_array_elements_text(p_papers) loop if not v_need ? x then raise exception 'This paper is not needed: %', left(x, 80) using errcode = '22023'; end if; end loop;
  update public.collateral_checks set waived = p_papers, waived_by = auth.uid(), waived_at = now(), waive_note = v_note where id = c.id;
  perform public.notify_users(array[c.asked_by], 'result', 'Exception for missing papers', i.name || ' (' || i.code || '). ' || v_note, i.id);
  perform public.tell_collateral_approvers(i.id);
end $$;

/* ---------- the rules of the Head Office ---------- */
create or replace function public.collateral_rules_page() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_staff();
  return jsonb_build_object('can', public.may_set_collateral_rules(), 'rules', (select collateral_rules from public.org_settings where id),
    'types', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'code', code, 'name', name, 'status', status, 'papers', coalesce(data->>'papers', ''), 'papers_more', coalesce(data->>'papers_more', ''), 'max_ltv', coalesce((data->>'max_ltv')::numeric, 100), 'max_loan', (data->>'max_loan')::numeric) order by code), '[]')
      from public.register_items where kind = 'collateral_category' and code <> 'GT01'));
end $$;
create or replace function public.check_paper_lines(p text) returns text language plpgsql immutable set search_path = public as $$
declare v jsonb := public.paper_lines(p); x text;
begin
  if jsonb_array_length(v) > 15 then raise exception 'Up to 15 papers in one list' using errcode = '22023'; end if;
  for x in select jsonb_array_elements_text(v) loop if length(x) not between 3 and 80 or x = 'Other paper' then raise exception 'The name of a paper has 3 to 80 characters' using errcode = '22023'; end if; end loop;
  return coalesce((select string_agg(y, E'\n' order by n) from jsonb_array_elements_text(v) with ordinality t(y, n)), '');
end $$;
create or replace function public.save_collateral_rules(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.require_staff();
  if not public.may_set_collateral_rules() then raise exception 'Only the Head Office can change these rules' using errcode = '42501'; end if;
  if coalesce(p->>'papers', '') not in ('stop', 'warn') or coalesce(p->>'waive', '') not in ('nobody', 'gm', 'manager') or coalesce(p->>'files', '') not in ('both', 'pdf', 'picture') or coalesce(p->>'owner_letter', '') not in ('true', 'false') then raise exception 'Choose one of the answers' using errcode = '22023'; end if;
  if coalesce(p->>'manager_max', '') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception 'Enter the amount in ETB' using errcode = '22023'; end if;
  if coalesce(p->>'pages', '') !~ '^[0-9]{1,2}$' or (p->>'pages')::integer not between 1 and 20 then raise exception 'One paper can have 1 to 20 files' using errcode = '22023'; end if;
  if coalesce(p->>'mb', '') !~ '^[1-5]$' then raise exception 'A file can have 1 to 5 MB' using errcode = '22023'; end if;
  update public.org_settings set collateral_rules = jsonb_build_object('papers', p->>'papers', 'manager_max', (p->>'manager_max')::numeric, 'waive', p->>'waive', 'files', p->>'files', 'pages', (p->>'pages')::integer, 'mb', (p->>'mb')::integer,
    'common', public.check_paper_lines(p->>'common'), 'owner_letter', (p->>'owner_letter')::boolean), updated_by = auth.uid(), updated_at = now() where id;
end $$;
create or replace function public.save_collateral_type(p_id uuid, p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare d jsonb;
begin
  perform public.require_staff();
  if not public.may_set_collateral_rules() then raise exception 'Only the Head Office can change these rules' using errcode = '42501'; end if;
  if coalesce(p->>'max_ltv', '') !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$' or (p->>'max_ltv')::numeric not between 1 and 100 then raise exception 'The largest loan is 1 to 100 percent of the value' using errcode = '22023'; end if;
  if coalesce(p->>'max_loan', '') <> '' and (p->>'max_loan' !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' or (p->>'max_loan')::numeric <= 0) then raise exception 'Enter the largest loan in ETB, or leave it empty' using errcode = '22023'; end if;
  d := jsonb_build_object('max_ltv', (p->>'max_ltv')::numeric, 'papers', public.check_paper_lines(p->>'papers'), 'papers_more', public.check_paper_lines(p->>'papers_more'));
  if coalesce(p->>'max_loan', '') <> '' then d := d || jsonb_build_object('max_loan', (p->>'max_loan')::numeric); end if;
  update public.register_items set data = (data - 'max_loan') || d, updated_by = auth.uid(), updated_at = now() where id = p_id and kind = 'collateral_category' and code <> 'GT01';
  if not found then raise exception 'This type was not found' using errcode = '22023'; end if;
end $$;

/* ---------- the parts that existed ---------- */
create or replace function public.member_file_save(p_path text, p_kind text, p_title text, p_item uuid default null, p_paper text default null) returns uuid language plpgsql security definer set search_path = public as $$
declare t public.member_doc_tickets%rowtype; r jsonb := (select collateral_rules from public.org_settings where id); m public.members%rowtype; i public.register_items%rowtype; v_id uuid;
begin
  if p_item is null and (p_kind is null or p_kind not in ('Contract', 'Letter', 'Certificate', 'Salary letter', 'Court or family paper', 'Tax paper', 'Property paper', 'Other', 'Loan application', 'Employment letter', 'Proof of income', 'Guarantor ID, front', 'Guarantor ID, back', 'Guarantor letter', 'Marriage certificate', 'Photo of house or business')) then raise exception 'Choose the kind of file' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_title, ''))) not between 3 and 80 then raise exception 'Write what the file is, 3 to 80 characters' using errcode = '22023'; end if;
  if not exists (select 1 from storage.objects where bucket_id = 'member-docs' and name = p_path) then raise exception 'The file did not arrive. Choose it again' using errcode = '22023'; end if;
  delete from public.member_doc_tickets where path = p_path and doc_type = 'file' and user_id = auth.uid() and created_at > now() - interval '15 minutes' returning * into t;
  if t.path is null then raise exception 'This took too long. Choose the file again' using errcode = '22023'; end if;
  select * into m from public.members where id = t.member_id;
  if not public.may_see_member(m) or not (public.member_rights(m)->>case when p_item is null then 'docs' else 'collateral' end)::boolean then raise exception 'Your access does not include this kind of file' using errcode = '42501'; end if;
  if p_item is not null then
    select * into i from public.register_items where id = p_item and kind = 'collateral';
    if not found or not public.is_collateral_of(i, m.id) then raise exception 'This collateral belongs to another member' using errcode = '22023'; end if;
    if p_paper is null or not (public.collateral_papers(i.data->>'category') || '["Other paper"]'::jsonb) ? p_paper then raise exception 'Choose which paper this is' using errcode = '22023'; end if;
    if (r->>'files' = 'pdf' and p_path !~ '\.pdf$') or (r->>'files' = 'picture' and p_path ~ '\.pdf$') then raise exception 'The Head Office allows only % for collateral', case when r->>'files' = 'pdf' then 'PDF files' else 'pictures' end using errcode = '22023'; end if;
    if (select count(*) from public.member_files where item_id = p_item and paper = p_paper and removed_at is null) >= (r->>'pages')::integer then raise exception 'One paper can have up to % files', r->>'pages' using errcode = '22023'; end if;
    if coalesce((select (metadata->>'size')::bigint from storage.objects where bucket_id = 'member-docs' and name = p_path), 0) > (r->>'mb')::bigint * 1048576 then raise exception 'A file can have up to % MB', r->>'mb' using errcode = '22023'; end if;
  end if;
  insert into public.member_files(member_id, kind, title, storage_path, added_by, item_id, paper)
  values (t.member_id, case when p_item is null then p_kind else 'Collateral paper' end, btrim(p_title), t.path, auth.uid(), p_item, case when p_item is not null then p_paper end) returning id into v_id;
  if p_item is not null then perform public.tell_collateral_approvers(p_item); end if;
  return v_id;
end $$;

create or replace function public.keep_policy_at_decision() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'Approved' then perform public.loan_collateral_ready(new.id); end if;
  new.policy_notes := public.loan_policy_now(old);
  if new.status = 'Approved' and jsonb_array_length(new.policy_notes) > 0 and (select loan_policy_strict from public.org_settings where id) then
    raise exception 'The loan policy does not allow this loan. %', (select string_agg(x, '. ') from jsonb_array_elements_text(new.policy_notes) x) using errcode = '22023'; end if;
  return new;
end $$;

CREATE OR REPLACE FUNCTION public.cast_loan_committee_vote(p_loan_id uuid, p_vote text, p_comment text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_loan public.loans%rowtype;
  v_quorum integer;
  v_approves integer;
  v_rejects integer;
begin
  if p_vote not in ('approve', 'reject', 'abstain') then
    raise exception 'Invalid vote' using errcode = '22023';
  end if;
  if not (public.is_super_admin() or exists (select 1 from public.committee_members where user_id = auth.uid() and is_active = true)) then
    raise exception 'Only active Loan Approval Committee members can vote' using errcode = '42501';
  end if;

  select * into v_loan from public.loans where id = p_loan_id for update;
  if not found or v_loan.status <> 'Pending' then
    raise exception 'Loan application is not pending committee review';
  end if;
  if v_loan.product_type = 'Instant Credit' and v_loan.from_app then raise exception 'Instant credit is approved by the branch and a Super Admin, under Customer Loan Requests' using errcode = '22023'; end if;
  if not public.is_super_admin() and v_loan.branch_id <> (select branch_id from public.current_active_profile()) then
    raise exception 'Cross-branch committee voting denied' using errcode = '42501';
  end if;

  if p_vote = 'approve' then perform public.loan_collateral_ready(p_loan_id); end if;
  insert into public.loan_committee_votes (loan_id, voter_id, vote, comment)
  values (p_loan_id, auth.uid(), p_vote, p_comment);

  select required_quorum into v_quorum from public.approval_policies where policy_key = 'default_high_value';
  v_quorum := coalesce(v_quorum, 2);
  -- While a Super Admin may work alone, one vote of a Super Admin decides.
  if p_vote <> 'abstain' and public.second_person() is null then v_quorum := 1; end if;

  select count(*) filter (where vote = 'approve'), count(*) filter (where vote = 'reject')
  into v_approves, v_rejects
  from public.loan_committee_votes where loan_id = p_loan_id;

  if v_approves >= v_quorum then
    update public.loans set status = 'Approved', approved_by = auth.uid() where id = p_loan_id;
    return 'Approved';
  elsif v_rejects >= v_quorum then
    update public.loans set status = 'Rejected' where id = p_loan_id;
    return 'Rejected';
  end if;

  return 'Pending';
end;
$function$;

CREATE OR REPLACE FUNCTION public.decide_loan_manager(p_loan uuid, p_yes boolean, p_note text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare l public.loans%rowtype; m public.members%rowtype; v_note text := btrim(coalesce(p_note, '')); v_no text; v_amt text;
begin
  select * into l from public.loans where id = p_loan for update;
  if not (coalesce(l.branch_id = any(public.my_gm_branches()), false) or public.super_stands_in()) then raise exception 'Only the General Manager of this branch can decide on this step' using errcode = '42501'; end if;
  if not found or l.status <> 'Approved' then raise exception 'The credit committee must approve this loan first' using errcode = '22023'; end if;
  if l.gm_approved_at is not null then raise exception 'This loan was already approved. Finance pays it out now' using errcode = '22023'; end if;
  if p_yes is null then raise exception 'Approve or refuse the loan' using errcode = '22023'; end if;
  select * into m from public.members where id = l.member_id;
  if l.requested_by = public.second_person() then raise exception 'You entered this loan application, so another person must decide' using errcode = '42501'; end if;
  if m.user_id = public.second_person() or exists (select 1 from public.staff_settings where user_id = public.second_person() and member_id = m.id) then raise exception 'This is your own loan, so another person must decide' using errcode = '42501'; end if;
  v_no := coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))); v_amt := to_char(l.principal, 'FM999,999,999,990.00');
  if not p_yes then
    if length(v_note) not between 5 and 300 then raise exception 'Write the reason, 5 letters or more' using errcode = '22023'; end if;
    update public.loans set status = 'Rejected', decision_note = v_note where id = l.id;
    perform public.notify_users(array[l.requested_by], 'result', 'Loan refused by the General Manager', m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). ' || v_note, l.id);
    perform public.notify_users(array[m.user_id], 'loan', 'Your loan was not approved', 'Request ' || v_no || ' of ETB ' || v_amt || '. ' || v_note, l.id);
    perform public.queue_event_sms('loan.request.rejected', l.member_id, l.branch_id, l.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', to_char(now() at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI')));
    return 'Rejected';
  end if;
  perform public.loan_collateral_ready(l.id);
  update public.loans set gm_approved_by = auth.uid(), gm_approved_at = now() where id = l.id;
  perform public.tell_loan_payers(l.branch_id, m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). The General Manager approved it.', l.id);
  perform public.notify_users(array[l.requested_by], 'result', 'Loan approved', m.full_name || ', ETB ' || v_amt || ' (' || v_no || '). Finance pays it out now.', l.id);
  perform public.notify_users(array[m.user_id], 'loan', 'Your loan is approved', 'Vertex SACCO approved your request ' || v_no || ' of ETB ' || v_amt || '. The money comes to your account next.', l.id);
  perform public.queue_event_sms('loan.request.approved', l.member_id, l.branch_id, l.id, jsonb_build_object('amount', v_amt, 'loan_number', v_no, 'date', to_char(now() at time zone 'Africa/Addis_Ababa', 'DD Mon YYYY HH24:MI')));
  return 'Approved';
end; $function$;

create or replace function public.loan_policy_now(l public.loans) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare n jsonb; v_cover numeric; v_wait integer; v_any boolean;
begin
  n := ((public.loan_policy_check(l.member_id, l.product_type, l.principal, l.term_months, l.interest_rate, null)->'notes') - 'No guarantee is linked') || public.loan_collateral_notes(l.id, false);
  v_cover := public.loan_cover(l.id);
  if v_cover >= l.principal then return n; end if;
  select count(*) filter (where status in ('Asked', 'Offered')), coalesce(bool_or(status = 'Accepted'), false) into v_wait, v_any from public.loan_guarantees where loan_id = l.id;
  return n || to_jsonb(case when v_any then format('The guarantees cover ETB %s. The loan is ETB %s', to_char(v_cover, 'FM999,999,999,990.00'), to_char(l.principal, 'FM999,999,999,990.00'))
    when v_wait > 0 then format('No guarantee is accepted yet. %s wait%s for an answer', v_wait, case when v_wait = 1 then 's' else '' end) else 'No guarantee is linked' end);
exception when sqlstate '22023' then return coalesce(l.policy_notes, '[]'); end $$;

CREATE OR REPLACE FUNCTION public.save_register_item(p_id uuid, p_kind text, p_data jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me record; r public.register_items%rowtype; v_keys text[]; v_need text[] := '{}'; v_extra jsonb := '{}'; k text; x text; v_branch uuid; v_id uuid;
  c_num constant text[] := array['rate', 'max_ltv', 'amount', 'estimated', 'max_members', 'opening', 'depreciation', 'rate_women', 'commission', 'max_loan'];
  c_long constant text[] := array['documents', 'used_for', 'details', 'papers', 'papers_more']; l jsonb; i integer;
begin
  select * into me from public.current_active_profile();
  if not found or me.role = 'customer' then raise exception 'Staff account required' using errcode = '42501'; end if;
  if p_id is not null then
    select * into r from public.register_items where id = p_id for update;
    if not found then raise exception 'Not found' using errcode = '22023'; end if;
    p_kind := r.kind;
  end if;
  case p_kind
    when 'loan_product' then v_keys := '{category,rate,rate_women,commission,commission_at_payout,agreed,staff_only,used_for,documents}'; v_need := '{rate}';
    when 'loan_category' then v_keys := '{description}';
    when 'cost_type' then v_keys := '{description,asset}';
    when 'collateral_category' then v_keys := '{max_ltv,max_loan,documents,details,papers,papers_more}';
    when 'charge' then v_keys := '{applies,type,amount,at_payout}'; v_need := '{amount}';
    when 'asset' then v_keys := '{opening,depreciation,method,rate,from}'; v_need := '{opening}';
    when 'collateral' then v_keys := '{category,owner,estimated,insurance}'; v_need := '{owner,estimated}';
    when 'loan_group' then v_keys := '{max_members,guarantee}'; v_need := '{max_members}';
    else raise exception 'Unknown list' using errcode = '22023';
  end case;
  if not public.is_super_admin() then
    if p_kind not in ('collateral', 'loan_group') then raise exception 'Only a Super Admin can change this list' using errcode = '42501'; end if;
    if not public.has_permission('loans.process_branch') then raise exception 'Your access does not include loans' using errcode = '42501'; end if;
    if p_id is not null and r.branch_id is distinct from me.branch_id then raise exception 'This belongs to another branch' using errcode = '42501'; end if;
    v_branch := me.branch_id;
  else
    v_branch := coalesce(nullif(p_data->>'branch_id', '')::uuid, r.branch_id);
  end if;
  if p_kind in ('collateral', 'loan_group', 'asset') and v_branch is null then raise exception 'Choose the branch' using errcode = '22023'; end if;
  if p_kind not in ('collateral', 'loan_group', 'asset') then v_branch := null; end if;

  r.code := upper(btrim(coalesce(p_data->>'code', r.code, ''))); r.name := btrim(coalesce(p_data->>'name', r.name, ''));
  if r.code !~ '^[A-Z0-9][A-Z0-9 ./_-]{0,29}$' then raise exception 'The code needs 1 to 30 letters or numbers' using errcode = '22023'; end if;
  if r.name = '' or length(r.name) > 100 then raise exception 'The name is required (up to 100 characters)' using errcode = '22023'; end if;
  if p_kind = 'loan_product' and r.name ~ '[()%]' then raise exception 'The product name cannot contain brackets or a percent sign' using errcode = '22023'; end if;
  foreach k in array v_keys loop
    x := btrim(coalesce(p_data->>k, r.data->>k, ''));
    if x = '' then
      if k = any(v_need) then raise exception 'Fill in: %', replace(k, '_', ' ') using errcode = '22023'; end if;
      continue;
    end if;
    if length(x) > (case when k = any(c_long) then 1500 else 100 end) then
      raise exception 'Text is too long (up to % characters)', case when k = any(c_long) then 1500 else 100 end using errcode = '22023';
    end if;
    if k = any(c_num) then
      if x !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception '% must be a number of 0 or more', initcap(replace(k, '_', ' ')) using errcode = '22023'; end if;
      if k in ('rate', 'max_ltv', 'rate_women', 'commission') and x::numeric > 100 then raise exception 'A percentage cannot be above 100' using errcode = '22023'; end if;
      v_extra := v_extra || jsonb_build_object(k, x::numeric);
    else v_extra := v_extra || jsonb_build_object(k, x); end if;
  end loop;
  if v_extra->>'type' = 'Percentage' and (v_extra->>'amount')::numeric > 100 then raise exception 'A percentage cannot be above 100' using errcode = '22023'; end if;
  if v_extra->>'at_payout' = 'Yes' and v_extra->>'applies' is distinct from 'Loan' then
    raise exception 'Only a charge that applies to loans can be taken at loan payout' using errcode = '22023';
  end if;
  if p_kind = 'loan_product' then
    -- One level: months saved, savings %, shares %, largest loan, longest term (null: set by the board).
    l := coalesce(p_data->'levels', r.data->'levels', '[]');
    if jsonb_typeof(l) <> 'array' or jsonb_array_length(l) > 6 or (l = '[]' and coalesce(p_data->>'status', r.status, 'Active') = 'Active') then raise exception 'Enter the largest loan of at least one level' using errcode = '22023'; end if;
    for i in 0..jsonb_array_length(l) - 1 loop
      if jsonb_typeof(l->i) <> 'array' or jsonb_array_length(l->i) <> 5 or exists (select 1 from jsonb_array_elements(l->i) with ordinality e(v, n)
          where jsonb_typeof(v) <> 'number' and not (n = 5 and v = 'null'::jsonb)) then
        raise exception 'Level %: fill in numbers only', i + 1 using errcode = '22023';
      end if;
      if (l->i->>0)::numeric not between 0 and 600 or (l->i->>1)::numeric not between 0 and 100 or (l->i->>2)::numeric not between 0 and 100
         or (l->i->>3)::numeric not between 1 and 100000000 or coalesce((l->i->>4)::numeric, 1) not between 1 and 360
         or (l->i->>0)::numeric % 1 <> 0 or coalesce((l->i->>4)::numeric, 1) % 1 <> 0 then
        raise exception 'Level %: check the months, percentages and amounts', i + 1 using errcode = '22023';
      end if;
    end loop;
    v_extra := v_extra || jsonb_build_object('levels', l);
  end if;
  -- Details and pictures of collateral come from save_collateral and stay.
  if p_kind = 'collateral' and p_id is not null then v_extra := (r.data - v_keys) || v_extra; end if;
  if p_kind = 'asset' then
    if v_extra ? 'from' and (v_extra->>'from' !~ '^\d{4}-\d\d-\d\d$' or (v_extra->>'from')::date not between '1990-01-01' and public.business_today()) then raise exception 'Choose the day from which it loses value, not later than today' using errcode = '22023'; end if;
    if coalesce((v_extra->>'depreciation')::numeric, 0) > (v_extra->>'opening')::numeric then raise exception 'It cannot have lost more than its price' using errcode = '22023'; end if;
    if p_id is not null then
      v_extra := (r.data - v_keys) || v_extra;
      -- What is in the books stays as it was approved.
      if (r.data ? 'cost' or public.equipment_used(p_id)) and (v_branch is distinct from r.branch_id or (v_extra->>'opening')::numeric <> (r.data->>'opening')::numeric or coalesce((v_extra->>'depreciation')::numeric, 0) <> coalesce((r.data->>'depreciation')::numeric, 0) or v_extra->>'from' is distinct from r.data->>'from') then
        raise exception 'This equipment is in the books, so the branch, the price, the day and the value lost before stay as they are' using errcode = '22023';
      end if;
    end if;
  end if;
  r.status := coalesce(p_data->>'status', r.status, 'Active');
  if p_kind = 'collateral' and r.status = 'Inactive' and exists (select 1 from public.loan_guarantees g join public.loans o on o.id = g.loan_id where g.item_id = p_id and g.status = 'Accepted' and o.status in ('Pending', 'Approved', 'Active', 'Written off')) then
    raise exception 'This collateral covers an open loan, so it stays on' using errcode = '22023';
  end if;
  if p_kind = 'cost_type' and lower(r.name) in ('cash', 'bank transfer', 'loan losses', 'interest paid on savings', 'equipment', 'loss of value of equipment', 'cost of bad loans') then raise exception 'Choose another name, because the ledger already uses this one' using errcode = '22023'; end if;
  if p_kind in ('loan_product', 'cost_type') and r.status = 'Active' and exists (select 1 from public.register_items i2 where i2.kind = p_kind
      and i2.status = 'Active' and lower(i2.name) = lower(r.name) and i2.id is distinct from p_id) then
    raise exception 'Another active item has this name' using errcode = '22023';
  end if;
  if exists (select 1 from public.register_items i where i.kind = p_kind and i.code = r.code and i.id is distinct from p_id) then
    raise exception 'The code % is already used', r.code using errcode = '22023';
  end if;
  if p_id is null then
    insert into public.register_items(kind, branch_id, code, name, data, status, created_by, updated_by)
    values (p_kind, v_branch, r.code, r.name, v_extra, r.status, auth.uid(), auth.uid()) returning id into v_id;
  else
    update public.register_items set branch_id = v_branch, code = r.code, name = r.name, data = v_extra, status = r.status,
      updated_by = auth.uid(), updated_at = now() where id = p_id returning id into v_id;
  end if;
  return v_id;
end; $function$;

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
    'more', jsonb_strip_nulls(jsonb_build_object('work', a->>'work', 'edu', a->>'edu', 'mar', a->>'mar', 'mother', a->>'mother', 'income', a->>'income', 'income_src', a->>'income_src', 'disability', a->>'disability', 'kebele', a->>'kebele', 'house', a->>'house', 'email', a->>'email', 'pobox', a->>'pobox', 'issue', a->>'issue', 'expiry', a->>'expiry',
      'sos', nullif(concat_ws(' ', a->>'efn', a->>'efa', a->>'egf'), ''), 'sos_phone', a->>'ephone', 'sos_city', a->>'ecity')),
    'heirs', case when jsonb_typeof(a->'heirs') = 'array' and jsonb_array_length(a->'heirs') > 0 then a->'heirs' when coalesce(m.nominee_name, 'Not given') <> 'Not given' then jsonb_build_array(jsonb_build_object('name', m.nominee_name, 'rel', m.nominee_relationship, 'phone', nullif(m.nominee_phone, 'Not given'))) else '[]' end,
    'accounts', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'number', c.account_number, 'category', c.category, 'type', c.account_type, 'status', c.status, 'rate', c.interest_rate, 'opened', c.created_at, 'matures', c.matures_on,
        'balance', case when v_bal then c.balance end, 'reserved', case when v_bal then c.reserved_fund end) order by c.status = 'Closed', c.created_at), '[]') from public.accounts c where c.member_id = m.id),
    'shares', (select coalesce(jsonb_agg(jsonb_build_object('count', s.shares_count, 'price', s.unit_price, 'total', s.total_amount, 'category', s.category, 'status', s.status, 'at', s.created_at) order by s.created_at desc), '[]') from public.shares s where s.member_id = m.id),
    'loans', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'number', public.loan_no(l), 'product', l.product_type, 'amount', l.principal, 'owed', case when l.status in ('Active', 'Written off') then l.outstanding_balance + public.loan_interest_due(l) + public.loan_penalty_due(l) else 0 end, 'status', l.status, 'at', l.created_at, 'months', l.term_months,
        'late', case when l.status = 'Active' then (public.loan_late(l)->>'days')::integer else 0 end) order by l.created_at desc), '[]') from public.loans l where l.member_id = m.id),
    'kinds', public.guarantee_kinds(), 'collateral', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'code', i.code, 'name', i.name, 'category', i.data->>'category', 'owner', i.data->>'owner', 'value', (i.data->>'estimated')::numeric, 'insurance', i.data->>'insurance', 'status', i.status, 'data', i.data, 'cover', round(public.collateral_cover(i.data->>'category', (i.data->>'estimated')::numeric), 2), 'papers', public.collateral_papers(i.data->>'category'), 'files', public.collateral_files(i.id), 'check', public.collateral_state(i),
        'loans', (select coalesce(jsonb_agg(distinct public.loan_no(l)), '[]') from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.item_id = i.id and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off'))) order by i.created_at desc), '[]')
      from public.register_items i where public.is_collateral_of(i, m.id)),
    'guarantees', (select coalesce(jsonb_agg(jsonb_build_object('mine', g.member_id = m.id, 'kind', g.kind, 'loan_id', l.id, 'loan', public.loan_no(l), 'loan_status', l.status, 'who', case when g.kind = 'collateral' then coalesce(i.name, g.data->>'name', 'Collateral') when g.kind = 'own' then 'Own savings and shares' when g.member_id = m.id then q.full_name else b.full_name end, 'amount', g.amount, 'status', g.status, 'at', g.created_at) order by g.created_at desc), '[]')
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members b on b.id = g.member_id left join public.members q on q.id = g.guarantor_id left join public.register_items i on i.id = g.item_id where g.member_id = m.id or (g.guarantor_id = m.id and g.kind = 'member')),
    'docs', (select coalesce(jsonb_agg(jsonb_build_object('type', k.doc_type, 'path', k.storage_path, 'status', k.status, 'at', k.created_at) order by k.created_at desc), '[]') from public.kyc_documents k where k.member_id = m.id),
    'files', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'kind', f.kind, 'title', f.title, 'path', f.storage_path, 'at', f.added_at, 'by', p.full_name) order by f.added_at desc), '[]') from public.member_files f left join public.profiles p on p.id = f.added_by where f.member_id = m.id and f.item_id is null and f.removed_at is null),
    'changes', case when (r->>'changes')::boolean then (select coalesce(jsonb_agg(jsonb_build_object('at', q.at, 'who', q.actor_name, 'what', q.action, 'fields', (select coalesce(jsonb_agg(f), '[]') from (select f from jsonb_object_keys(q.changes) f order by 1 limit 12) y)) order by q.at desc), '[]')
      from (select * from public.audit_logs g where g.record_id = m.id::text or g.record_id in (select c.id::text from public.accounts c where c.member_id = m.id) or g.record_id in (select f.id::text from public.member_files f where f.member_id = m.id) order by g.at desc limit 60) q) end);
end $$;

create or replace function public.collateral_desk() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me record; v_super boolean := public.is_super_admin(); v_edit boolean; v_gm uuid[] := public.my_gm_branches(); v_own boolean;
begin
  select * into me from public.current_active_profile();
  v_own := public.has_permission('members.view_branch') or public.has_permission('loans.process_branch') or public.has_permission('collateral.approve');
  if me.role is null or me.role = 'customer' or not (v_super or v_own or cardinality(v_gm) > 0) then raise exception 'Your access does not include loans' using errcode = '42501'; end if;
  v_edit := v_super or public.has_permission('loans.process_branch');
  return jsonb_build_object('edit', v_edit, 'kinds', public.guarantee_kinds(),
    'offers', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'at', g.created_at, 'data', g.data, 'loan', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'amount', l.principal, 'member_id', m.id, 'member', m.full_name || ' (' || m.member_number || ')', 'branch', b.name) order by g.created_at)
      from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members m on m.id = g.member_id left join public.branches b on b.id = g.branch_id where g.status = 'Offered' and l.status = 'Pending' and (v_super or g.branch_id = me.branch_id)), '[]'),
    'items', coalesce((select jsonb_agg(x.j order by x.on_top desc, x.at desc) from (select i.status = 'Active' as on_top, i.created_at as at, jsonb_build_object('id', i.id, 'code', i.code, 'name', i.name, 'status', i.status, 'sold', exists (select 1 from public.collateral_recoveries c where c.item_id = i.id and c.status = 'Done'), 'data', i.data, 'files', public.collateral_files(i.id), 'check', public.collateral_state(i), 'papers', public.collateral_papers(i.data->>'category'), 'branch', b.name, 'branch_id', i.branch_id,
        'member', (select full_name || ' (' || member_number || ')' from public.members where id = nullif(i.data->>'member_id', '')::uuid), 'cover', round(public.collateral_cover(i.data->>'category', (i.data->>'estimated')::numeric), 2),
        'loans', coalesce((select jsonb_agg(jsonb_build_object('number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', m.full_name, 'status', l.status, 'owed', public.loan_owed(l)) order by l.created_at) from public.loan_guarantees g join public.loans l on l.id = g.loan_id join public.members m on m.id = l.member_id
          where g.item_id = i.id and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off')), '[]')) as j
      from public.register_items i left join public.branches b on b.id = i.branch_id where i.kind = 'collateral' and (v_super or (v_own and i.branch_id = me.branch_id) or i.branch_id = any(v_gm)) order by i.status, i.created_at desc limit 500) x), '[]'),
    'loans', case when v_edit then coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'member', m.full_name, 'member_id', m.id, 'amount', l.principal, 'cover', least(l.principal, public.loan_cover(l.id))) order by l.created_at)
      from public.loans l join public.members m on m.id = l.member_id where l.status = 'Pending' and l.product_type <> 'Instant Credit' and (v_super or l.branch_id = me.branch_id)), '[]') else '[]'::jsonb end);
end $$;

CREATE OR REPLACE FUNCTION public.loan_policy_state(p_loan uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare l public.loans%rowtype; i public.register_items%rowtype; v_savings numeric; v_shares numeric; v_saves_since date; v_fit numeric; v_months integer; v_edit boolean;
begin
  select * into l from public.loans where id = p_loan;
  if not found or not public.may_review_loan(l.branch_id) then raise exception 'This loan is not in your branch' using errcode = '42501'; end if;
  select * into i from public.register_items where kind = 'loan_product' and status = 'Active' and name = l.product_type order by code limit 1;
  select coalesce(sum(balance), 0) into v_savings from public.accounts where member_id = l.member_id and status <> 'Closed';
  select coalesce(sum(total_amount), 0) into v_shares from public.shares where member_id = l.member_id and status = 'Verified';
  select (min(created_at) at time zone 'Africa/Addis_Ababa')::date into v_saves_since from public.counted_transactions where member_id = l.member_id and tx_type = 'deposit' and status = 'Completed';
  select coalesce(extract(year from a) * 12 + extract(month from a), 0) into v_months from (select age(public.business_today()::timestamp, v_saves_since::timestamp) a) q;
  -- The largest loan of this product and time that the savings and shares of today allow, without looking at the guarantee.
  select max(least((x->>3)::numeric, case when (x->>1)::numeric > 0 then v_savings * 100 / (x->>1)::numeric end, case when (x->>2)::numeric > 0 then v_shares * 100 / (x->>2)::numeric end)) into v_fit
    from jsonb_array_elements(coalesce(i.data->'levels', '[]')) x where v_months >= (x->>0)::numeric and (x->>4 is null or l.term_months <= (x->>4)::integer);
  v_edit := l.status = 'Pending' and l.product_type <> 'Instant Credit' and public.may_enter_guarantee(l.branch_id);
  return jsonb_build_object('id', l.id, 'number', coalesce(l.loan_number, 'LN-' || upper(left(l.id::text, 8))), 'status', l.status, 'product', l.product_type, 'amount', l.principal, 'months', l.term_months, 'branch_id', l.branch_id,
    'member', (select full_name || ' (' || member_number || ')' from public.members where id = l.member_id), 'member_name', (select full_name from public.members where id = l.member_id),
    'notes', case when l.status = 'Pending' then public.loan_policy_now(l) else coalesce(l.policy_notes, '[]') end, 'asked', coalesce(l.policy_notes, '[]'),
    'limit', public.my_approval_limit('loan'), 'fits', floor(coalesce(v_fit, 0)), 'saves_since', v_saves_since, 'levels', coalesce(i.data->'levels', '[]'),
    'can_link', v_edit, 'stopped', case when l.status = 'Pending' or (l.status = 'Approved' and l.gm_approved_at is null) then public.loan_collateral_notes(l.id, true) else '[]'::jsonb end, 'can_release', public.is_super_admin(), 'strict', (select loan_policy_strict from public.org_settings where id), 'member_id', l.member_id, 'cover', public.loan_cover(l.id), 'percent', public.member_guarantee_percent(), 'kinds', public.guarantee_kinds(),
    'guarantees', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'kind', g.kind, 'status', g.status, 'from_app', g.from_app, 'name', case when g.kind = 'collateral' then coalesce(r.name, g.data->>'name') else x.full_name || ' (' || x.member_number || ')' end, 'type', coalesce(r.data->>'category', g.data->>'category'), 'code', r.code,
        'owner', coalesce(r.data->>'owner', g.data->>'owner'), 'value', case when g.kind = 'collateral' then coalesce((r.data->>'estimated')::numeric, (g.data->>'value')::numeric) else g.amount end, 'details', coalesce(r.data->'details', g.data->'details', '{}'), 'docs', coalesce(r.data->'docs', g.data->'docs', '[]'), 'extras', coalesce(r.data->'extras', '{}'), 'files', case when r.id is null then '[]'::jsonb else public.collateral_files(r.id) end, 'item_id', r.id, 'check', case when r.id is not null then public.collateral_state(r) end, 'papers', public.collateral_papers(r.data->>'category'),
        'cover', public.guarantee_cover(g), 'note', g.note, 'by', w.full_name, 'by_member', w.role = 'customer', 'at', coalesce(g.decided_at, g.created_at)) order by g.status in ('Refused', 'Withdrawn'), g.created_at)
      from public.loan_guarantees g left join public.register_items r on r.id = g.item_id left join public.members x on x.id = g.guarantor_id left join public.profiles w on w.id = coalesce(g.decided_by, g.created_by) where g.loan_id = l.id), '[]'),
    'registered', case when v_edit then coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'code', g.code, 'name', g.name, 'owner', g.data->>'owner', 'value', (g.data->>'estimated')::numeric) order by g.created_at desc)
      from public.register_items g where g.kind = 'collateral' and g.status = 'Active' and g.branch_id = l.branch_id and not exists (select 1 from public.loan_guarantees o where o.loan_id = l.id and o.item_id = g.id and o.status = 'Accepted')), '[]') else '[]'::jsonb end);
end $function$;

create or replace function public.save_member_collateral(p_member uuid, p_item uuid, p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare m public.members%rowtype; v_id uuid; d jsonb;
begin
  select * into m from public.members where id = p_member;
  if not public.may_see_member(m) or not (public.member_rights(m)->>'collateral')::boolean then raise exception 'Your access does not include collateral of this member' using errcode = '42501'; end if;
  if p_item is not null and not exists (select 1 from public.register_items i where i.id = p_item and public.is_collateral_of(i, m.id)) then raise exception 'Change this collateral under Loan, Collateral Management' using errcode = '22023'; end if;
  if nullif(p->>'loan', '') is not null and not exists (select 1 from public.loans where id = (p->>'loan')::uuid and member_id = m.id) then raise exception 'This loan request belongs to another member' using errcode = '22023'; end if;
  -- The full form goes through the one function for collateral. What follows after it is the short form.
  if p ? 'value' then
    if p_item is not null and not (exists (select 1 from public.collateral_checks k where k.item_id = p_item and k.status = 'Refused') and not exists (select 1 from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.item_id = p_item and g.status = 'Accepted' and l.status in ('Approved', 'Active', 'Written off'))) and public.collateral_in_use(p_item) and p->>'value' ~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' and (p->>'value')::numeric < (select (data->>'estimated')::numeric from public.register_items where id = p_item) then
      raise exception 'This collateral covers an open loan, so its value cannot be lowered here' using errcode = '22023'; end if;
    v_id := public.save_collateral((p - 'guarantee' - 'branch') || jsonb_build_object('id', p_item, 'member', m.id));
    insert into public.member_collateral(item_id, member_id) values (v_id, m.id) on conflict (item_id) do nothing;
    return v_id;
  end if;
  if not exists (select 1 from public.register_items where kind = 'collateral_category' and status = 'Active' and code <> 'GT01' and name = p->>'category') then raise exception 'Choose the kind of collateral' using errcode = '22023'; end if;
  if p_item is not null and not (exists (select 1 from public.collateral_checks k where k.item_id = p_item and k.status = 'Refused') and not exists (select 1 from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.item_id = p_item and g.status = 'Accepted' and l.status in ('Approved', 'Active', 'Written off'))) and exists (select 1 from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.item_id = p_item and g.status = 'Accepted' and l.status in ('Pending', 'Approved', 'Active', 'Written off')) and (p->>'estimated')::numeric < (select (data->>'estimated')::numeric from public.register_items where id = p_item) then
    raise exception 'This collateral covers an open loan, so its value cannot be lowered here' using errcode = '22023'; end if;
  d := jsonb_build_object('name', p->>'name', 'category', p->>'category', 'owner', p->>'owner', 'estimated', p->>'estimated', 'insurance', p->>'insurance', 'branch_id', m.branch_id);
  if p_item is null then d := d || jsonb_build_object('code', 'COL-' || upper(substr(gen_random_uuid()::text, 1, 8))); end if;
  v_id := public.save_register_item(p_item, 'collateral', d);
  insert into public.member_collateral(item_id, member_id) values (v_id, m.id) on conflict (item_id) do nothing;
  update public.register_items set data = data || jsonb_build_object('member_id', m.id) where id = v_id and not data ? 'member_id';
  return v_id;
end $$;

CREATE OR REPLACE FUNCTION public.work_waiting()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b uuid; v_mine uuid[] := public.my_gm_branches(); v_steps jsonb; v_reports jsonb;
begin
  if not exists (select 1 from public.current_active_profile() p where p.role <> 'customer') then
    raise exception 'Staff account required' using errcode = '42501';
  end if;
  v_reports := jsonb_build_object(
    'reports_mine', (select count(*) from public.daily_reports where user_id = auth.uid() and status in ('Draft', 'Returned'))
      + (select count(*) from public.unit_reports u where u.status in ('Draft', 'Returned') and (auth.uid() = any(public.unit_leaders(u)) or (public.is_super_admin() and cardinality(public.unit_leaders(u)) = 0))),
    'reports_check', (select count(*) from public.daily_reports r where r.status = 'Submitted' and public.may_check_daily(r))
      + (select count(*) from public.unit_reports u where u.status = 'Submitted' and public.may_check_unit(u)));
  v_steps := v_reports || jsonb_build_object(
    'collections', (select count(*) from public.loan_collections c where c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)),
    'exits', (select count(*) from public.member_exits e where e.status in ('Waiting', 'Approved', 'Paying') and public.exit_step(e) is not null),
    'costs', (select count(*) from public.branch_costs c where (c.status = 'Pending' or (c.status = 'Completed' and c.cancel_at is not null)) and public.may_review_cost(c.branch_id, c.amount)),
    'provisions', (select count(*) from public.loan_provisions p where p.status = 'Pending' and public.may_review_provision(p.branch_id)),
    'equipment', (select count(*) from public.equipment_losses e where e.status = 'Pending' and public.may_review_provision(e.branch_id)),
    'wakeups', (select count(*) from public.account_wakeups w where w.status = 'Pending' and w.asked_by is distinct from public.second_person() and public.may_approve_wakeup(w.branch_id) and not public.own_loan(w.member_id)),
    'holds', (select count(*) from public.account_holds h where (h.status = 'Pending' or (h.status = 'Active' and h.end_asked_at is not null)) and public.may_approve_wakeup(h.branch_id) and case when h.status = 'Pending' then h.asked_by else h.end_asked_by end is distinct from public.second_person() and not public.own_loan(h.member_id)),
    'reps', (select count(*) from public.member_representatives r where r.status = 'Pending' and public.may_approve_wakeup(r.branch_id) and r.asked_by is distinct from public.second_person() and not public.own_loan(r.member_id)),
    'budgets', (select count(*) from public.year_budgets y where y.status = 'Pending' and public.may_approve_budget(y.branch_id) and y.prepared_by is distinct from public.second_person()),
    'aml', (select count(*) from public.aml_cases c where c.status in ('New', 'Suspicious', 'To report') and public.may_aml(c.branch_id) and not public.is_own_member(c.member_id) and not (c.status = 'Suspicious' and coalesce(c.flagged_by = public.second_person(), false))),
    'entries', (select count(*) from public.ledger_entries e where e.status = 'Pending' and e.prepared_by is distinct from public.second_person() and public.may_review_cost(e.branch_id, e.amount)),
    'banks', (select count(*) from public.bank_statements s where s.status = 'Waiting' and public.may_approve_bank(s.branch_id) and coalesce(public.second_person() not in (s.sent_by, s.created_by), true)),
    'topups', (select count(*) from public.loan_topups t where (t.status = 'Committee' and public.may_vote_topup(t)) or (t.status = 'Manager' and public.may_manage_topup(t))
      or (t.status = 'Approved' and public.may_pay_loan(t.branch_id) and coalesce(public.second_person() not in (t.requested_by, t.gm_by), true))),
    'waivers', (select count(*) from public.loan_waivers w where w.status = 'Pending' and w.requested_by is distinct from public.second_person() and public.may_review_waiver(w) and not public.own_loan(w.member_id)),
    'tills', (select count(*) from public.till_moves m where m.status = 'Pending' and m.asked_by is distinct from public.second_person() and public.may_review_move(m))
      + (select count(*) from public.till_sessions s where s.status = 'Counted' and public.may_keep_vault(s.branch_id) and not coalesce(public.second_person() in (s.officer_id, s.counted_by), false)),
    'reserves', case when public.is_super_admin() then (select count(*) from public.year_reserves where status = 'Pending') else 0 end,
    'postings', case when public.is_super_admin() then (select count(*) from public.posting_runs where status = 'Pending') else 0 end,
    'recoveries', (select count(*) from public.collateral_recoveries c where (c.status = 'Waiting' and c.take_from <= public.business_today() and public.may_decide_collection(c.branch_id)) or (c.status = 'Approved' and public.may_pay_loan(c.branch_id))),
    'collaterals', (select count(*) from public.collateral_checks c join public.register_items i on i.id = c.item_id where c.status = 'Waiting' and i.status = 'Active' and public.may_approve_collateral(i.branch_id, coalesce((i.data->>'estimated')::numeric, 0)) and ((public.collateral_state(i))->>'can_review')::boolean and ((public.collateral_state(i))->>'ready')::boolean),
    'guarantees', (select count(*) from public.loan_guarantees g join public.loans l on l.id = g.loan_id where g.status = 'Offered' and l.status = 'Pending' and public.may_enter_guarantee(g.branch_id)),
    'loans_manager', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is null and (branch_id = any(v_mine) or public.super_stands_in())),
    'loans_payout', (select count(*) from public.loans where status = 'Approved' and gm_approved_at is not null and public.may_pay_loan(branch_id)),
    'instant', (select count(*) from public.loans where status = 'Pending' and from_app and product_type = 'Instant Credit' and case when branch_approved_at is null then public.super_stands_in() or public.decides_for_branch(branch_id)
      when gm_needed and gm_approved_at is null then branch_id = any(v_mine) or public.super_stands_in() else public.may_pay_loan(branch_id) end));
  if not public.is_super_admin() and not public.has_permission('members.view_branch') then return case when cardinality(v_mine) > 0 or public.has_permission('finance.disburse_loan') or public.has_permission('branch.approve') or public.has_permission('cash.vault') or public.has_permission('finance.deposit') or public.has_permission('finance.withdrawal') or public.has_permission('exit.decide') or public.has_permission('exit.check_savings') or public.has_permission('exit.check_loans') or public.has_permission('exit.check_money') then v_steps else v_reports end; end if;
  b := public.report_scope(null);
  return jsonb_build_object(
    'transactions', (select count(*) from public.transactions where status = 'Pending' and (b is null or branch_id = b)),
    'members', (select count(*) from public.members where (kyc_status in ('pending', 'kyc_waiting') or (kyc_status = 'verified' and app_opened_at is not null)) and (b is null or branch_id = b)),
    'accounts', (select count(*) from public.accounts where status in ('New', 'Pending') and (b is null or branch_id = b)),
    'shares', (select count(*) from public.shares where status = 'Pending' and (b is null or branch_id = b))
      + (select count(*) from public.share_requests where status = 'Pending' and pay_from <= public.business_today() and (b is null or branch_id = b)),
    'notices', (select count(*) from public.payment_notices where status = 'waiting' and (b is null or branch_id = b)),
    'transfers', (select count(*) from public.transfer_files where status = 'Pending' and (b is null or branch_id = b)),
    'loans_committee', (select count(*) from public.loans where status = 'Pending' and not (from_app and product_type = 'Instant Credit') and (b is null or branch_id = b)),
    'write_offs', (select count(*) from public.loan_write_offs where status = 'Pending' and (b is null or branch_id = b)),
    -- Not a task of today, so it is shown but does not light the menu.
    'loans_parts', (select count(*) from public.loans l where l.status = 'Active' and public.loan_to_come(l) > 0 and (b is null or l.branch_id = b))) || v_steps;
end; $function$;

revoke all on function public.may_set_collateral_rules(), public.may_approve_collateral(uuid, numeric), public.may_waive_papers(uuid), public.paper_lines(text), public.collateral_papers(text), public.collateral_needed(public.register_items), public.collateral_missing(public.register_items),
  public.collateral_state(public.register_items), public.loan_collateral_notes(uuid, boolean), public.loan_collateral_ready(uuid), public.tell_collateral_approvers(uuid), public.collateral_needs_check(), public.review_collateral(uuid, boolean, text), public.waive_collateral_papers(uuid, jsonb, text),
  public.collateral_rules_page(), public.check_paper_lines(text), public.save_collateral_rules(jsonb), public.save_collateral_type(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.review_collateral(uuid, boolean, text), public.waive_collateral_papers(uuid, jsonb, text), public.collateral_rules_page(), public.save_collateral_rules(jsonb), public.save_collateral_type(uuid, jsonb) to authenticated;
