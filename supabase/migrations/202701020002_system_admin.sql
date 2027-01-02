-- System Admin: an extra task on top of the normal roles, for people such as board members. A System Admin sees and works in all
-- branches, with the rights of the General Manager and of Finance, but never does what belongs to the Super Admin (staff, rights, settings, backup).
-- There is no switch for a System Admin: second_person() and super_stands_in() still know only the Super Admin, so nobody approves what they
-- entered, and one System Admin does only one step of a loan. The approval limits of Admin, Users also count.
create table if not exists public.system_admins (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  added_by uuid references public.profiles(id) on delete set null,
  added_at timestamptz not null default now(),
  works_from time not null default '08:00', works_to time not null default '17:00', last_day date
);
alter table public.system_admins enable row level security;
revoke all on public.system_admins from public, anon, authenticated;
grant select on public.system_admins to authenticated;
grant all on public.system_admins to service_role;
drop policy if exists system_admins_select on public.system_admins;
create policy system_admins_select on public.system_admins for select to authenticated using (user_id = auth.uid() or (select public.is_super_admin()));

-- Working hours and last day of a System Admin, in Ethiopian time. Empty while the person may work. staff_access_state() asks this at every step.
create or replace function public.system_admin_closed(p_uid uuid) returns text language plpgsql stable security definer set search_path = public as $$
declare a public.system_admins%rowtype; v_now time := (now() at time zone 'Africa/Addis_Ababa')::time;
begin
  select * into a from public.system_admins where user_id = p_uid;
  if not found then return null; end if;
  if a.last_day < public.business_today() then return 'Your access as System Admin ended on ' || to_char(a.last_day, 'DD Mon YYYY'); end if;
  if (case when a.works_from <= a.works_to then v_now >= a.works_from and v_now < a.works_to else v_now >= a.works_from or v_now < a.works_to end) then return null; end if;
  return format('A System Admin can work only from %s to %s', to_char(a.works_from, 'HH24:MI'), to_char(a.works_to, 'HH24:MI'));
end $$;
revoke all on function public.system_admin_closed(uuid) from public, anon, authenticated;

create or replace function public.is_system_admin() returns boolean language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not exists (select 1 from public.system_admins s join public.profiles p on p.id = s.user_id
    where s.user_id = auth.uid() and p.account_status = 'active' and p.role not in ('customer', 'super_admin')) then return false; end if;
  -- Working hours, blocked devices and closed days count as for other staff.
  return (select mode from public.staff_access_state(auth.uid())) is not distinct from 'normal';
end $$;
-- Used where a Super Admin and a System Admin may do the same.
create or replace function public.works_everywhere() returns boolean language plpgsql stable security definer set search_path = public as $$
begin if public.is_super_admin() then return true; end if; return public.is_system_admin(); end $$;
revoke all on function public.is_system_admin(), public.works_everywhere() from public, anon;
grant execute on function public.is_system_admin(), public.works_everywhere() to authenticated, service_role;

create or replace function public.has_permission(perm text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare s record;
begin
  if not public.staff_base_permission(auth.uid(), perm) and not exists (select 1 from public.system_admins a join public.profiles p on p.id = a.user_id
    where a.user_id = auth.uid() and p.account_status = 'active' and p.role not in ('customer', 'super_admin')) then return false; end if;
  select * into s from public.staff_access_state(auth.uid());
  return case s.mode
    when 'normal' then true
    when 'reports_only' then perm in ('members.view_branch', 'branch.reports', 'audit.read_only')
    when 'custom' then perm = any(s.allowed)
    else false end;
end; $$;

-- The steps of the General Manager, in every branch. The General Manager of the branch keeps them too.
create or replace function public.my_gm_branches() returns uuid[] language plpgsql stable security definer set search_path = public as $$
declare v uuid[];
begin
  if auth.uid() is null then return '{}'; end if;
  if public.is_system_admin() then return array(select id from public.branches); end if;
  if not (exists (select 1 from public.branch_general_managers where user_id = auth.uid()) or public.active_general_manager() = auth.uid()) then return '{}'; end if;
  if (select mode from public.staff_access_state(auth.uid())) is distinct from 'normal' then return '{}'; end if;
  select coalesce(array_agg(id), '{}') into v from public.branches where public.general_manager_of(id) = auth.uid();
  return v;
end $$;
create or replace function public.may_pay_loan(p_branch uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.super_stands_in() or public.is_system_admin() or (public.has_permission('finance.disburse_loan') and auth.uid() = any(public.loan_payers(p_branch)));
$$;
create or replace function public.may_check_exit(p_part text, p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.super_stands_in() or public.is_system_admin() or (public.has_permission('exit.check_' || p_part) and auth.uid() = any(public.exit_people('exit.check_' || p_part, p_branch)))
    or (public.is_super_admin() and cardinality(public.exit_people('exit.check_' || p_part, p_branch)) = 0);
$$;

-- One System Admin never does two steps of the same loan.
create or replace function public.system_admin_one_step() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.system_admins where user_id = auth.uid()) then return new; end if;
  if tg_table_name = 'loans' then
    if exists (select 1 from public.loan_committee_votes where loan_id = new.id and voter_id = auth.uid()) then
      raise exception 'You voted on this loan in the credit committee, so another person must do this step' using errcode = '42501'; end if;
  elsif tg_table_name = 'loan_topups' then
    if exists (select 1 from public.loan_topup_votes where topup_id = new.id and voter_id = auth.uid()) then
      raise exception 'You voted on this top-up, so another person must do this step' using errcode = '42501'; end if;
  elsif exists (select 1 from public.loan_committee_votes where loan_id = new.loan_id and voter_id = auth.uid())
     or exists (select 1 from public.loan_topup_votes v join public.loan_topups t on t.id = v.topup_id where t.loan_id = new.loan_id and v.voter_id = auth.uid()) then
    raise exception 'You voted on this loan, so another person must pay it out' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function public.system_admin_one_step() from public, anon, authenticated;
drop trigger if exists trg_system_admin_step on public.loans;
create trigger trg_system_admin_step before update on public.loans for each row when (old.gm_approved_at is null and new.gm_approved_at is not null) execute function public.system_admin_one_step();
drop trigger if exists trg_system_admin_step on public.loan_topups;
create trigger trg_system_admin_step before update on public.loan_topups for each row when (old.gm_at is null and new.gm_at is not null) execute function public.system_admin_one_step();
drop trigger if exists trg_system_admin_step on public.loan_payouts;
create trigger trg_system_admin_step before insert on public.loan_payouts for each row execute function public.system_admin_one_step();

-- Only these functions open up. Every other check of is_super_admin() stays with the Super Admin.
do $do$
declare v text; d text; r record; n integer;
begin
  foreach v in array array[
    'account_balances', 'aml_report', 'app_access_member', 'ask_member_check', 'ask_standing', 'audit_list', 'audit_overview', 'back_date_list',
    'balances_visible', 'bank_page', 'bank_statement', 'branch_claims', 'budget_page', 'can_access_member_doc', 'can_approve_write_off',
    'can_prepare_postings', 'can_work_on_loan', 'cast_loan_committee_vote', 'chat_access', 'chat_list', 'check_transaction', 'closing_list',
    'collateral_desk', 'collection_list', 'confirm_app_member', 'cost_list', 'create_loan_application', 'create_member_account', 'daily_reports_page',
    'decide_instant_credit', 'decide_payment_notice', 'dormant_page', 'drop_custom', 'end_loan_payout', 'enforce_money_safety', 'enforce_org_rules',
    'entry_page', 'exit_list', 'extend_loan', 'guarantee_doc_start', 'guarantor_lookup', 'inbox_counts', 'instant_requests', 'institution_list',
    'institution_workers', 'link_worker', 'loan_aging', 'loan_change_report', 'loan_changes', 'loan_credit', 'loan_desk', 'loan_panel', 'loan_schedule',
    'look_standing', 'manage_account_status', 'may_aml', 'may_approve_bank', 'may_approve_budget', 'may_approve_collateral', 'may_approve_opening',
    'may_approve_wakeup', 'may_ask_exit', 'may_ask_standing', 'may_ask_wakeup', 'may_charge_fees', 'may_check_all', 'may_check_daily', 'may_check_unit',
    'may_collect', 'may_decide_collection', 'may_enter_guarantee', 'may_give_loans', 'may_keep_vault', 'may_prepare_budget', 'may_review_cost',
    'may_review_loan', 'may_review_move', 'may_review_overdraft', 'may_review_provision', 'may_review_redate', 'may_review_waiver', 'may_see_member',
    'may_see_reports', 'may_send_transfer_file', 'may_use_groups', 'may_use_till', 'may_vote_topup', 'may_waive_papers', 'may_write_books',
    'member_check', 'member_doc_start', 'member_history', 'member_rights', 'message_customer', 'money_report', 'move_cash', 'nbe_report',
    'payment_notice_list', 'payment_receipt', 'post_financial_transaction', 'posting_overview', 'prepare_closing', 'prepare_equipment_loss',
    'prepare_provision', 'profit_overview', 'record_cost', 'record_settlement', 'recovery_list', 'register_shares', 'repay_loan', 'report_book',
    'report_builder', 'report_scope', 'request_deposit', 'request_reversal', 'request_share_change', 'request_withdrawal', 'return_member_documents',
    'review_closing', 'review_deposit', 'review_pending_transaction', 'review_posting', 'review_reserve', 'review_settlement', 'review_share',
    'review_share_change', 'review_transfer_file', 'risk_overview', 'run_report', 'save_custom', 'save_institution', 'save_member_details',
    'saving_list', 'sees_daily', 'sees_unit', 'send_staff_notice', 'set_monthly_saving', 'share_receiver', 'share_request_list', 'sms_scope',
    'staff_names', 'standing_list', 'till_page', 'transfer_between_accounts', 'transfer_file_list', 'work_waiting', 'write_off_list'
  ] loop
    n := 0;
    for r in select p.oid from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = v and p.prokind = 'f' loop
      d := pg_get_functiondef(r.oid);
      if d !~ 'works_everywhere\(\)' and d !~ 'is_super_admin\(\)' then continue; end if;
      n := n + 1;
      if d ~ 'works_everywhere\(\)' then continue; end if;
      d := replace(d, 'public.is_super_admin()', 'public.works_everywhere()');
      -- What these pages say about settings stays with the Super Admin.
      if v = 'closing_list' then d := replace(d, '''can_reopen'', v_super', '''can_reopen'', public.is_super_admin()'); end if;
      if v = 'entry_page' then d := replace(d, '''admin'', v_all', '''admin'', public.is_super_admin()'); end if;
      if v = 'daily_reports_page' then d := replace(d, '''super'', v_super', '''super'', public.is_super_admin()'); end if;
      if v in ('closing_list', 'entry_page', 'daily_reports_page') and d !~ 'is_super_admin\(\)' then raise exception 'System Admin: % was not adjusted', v; end if;
      -- The rule about the own request must not depend on the branch check.
      if v = 'review_share' then d := regexp_replace(d, '(\n\s*if s\.registered_by = public\.second_person\(\) then [^\n]*end if;)(\s*end if;)', '\2\1'); end if;
      execute d;
    end loop;
    if n = 0 then raise exception 'System Admin: function % was not found', v; end if;
  end loop;
end $do$;

-- Reading the same lists. Settings, staff rights, devices and groups stay closed.
do $do$
declare p record; q text;
begin
  for p in select tablename, policyname, qual from pg_policies where schemaname = 'public' and cmd = 'SELECT' and qual ~ 'is_super_admin\(\)' and tablename in (
    'members', 'kyc_documents', 'branches', 'profiles', 'accounts', 'shares', 'transactions', 'loans', 'loan_committee_votes', 'committee_members', 'audit_logs', 'login_events',
    'calendar_decisions', 'calendar_rules', 'customer_messages', 'message_templates', 'register_items', 'sms_events', 'sms_outbox', 'staff_notices') loop
    q := regexp_replace(p.qual, '(public\.)?is_super_admin\(\)', '(select public.works_everywhere())', 'g');
    execute format('alter policy %I on public.%I using (%s)', p.policyname, p.tablename, q);
  end loop;
end $do$;

-- Registering and checking members in every branch. protect_member_columns() still guards the login, the member number and who checked.
do $do$
declare p record;
begin
  for p in select tablename, policyname, qual, with_check from pg_policies where schemaname = 'public' and cmd in ('INSERT', 'UPDATE') and tablename in ('members', 'kyc_documents')
      and coalesce(qual, '') || coalesce(with_check, '') ~ 'is_super_admin\(\)' loop
    if p.qual is not null then execute format('alter policy %I on public.%I using (%s)', p.policyname, p.tablename, regexp_replace(p.qual, '(public\.)?is_super_admin\(\)', '(select public.works_everywhere())', 'g')); end if;
    if p.with_check is not null then execute format('alter policy %I on public.%I with check (%s)', p.policyname, p.tablename, regexp_replace(p.with_check, '(public\.)?is_super_admin\(\)', '(select public.works_everywhere())', 'g')); end if;
  end loop;
end $do$;

-- The sign-in cannot be shared: it opens only in the working hours and only on the one device that the Super Admin approved.
do $do$
declare d text := pg_get_functiondef('public.staff_access_state(uuid)'::regprocedure);
begin
  if d ~ 'system_admin_closed' then return; end if;
  d := replace(d, '  v_email := public.staff_email_state(p_uid);', '  v_email := public.system_admin_closed(p_uid);
  if v_email is not null then mode := ''blocked''; reason := v_email; return next; return; end if;
  v_email := public.staff_email_state(p_uid);');
  d := replace(d, 'v_need := coalesce(v_need, false) or (', 'v_need := coalesce(v_need, false) or exists (select 1 from public.system_admins where user_id = p_uid) or (');
  if d !~ 'system_admin_closed' or d !~ 'from public.system_admins' then raise exception 'System Admin: staff_access_state was not adjusted'; end if;
  execute d;
end $do$;
do $do$
declare d text := pg_get_functiondef('public.admin_set_device_status(uuid,text)'::regprocedure);
begin
  if d ~ 'system_admins' then return; end if;
  d := replace(d, 'if p_status = ''Approved'' and exists (', 'if p_status = ''Approved'' and (exists (select 1 from public.system_admins where user_id = d.user_id) or exists (');
  d := replace(d, 'and not g.multiple_devices) then', 'and not g.multiple_devices)) then');
  if d !~ 'system_admins' or d !~ 'multiple_devices\)\) then' then raise exception 'System Admin: admin_set_device_status was not adjusted'; end if;
  execute d;
end $do$;
create or replace function public.tell_system_admin_device() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'Pending' and exists (select 1 from public.system_admins where user_id = new.user_id) then
    perform public.notify_users(public.super_admins(), 'result', 'System Admin on a new device', (select full_name from public.profiles where id = new.user_id) || ' tried to sign in on ' || coalesce(new.label, 'a device') || ', code ' || coalesce(new.device_hint, 'none') || '. Ask the person first, then approve or block it in Admin, Device access.', new.id);
  end if;
  return new;
end $$;
revoke all on function public.tell_system_admin_device() from public, anon, authenticated;
drop trigger if exists trg_system_admin_device on public.staff_devices;
create trigger trg_system_admin_device after insert on public.staff_devices for each row execute function public.tell_system_admin_device();

-- The staff portal asks here what this person may do.
do $do$
declare d text := pg_get_functiondef('public.start_staff_session(text,boolean,text)'::regprocedure);
begin
  if d ~ 'system_admin' then return; end if;
  d := replace(d, 'v_auto := p.role = ''super_admin'' or (not', 'v_auto := p.role = ''super_admin'' or (not exists (select 1 from public.system_admins where user_id = p.id) and not');
  d := replace(d, 'return jsonb_build_object(''mode'', s.mode,', 'return jsonb_build_object(''mode'', s.mode, ''system_admin'', exists (select 1 from public.system_admins where user_id = p.id),
    ''seconds_left'', (select extract(epoch from case when works_to > n.t then works_to - n.t else works_to - n.t + interval ''24 hours'' end)::integer from public.system_admins, (select (now() at time zone ''Africa/Addis_Ababa'')::time as t) n where user_id = p.id),');
  if d !~ 'seconds_left' or d !~ 'not exists \(select 1 from public.system_admins' then raise exception 'System Admin: start_staff_session was not adjusted'; end if;
  execute d;
end $do$;

create or replace function public.save_system_admin(p_user uuid, p_on boolean, p_from time default null, p_to time default null, p_last_day date default null) returns void language plpgsql security definer set search_path = public as $$
declare v_name text; v_branch uuid; o public.system_admins%rowtype; v_had boolean;
begin
  if not public.is_super_admin() then raise exception 'Only a Super Admin can choose a System Admin' using errcode = '42501'; end if;
  if p_on is null then raise exception 'Choose yes or no' using errcode = '22023'; end if;
  select full_name, branch_id into v_name, v_branch from public.profiles where id = p_user and role not in ('customer', 'super_admin') and (account_status = 'active' or not p_on);
  if not found then raise exception 'Choose an active staff member who is not a Super Admin' using errcode = '22023'; end if;
  select * into o from public.system_admins where user_id = p_user for update; v_had := found;
  if p_on then
    if p_from is null or p_to is null or p_from = p_to then raise exception 'Enter the working hours of the System Admin, from and to' using errcode = '22023'; end if;
    if p_last_day < public.business_today() then raise exception 'The last day is already over' using errcode = '22023'; end if;
    if v_had and (o.works_from, o.works_to) = (p_from, p_to) and o.last_day is not distinct from p_last_day then return; end if;
    insert into public.system_admins(user_id, added_by, works_from, works_to, last_day) values (p_user, auth.uid(), p_from, p_to, p_last_day)
      on conflict (user_id) do update set works_from = excluded.works_from, works_to = excluded.works_to, last_day = excluded.last_day;
    if not v_had then
      -- The device used last stays. Every other one needs a new approval.
      update public.staff_devices set status = 'Pending', updated_by = auth.uid() where user_id = p_user and status = 'Approved'
        and id <> (select id from public.staff_devices where user_id = p_user and status = 'Approved' order by last_seen desc nulls last, id limit 1);
      perform public.notify_users(array[p_user], 'result', 'You are a System Admin', format('You can work in all branches and modules, from %s to %s, on one approved device. The rule of the second person always counts for you.', to_char(p_from, 'HH24:MI'), to_char(p_to, 'HH24:MI')), null);
    end if;
  elsif v_had then delete from public.system_admins where user_id = p_user;
  else return; end if;
  insert into public.audit_logs(actor_id, actor_name, actor_role, action, entity, record_id, reference, branch_id, changes)
    select p.id, p.full_name, p.role, case when not p_on then 'System Admin removed' when v_had then 'System Admin changed' else 'System Admin added' end, 'Staff', p_user::text, v_name, v_branch,
      jsonb_build_object('system_admin', jsonb_build_array(v_had, p_on)) || case when p_on then jsonb_build_object('working_hours', jsonb_build_array(case when v_had then to_char(o.works_from, 'HH24:MI') || ' to ' || to_char(o.works_to, 'HH24:MI') end, to_char(p_from, 'HH24:MI') || ' to ' || to_char(p_to, 'HH24:MI')), 'last_day', jsonb_build_array(o.last_day, p_last_day)) else '{}' end
    from public.profiles p where p.id = auth.uid();
end $$;
revoke all on function public.save_system_admin(uuid, boolean, time, time, date) from public, anon;
grant execute on function public.save_system_admin(uuid, boolean, time, time, date) to authenticated;
notify pgrst, 'reload schema';
