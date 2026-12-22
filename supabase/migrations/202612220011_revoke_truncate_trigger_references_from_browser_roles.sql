-- Browser roles must never hold TRUNCATE (bypasses RLS), TRIGGER or REFERENCES.
revoke truncate, trigger, references on all tables in schema public from anon, authenticated;
alter default privileges in schema public revoke truncate, trigger, references on tables from anon, authenticated;
