-- Collateral that was entered before members were recorded gets its member, so that papers can be added and it can be approved.

-- Where the member is already known from a loan or from the member page, it is filled in.
update public.register_items i set data = i.data || jsonb_build_object('member_id', k.member_id)
from (select item_id, min(member_id::text) as member_id from (select item_id, member_id from public.member_collateral union select item_id, member_id from public.loan_guarantees where kind = 'collateral' and status = 'Accepted' and item_id is not null
  union select collateral_id, member_id from public.loans where collateral_id is not null) a where member_id is not null group by item_id having count(distinct member_id) = 1) k
where i.id = k.item_id and i.kind = 'collateral' and nullif(i.data->>'member_id', '') is null;

create or replace function public.save_collateral(p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare o public.loan_guarantees%rowtype; r public.register_items%rowtype; l public.loans%rowtype; m public.members%rowtype; d jsonb; v_branch uuid; v_member uuid := nullif(p->>'member', '')::uuid; v_docs jsonb; v_id uuid; v_ins text := btrim(coalesce(p->>'insurance', ''));
begin
  perform public.require_staff();
  if nullif(p->>'guarantee', '') is not null then
    select * into o from public.loan_guarantees where id = (p->>'guarantee')::uuid and kind = 'collateral';
    if not found then raise exception 'This offer was not found' using errcode = '22023'; end if;
    p := p || jsonb_build_object('loan', o.loan_id); v_member := o.member_id;
  end if;
  if nullif(p->>'id', '') is not null then
    select * into r from public.register_items where id = (p->>'id')::uuid and kind = 'collateral' for update;
    if not found then raise exception 'This collateral was not found' using errcode = '22023'; end if;
    v_member := coalesce(nullif(r.data->>'member_id', '')::uuid, v_member);
  end if;
  if nullif(p->>'loan', '') is not null then select * into l from public.loans where id = (p->>'loan')::uuid; if not found then raise exception 'This loan request was not found' using errcode = '22023'; end if; v_member := l.member_id; end if;
  if v_member is not null then select * into m from public.members where id = v_member; end if;
  v_branch := coalesce(r.branch_id, l.branch_id, m.branch_id, nullif(p->>'branch', '')::uuid, (select branch_id from public.current_active_profile()));
  -- An older record gets its member here, once. It then belongs to the branch of the member.
  if r.id is not null and v_member is not null and nullif(r.data->>'member_id', '') is null then
    if m.id is null or m.kyc_status <> 'verified' then raise exception 'The ID of this member is not checked yet' using errcode = '22023'; end if;
    if exists (select 1 from public.member_collateral c where c.item_id = r.id and c.member_id <> m.id) or exists (select 1 from public.loan_guarantees g where g.item_id = r.id and g.status = 'Accepted' and g.member_id <> m.id) or exists (select 1 from public.loans x where x.collateral_id = r.id and x.member_id <> m.id) then
      raise exception 'This collateral is already used for another member' using errcode = '22023'; end if;
    if not coalesce(public.may_enter_guarantee(r.branch_id), false) then raise exception 'Your access does not include collateral of this branch' using errcode = '42501'; end if;
    if not coalesce(public.may_enter_guarantee(m.branch_id), false) then raise exception 'This member belongs to another branch' using errcode = '42501'; end if;
    v_branch := coalesce(m.branch_id, r.branch_id);
  end if;
  if v_branch is null then raise exception 'Choose the member or the branch' using errcode = '22023'; end if;
  if not public.may_enter_guarantee(v_branch) then raise exception 'Your access does not include collateral of this branch' using errcode = '42501'; end if;
  if v_member is not null then perform public.not_my_guarantee(array[v_member]); end if;
  if l.id is not null then l := public.loan_for_guarantee(l.id); end if;
  if o.id is not null then select * into o from public.loan_guarantees where id = o.id for update; if o.status <> 'Offered' then raise exception 'This offer is already decided' using errcode = '22023'; end if; end if;
  -- Older records may lack the details; they can be completed later.
  d := public.guarantee_facts(p, r.id is null);
  if length(v_ins) > 100 then raise exception 'Insurance: up to 100 characters' using errcode = '22023'; end if;
  if jsonb_array_length(coalesce(p->'docs', '[]')) > 0 and v_member is null then raise exception 'Choose the member first. The pictures are kept with the member' using errcode = '22023'; end if;
  v_docs := public.take_guarantee_docs(p->'docs', v_member, coalesce(r.data->'docs', o.data->'docs'));
  d := jsonb_strip_nulls(jsonb_build_object('category', d->'category', 'owner', d->'owner', 'estimated', d->'value', 'insurance', nullif(v_ins, ''), 'details', d->'details', 'docs', v_docs, 'member_id', v_member, 'extras', case when p ? 'extras' then public.collateral_extras(p->'extras') else r.data->'extras' end)) || jsonb_build_object('n', btrim(d->>'name'));
  if r.id is null then
    perform pg_advisory_xact_lock(hashtext('collateral_code'));
    insert into public.register_items(kind, branch_id, code, name, data, status, created_by, updated_by)
    values ('collateral', v_branch, 'COL-' || lpad((coalesce((select max(substr(code, 5)::integer) from public.register_items where kind = 'collateral' and code ~ '^COL-[0-9]{1,8}$'), 0) + 1)::text, 5, '0'), d->>'n', d - 'n', 'Active', auth.uid(), auth.uid()) returning id into v_id;
  else
    update public.register_items set name = d->>'n', data = d - 'n', branch_id = v_branch, updated_by = auth.uid(), updated_at = now() where id = r.id returning id into v_id;
  end if;
  if o.id is not null then
    update public.loan_guarantees set status = 'Accepted', item_id = v_id, decided_by = auth.uid(), decided_at = now() where id = o.id;
    perform public.tell_member(m.user_id, 'loan', 'Your guarantee is accepted', (d->>'n') || ' is accepted for your loan ' || coalesce(l.loan_number, '') || '.', l.id);
  elsif l.id is not null and not exists (select 1 from public.loan_guarantees where loan_id = l.id and item_id = v_id and status = 'Accepted') then
    insert into public.loan_guarantees(loan_id, branch_id, member_id, kind, item_id, status, created_by, decided_by, decided_at) values (l.id, l.branch_id, l.member_id, 'collateral', v_id, 'Accepted', auth.uid(), auth.uid(), now());
  end if;
  return v_id;
end $$;

create or replace function public.collateral_needs_check() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and new.name = old.name and new.data->'category' is not distinct from old.data->'category' and new.data->'estimated' is not distinct from old.data->'estimated'
    and new.data->'owner' is not distinct from old.data->'owner' and new.data->'member_id' is not distinct from old.data->'member_id' and new.data->'details' is not distinct from old.data->'details' then return null; end if;
  insert into public.collateral_checks(item_id, branch_id, code, asked_by) values (new.id, new.branch_id, new.code, auth.uid())
  on conflict (item_id) do update set status = 'Waiting', branch_id = new.branch_id, asked_by = auth.uid(), asked_at = now(), told = false, decided_by = null, decided_at = null, note = null,
    waived = case when tg_op = 'UPDATE' and new.data->'category' is distinct from old.data->'category' then '[]' else public.collateral_checks.waived end;
  perform public.tell_collateral_approvers(new.id);
  return null;
end $$;

