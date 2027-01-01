set session_replication_role = replica;
insert into branches(code, name, city) values ('TB1','Bole Branch','Addis Ababa'),('TB2','Adama Branch','Adama') on conflict do nothing;
insert into members(id, member_number, branch_id, channel, full_name, gender, phone, city, subcity, nominee_name, nominee_relationship, nominee_phone, kyc_status, created_at)
 select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid, 'VTX-T'||lpad(i::text,4,'0'), (select id from branches where code = case when i=9 then 'TB2' else 'TB1' end), 'manual', 'Member Test '||i, 'Female', '+2519000000'||lpad(i::text,2,'0'), 'Addis Ababa','Bole','Heir','Spouse','+251900000099','verified', now()-'200 days'::interval from generate_series(1,9) i;
insert into accounts(id, member_id, branch_id, account_number, category, balance, status, created_at)
 select ('00000000-0000-4000-8001-'||lpad(i::text,12,'0'))::uuid, m.id, m.branch_id, '1000'||lpad(i::text,6,'0'), 'Voluntary Saving', 0, 'Verified', m.created_at from generate_series(1,9) i join members m on m.member_number='VTX-T'||lpad(i::text,4,'0');
update accounts set balance = 50000;
update members set full_name = 'Alemtsehay Gebremariam' where member_number = 'VTX-T0001';
insert into member_files(id, member_id, kind, title, storage_path) select '00000000-0000-4000-8009-000000000001', id, 'Letter', 'Authority paper of the daughter', id || '/file-1.pdf' from members where member_number = 'VTX-T0001';
