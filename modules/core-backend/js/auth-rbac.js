// Role-Based Authentication & Access Control (Supabase Auth + Profiles)
(function () {
  'use strict';

  async function fetchTrustedProfile(userId) {
    const sb = window.vertexSupabase;
    if (!sb || !userId) return { profile: null, error: new Error('Supabase client not initialized') };
    const { data, error } = await sb
      .from('profiles')
      .select('id, role, branch_id, staff_code, full_name, phone, account_status, branches(name, code), employee_roles!employee_roles_user_id_fkey(role), committee_members!committee_members_user_id_fkey(is_active)')
      .eq('id', userId)
      .maybeSingle();
    if (error) return { profile: null, error };
    if (!data) return { profile: null, error: new Error('Profile record not found for this user.') };
    data.all_roles = [...new Set([data.role, ...(data.employee_roles || []).map(r => r.role)])];
    return { profile: data, error: null };
  }

  function applyStaffRoleUI(profile) {
    const roles = profile.all_roles || [profile.role];
    const isSuper = roles.includes('super_admin');
    const isBranchMgr = roles.includes('branch_manager');
    const isFinance = roles.includes('finance_officer');
    const isLoan = roles.includes('loan_officer');
    const isAuditor = roles.includes('auditor');
    const isBranchAdmin = roles.includes('branch_admin');

    const showMap = {
      cbsNavSettingsConfig: isSuper,
      cbsNavAdmin: isSuper || isBranchAdmin,
      cbsNavAuditing: isSuper || isBranchMgr || isAuditor,
      cbsNavReports: isSuper || isBranchMgr || isFinance || isAuditor,
      cbsNavFinance: isSuper || isBranchMgr || isFinance,
      cbsNavLoan: isSuper || isBranchMgr || isLoan || Boolean(profile.committee_members?.is_active)
    };
    Object.entries(showMap).forEach(([id, allowed]) => {
      const el = document.getElementById(id);
      if (el) el.hidden = !allowed;
    });

    const roleLabel = isSuper ? 'Super Admin' : roles.join(', ');
    const branchName = profile.branches?.name || 'HQ';
    const userEl = document.getElementById('sidebarUserName');
    const statusEl = document.querySelector('.user-status');
    const avatarEl = document.getElementById('sidebarAvatar');
    if (userEl) userEl.textContent = profile.full_name || 'Staff User';
    if (statusEl) statusEl.textContent = `${roleLabel} · ${branchName}`;
    if (avatarEl) avatarEl.textContent = (profile.full_name || 'S').charAt(0).toUpperCase();

    window.vertexAuthProfile = profile;
  }

  // Staff Portal Login Integration (#lgo in member-registration.html)
  const lgo = document.getElementById('lgo');
  if (lgo && document.getElementById('lstaff')) {
    lgo.addEventListener('click', async e => {
      const sb = window.vertexSupabase;
      if (!sb) return;
      e.preventDefault();
      e.stopImmediatePropagation();

      const email = (document.getElementById('lstaff')?.value || '').trim();
      const password = (document.getElementById('lpw')?.value || '').trim();
      if (!email || !password) {
        if (typeof showToast === 'function') showToast('Email and password are required', true);
        return;
      }

      lgo.disabled = true;
      const { data, error } = await sb.auth.signInWithPassword({ email, password });
      if (error || !data?.user) {
        lgo.disabled = false;
        if (typeof showToast === 'function') showToast(error?.message || 'Invalid credentials', true);
        return;
      }

      const { profile, error: profErr } = await fetchTrustedProfile(data.user.id);
      if (profErr || !profile) {
        await sb.auth.signOut();
        lgo.disabled = false;
        if (typeof showToast === 'function') showToast('Profile error: ' + (profErr?.message || 'Unable to load profile'), true);
        return;
      }
      if (profile.account_status !== 'active') {
        await sb.auth.signOut();
        lgo.disabled = false;
        if (typeof showToast === 'function') showToast('Account is suspended or disabled.', true);
        return;
      }
      if (profile.role === 'customer') {
        await sb.auth.signOut();
        lgo.disabled = false;
        if (typeof showToast === 'function') showToast('Unauthorized: Staff account required.', true);
        return;
      }

      applyStaffRoleUI(profile);
      await syncBranchMembersFromSupabase();
      lgo.disabled = false;
      if (typeof view === 'function') view('dashboard');
    }, true);

    async function syncBranchMembersFromSupabase() {
      const sb = window.vertexSupabase;
      if (!sb || typeof REG_CUSTOMERS === 'undefined') return;
      const { data, error } = await sb
        .from('members')
        .select('id, member_number, channel, fan, fin, id_type, full_name, phone, kyc_status, city, subcity, occupation, created_at, branches(name)')
        .order('created_at', { ascending: false });
      if (error || !Array.isArray(data) || !data.length) return;
      data.forEach(m => {
        const cid = m.member_number || m.id.slice(0, 8).toUpperCase();
        if (!REG_CUSTOMERS.some(x => x.id === cid || x._dbId === m.id)) {
          REG_CUSTOMERS.unshift({
            _dbId: m.id,
            id: cid,
            memberNumber: cid,
            name: m.full_name,
            phone: m.phone,
            fan: m.fan || m.id_type || m.channel,
            fin: m.fin || '',
            idType: m.id_type || m.channel,
            hasPhoto: false,
            hasSig: false,
            status: m.kyc_status === 'verified' ? 'verified' : 'pending',
            kyc: m.kyc_status === 'verified' ? 'Verified' : 'Pending',
            joinDate: new Date(m.created_at).toLocaleDateString('en-US', { month: 'short', day: '2-digit', year: 'numeric' }),
            branch: m.branches?.name || 'Bole Main',
            address: [m.subcity, m.city].filter(Boolean).join(', '),
            occupation: m.occupation || '',
            accounts: [], bal: 0, totalBalance: 0, loanLimit: 0, activeLoan: 0
          });
        }
      });
      if (typeof window.renderRegCustomerTable === 'function') window.renderRegCustomerTable();
    }

    const origSignOut = window.signOut;
    window.signOut = async function () {
      if (window.vertexSupabase) await window.vertexSupabase.auth.signOut();
      window.vertexAuthProfile = null;
      if (typeof origSignOut === 'function') return origSignOut.apply(this, arguments);
    };

    // Restore Supabase Auth session on page refresh (Staff Portal)
    if (!window.__vertexStaffSessionRestored && window.vertexSupabase) {
      window.__vertexStaffSessionRestored = true;
      window.vertexSupabase.auth.onAuthStateChange(async (event, session) => {
        if (event !== 'INITIAL_SESSION' && event !== 'SIGNED_IN') return;
        if (!session?.user) return;
        if (window.vertexAuthProfile?.id === session.user.id) return;

        const { profile, error: profErr } = await fetchTrustedProfile(session.user.id);
        if (profErr) {
          console.error('[Vertex-CBS] Session profile restore error:', profErr.message);
          return;
        }
        if (!profile || profile.account_status !== 'active' || profile.role === 'customer') {
          await window.vertexSupabase.auth.signOut();
          return;
        }
        applyStaffRoleUI(profile);
        await syncBranchMembersFromSupabase();
        if (typeof view === 'function') view('dashboard');
      });
    }
  }

  // Customer Portal Auth Helper (customer-registration.html)
  window.vertexCustomerAuth = {
    async signUp(email, password, fullName) {
      const sb = window.vertexSupabase;
      if (!sb) throw new Error('Supabase client not initialized');
      return sb.auth.signUp({ email, password, options: { data: { full_name: fullName } } });
    },
    async signIn(email, password) {
      const sb = window.vertexSupabase;
      if (!sb) throw new Error('Supabase client not initialized');
      const res = await sb.auth.signInWithPassword({ email, password });
      if (res.error || !res.data?.user) return res;
      const { profile, error: profErr } = await fetchTrustedProfile(res.data.user.id);
      if (profErr || !profile) {
        await sb.auth.signOut();
        return { data: null, error: profErr || new Error('Profile not found.') };
      }
      if (profile.account_status !== 'active') {
        await sb.auth.signOut();
        return { data: null, error: new Error('Account is suspended or disabled.') };
      }
      window.vertexAuthProfile = profile;
      const { data: memberRow } = await sb
        .from('members')
        .select('*')
        .eq('user_id', res.data.user.id)
        .maybeSingle();
      return { data: { user: res.data.user, profile, member: memberRow || null }, error: null };
    },
    async signOut() {
      window.vertexAuthProfile = null;
      if (window.vertexSupabase) return window.vertexSupabase.auth.signOut();
    }
  };

  // Persist Staff KYC Verification to Supabase public.members
  const regTbody = document.getElementById('regHubTbody');
  if (regTbody) {
    regTbody.addEventListener('click', async e => {
      const btn = e.target.closest('[data-vx="verify"]');
      if (!btn) return;
      const sb = window.vertexSupabase;
      const prof = window.vertexAuthProfile;
      if (!sb || !prof || typeof REG_CUSTOMERS === 'undefined') return;
      const cid = btn.dataset.id;
      const c = REG_CUSTOMERS.find(x => x.id === cid);
      if (!c || !c._dbId) return;
      const { error } = await sb
        .from('members')
        .update({
          kyc_status: 'verified',
          verified_by: prof.id,
          verified_at: new Date().toISOString()
        })
        .eq('id', c._dbId);
      if (error && typeof showToast === 'function') {
        showToast('KYC sync error: ' + error.message, true);
      }
    });
  }

  // Persist Staff New Member Registration to Supabase public.members (hooked after branch-portal-addon.js)
  function wireStaffSubmitToSupabase() {
    const origSubmitApp = window.submitApplication;
    if (typeof origSubmitApp !== 'function' || window.__vxStaffSubmitWired) return;
    window.__vxStaffSubmitWired = true;
    window.submitApplication = async function (d) {
      const ok = await origSubmitApp.apply(this, arguments);
      const sb = window.vertexSupabase;
      const prof = window.vertexAuthProfile;
      if (!sb || !prof) return ok;

      let targetBranchId = prof.branch_id;
      if (!targetBranchId) {
        const { data: br } = await sb.from('branches').select('id').eq('is_active', true).limit(1).maybeSingle();
        targetBranchId = br?.id || null;
      }
      if (!targetBranchId) {
        if (typeof showToast === 'function') showToast('No active branch found for member registration', true);
        return ok;
      }

      const { data, error } = await sb.from('members').insert({
        branch_id: targetBranchId,
        channel: (d.channel || 'manual').toLowerCase() === 'fayda' ? 'fayda' : 'manual',
        fan: d.fan || null,
        fin: d.fin || null,
        id_type: d.idtype || (d.channel === 'Fayda' ? 'Fayda NID' : 'Manual'),
        full_name: [d.fn, d.fa, d.gf].filter(Boolean).join(' '),
        phone: d.phone,
        city: d.region || 'Addis Ababa',
        subcity: d.subcity || 'Bole',
        woreda: d.woreda || null,
        occupation: d.prof || null,
        nominee_name: d.nom || 'Not Specified',
        nominee_relationship: 'Other',
        nominee_phone: d.nomphone || d.phone,
        kyc_status: 'pending'
      }).select('id').single();
      if (error && typeof showToast === 'function') showToast('Supabase save error: ' + error.message, true);
      else if (data && typeof REG_CUSTOMERS !== 'undefined' && REG_CUSTOMERS[0]) {
        REG_CUSTOMERS[0]._dbId = data.id;
        if (typeof showToast === 'function') showToast('Saved to Supabase database');
      }
      return ok;
    };
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', () => setTimeout(wireStaffSubmitToSupabase, 200));
  else setTimeout(wireStaffSubmitToSupabase, 200);

  // Persist Customer Self-Registration to Supabase public.members
  const origFinalReg = window.submitFinalRegistration;
  if (typeof origFinalReg === 'function') {
    window.submitFinalRegistration = async function () {
      const res = origFinalReg.apply(this, arguments);
      const sb = window.vertexSupabase;
      if (sb && typeof appState !== 'undefined' && appState.member) {
        const m = appState.member;
        const { data: sess } = await sb.auth.getSession();
        const userId = sess?.session?.user?.id || null;
        if (userId) {
          const { data: branch } = await sb.from('branches').select('id').eq('is_active', true).limit(1).single();
          if (branch?.id) {
            await sb.from('members').insert({
              user_id: userId,
              branch_id: branch.id,
              channel: m.channel === 'fayda' ? 'fayda' : 'phone',
              fan: m.fan || null,
              full_name: m.fullName || 'Member',
              gender: m.gender || 'Female',
              date_of_birth: m.dob || null,
              occupation: m.occupation || null,
              phone: m.phone || '0911000000',
              city: m.city || 'Addis Ababa',
              subcity: m.subcity || 'Bole',
              nominee_name: m.nomineeName || 'Not Specified',
              nominee_relationship: m.nomineeRel || 'Spouse',
              nominee_phone: m.nomineePhone || m.phone || '0911000000',
              kyc_status: 'pending'
            });
          }
        }
      }
      return res;
    };
  }
})();

