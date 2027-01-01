// Closes the screen when nobody uses it. A counter shows the time left, a warning comes before the end.
// The Super Admin sets the time for all staff in Admin, Organization.
(() => {
  const K = window.vxKit; if (!K || !document.getElementById('lstaff')) return;
  const { esc, rpc, say, isSuper } = K, KEY = 'vx-last-used', OUT = 'vx-idle-out', me = () => window.vertexAuthProfile;
  let rule = null, last = Date.now(), used = false, tick = null, warn = null, closing = false, asked = 0;
  const get = k => { try { return localStorage.getItem(k); } catch (_) { return null; } }, put = (k, v) => { try { localStorage.setItem(k, v); } catch (_) { } };
  // The last use is shared by all open tabs of the same person: work in one tab keeps the others open.
  const shared = () => { const [who, at] = (get(KEY) || '').split('|'); return who === me()?.id ? Math.min(Number(at) || 0, Date.now()) : 0; };
  const limit = () => rule.minutes * 60000, left = () => limit() - (Date.now() - last), warnMs = () => Math.min(rule.warn * 1000, limit() / 2);
  const clock = ms => { const s = Math.max(0, Math.ceil(ms / 1000)); return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`; };
  const use = () => { last = Date.now(); put(KEY, `${me()?.id}|${last}`); };

  const pills = [];
  function place() {
    if (pills.length) return;
    for (const [box, cls] of [[document.querySelector('.cbs-nav-right'), 'st-dock'], [document.querySelector('.cbs-mobile-bar'), 'st-bar']]) {
      if (!box) continue;
      const b = document.createElement('button'); b.type = 'button'; b.className = 'st-count ' + cls; b.hidden = true;
      b.innerHTML = `<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="13" r="8"/><path d="M12 9v4l2 2M9 2h6"/></svg><span>${cls === 'st-dock' ? 'Screen closes in ' : ''}<b></b></span>`;
      b.onclick = () => { if (!isSuper()) return say('The screen closes by itself when nobody uses it. Every click or key starts the time again'); window.navTo?.('adminView'); document.getElementById('cbsGlobalNav')?.classList.remove('open'); K.openAdmin('org'); };
      if (cls === 'st-dock') box.prepend(b); else box.insertBefore(b, box.lastElementChild); pills.push(b);
    }
  }
  function paint() {
    const on = Boolean(rule?.minutes && rule.show && me()), t = on ? clock(left()) : '';
    pills.forEach(p => { p.hidden = !on; p.querySelector('b').textContent = t; p.title = `Nobody used the screen for ${clock(Date.now() - last)}. It closes after ${rule?.minutes} minutes`; p.classList.toggle('low', on && left() <= warnMs()); });
  }

  async function close() {
    if (closing) return; closing = true; clearInterval(tick); warn?.remove(); warn = null;
    const d = document.createElement('dialog'); d.className = 'st-cover'; d.innerHTML = '<p>Closing the screen</p>'; d.addEventListener('cancel', e => e.preventDefault()); document.body.append(d); d.showModal();
    put(OUT, String(rule.minutes));
    // Somebody else signed in from another tab: show their screen, do not sign them out.
    try { const s = (await window.vertexSupabase.auth.getSession()).data.session; if (s && s.user.id !== me()?.id) { localStorage.removeItem(OUT); return location.reload(); } } catch (_) { }
    // Without internet the sign-out can hang. The screen closes anyway.
    setTimeout(() => { Object.keys(localStorage).filter(k => k.startsWith('sb-')).forEach(k => localStorage.removeItem(k)); location.reload(); }, 10000);
    window.signOut();
  }

  function warning() {
    warn = document.createElement('dialog'); warn.className = 'as-dialog st-warn'; warn.setAttribute('aria-labelledby', 'stTitle');
    warn.innerHTML = `<form method="dialog"><header><h2 id="stTitle">Are you still there?</h2></header><div class="body"><div class="st-big" aria-hidden="true"></div><p>Nobody used this screen for a while. It closes when the time is over, and work that is not saved is lost.</p><p class="st-say" role="alert"></p></div><footer><button type="button" class="as-btn alt" data-out>Sign out now</button><button type="button" class="as-btn" data-stay>Stay signed in</button></footer></form>`;
    warn.addEventListener('cancel', e => { e.preventDefault(); stay(); });
    warn.addEventListener('close', () => { if (warn && !closing) stay(); });
    warn.querySelector('[data-out]').onclick = () => { clearInterval(tick); closing = true; window.signOut(); };
    warn.querySelector('[data-stay]').onclick = stay;
    document.body.append(warn); warn.showModal(); warn.querySelector('[data-stay]').focus();
    warn.querySelector('.st-say').textContent = `The screen closes in ${Math.ceil(left() / 1000)} seconds`;
    ask();
  }
  function stay() { if (left() <= 0) return close(); use(); warn?.remove(); warn = null; paint(); }

  function check() {
    if (!me() || closing || !rule?.minutes) { if (warn) { warn.remove(); warn = null; } return paint(); }
    last = Math.max(last, shared());
    if (left() <= 0) return close();
    if (used) { used = false; put(KEY, `${me().id}|${last}`); }
    if (left() <= warnMs()) { if (!warn) warning(); warn.querySelector('.st-big').textContent = clock(left()); }
    else if (warn) { warn.remove(); warn = null; }
    paint();
    if (document.visibilityState === 'visible' && Date.now() - asked > 300000) ask();
  }
  // While the warning is open only its buttons count. After a long sleep of the computer the first move must not start the time again.
  const touched = e => {
    if (e.type === 'pointermove' && !e.movementX && !e.movementY) return;
    if (closing || warn || !rule?.minutes || !me()) return;
    if (left() <= 0) return check();
    last = Date.now(); used = true;
  };
  ['pointerdown', 'pointermove', 'keydown', 'wheel', 'touchstart'].forEach(n => document.addEventListener(n, touched, { passive: true, capture: true }));
  document.addEventListener('visibilitychange', check);

  // A new time set by the Super Admin reaches open screens within five minutes.
  async function ask() {
    asked = Date.now();
    try { rule = await rpc('my_screen_time'); } catch (_) { rule ||= { minutes: 20, warn: 60, show: true }; }
  }
  async function start() {
    if (!me()) return;
    await ask(); place();
    // The browser was closed and opened again much later: the old sign-in does not count any more.
    const before = shared();
    if (rule.minutes && !window.vxNewSignIn && before && Date.now() - before > limit()) { last = before; return close(); }
    use(); clearInterval(tick); tick = setInterval(check, 1000); check();
  }
  document.addEventListener('vx:access', start);
  if (window.vxAccess !== undefined) start();

  // Why the sign-in page is there.
  const out = get(OUT);
  if (out) {
    localStorage.removeItem(OUT);
    const p = document.createElement('p'); p.className = 'st-why'; p.setAttribute('role', 'status'); p.textContent = `The screen was closed because nobody used it for ${Number(out) === 1 ? '1 minute' : Number(out) + ' minutes'}. Sign in to go on.`;
    document.getElementById('lstaff').closest('.f').before(p);
  }

  K.idleRules = (el, o) => {
    const r = o.idle_rules, before = el.querySelector('.as-card'); if (!r || !before) return;
    const f = document.createElement('form'); f.className = 'as-card'; f.id = 'stRules';
    const pick = (n, label, list, v, hint) => `<label>${label}<select class="pay-input" name="${n}">${K.opts(list, v)}</select><small>${hint}</small></label>`;
    f.innerHTML = `<h2>Closing the screen</h2><p class="as-sub" style="margin-bottom:12px">When nobody uses a screen, it closes and the person must sign in again. This counts for all staff.</p><p class="as-err" role="alert" hidden></p><div class="as-form">
      ${pick('on', 'Close unused screens', [['true', 'Yes'], ['false', 'No, never']], String(Boolean(o.idle_minutes)), 'Every click, key or move of the mouse starts the time again.')}
      <label>Minutes without use<input class="pay-input" name="minutes" type="number" min="1" max="480" step="1" value="${esc(o.idle_minutes || 20)}"><small>1 to 480 minutes.</small></label>
      <label>Warning before it closes (seconds)<input class="pay-input" name="warn" type="number" min="10" max="300" step="1" required value="${esc(r.warn)}"><small>A window asks if the person is still there.</small></label>
      ${pick('show', 'Show the counter', [['true', 'Yes, always'], ['false', 'Only the warning']], String(r.show), 'In the menu, and at the top on a phone.')}
      ${pick('groups', 'User groups', [['false', 'The same time for everybody'], ['true', 'A group can have its own time']], String(r.groups), 'The time of a group is set in User groups.')}</div>
      <button class="as-btn" style="margin-top:12px">Save</button>`;
    before.before(f);
    const e = f.elements, err = f.querySelector('.as-err'), b = f.querySelector('.as-btn'), show = () => { const on = e.on.value === 'true'; e.minutes.disabled = !on; e.minutes.required = on; };
    e.on.onchange = show; show();
    f.onsubmit = async x => {
      x.preventDefault(); b.disabled = true; err.hidden = true;
      try {
        await rpc('save_idle_rules', { p: { on: e.on.value, minutes: e.minutes.value, warn: e.warn.value, show: e.show.value, groups: e.groups.value } });
        Object.assign(o, await rpc('org_profile')); K.applyOrg(o); await ask(); use(); check(); say(rule.minutes ? `Saved. Screens close after ${rule.minutes} minute${rule.minutes === 1 ? '' : 's'} without use` : 'Saved. Screens stay open');
      } catch (y) { err.textContent = y.message; err.hidden = false; }
      b.disabled = false;
    };
  };
})();
