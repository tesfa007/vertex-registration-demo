// For developers: turns a backup from Admin > Backup into SQL for a NEW, EMPTY project with the same migrations applied.
//   node supabase/backup-to-sql.mjs vertex-backup-2026-12-25.json > restore.sql
// Run restore.sql as the postgres user. It first EMPTIES every table that is in the backup, so never run it on the live database.
// Then create the sign-ins of "logins" in Supabase Auth with the same ids (passwords are not in a backup) and copy the files of the member-docs bucket.
import fs from 'fs';
const b = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
if (b.kind !== 'vertex-backup' || b.version !== 1) { console.error('This is not a Vertex backup'); process.exit(1); }
const names = Object.keys(b.tables); if (names.some(t => !/^[a-z_]+$/.test(t))) { console.error('Unexpected table name'); process.exit(1); }
const text = o => `'${JSON.stringify(o).replace(/'/g, "''")}'`;
const out = ['begin;', 'set local standard_conforming_strings = on;', 'set local session_replication_role = replica;', `truncate ${names.map(t => 'public.' + t).join(', ')} cascade;`];
out.push('create temp table vx_restore(t text, d jsonb) on commit drop;');
for (const t of names) for (let i = 0; i < b.tables[t].length; i += 500) out.push(`insert into vx_restore values ('${t}', ${text(b.tables[t].slice(i, i + 500))});`);
// Calculated columns are left out; the database fills them again.
out.push(`do $vx$ declare r record; c text; begin for r in select * from vx_restore loop
  select string_agg(quote_ident(column_name), ', ' order by ordinal_position) into c from information_schema.columns where table_schema = 'public' and table_name = r.t and is_generated = 'NEVER';
  execute format('insert into public.%I (%s) overriding system value select %s from jsonb_populate_recordset(null::public.%I, $1)', r.t, c, c, r.t) using r.d;
end loop; end $vx$;`);
// New members, accounts and log lines get the next numbers.
for (const [q, v] of Object.entries(b.numbers || {})) if (/^[a-z_]+$/.test(q) && Number.isSafeInteger(v)) out.push(`select setval('public.${q}', ${v}, true);`);
out.push('commit;'); console.log(out.join('\n'));
