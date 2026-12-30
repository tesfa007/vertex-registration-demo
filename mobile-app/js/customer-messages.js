// Real notifications and a conversation with the branch, for a signed-in customer. Load last.
(function () {
  'use strict';
  const drawer = document.getElementById('modalNotif'), root = document.getElementById('cmRoot'), dot = document.querySelector('.sacco-notif-dot');
  if (!drawer || !root) return;
  const css = document.createElement('style');
  css.textContent = `#cmRoot{font-size:13.5px;color:var(--tx,#F4F6F4)}#cmRoot .t{display:flex;gap:4px;padding:4px;margin-bottom:12px;background:var(--h,rgba(255,255,255,.08));border-radius:99px}#cmRoot .t button{flex:1;min-height:40px;border:0;border-radius:99px;background:none;font:600 13px/1 inherit;font-family:inherit;color:var(--mu,#8C948E)}
#cmRoot .t button[aria-selected=true]{background:var(--tx,#F4F6F4);color:var(--s,#101312)}#cmRoot .l{max-height:46vh;overflow-y:auto;display:flex;flex-direction:column;gap:8px}#cmRoot .n{background:var(--h,rgba(255,255,255,.08));border:1px solid transparent;border-radius:18px;padding:12px 14px}#cmRoot .n.new{border-color:var(--gn,#53FE7A)}
#cmRoot p{margin:3px 0;white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.45}#cmRoot small{color:var(--mu,#8C948E);font-size:11.5px}#cmRoot .b{align-self:flex-start;max-width:82%}#cmRoot .b p{background:var(--h,rgba(255,255,255,.08));border-radius:16px;padding:9px 13px}#cmRoot .b.me{align-self:flex-end;text-align:right}#cmRoot .b.me p{background:#53FE7A;color:#081109;text-align:left}
#cmRoot textarea{width:100%;box-sizing:border-box;border:1px solid var(--h,rgba(255,255,255,.08));border-radius:16px;padding:12px 14px;font-size:16px;font-family:inherit;margin-top:10px;background:var(--h,rgba(255,255,255,.08));color:inherit;resize:none}#cmRoot .go{width:100%;min-height:48px;margin-top:8px;border:0;border-radius:99px;background:#53FE7A;color:#081109;font-weight:700;font-size:14px;font-family:inherit}#cmRoot .go:disabled{opacity:.5}#cmRoot .e{color:#FF6B6B;margin:0 0 8px}#cmRoot .x{padding:22px 8px;text-align:center;color:var(--mu,#8C948E)}`;
  // The dark look sets every text to white, also on the green message of the member. Dark text on green can be read.
  const G = 'html body #phoneStage#phoneStage#phoneStage#phoneStage#phoneStage #cmRoot ';
  css.textContent += `${G}.b.me p,${G}.go{color:#081109!important;-webkit-text-fill-color:#081109!important}`;
  // The window keeps its size: the list scrolls, the writing box stays at the bottom, above the keyboard.
  const W = 'html body #phoneStage#phoneStage#phoneStage #modalNotif .sacco-drawer-sheet';
  css.textContent += `${W}{display:flex;flex-direction:column;height:88%;max-height:88%;overflow:hidden;padding-bottom:0}${W}>*{flex:none}${W} #cmRoot{flex:1;min-height:0;display:flex;flex-direction:column}#cmRoot .t{flex:none}#cmRoot [data-b]{flex:1;min-height:0;display:flex;flex-direction:column}
#cmRoot .l{flex:1;min-height:0;max-height:none;overscroll-behavior:contain;padding-bottom:14px}#cmRoot .l>:first-child{margin-top:auto}#cmRoot .l.top>:first-child{margin-top:0}#cmRoot .l>*{flex:none}
#cmRoot .w{flex:none;display:flex;gap:8px;align-items:flex-end;padding:10px 0 calc(14px + env(safe-area-inset-bottom,0px));border-top:1px solid var(--h,rgba(255,255,255,.08))}#cmRoot .w textarea{transition:none!important;flex:1;min-width:0;margin:0;height:48px;max-height:120px;line-height:22px}#cmRoot .w .go{width:auto;flex:none;margin:0;padding:0 20px;min-height:48px}`;
  document.head.appendChild(css);
  // The keyboard covers the bottom of the page on most phones. The window moves up by that height.
  const sheet = drawer.querySelector('.sacco-drawer-sheet'), end = () => { const l = root.querySelector('.l:not(.top)'); if (l) l.scrollTop = l.scrollHeight; };
  const lift = () => {
    const v = window.visualViewport; if (!v) return;
    const stage = document.getElementById('phoneStage'), box = stage.getBoundingClientRect(), z = box.width / stage.clientWidth || 1, hid = (box.bottom - v.offsetTop - v.height) / z, up = drawer.classList.contains('active') && root.contains(document.activeElement) && hid > 80 ? hid : 0;
    const room = stage.clientHeight - up; sheet.style.setProperty('margin-bottom', up + 'px', 'important');
    if (up) { sheet.style.setProperty('height', room * .96 + 'px', 'important'); sheet.style.setProperty('max-height', room * .96 + 'px', 'important'); end(); } else { sheet.style.removeProperty('height'); sheet.style.removeProperty('max-height'); }
  };
  window.visualViewport?.addEventListener('resize', lift); window.visualViewport?.addEventListener('scroll', lift);
  root.addEventListener('focusin', () => setTimeout(() => { lift(); end(); }, 60)); root.addEventListener('focusout', () => setTimeout(lift, 60));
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
    root.innerHTML = '<p>Sign in to see your notifications and write to your branch.</p><button type="button" class="go">Sign in</button>';
    root.querySelector('.go').onclick = () => { closeNotifDrawer(); window.vxAccount.signIn(); };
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
        b.innerHTML = '<div class="l top">' + (r.list.map(n => `<div class="n ${n.read_at ? '' : 'new'}"><b>${esc(n.title)}</b><p>${esc(n.body)}</p><small>${esc(when(n.created_at))}</small></div>`).join('') || '<p class="x">No notifications yet.</p>') + '</div>';
        if (r.list.some(n => !n.read_at)) await rpc('mark_notifications_read');
      } else await chat(b);
      check();
    } catch (x) { root.innerHTML = `<p class="e" role="alert">${esc(x.message)}</p>`; }
  }
  async function chat(b) {
    let last = null;
    const pull = async own => {
      const r = await rpc('my_branch_chat');
      if (!r.linked) { b.innerHTML = '<p class="x">Connect or apply for your membership first.</p>'; return; }
      if (!b.querySelector('.l')) {
        b.innerHTML = `<p class="e" role="alert" hidden></p><div class="l" aria-live="polite"></div><div class="w"><textarea rows="1" maxlength="2000" aria-label="Message" placeholder="Write a message"></textarea><button type="button" class="go">Send</button></div>`;
        const box = b.querySelector('textarea'); box.oninput = () => { box.style.height = '48px'; if (box.value) box.style.height = Math.min(120, box.scrollHeight + 2) + 'px'; };
        // Stays at the last message when the keyboard or a taller writing box takes room.
        const l = b.querySelector('.l'); let low = true; l.onscroll = () => { if (l.clientHeight === tall) low = l.scrollHeight - l.scrollTop - l.clientHeight < 90; }; let tall = 0; new ResizeObserver(() => { tall = l.clientHeight; if (low) end(); }).observe(l);
        b.querySelector('.go').onclick = async e => {
          const t = b.querySelector('textarea'), err = b.querySelector('.e'); if (!t.value.trim()) return;
          e.target.disabled = true; err.hidden = true;
          try { await rpc('write_to_branch', { p_body: t.value }); t.value = ''; t.oninput(); await pull(true); } catch (x) { err.textContent = x.message; err.hidden = false; }
          e.target.disabled = false;
        };
      }
      const key = r.messages.length + (r.messages.at(-1)?.id || ''); if (key === last) return; last = key;
      const l = b.querySelector('.l'), low = own || !l.children.length || l.scrollHeight - l.scrollTop - l.clientHeight < 90;
      l.innerHTML = r.messages.map(m => `<div class="b ${m.mine ? 'me' : ''}"><small>${m.mine ? 'You' : esc(m.from)}, ${esc(when(m.at))}</small><p>${esc(m.body)}</p></div>`).join('') || '<p class="x">Write to your branch. The answer appears here.</p>';
      if (low) requestAnimationFrame(end); // whoever reads older messages is not moved
    };
    await pull();
    timer = setInterval(() => { if (!document.hidden && b.isConnected) pull().catch(() => { }); }, 8000);
  }

  window.openNotifDrawer = () => { drawer.classList.add('active'); show(); };
  window.closeNotifDrawer = () => { drawer.classList.remove('active'); document.activeElement?.blur?.(); lift(); clearInterval(timer); check(); };
  window.toggleNotifSetting = async on => {
    const box = document.getElementById('toggleNotifs');
    try { if (await role() !== 'customer') throw new Error('Sign in under Messages first'); await rpc('save_notification_settings', { p_muted: on ? [] : KINDS }); showToast(on ? 'Notifications on' : 'Notifications off'); }
    catch (x) { box.checked = !on; showToast(x.message); }
  };
  // customer-account.js tells when somebody signed in.
  document.addEventListener('vx:customer', async () => {
    try { who = await role(); if (who === 'customer') { check(); const r = await rpc('my_notifications', { p_limit: 1 }); document.getElementById('toggleNotifs').checked = !KINDS.every(k => r.muted.includes(k)); } } catch (_) { }
  });
  // The window belongs to the member pages. Opened from another page it would be invisible and block that page.
  window.vxOpenChat = () => { if (appState.currentPane !== 'stepDashboard') return; tab = 'chat'; openNotifDrawer(); };
  setInterval(check, 60000);
})();
