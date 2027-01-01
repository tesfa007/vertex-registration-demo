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

  // Tell the server a session started and get back what this person may do right now
  // (group permissions, calendar closures, device approval). The database enforces the same rules.
  const deviceLabel = () => {
    const ua = navigator.userAgent;
    const browser = (ua.match(/(Edg|OPR|Firefox|Chrome|Safari)\//) || [])[1] || 'Browser';
    const os = (ua.match(/Windows|Android|iPhone|iPad|Mac OS|Linux/) || [])[0] || 'Unknown system';
    return ({ Edg: 'Edge', OPR: 'Opera' }[browser] || browser) + ' on ' + os;
  };
  // Approximate place of this connection for the sign-in log, asked early so signing in does not wait for it.
  const place = !document.getElementById('lstaff') ? Promise.resolve(null)
    : fetch(new URL('/api/where', location.origin), { signal: AbortSignal.timeout?.(4000) }).then(r => r.ok ? r.json() : null).then(w => w && [w.city, w.country].filter(Boolean).join(', ') || null).catch(() => null);
  let sessionStart = null;
  function startStaffSession(isNewLogin) {
    if (!sessionStart) sessionStart = (async () => {
      const args = { p_label: deviceLabel(), p_new_login: isNewLogin };
      const where = isNewLogin ? await Promise.race([place, new Promise(r => setTimeout(r, 800, null))]) : null;
      let { data, error } = await window.vertexSupabase.rpc('start_staff_session', where ? { ...args, p_place: where } : args);
      if (error && where && error.code === 'PGRST202') ({ data, error } = await window.vertexSupabase.rpc('start_staff_session', args));
      if (error) console.warn('[Vertex-CBS] Access check unavailable:', error.message);
      window.vxAccess = error ? null : data;
      document.dispatchEvent(new Event('vx:access'));
    })();
    return sessionStart;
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
      cbsNavAudit: isSuper || isBranchMgr || isAuditor,
      cbsNavReports: true, // everybody has daily reports; the other tabs are limited in live-data.js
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
    if (typeof staffOfficer !== 'undefined') staffOfficer = { id: profile.staff_code || '', name: profile.full_name || '', branch: branchName };
    window.vxApplyMenu?.(); // the rights of the user group decide last
  }


  // ---- Shared member hydration: members + photo/signature docs -> REG_CUSTOMERS ----
  const fmtDate = d => new Date(d).toLocaleDateString('en-US', { month: 'short', day: '2-digit', year: 'numeric' });
  let hydrating = null;
  window.vertexHydrateMembers = function (opts) {
    if (hydrating) return hydrating;
    hydrating = (async () => {
      try {
        const sb = window.vertexSupabase;
        if (!sb || !window.vertexAuthProfile || typeof REG_CUSTOMERS === 'undefined') return;
        // The server sends at most 1,000 rows at a time.
        const all = async build => {
          const out = [];
          for (let from = 0; ; from += 1000) {
            const { data, error } = await build().range(from, from + 999);
            if (error) throw error;
            out.push(...(data || []));
            if (!data || data.length < 1000) return out;
          }
        };
        let data, kd, inst, fromApp = new Set(), left = new Map();
        try {
          [data, kd, inst] = await Promise.all([
            all(() => sb.from('members').select('id, member_number, channel, fan, fin, id_type, full_name, gender, date_of_birth, phone, kyc_status, city, subcity, woreda, occupation, nominee_name, nominee_phone, created_at, kind, employer_id, user_id, branches(name)').order('created_at', { ascending: false }).order('id')),
            all(() => sb.from('kyc_documents').select('member_id, doc_type, storage_path, created_at').in('doc_type', ['photo', 'signature']).order('created_at', { ascending: false }).order('id')),
            sb.rpc('institution_names').then(r => r.data || []),
            // Opened by the app with the first payment. The ID check is still to do.
            sb.from('members').select('id').not('app_opened_at', 'is', null).limit(1000).then(r => { fromApp = new Set((r.data || []).map(x => x.id)); }),
            all(() => sb.from('members').select('id, left_at, left_how').not('left_at', 'is', null).order('id')).then(l => { left = new Map(l.map(x => [x.id, x])); }, () => { })
          ]);
        } catch (e) { if (typeof showToast === 'function') showToast('Could not load members: ' + e.message, true); return; }

        // latest photo / signature per member
        const docs = {};
        kd.forEach(k => { const key = k.member_id + ':' + k.doc_type; if (!docs[key]) docs[key] = k.storage_path; });
        const paths = Object.values(docs), urlByPath = {};
        for (let i = 0; i < paths.length; i += 500) {
          const { data: signed } = await sb.storage.from('member-docs').createSignedUrls(paths.slice(i, i + 500), 3600);
          (signed || []).forEach(x => { if (x && x.signedUrl) urlByPath[x.path] = x.signedUrl; });
        }

        const employers = new Map(inst.map(x => [x.id, x.name]));
        const given = v => v && v !== 'Not given';
        const KYC = { verified: 'Verified', pending: 'Pending', kyc_waiting: 'KYC waiting', rejected: 'Rejected' };
        const age = d => { if (!d) return null; const b = new Date(d), n = new Date(); return n.getFullYear() - b.getFullYear() - (n.getMonth() < b.getMonth() || (n.getMonth() === b.getMonth() && n.getDate() < b.getDate()) ? 1 : 0); };
        const known = new Map(REG_CUSTOMERS.map(c => [c._dbId, c]));
        const list = data.map(m => {
          const c = known.get(m.id) || { accounts: [], totalBalance: 0, bal: 0, activeLoan: 0, loanBalance: 0, shares: 0 };
          const cid = m.member_number || m.id.slice(0, 8).toUpperCase(), photo = docs[m.id + ':photo'], sig = docs[m.id + ':signature'];
          return Object.assign(c, {
            _dbId: m.id, id: cid, memberNumber: cid, name: m.full_name, phone: m.phone, channel: m.channel, usesApp: !!m.user_id,
            fan: m.fan || '', fin: m.fin || '', idType: m.id_type || m.channel, gender: m.gender || '', dob: m.date_of_birth || '', age: age(m.date_of_birth),
            createdAt: m.created_at, joinDate: fmtDate(m.created_at), branch: m.branches?.name || '',
            region: m.city, woreda: m.woreda || '', address: [m.subcity, m.woreda, m.city].filter(given).join(', '), occupation: m.occupation || '',
            nominee: [m.nominee_name, m.nominee_phone].filter(given).join(', '),
            kind: m.kind || 'individual', employer: employers.get(m.employer_id) || '',
            status: m.kyc_status, toCheck: fromApp.has(m.id), leftAt: left.get(m.id)?.left_at || '', kyc: left.has(m.id) ? (left.get(m.id).left_how === 'died' ? 'Inactive, died' : 'Inactive, left') : fromApp.has(m.id) ? 'Opened in the app, check the ID' : KYC[m.kyc_status] || m.kyc_status,
            hasPhoto: !!photo || (m.kind || 'individual') !== 'individual', photo: urlByPath[photo] || '', hasSig: !!sig, signature: urlByPath[sig] || ''
          });
        });
        const byId = new Map(list.map(c => [c._dbId, c]));
        window.vxMember = id => byId.get(id);
        REG_CUSTOMERS.length = 0;
        list.forEach(c => REG_CUSTOMERS.push(c));
        window.vxAttachMoney?.();
        if (typeof window.renderRegCustomerTable === 'function') window.renderRegCustomerTable();
        if (opts && opts.toast && typeof showToast === 'function') showToast('Members refreshed from database');
      } finally { hydrating = null; }
    })();
    return hydrating;
  };

  // Upload a photo/signature/ID scan to private storage and record it in kyc_documents.
  window.vertexMemberDocs = {
    async upload(c, docType, file) {
      const sb = window.vertexSupabase;
      if (!sb || !window.vertexAuthProfile) return { error: new Error('Not signed in') };
      if (!c || !c._dbId) {
        const err = new Error('This customer is not saved to the database yet');
        if (typeof showToast === 'function') showToast(err.message, true);
        return { error: err };
      }
      const fail = e => { if (typeof showToast === 'function') showToast('Upload failed: ' + e.message, true); return { error: e }; };
      // Saved as a JPG of a normal size, so every browser can open it. A file that is not a picture is refused here.
      try {
        const img = await createImageBitmap(file), k = Math.min(1, 1600 / Math.max(img.width, img.height)), c = document.createElement('canvas');
        if (img.width < 40 || img.height < 20) return fail(new Error('This picture is too small to read'));
        c.width = Math.round(img.width * k); c.height = Math.round(img.height * k);
        const x = c.getContext('2d'); x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height); x.drawImage(img, 0, 0, c.width, c.height);
        file = new Blob([Uint8Array.from(atob(c.toDataURL('image/jpeg', .88).split(',')[1]), b => b.charCodeAt(0))], { type: 'image/jpeg' });
      } catch (_) { return fail(new Error('This picture cannot be read. Choose a JPG or PNG picture')); }
      // The database first says whether this person may add this document, in plain words, and gives the place for the file.
      const { data: path, error } = await sb.rpc('member_doc_start', { p_member: c._dbId, p_type: docType, p_ext: 'jpg' });
      if (error) return fail(error);
      const up = await sb.storage.from('member-docs').upload(path, file, { contentType: 'image/jpeg', upsert: false });
      if (up.error) return fail(up.error);
      const ins = await sb.rpc('member_doc_save', { p_path: path });
      if (ins.error) return fail(ins.error);
      if (typeof showToast === 'function') showToast(`${{ photo: 'Photo', signature: 'Signature' }[docType] || window.vxInstitutionDocs?.[docType] || 'ID scan'} saved to database`);
      return { path };
    }
  };

  // Keep the list fresh when returning to the tab.
  window.addEventListener('focus', () => { if (window.vertexAuthProfile) window.vertexHydrateMembers(); });

  // Staff Portal Login Integration (#lgo in member-registration.html)
  const lgo = document.getElementById('lgo');
  if (lgo && document.getElementById('lstaff')) {
    lgo.addEventListener('click', async e => {
      const sb = window.vertexSupabase;
      if (!sb) return;
      e.preventDefault();
      e.stopImmediatePropagation();

      // Staff registered without an email sign in with their username.
      const typed = (document.getElementById('lstaff')?.value || '').trim();
      const email = typed && !typed.includes('@') ? typed.toLowerCase() + '@staff.vertex.local' : typed;
      const password = document.getElementById('lpw')?.value || '';
      if (!email || !password) {
        if (typeof showToast === 'function') showToast('Username or email, and password, are required', true);
        return;
      }

      lgo.disabled = true;
      // A new sign-in starts a new time in screen-timer.js.
      localStorage.removeItem('vx-last-used');
      const { data, error } = await sb.auth.signInWithPassword({ email, password });
      if (error || !data?.user) {
        lgo.disabled = false;
        if (typeof showToast === 'function') showToast(error?.code === 'captcha_failed' ? 'The safety check did not pass. Reload the page and try again.' : error?.message || 'Invalid credentials', true);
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
        await sb.auth.signOut({ scope: 'local' });
        lgo.disabled = false;
        if (typeof showToast === 'function') showToast('Unauthorized: Staff account required.', true);
        return;
      }

      applyStaffRoleUI(profile);
      await startStaffSession(true);
      await syncBranchMembersFromSupabase();
      lgo.disabled = false;
      if (typeof view === 'function' && !document.getElementById('login')?.hidden) view('dashboard');
    }, true);

    async function syncBranchMembersFromSupabase() { return window.vertexHydrateMembers(); }

    const origSignOut = window.signOut;
    window.signOut = async function () {
      try { if (window.vertexSupabase && window.vertexAuthProfile) await window.vertexSupabase.rpc('end_staff_session', { p_label: deviceLabel() }); } catch (_) { }
      try { if (window.vertexSupabase) await window.vertexSupabase.auth.signOut(); } catch (_) { }
      window.vertexAuthProfile = null;
      // If the server could not be reached the saved session survives, so remove it here too.
      Object.keys(localStorage).filter(k => k.startsWith('sb-')).forEach(k => localStorage.removeItem(k));
      if (typeof origSignOut === 'function') origSignOut.apply(this, arguments);
      // Reload so the previous officer's member data does not stay in memory on a shared computer.
      window.location.reload();
    };
    // The sidebar button only switched screens and left the session signed in.
    const logoutBtn = document.getElementById('logoutBtn');
    if (logoutBtn) logoutBtn.onclick = () => window.signOut();

    // Restore Supabase Auth session on page refresh (Staff Portal)
    if (!window.__vertexStaffSessionRestored && window.vertexSupabase) {
      window.__vertexStaffSessionRestored = true;
      window.vertexSupabase.auth.onAuthStateChange(async (event, session) => {
        if (event !== 'INITIAL_SESSION' && event !== 'SIGNED_IN') return;
        if (!session?.user) return;
        if (window.vertexAuthProfile?.id === session.user.id) { window.vertexHydrateMembers(); return; }

        const { profile, error: profErr } = await fetchTrustedProfile(session.user.id);
        if (profErr) {
          console.error('[Vertex-CBS] Session profile restore error:', profErr.message);
          return;
        }
        if (!profile || profile.account_status !== 'active' || profile.role === 'customer') {
          await window.vertexSupabase.auth.signOut({ scope: 'local' });
          return;
        }
        applyStaffRoleUI(profile);
        await startStaffSession(event === 'SIGNED_IN');
        await syncBranchMembersFromSupabase();
        // Only leave the sign-in screen; do not pull the user back from a page they already opened.
        if (typeof view === 'function' && !document.getElementById('login')?.hidden) view('dashboard');
      });
    }
  }

  // Persist Staff New Member Registration to Supabase public.members (hooked after branch-portal-addon.js)
  // The success page is shown only after the database accepted the member.
  // Everything on the form that has no column of its own is kept in members.application.
  const APPLICATION = ['edu', 'mar', 'work', 'fam_m', 'fam_f', 'issue', 'expiry', 'kebele', 'house', 'email', 'pobox', 'efn', 'efa', 'egf', 'ecity', 'eworeda', 'ephone', 'eemail',
    'heard', 'heardother', 'intro', 'introno', 'purchased', 'regfee', 'monthly', 'paym', 'wit1', 'wit2', 'wit3', 'signname', 'signdate'];
  const written = v => String(v ?? '').trim().slice(0, 200);
  const pick = (o, keys) => Object.fromEntries(keys.map(k => [k, written(o[k])]).filter(([, v]) => v));
  const relation = r => /\b(spouse|wife|husband)\b/i.test(r) ? 'Spouse' : /\b(father|mother|parents?)\b/i.test(r) ? 'Parent' : /\b(brother|sister|siblings?)\b/i.test(r) ? 'Sibling' : /\b(son|daughter|child|children)\b/i.test(r) ? 'Child' : 'Other';
  if (document.getElementById('lstaff')) window.submitApplication = async function (d) {
    const sb = window.vertexSupabase, prof = window.vertexAuthProfile;
    if (!sb || !prof) throw new Error('Sign in first. Nothing was saved.');
    const photoFile = document.getElementById('photo')?.files?.[0] || null;
    if (window.vxPhoneTaken?.(d.phone) && !confirm('Another member already uses this phone number. Save anyway?')) return null;
    let branchId = prof.branch_id;
    if (!branchId) {
      const { data: br } = await sb.from('branches').select('id').eq('is_active', true).order('created_at').limit(1).maybeSingle();
      branchId = br?.id;
    }
    if (!branchId) throw new Error('Not saved: there is no active branch.');
    const fayda = d.channel === 'Fayda', dob = String(d.dob || '');
    const heirs = (d.heirs || []).slice(0, 6).map(h => pick(h, ['name', 'rel', 'share', 'region', 'woreda', 'phone'])).filter(h => h.name);
    const application = pick(d, APPLICATION);
    if (heirs.length) application.heirs = heirs;
    const { data, error } = await sb.from('members').insert({
      branch_id: branchId,
      channel: fayda ? 'fayda' : 'manual',
      fan: d.fan || null,
      fin: d.fin || null,
      id_type: d.idtype || (fayda ? 'Fayda NID' : 'Manual'),
      id_number: (!fayda && d.idno) || null,
      full_name: [d.fn, d.fa, d.gf].filter(Boolean).join(' '),
      gender: /female/i.test(d.sex || '') ? 'Female' : /male/i.test(d.sex || '') ? 'Male' : null,
      date_of_birth: /^\d{4}-\d{2}-\d{2}$/.test(dob) ? dob : null,
      phone: d.phone,
      city: d.region || 'Not given',
      subcity: d.subcity || 'Not given',
      woreda: d.woreda || null,
      occupation: d.prof || null,
      // The first heir is the nominee.
      nominee_name: heirs[0]?.name || 'Not given',
      nominee_relationship: relation(heirs[0]?.rel || ''),
      nominee_phone: heirs[0]?.phone || 'Not given',
      application,
      employer_id: document.getElementById('vxEmployer')?.value || null,
      kyc_status: 'pending'
    }).select('id, member_number').single();
    if (error) throw new Error('Not saved: ' + error.message);
    if (photoFile) await window.vertexMemberDocs.upload({ _dbId: data.id }, 'photo', photoFile);
    if (document.getElementById('vxEmployer')) document.getElementById('vxEmployer').value = '';
    await window.vertexHydrateMembers();
    window.vxRefreshBadges?.();
    return data;
  };
})();

