set session_replication_role = replica;
insert into branches(code, name, city) values ('TB1','Bole Branch','Addis Ababa'),('TB2','Adama Branch','Adama') on conflict do nothing;
insert into members(id, member_number, branch_id, channel, full_name, gender, phone, city, subcity, nominee_name, nominee_relationship, nominee_phone, kyc_status, created_at)
 select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid, 'VTX-T'||lpad(i::text,4,'0'), (select id from branches where code = case when i=9 then 'TB2' else 'TB1' end), 'manual', 'Member Test '||i, 'Female', '+2519000000'||lpad(i::text,2,'0'), 'Addis Ababa','Bole','Heir','Spouse','+251900000099','verified', now()-'200 days'::interval from generate_series(1,9) i;
insert into accounts(id, member_id, branch_id, account_number, category, balance, status, created_at)
 select ('00000000-0000-4000-8001-'||lpad(i::text,12,'0'))::uuid, m.id, m.branch_id, '1000'||lpad(i::text,6,'0'), 'Voluntary Saving', 0, 'Verified', m.created_at from generate_series(1,9) i join members m on m.member_number='VTX-T'||lpad(i::text,4,'0');
update accounts set created_at = now() - interval '400 days' where account_number in ('1000000001','1000000002','1000000003','1000000004');
update accounts set category = 'Kids Saving' where account_number = '1000000003';
update accounts set balance = 5000;
update members set created_at = now() - interval '5 days' where member_number = 'VTX-T0008'; update accounts set created_at = now() - interval '5 days' where account_number = '1000000008';
update members set full_name = 'Alemtsehay Gebremariam', occupation = 'Trader' where member_number = 'VTX-T0001';
insert into accounts(id, member_id, branch_id, account_number, category, balance, status, created_at) select '00000000-0000-4000-8001-000000000022', id, branch_id, '1000000022', 'Regular Saving', 0, 'Verified', now() - interval '100 days' from members where member_number = 'VTX-T0002';
insert into loans(id, loan_number, member_id, account_id, branch_id, product_type, principal, paid_out, interest_rate, term_months, outstanding_balance, status, disbursed_on, created_at, interest_from) select '00000000-0000-4000-8003-000000000004', 'LN-T0004', member_id, id, branch_id, 'Consumer Loan', 10000, 10000, 12, 24, 9000, 'Active', current_date - 380, now() - interval '390 days', current_date from accounts where account_number = '1000000004';
insert into employee_limits(user_id, tx_approval_limit) select id, 5000000 from profiles where role = 'branch_manager' on conflict (user_id) do update set tx_approval_limit = 5000000;
