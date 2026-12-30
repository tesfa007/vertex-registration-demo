// Passwords of staff: "Forgot password?" on the sign-in page, the requests in Admin, Users, and changing the own password. Load after admin-suite.js.
(function () {
  'use strict';
  const K = window.vxKit, field = document.getElementById('lpw');
  if (!K || !field) return;
  const { esc, say, rpc, dialog, when, isSuper, me } = K, sb = () => window.vertexSupabase;

  /* ---------- the sign-in page ---------- */
  const device = () => {
    const ua = navigator.userAgent, b = (ua.match(/(Edg|OPR|Firefox|Chrome|Safari)\//) || [])[1] || 'Browser';
    return ({ Edg: 'Edge', OPR: 'Opera' }[b] || b) + ' on ' + ((ua.match(/Windows|Android|iPhone|iPad|Mac OS|Linux/) || [])[0] || 'Unknown system');
  };
  const link = document.createElement('button');
  link.type = 'button'; link.className = 'auth-link'; link.id = 'lforgot'; link.textContent = 'Forgot password?';
  link.style.cssText = 'background:none;border:0;padding:6px 0;margin:-14px 0 16px auto;font-family:inherit;cursor:pointer;display:block;width:fit-content';
  field.closest('.f').after(link);
  link.onclick = () => dialog('Forgot password', `<div class="as-form"><p class="full" style="margin:0">Your administrator gives you a new password. Enter the username or email you sign in with.</p>
    <label class="full">Username or email<input class="pay-input" name="login" required maxlength="200" autocomplete="username" autocapitalize="none" spellcheck="false" value="${esc(document.getElementById('lstaff').value.trim())}"></label></div>`, {
    save: 'Ask for a new password', onSave: async (_, f) => {
      await rpc('ask_staff_password', { p_login: f.get('login').trim(), p_label: device() });
      // The same answer for every name, so this page does not show who has an account.
      K.finished('Request sent', ['If this account exists, your administrator has been told.', 'They talk to you first and then give you a password. You choose your own at the next sign-in.']);
    }
  });

  /* ---------- Admin, Users ---------- */
  K.passwordSet = async id => {
    let open;
    try { open = await rpc('close_password_request', { p_user: id, p_done: true }); } catch (_) { return say('The password was set, but the request stays in the list', true); }
    if (open) K.openAdmin('users');
  };
  K.passwordRequests = async (box, users, setPassword) => {
    if (!isSuper()) return;
    let list;
    try { list = await rpc('staff_password_requests'); } catch (x) { box.innerHTML = `<p class="as-err">${esc(x.message)}</p>`; return; }
    list = list.map(r => ({ ...r, u: users.find(u => u.id === r.user_id) })).filter(r => r.u);
    if (!list.length) return;
    box.innerHTML = `<div class="as-card" style="margin-bottom:16px"><h2 style="margin:0 0 4px;font-size:15px">Forgotten passwords (${list.length})</h2>
      <p class="as-sub" style="margin:0 0 6px">Anybody can ask on the sign-in page. Call the person or meet them before you set a password.</p>
      ${list.map((r, i) => `<div style="display:flex;flex-wrap:wrap;gap:10px;justify-content:space-between;align-items:center;padding:10px 0;border-top:1px solid rgba(21,79,75,.1)">
        <div style="min-width:0;overflow-wrap:anywhere"><b>${esc(r.u.full_name)}</b><div class="as-sub">${esc([r.u.login, r.u.branch, r.u.phone].filter(Boolean).join(', '))}</div><div class="as-sub">Asked ${esc([when(r.asked_at), r.label, r.country].filter(Boolean).join(', '))}</div></div>
        <div class="as-row"><button type="button" class="as-btn sm" data-set="${i}">Set password</button><button type="button" class="as-btn alt sm" data-no="${i}">Refuse</button></div></div>`).join('')}</div>`;
    box.onclick = async e => {
      const b = e.target.closest('button'); if (!b) return;
      if (b.dataset.set) return setPassword(list[b.dataset.set].u);
      const u = list[b.dataset.no].u;
      if (await K.sure('Refuse this request?', { yes: 'Refuse', red: true, list: [['User', u.full_name]], text: 'The password stays as it is. Do this when the person did not ask, or remembers the password. The next request for this person is possible after an hour.', run: () => rpc('close_password_request', { p_user: u.id, p_done: false }) })) { say('Request refused'); K.openAdmin('users'); }
    };
  };

  /* ---------- the own password ---------- */
  // A changed password also ends the sign-ins on other devices.
  K.otherSignInsOut = async () => { try { await sb().auth.signOut({ scope: 'others' }); } catch (_) { } };
  const passwordField = (name, label, fill) => `<label class="${name === 'old' ? 'full' : ''}">${label}<input class="pay-input" name="${name}" type="password" ${name === 'old' ? '' : 'minlength="10"'} required autocomplete="${fill}"></label>`;
  function change() {
    dialog('Change my password', `<div class="as-form">${passwordField('old', 'Password now', 'current-password')}${passwordField('a', 'New password', 'new-password')}${passwordField('b', 'Confirm new password', 'new-password')}
      <p class="as-sub full">Use at least 10 characters. You stay signed in here and are signed out on your other devices.</p></div>`, {
      save: 'Change password', onSave: async (_, f) => {
        if (f.get('a') !== f.get('b')) throw new Error('The two new passwords are different');
        if (f.get('a') === f.get('old')) throw new Error('Choose a password that is different from the one now');
        const { data: { session } } = await sb().auth.getSession();
        if (!session) throw new Error('Sign in again first');
        // A second client checks the password now, so the open sign-in of this page is not touched.
        const check = window.supabase.createClient(sb().supabaseUrl, sb().supabaseKey, { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false, storageKey: 'vx-password-check' } });
        window.vxRobotCheck?.guard(check);
        const old = await check.auth.signInWithPassword({ email: session.user.email, password: f.get('old') });
        if (old.error) throw new Error(old.error.code === 'invalid_credentials' || /invalid login/i.test(old.error.message) ? 'The password now is not correct' : old.error.message);
        const { error } = await sb().auth.updateUser({ password: f.get('a') });
        if (error) throw new Error(error.message);
        await K.otherSignInsOut();
        try { await rpc('password_changed'); } catch (_) { }
        K.finished('Password changed', ['Use the new password from now on.']);
      }
    });
  }
  const out = document.querySelector('.cbs-nav-dock-logout');
  if (out) {
    const key = document.createElement('button');
    key.type = 'button'; key.id = 'changePassword'; key.className = 'cbs-nav-dock-logout vx-key'; key.title = 'Change my password'; key.setAttribute('aria-label', 'Change my password');
    key.innerHTML = '<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="7.5" cy="15.5" r="4.5"/><path d="M10.7 12.3 20 3M16 7l3 3"/></svg>';
    key.onclick = () => { if (me()) change(); };
    out.before(key);
  }
})();
