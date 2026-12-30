// Loan requests: a card on the dashboard and a window that opens by itself when a request waits for this person.
// It shows every request with the step it is at and who has to act. The database decides who sees what (loan_panel).
// Load after super-rights.js, instant-requests.js, loan-desk.js and messaging.js.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K) return;
  const { esc, rpc, say, when, dialog, pill, me } = K;
  const css = document.createElement('style');
  css.textContent = `.lp-list{display:grid;gap:10px}.lp-one{border:1px solid rgba(21,79,75,.16);border-radius:12px;padding:12px 14px;display:grid;grid-template-columns:minmax(0,1fr) auto;gap:4px 14px;align-items:center}.lp-one.mine{border-color:var(--pri);background:#F1FAF6}
    .lp-one b{font-size:14px;overflow-wrap:anywhere}.lp-one small{display:block;font-size:12.5px;line-height:1.45;color:var(--mut)}.lp-sum{text-align:right;font-weight:700;font-size:14px;white-space:nowrap}
    .lp-steps{grid-column:1/-1;display:flex;flex-wrap:wrap;gap:6px;margin:6px 0 2px;padding:0;list-style:none;font-size:12px}.lp-steps li{padding:3px 10px;border-radius:99px;background:rgba(21,79,75,.07);color:var(--mut)}.lp-steps .ok{background:#E3F7EC;color:#0B6638}.lp-steps .now{background:#154F4B;color:#fff;font-weight:600}
    .lp-who{grid-column:1}.lp-one .as-btn{grid-column:2;justify-self:end}.lp-note{position:fixed;right:18px;bottom:92px;z-index:900;width:min(330px,calc(100vw - 36px));box-sizing:border-box;padding:14px 16px;border-radius:14px;background:#fff;border:1px solid rgba(21,79,75,.2);box-shadow:0 14px 40px -12px rgba(8,40,36,.45);font-size:13px;line-height:1.45}.lp-note b{display:block;font-size:14px}.lp-note div{display:flex;gap:8px;margin-top:10px}.lp-head{margin:14px 0 8px;font-size:13px;font-weight:600}.lp-head:first-child{margin-top:0}@media(max-width:520px){.lp-one{grid-template-columns:1fr}.lp-sum{text-align:left}.lp-who,.lp-one .as-btn{grid-column:1;justify-self:start}}`;
  document.head.appendChild(css);
  const NAME = { committee: 'Credit committee', branch: 'Branch manager', manager: 'General Manager', finance: 'Finance pays out' };
  let data = null, timer = 0, busy = false;

  const steps = r => { const l = [r.instant ? 'branch' : 'committee', ...(r.gm_needed === false ? [] : ['manager']), 'finance'], at = l.indexOf(r.stage); return `<ol class="lp-steps">${l.map((s, i) => `<li class="${i < at ? 'ok' : i === at ? 'now' : ''}"${i === at ? ' aria-current="step"' : ''}>${i < at ? '✓ ' : ''}${NAME[s]}${s === 'committee' && i === at ? ` ${r.votes} of ${data.quorum}` : ''}</li>`).join('')}</ol>`; };
  const waits = r => r.can ? 'Waiting for you' : r.people.length ? 'Waiting for ' + r.people.slice(0, 3).join(', ') + (r.people.length > 3 ? ` and ${r.people.length - 3} more` : '')
    : { committee: 'Nobody on the committee of this branch can vote yet', branch: 'Nobody in this branch can decide yet', manager: 'No General Manager is chosen for this branch yet', finance: 'No active finance officer can pay it out yet' }[r.stage];
  const one = r => `<div class="lp-one ${r.can ? 'mine' : ''}"><div><b>${esc(r.member)}</b><small>${esc([r.number, r.product, `${r.months} month${r.months === 1 ? '' : 's'}`, r.branch].filter(Boolean).join(', '))}</small><small>${r.from_app ? 'Asked in the app' : 'Entered by staff'}, ${esc(when(r.at))}</small></div><div class="lp-sum">ETB ${Number(r.amount).toLocaleString('en-US')}</div>
    ${steps(r)}<small class="lp-who">${esc(waits(r))}</small><button type="button" class="as-btn sm ${r.can ? '' : 'alt'}" data-loan="${esc(r.id)}">${!r.can ? 'See' : r.stage === 'finance' ? 'Pay out' : 'Decide'}</button></div>`;
  const parts = (max = 200) => {
    const mine = data.list.filter(r => r.can), rest = data.list.filter(r => !r.can), left = Math.max(0, max - mine.length);
    return (mine.length ? `<div class="lp-head">Waiting for you (${mine.length})</div><div class="lp-list">${mine.slice(0, max).map(one).join('')}</div>` : '')
      + (rest.length && left ? `<div class="lp-head">Waiting for others (${rest.length})</div><div class="lp-list">${rest.slice(0, left).map(one).join('')}</div>` : '') || '<p class="as-empty">No loan request is waiting.</p>';
  };
  async function open(id) {
    const r = data?.list.find(x => x.id === id); if (!r) return;
    if (r.instant) {
      const full = r.can && (await rpc('instant_requests').catch(() => [])).find(x => x.id === id);
      if (full) return window.vxInstantDecide(full, () => { window.vertexLoadLoans?.(); window.vxRefreshBadges?.(); load(); });
    }
    window.navTo('loanView'); window.openLoanTab(r.stage === 'committee' ? 'committee' : r.stage === 'branch' ? 'requests' : 'steps');
  }
  const press = (el, before) => { el.onclick = e => { const b = e.target.closest('[data-loan]'); if (b) { before?.(); open(b.dataset.loan).catch(x => say(x.message, true)); } if (e.target.closest('[data-all]')) panel(); }; };

  function fill(n) {
    const mine = data.list.filter(r => r.can).length;
    n.innerHTML = `<div class="dash-card-header"><div><h3 class="dash-card-title">Loan requests ${mine ? pill(`${mine} waiting for you`, 'wait') : ''}</h3><p class="dash-card-sub">Every request, the step it is at and who acts next</p></div>${data.list.length > 5 ? `<button type="button" class="as-btn alt sm" data-all>See all ${data.list.length}</button>` : ''}</div>${parts(5)}`;
    press(n);
  }
  const paint = () => document.querySelectorAll('.lp-card').forEach(fill);
  // The window with every request.
  function panel() {
    if (!data?.on) return window.navTo('loanView');
    document.querySelector('dialog.lp-window')?.close();
    const d = dialog('Loan requests', `<div data-lp>${parts()}</div>`); d.classList.add('lp-window'); press(d.querySelector('[data-lp]'), () => d.close());
    return d;
  }
  window.vxLoanPanel = () => load().then(panel, panel);

  // What this person was already shown today. The next day the window opens again when work still waits.
  const KEY = 'vx-loans-told', stamp = () => me().id + new Date().toDateString(), told = () => { try { const t = JSON.parse(localStorage.getItem(KEY)); return t.who === stamp() ? t.list : []; } catch (_) { return []; } };
  async function load() {
    data = await rpc('loan_panel'); paint();
    const w = document.querySelector('dialog.lp-window [data-lp]'); if (w) w.innerHTML = parts();
    return data;
  }
  // On another page a small notice in the corner, so nobody is stopped in the middle of their work.
  function corner(l) {
    document.querySelector('.lp-note')?.remove();
    const n = document.createElement('div'); n.className = 'lp-note'; n.setAttribute('role', 'status');
    n.innerHTML = `<b>${l.length === 1 ? 'A loan request waits for you' : l.length + ' loan requests wait for you'}</b>${esc(l[0].member)}, ETB ${Number(l[0].amount).toLocaleString('en-US')}${l.length > 1 ? ' and others' : ''}<div><button type="button" class="as-btn sm" data-see>See</button><button type="button" class="as-btn alt sm" data-later>Later</button></div>`;
    n.querySelector('[data-see]').onclick = () => { n.remove(); panel(); }; n.querySelector('[data-later]').onclick = () => n.remove(); document.body.appendChild(n);
  }
  const shown = id => !!document.getElementById(id)?.offsetWidth;
  // The window opens once for a request at a step, only on the dashboard and never over other work.
  async function check() {
    if (busy || document.hidden || !me() || window.vxAccess?.mode === 'blocked' || window.vxAccess?.must_change_password) return;
    busy = true;
    try {
      await load(); if (!data.on) return clearInterval(timer);
      const now = data.list.filter(r => r.can).map(r => r.id + r.stage), old = told();
      if (now.some(x => !old.includes(x)) && !document.querySelector('dialog[open]')) { localStorage.setItem(KEY, JSON.stringify({ who: stamp(), list: now })); shown('ldDash') ? panel() : shown('loanView') || corner(data.list.filter(r => r.can)); }
    } catch (_) { } finally { busy = false; }
  }
  const start = () => { clearInterval(timer); data = null; if (!me()) return; timer = setInterval(check, 45000); setTimeout(check, 1200); };
  document.addEventListener('vx:access', start);

  // The dashboard asks for the backup note each time it is painted. This card goes to the top.
  const note = window.vxBackupNote;
  window.vxBackupNote = async box => {
    await note?.(box);
    try { if (!data) await load(); } catch (_) { return; }
    if (!data.on || !box.isConnected || box.querySelector('.lp-card')) return;
    const n = document.createElement('section'); n.className = 'dash-card ld-card lp-card'; fill(n); box.prepend(n);
  };
})();
