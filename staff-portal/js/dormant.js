// Member Management > Account: dormant accounts, and opening them again with two people. Settings in Admin, Transactions.
// The database finds them once a day, tells the members first and checks every step (dormant_page, request_wakeup, review_wakeup). Load after member-profile.js.
(function () {
  'use strict';
  const K = window.vxKit, line = document.getElementById('accWaiting'); if (!K || !line) return;
  const { esc, rpc, say, when, dialog, pill } = K;
  const money = v => v == null ? 'Hidden' : Number(v).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), day = v => v ? new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' }) : '';
  const grid = (cols, rows, none) => rows.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${cols.map(c => `<th${/ETB/.test(c) ? ' class="ld-r"' : ''}>${c}</th>`).join('')}</tr></thead><tbody>${rows.join('')}</tbody></table></div>` : `<p class="as-empty">${none}</p>`;
  const box = document.createElement('div'); box.className = 'ld-waiting'; box.id = 'accDormant'; box.setAttribute('role', 'status'); box.hidden = true; line.after(box);
  const done = async () => { window.vxRefreshBadges?.(); await window.vertexFinanceOps?.refresh?.(); note(); };

  K.askWakeup = (a, after = done) => dialog('Open the account again', `<div class="as-kv"><div><span>Member</span>${esc(a.member)}</div><div><span>Account</span>${esc(a.account)}, ${esc(a.category)}</div>${a.since ? `<div><span>Dormant since</span>${day(a.since)}</div>` : ''}</div>
    <div class="as-form" style="margin-top:12px"><label>Which ID did you check, with its number<input class="pay-input" name="paper" minlength="3" maxlength="60" required placeholder="Passport EP1234567"></label><label class="full">Why is it opened again<textarea class="pay-input" name="reason" rows="2" minlength="5" maxlength="300" required></textarea></label></div>
    <label class="as-check" style="margin-top:12px"><input type="checkbox" name="ok" required> <span>I checked the ID and compared the photo and signature with the profile</span></label><p class="as-sub" style="margin-top:12px">Another person approves it. Until then no money can go in or out.</p>`, {
    save: 'Send for approval', onSave: async (_, f) => { const r = await rpc('request_wakeup', { p_account: a.id, p_paper: f.get('paper'), p_reason: f.get('reason'), p_checked: f.get('ok') === 'on' }); say(`${r.number} waits for approval`); await after(); }
  });
  function decide(w, list) {
    const d = dialog('Open a dormant account again', `<div class="as-kv"><div><span>Member</span>${esc(w.member)} (${esc(w.member_number || '')})</div><div><span>Account</span>${esc(w.account)}, ${esc(w.category)}</div><div><span>Balance (ETB)</span>${money(w.balance)}</div><div><span>Dormant since</span>${day(w.since)}</div><div><span>ID checked</span>${esc(w.paper)}</div><div><span>Asked by</span>${esc(w.by || '')}, ${esc(when(w.at))}</div></div><p style="margin:12px 0"><b>Why:</b> ${esc(w.reason)}</p>
      ${w.can && w.own ? '<p class="as-sub">You asked for this, or it is your own account, so another person must approve it.</p>' : ''}<div class="as-row" style="margin-top:12px">${w.can && !w.own ? '<button type="button" class="as-btn sm" data-do="yes">Approve</button><button type="button" class="as-btn alt sm" data-do="no">Refuse</button>' : w.mine ? '<button type="button" class="as-btn alt sm" data-do="no">Take back</button>' : ''}</div>`);
    d.addEventListener('click', async e => {
      const b = e.target.closest('[data-do]'); if (!b) return;
      if (b.dataset.do === 'yes') { b.disabled = true; try { await rpc('review_wakeup', { p_id: w.id, p_yes: true }); d.close(); list?.close(); say('The account is open again'); await done(); } catch (x) { b.disabled = false; say(x.message, true); } return; }
      d.close(); dialog(w.can && !w.own ? 'Refuse' : 'Take back', '<div class="as-form"><label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>', { save: 'Save', onSave: async (_, f) => { await rpc('review_wakeup', { p_id: w.id, p_yes: false, p_note: f.get('note') }); list?.close(); say('Saved'); await done(); } });
    });
  }
  async function show() {
    let d; try { d = await rpc('dormant_page'); } catch (e) { return say(e.message, true); }
    const r = d.rules, w = dialog('Dormant accounts', `<p class="as-sub">${r.on ? `An account becomes dormant without a movement of the member. The time is ${Object.entries(r.months).filter(m => m[1]).map(m => `${m[1]} months for ${m[0]}`).join(', ')}. The member is told ${r.warn} days before.` : 'This is switched off in Admin, Transactions.'}</p>
      <h3 style="margin:16px 0 8px;font-size:14px">Waiting to be opened again</h3>${grid(['Member', 'Account', 'Asked by', ''], d.requests.map(q => `<tr><td><b>${esc(q.member)}</b><div class="as-sub">${esc(q.branch)}</div></td><td>${esc(q.account)}<div class="as-sub">${esc(q.category)}</div></td><td>${esc(q.by || '')}<div class="as-sub">${esc(when(q.at))}</div></td><td><button type="button" class="as-btn${q.can && !q.own ? '' : ' alt'} sm" data-req="${q.id}">${q.can && !q.own ? 'Decide' : 'Open'}</button></td></tr>`), 'Nothing is waiting.')}
      <h3 style="margin:16px 0 8px;font-size:14px">Dormant now (${d.dormant.length})</h3>${grid(['Member', 'Account', 'Last movement', 'Balance (ETB)', ''], d.dormant.map(a => `<tr><td><b>${esc(a.member)}</b><div class="as-sub">${esc(a.phone || '')}, ${esc(a.branch)}</div></td><td>${esc(a.account)}<div class="as-sub">${esc(a.category)}</div></td><td>${day(a.last)}<div class="as-sub">Dormant since ${day(a.since)}</div></td><td class="ld-r">${money(a.balance)}</td><td>${a.waiting ? pill('Waits for approval', 'wait') : a.ask ? `<button type="button" class="as-btn alt sm" data-ask="${a.id}">Open again</button>` : ''}</td></tr>`), 'No dormant accounts.')}
      <h3 style="margin:16px 0 8px;font-size:14px">Becoming dormant soon (${d.soon.length})</h3>${grid(['Member', 'Account', 'Last movement', 'Told on'], d.soon.map(a => `<tr><td><b>${esc(a.member)}</b><div class="as-sub">${esc(a.phone || '')}, ${esc(a.branch)}</div></td><td>${esc(a.account)}<div class="as-sub">${esc(a.category)}</div></td><td>${day(a.last)}</td><td>${day(a.told)}<div class="as-sub">${a.app ? 'In the app' : 'No app: please call'}</div></td></tr>`), 'None.')}
      ${d.dormant.length + d.soon.length ? '<div class="as-row" style="margin-top:14px"><button type="button" class="as-btn alt sm" data-csv>Export</button></div>' : ''}`); w.classList.add('ms-dialog');
    w.addEventListener('click', e => {
      const q = e.target.closest('[data-req]'), a = e.target.closest('[data-ask]');
      if (q) decide(d.requests.find(x => x.id === q.dataset.req), w); if (a) K.askWakeup(d.dormant.find(x => x.id === a.dataset.ask), async () => { w.close(); await done(); });
      if (e.target.closest('[data-csv]')) K.download('dormant-accounts', ['State', 'Member', 'Phone', 'Branch', 'Account', 'Kind', 'Last movement', 'Balance'], [...d.dormant.map(x => ['Dormant', x.member, x.phone, x.branch, x.account, x.category, x.last, x.balance]), ...d.soon.map(x => ['Soon', x.member, x.phone, x.branch, x.account, x.category, x.last, ''])]);
    });
  }
  // One line over the account list, only when there is something to say.
  async function note() {
    let d; try { d = await rpc('dormant_page'); } catch (_) { box.hidden = true; return; }
    const say = [[d.requests.length, 'to open again'], [d.dormant.length, 'dormant'], [d.soon.length, 'dormant soon']].filter(x => x[0]); box.hidden = !say.length; if (!say.length) return;
    box.innerHTML = `<span>Accounts: ${say.map(x => `<b>${x[0]}</b> ${x[1]}`).join(', ')}.</span><button type="button" class="as-btn sm">Show</button>`; box.querySelector('button').onclick = show;
  }
  const open = window.openAccountsModule; if (open) window.openAccountsModule = function () { const r = open.apply(this, arguments); note(); return r; };

  /* ---------- settings, in Admin, Transactions ---------- */
  K.dormantRules = (el, o) => {
    const r = o.dormant_rules; if (!r) return; const f = document.createElement('form'); f.style.marginTop = '14px';
    f.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Dormant accounts</h2><p class="as-sub" style="margin-bottom:12px">An account without a deposit, withdrawal or transfer of the member becomes dormant. It keeps its interest, but money moves only after two people opened it again.</p><div class="as-form"><label>Accounts become dormant<select class="pay-input" name="on"><option value="yes">Yes</option><option value="no" ${r.on ? '' : 'selected'}>No</option></select></label><label>The member is told (days before)<input class="pay-input" name="warn" type="number" min="7" max="180" required value="${esc(r.warn)}"></label>
      ${Object.keys(r.months).map(k => `<label>${esc(k)} (months)<input class="pay-input" data-k="${esc(k)}" type="number" min="0" max="120" required value="${esc(r.months[k])}"></label>`).join('')}</div><p class="as-sub" style="margin-top:8px">0 months: never.</p><div class="as-row" style="margin-top:14px"><button class="as-btn">Save</button></div></section>`;
    el.appendChild(f); const err = f.querySelector('.as-err'), b = f.querySelector('.as-btn');
    f.onsubmit = async e => {
      e.preventDefault(); b.disabled = true; err.hidden = true;
      try { await rpc('save_dormant_rules', { p: { on: f.elements.on.value === 'yes', warn: f.elements.warn.value, months: Object.fromEntries([...f.querySelectorAll('[data-k]')].map(i => [i.dataset.k, i.value])) } }); K.applyOrg(await rpc('org_profile')); say('Dormant account rules saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      b.disabled = false;
    };
  };
})();
