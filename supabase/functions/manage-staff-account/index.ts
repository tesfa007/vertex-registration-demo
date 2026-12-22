// @ts-nocheck
// Supabase Edge Function: manage-staff-account
// Server-side Super Admin only: invite staff, update role/branch/status, ban/unban sessions, send recovery email.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Content-Type': 'application/json',
};

const json = (body: Record<string, unknown>, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: corsHeaders });

const genPassword = () => {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789';
  const buf = new Uint32Array(14);
  crypto.getRandomValues(buf);
  return Array.from(buf, (n) => chars[n % chars.length]).join('') + '#7';
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });

  try {
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) return json({ error: 'Missing Authorization header' }, 401);

    const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY')!;
    const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;

    // 1. Verify caller identity & active super_admin role
    const callerClient = createClient(supabaseUrl, anonKey, { global: { headers: { Authorization: authHeader } } });
    const { data: { user: caller }, error: authErr } = await callerClient.auth.getUser();
    if (authErr || !caller) return json({ error: 'Unauthorized' }, 401);

    const adminClient = createClient(supabaseUrl, serviceKey);
    const { data: callerProf, error: callerErr } = await adminClient
      .from('profiles')
      .select('role, account_status')
      .eq('id', caller.id)
      .maybeSingle();
    if (callerErr) return json({ error: 'Server could not verify your role: ' + callerErr.message }, 500);

    if (!callerProf || callerProf.role !== 'super_admin' || callerProf.account_status !== 'active') {
      return json({ error: 'Forbidden: Active Super Admin required' }, 403);
    }

    const body = await req.json();
    const { action } = body;

    const ALLOWED_STAFF_ROLES = [
      'staff_officer', 'customer_service_officer', 'finance_officer',
      'loan_officer', 'branch_manager', 'auditor', 'branch_admin'
    ];

    if (action === 'create_staff') {
      const { email, full_name, phone, role, roles, branch_id, staff_code, committee_member, tx_approval_limit, loan_approval_limit, can_make_tx, can_check_tx, can_approve_tx } = body;
      const roleList: string[] = Array.isArray(roles) && roles.length ? roles : (role ? [role] : []);
      if (!email || !full_name || !roleList.length || !roleList.every(r => ALLOWED_STAFF_ROLES.includes(r)) || !branch_id) {
        return json({ error: 'Invalid or missing staff parameters' }, 400);
      }

      const { data: branch } = await adminClient
        .from('branches')
        .select('id, is_active')
        .eq('id', branch_id)
        .maybeSingle();
      if (!branch || !branch.is_active) {
        return json({ error: 'Target branch does not exist or is inactive' }, 400);
      }

      const method = body.method === 'password' ? 'password' : 'invite';
      let tempPassword: string | null = null;
      let invited: any = null;
      if (method === 'password') {
        const supplied = typeof body.password === 'string' ? body.password : '';
        if (supplied && supplied.length < 10) return json({ error: 'Password must be at least 10 characters' }, 400);
        tempPassword = supplied || genPassword();
        const { data: created, error: crErr } = await adminClient.auth.admin.createUser({
          email, password: tempPassword, email_confirm: true, user_metadata: { full_name },
        });
        if (crErr || !created?.user) return json({ error: crErr?.message || 'Create user failed' }, 400);
        invited = created;
      } else {
        const { data: inv, error: invErr } = await adminClient.auth.admin.inviteUserByEmail(email, { data: { full_name } });
        if (invErr || !inv?.user) return json({ error: invErr?.message || 'Invite failed' }, 400);
        invited = inv;
      }

      const primaryRole = roleList[0];
      const { error: updErr } = await adminClient
        .from('profiles')
        .update({ role: primaryRole, branch_id, staff_code: staff_code || null, full_name, phone: phone || null, account_status: 'active' })
        .eq('id', invited.user.id);
      if (updErr) {
        await adminClient.auth.admin.deleteUser(invited.user.id);
        return json({ error: updErr.message }, 400);
      }

      const rollback = async (msg: string) => {
        await adminClient.auth.admin.deleteUser(invited.user.id);
        return json({ error: msg }, 400);
      };

      const { error: rolesErr } = await adminClient.from('employee_roles').insert(
        roleList.map(r => ({ user_id: invited.user.id, role: r, assigned_by: caller.id }))
      );
      if (rolesErr) return await rollback('Could not assign roles: ' + rolesErr.message);

      if (committee_member) {
        const { error: cmErr } = await adminClient.from('committee_members').upsert({ user_id: invited.user.id, branch_id, is_active: true, assigned_by: caller.id });
        if (cmErr) return await rollback('Could not add committee membership: ' + cmErr.message);
      }

      const { error: limErr } = await adminClient.from('employee_limits').upsert({
        user_id: invited.user.id,
        tx_approval_limit: Number(tx_approval_limit || 0),
        loan_approval_limit: Number(loan_approval_limit || 0),
        can_make_tx: can_make_tx !== false,
        can_check_tx: Boolean(can_check_tx),
        can_approve_tx: Boolean(can_approve_tx),
        updated_by: caller.id
      });
      if (limErr) return await rollback('Could not save limits: ' + limErr.message);

      return json({ ok: true, user_id: invited.user.id, method, temp_password: tempPassword });
    }

    if (action === 'update_staff') {
      const { user_id, role, roles, branch_id, account_status, committee_member, tx_approval_limit, loan_approval_limit } = body;
      if (!user_id) return json({ error: 'user_id is required' }, 400);
      if (role !== undefined && !ALLOWED_STAFF_ROLES.includes(role)) {
        return json({ error: 'Invalid role' }, 400);
      }
      if (Array.isArray(roles) && (!roles.length || !roles.every((r: string) => ALLOWED_STAFF_ROLES.includes(r)))) {
        return json({ error: 'Invalid roles array' }, 400);
      }
      if (account_status !== undefined && !['active', 'suspended', 'disabled'].includes(account_status)) {
        return json({ error: 'Invalid account_status: must be active, suspended, or disabled' }, 400);
      }

      const { data: targetProf } = await adminClient
        .from('profiles')
        .select('id, role, branch_id, account_status')
        .eq('id', user_id)
        .maybeSingle();
      if (!targetProf) return json({ error: 'Target profile not found' }, 404);
      if (!ALLOWED_STAFF_ROLES.includes(targetProf.role)) {
        return json({ error: 'Forbidden: Only staff profiles can be modified' }, 403);
      }

      if (branch_id !== undefined) {
        const { data: branch } = await adminClient
          .from('branches')
          .select('id, is_active')
          .eq('id', branch_id)
          .maybeSingle();
        if (!branch || !branch.is_active) {
          return json({ error: 'Target branch does not exist or is inactive' }, 400);
        }
      }

      const updates: Record<string, unknown> = {};
      if (Array.isArray(roles) && roles.length) updates.role = roles[0];
      else if (role !== undefined) updates.role = role;
      if (branch_id !== undefined) updates.branch_id = branch_id;
      if (account_status !== undefined) updates.account_status = account_status;

      if (Object.keys(updates).length > 0) {
        const { error: updErr } = await adminClient.from('profiles').update(updates).eq('id', user_id);
        if (updErr) return json({ error: updErr.message }, 400);
      }

      if (Array.isArray(roles) && roles.length) {
        const { error: delErr } = await adminClient.from('employee_roles').delete().eq('user_id', user_id);
        if (delErr) return json({ error: 'Could not update roles: ' + delErr.message }, 400);
        const { error: insErr } = await adminClient.from('employee_roles').insert(
          roles.map((r: string) => ({ user_id, role: r, assigned_by: caller.id }))
        );
        if (insErr) return json({ error: 'Could not update roles: ' + insErr.message }, 400);
      }

      if (committee_member !== undefined) {
        const { error: cmErr } = await adminClient.from('committee_members').upsert({
          user_id,
          branch_id: branch_id || targetProf.branch_id,
          is_active: Boolean(committee_member),
          assigned_by: caller.id
        });
        if (cmErr) return json({ error: 'Could not update committee membership: ' + cmErr.message }, 400);
      }

      if (tx_approval_limit !== undefined || loan_approval_limit !== undefined) {
        const limUpdates: Record<string, unknown> = { user_id, updated_by: caller.id };
        if (tx_approval_limit !== undefined) limUpdates.tx_approval_limit = Number(tx_approval_limit);
        if (loan_approval_limit !== undefined) limUpdates.loan_approval_limit = Number(loan_approval_limit);
        const { error: limErr } = await adminClient.from('employee_limits').upsert(limUpdates);
        if (limErr) return json({ error: 'Could not update limits: ' + limErr.message }, 400);
      }

      // Enforce session revocation / reactivation via Supabase Auth ban_duration
      if (account_status === 'suspended' || account_status === 'disabled') {
        const { error: banErr } = await adminClient.auth.admin.updateUserById(user_id, { ban_duration: '876000h' });
        if (banErr) {
          await adminClient.from('profiles').update({ account_status: targetProf.account_status }).eq('id', user_id);
          return json({ error: 'Failed to revoke Auth sessions: ' + banErr.message }, 500);
        }
      } else if (account_status === 'active') {
        const { error: unbanErr } = await adminClient.auth.admin.updateUserById(user_id, { ban_duration: 'none' });
        if (unbanErr) {
          await adminClient.from('profiles').update({ account_status: targetProf.account_status }).eq('id', user_id);
          return json({ error: 'Failed to reactivate Auth account: ' + unbanErr.message }, 500);
        }
      }

      return json({ ok: true });
    }

    if (action === 'set_password') {
      const { user_id, password } = body;
      if (!user_id || typeof password !== 'string' || password.length < 10) {
        return json({ error: 'Password must be at least 10 characters' }, 400);
      }
      const { data: target } = await adminClient.from('profiles').select('role, full_name, branch_id').eq('id', user_id).maybeSingle();
      if (!target || !ALLOWED_STAFF_ROLES.includes(target.role)) {
        return json({ error: 'Forbidden: Only staff passwords can be set' }, 403);
      }
      const { error: pwErr } = await adminClient.auth.admin.updateUserById(user_id, { password });
      if (pwErr) return json({ error: pwErr.message }, 400);
      const { data: actor } = await adminClient.from('profiles').select('full_name').eq('id', caller.id).maybeSingle();
      const { error: logErr } = await adminClient.from('audit_logs').insert({
        actor_id: caller.id, actor_name: actor?.full_name || 'Super Admin', actor_role: 'super_admin',
        action: 'User password set by admin', entity: 'User', record_id: user_id, reference: target.full_name, branch_id: target.branch_id
      });
      return json({ ok: true, warning: logErr ? 'Password set, but it was not written to the audit log: ' + logErr.message : undefined });
    }

    if (action === 'reset_password') {
      const email = String(body.email || '').trim().toLowerCase();
      if (!email) return json({ error: 'email is required' }, 400);

      const { data: usersData, error: listErr } = await adminClient.auth.admin.listUsers();
      if (listErr) return json({ error: 'Failed to verify user email: ' + listErr.message }, 500);
      const authUser = usersData?.users?.find((u) => (u.email || '').toLowerCase() === email);
      if (!authUser) return json({ error: 'No staff account found for this email' }, 404);

      const { data: targetProf } = await adminClient
        .from('profiles')
        .select('role')
        .eq('id', authUser.id)
        .maybeSingle();
      if (!targetProf || !ALLOWED_STAFF_ROLES.includes(targetProf.role)) {
        return json({ error: 'Forbidden: Password reset is restricted to staff accounts' }, 403);
      }

      const { error: recErr } = await adminClient.auth.resetPasswordForEmail(email);
      if (recErr) return json({ error: recErr.message }, 400);
      return json({ ok: true, message: 'Password recovery email sent' });
    }

    return json({ error: 'Unknown action' }, 400);
  } catch (err) {
    return json({ error: String(err) }, 500);
  }
});
