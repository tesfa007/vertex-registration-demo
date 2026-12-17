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
    const { data: callerProf } = await adminClient
      .from('profiles')
      .select('role, account_status')
      .eq('id', caller.id)
      .single();

    if (!callerProf || callerProf.role !== 'super_admin' || callerProf.account_status !== 'active') {
      return json({ error: 'Forbidden: Active Super Admin required' }, 403);
    }

    const body = await req.json();
    const { action } = body;

    if (action === 'create_staff') {
      const { email, full_name, phone, role, branch_id, staff_code } = body;
      if (!email || !full_name || !['staff_officer', 'branch_manager'].includes(role) || !branch_id) {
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

      const { data: invited, error: invErr } = await adminClient.auth.admin.inviteUserByEmail(email, {
        data: { full_name },
      });
      if (invErr || !invited?.user) {
        return json({ error: invErr?.message || 'Invite failed' }, 400);
      }

      const { error: updErr } = await adminClient
        .from('profiles')
        .update({ role, branch_id, staff_code: staff_code || null, full_name, phone: phone || null, account_status: 'active' })
        .eq('id', invited.user.id);
      if (updErr) return json({ error: updErr.message }, 400);

      return json({ ok: true, user_id: invited.user.id });
    }

    if (action === 'update_staff') {
      const { user_id, role, branch_id, account_status } = body;
      if (!user_id) return json({ error: 'user_id is required' }, 400);
      if (role !== undefined && !['staff_officer', 'branch_manager'].includes(role)) {
        return json({ error: 'Invalid role: must be staff_officer or branch_manager' }, 400);
      }
      if (account_status !== undefined && !['active', 'suspended', 'disabled'].includes(account_status)) {
        return json({ error: 'Invalid account_status: must be active, suspended, or disabled' }, 400);
      }

      const { data: targetProf } = await adminClient
        .from('profiles')
        .select('id, role, account_status')
        .eq('id', user_id)
        .maybeSingle();
      if (!targetProf) return json({ error: 'Target profile not found' }, 404);
      if (!['staff_officer', 'branch_manager'].includes(targetProf.role)) {
        return json({ error: 'Forbidden: Only staff_officer or branch_manager profiles can be modified' }, 403);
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
      if (role !== undefined) updates.role = role;
      if (branch_id !== undefined) updates.branch_id = branch_id;
      if (account_status !== undefined) updates.account_status = account_status;
      if (Object.keys(updates).length === 0) {
        return json({ error: 'No valid update fields provided' }, 400);
      }

      const { error: updErr } = await adminClient.from('profiles').update(updates).eq('id', user_id);
      if (updErr) return json({ error: updErr.message }, 400);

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
      if (!targetProf || !['staff_officer', 'branch_manager'].includes(targetProf.role)) {
        return json({ error: 'Forbidden: Password reset is restricted to staff_officer and branch_manager accounts' }, 403);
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
