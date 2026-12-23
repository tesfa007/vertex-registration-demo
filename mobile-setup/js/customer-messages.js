// Real notifications and a conversation with the branch, for a signed-in customer. Load last.
(function () {
  'use strict';
  const drawer = document.getElementById('modalNotif'), root = document.getElementById('cmRoot'), dot = document.querySelector('.sacco-notif-dot');
  if (!drawer || !root) return;
  const css = document.createElement('style');
  css.textContent = `#cmRoot{font-size:13px;color:#0A1C1A}#cmRoot .t{display:flex;gap:6px;margin-bottom:12px}#cmRoot .t button{flex:1;padding:9px;border:1px solid #CFE0DD;border-radius:10px;background:#fff;font-weight:600;font-size:13px;font-family:inherit;color:#52716E}
#cmRoot .t button[aria-selected=true]{background:#154F4B;color:#fff;border-color:#154F4B}#cmRoot .l{max-height:46vh;overflow-y:auto;display:flex;flex-direction:column;gap:8px}#cmRoot .n{border:1px solid #DDE8E6;border-radius:10px;padding:10px 12px}#cmRoot .n.new{background:#F1FBF6;border-color:#8FD9B4}
#cmRoot p{margin:3px 0;white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.45}#cmRoot small{color:#5F7A77;font-size:11.5px}#cmRoot .b{align-self:flex-start;max-width:82%}#cmRoot .b p{background:#EDF1F0;border-radius:10px;padding:8px 11px}#cmRoot .b.me{align-self:flex-end}#cmRoot .b.me p{background:#DDF3E8}
#cmRoot textarea,#cmRoot input{width:100%;box-sizing:border-box;border:1px solid #CFE0DD;border-radius:10px;padding:10px;font-size:14px;font-family:inherit;margin-top:4px}#cmRoot label{display:block;font-weight:600;margin-bottom:10px}#cmRoot textarea{padding-right:58px}#cmRoot .go{width:100%;margin-top:8px;padding:11px;border:0;border-radius:10px;background:#154F4B;color:#fff;font-weight:700;font-size:14px;font-family:inherit}#cmRoot .go:disabled{opacity:.5}#cmRoot .e{color:#A3281B;margin:0 0 8px}#cmRoot .x{padding:22px 8px;text-align:center;color:#5F7A77}`;
  document.head.appendChild(css);
  const sb = () => window.vertexSupabase;
  const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const when = d => new Date(d).toLocaleString('en-GB', { timeZone: 'Africa/Addis_Ababa', dateStyle: 'medium', timeStyle: 'short' });
  const rpc = async (n, a) => { const r = await sb().rpc(n, a); if (r.error) throw new Error(r.error.code === 'PGRST202' ? 'Messages are not available yet.' : r.error.message); return r.data; };
  const KINDS = ['money', 'account', 'loan'];
  let who = null, tab = 'news', timer = null;

  // 'none' = not signed in, 'staff' = a staff member uses this browser, 'customer' = signed in.
  async function role() {
    if (!sb()) return 'none';
    const { data } = await sb().auth.getSession(), id = data?.session?.user?.id;
    if (!id) return 'none';
    const p = await sb().from('profiles').select('role').eq('id', id).maybeSingle();
    if (p.error) throw new Error(p.error.message);
    return p.data?.role === 'customer' ? 'customer' : 'staff';
  }
  async function check() {
    if (who !== 'customer' || document.hidden) return;
    try { const c = await rpc('inbox_counts'); dot.style.display = c.notifications || c.chats ? 'block' : 'none'; } catch (_) { }
  }
  function signIn() {
    root.innerHTML = '<form><p>Sign in to see your notifications and write to your branch.</p><p class="e" role="alert" hidden></p><label>Email<input name="email" type="email" required autocomplete="username"></label><label>Password<input name="pw" type="password" required autocomplete="current-password"></label><button class="go">Sign in</button></form>';
    root.querySelector('form').onsubmit = async e => {
      e.preventDefault(); const f = e.target, err = f.querySelector('.e'), b = f.querySelector('.go'); b.disabled = true; err.hidden = true;
      try { const r = await window.vertexCustomerAuth.signIn(f.email.value.trim(), f.pw.value); if (r.error) throw r.error; await show(); }
      catch (x) { err.textContent = x.message; err.hidden = false; b.disabled = false; }
    };
  }
  const frame = () => { root.innerHTML = `<div class="t" role="tablist"><button type="button" role="tab" data-t="news" aria-selected="${tab === 'news'}">Notifications</button><button type="button" role="tab" data-t="chat" aria-selected="${tab === 'chat'}">My branch</button></div><div data-b><p class="x">Loading</p></div>`; root.querySelectorAll('[data-t]').forEach(b => { b.onclick = () => { tab = b.dataset.t; show(); }; }); return root.querySelector('[data-b]'); };
  async function show() {
    clearInterval(timer);
    try {
      who = await role();
      if (who === 'none') return signIn();
      if (who === 'staff') { root.innerHTML = '<p class="x">You are signed in as staff in this browser. Use Messages in the staff portal.</p>'; return; }
      const b = frame();
      if (tab === 'news') {
        const r = await rpc('my_notifications');
        b.innerHTML = '<div class="l">' + (r.list.map(n => `<div class="n ${n.read_at ? '' : 'new'}"><b>${esc(n.title)}</b><p>${esc(n.body)}</p><small>${esc(when(n.created_at))}</small></div>`).join('') || '<p class="x">No notifications yet.</p>') + '</div>';
        if (r.list.some(n => !n.read_at)) await rpc('mark_notifications_read');
      } else await chat(b);
      check();
    } catch (x) { root.innerHTML = `<p class="e" role="alert">${esc(x.message)}</p>`; }
  }
  async function chat(b) {
    let last = null;
    const pull = async () => {
      const r = await rpc('my_branch_chat');
      if (!r.linked) { b.innerHTML = '<p class="x">Your sign-in is not linked to a member record yet. Please contact your branch.</p>'; return; }
      if (!b.querySelector('.l')) {
        b.innerHTML = `<p class="e" role="alert" hidden></p><div class="l" aria-live="polite"></div><textarea rows="2" maxlength="2000" aria-label="Message" placeholder="Write to ${esc(r.branch)}"></textarea><button type="button" class="go">Send</button>`;
        b.querySelector('.go').onclick = async e => {
          const t = b.querySelector('textarea'), err = b.querySelector('.e'); if (!t.value.trim()) return;
          e.target.disabled = true; err.hidden = true;
          try { await rpc('write_to_branch', { p_body: t.value }); t.value = ''; await pull(); } catch (x) { err.textContent = x.message; err.hidden = false; }
          e.target.disabled = false;
        };
      }
      const key = r.messages.length + (r.messages.at(-1)?.id || ''); if (key === last) return; last = key;
      const l = b.querySelector('.l');
      l.innerHTML = r.messages.map(m => `<div class="b ${m.mine ? 'me' : ''}"><small>${m.mine ? 'You' : esc(m.from)}, ${esc(when(m.at))}</small><p>${esc(m.body)}</p></div>`).join('') || '<p class="x">Write to your branch. The answer appears here.</p>';
      l.scrollTop = l.scrollHeight;
    };
    await pull();
    timer = setInterval(() => { if (!document.hidden && b.isConnected) pull().catch(() => { }); }, 8000);
  }

  window.openNotifDrawer = () => { drawer.classList.add('active'); show(); };
  window.closeNotifDrawer = () => { drawer.classList.remove('active'); clearInterval(timer); check(); };
  window.toggleNotifSetting = async on => {
    const box = document.getElementById('toggleNotifs');
    try { if (await role() !== 'customer') throw new Error('Sign in under Messages first'); await rpc('save_notification_settings', { p_muted: on ? [] : KINDS }); showToast(on ? 'Notifications on' : 'Notifications off'); }
    catch (x) { box.checked = !on; showToast(x.message); }
  };
  (async () => {
    try { who = await role(); if (who === 'customer') { check(); const r = await rpc('my_notifications', { p_limit: 1 }); document.getElementById('toggleNotifs').checked = !KINDS.every(k => r.muted.includes(k)); } } catch (_) { }
    setInterval(check, 60000);
  })();
})();
