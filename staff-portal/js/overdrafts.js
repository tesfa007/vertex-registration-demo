// Loans > Overdrafts: money a member may use beyond the savings. Also in the profile of the member, and the rules in Admin, Transactions.
// The database checks and books everything (look_overdraft, ask_overdraft, review_overdraft, stop_overdraft, overdraft_list, overdraft_moves, save_overdraft_rules).
// The balance of an account never goes below zero: what is used is a debt next to it. Load after account-fees.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !K.card) return;
  const { esc, rpc, say, when, dialog, pill, opts } = K;
  if (typeof LOAN_PANES === 'object') LOAN_PANES.overdrafts = 'loanPaneOverdrafts';
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), etb = v => 'ETB ' + money(v), day = v => v ? new Date(String(v).slice(0, 10) + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' }) : '', months = n => `${n} month${Number(n) === 1 ? '' : 's'}`;
  const facts = list => `<div class="as-kv">${list.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${esc(v)}</div>`).join('')}</div>`, btn = (act, text, alt = 1) => `<button type="button" class="as-btn${alt ? ' alt' : ''} sm" data-od="${act}">${text}</button>`, owed = r => Number(r.used) + Number(r.interest);
  const state = r => r.status === 'Pending' ? ['Waits for approval', 'wait'] : r.status === 'Rejected' ? ['Refused', 'bad'] : r.status === 'Ended' ? ['Ended', ''] : r.over && owed(r) ? ['Time is over, still owed', 'bad'] : r.over ? ['Time is over', ''] : owed(r) ? ['In use', 'review'] : ['Open, not used', 'ok'];
  const table = (rows, act, member) => `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Overdraft</th>${member ? '<th>Member</th>' : ''}<th class="ld-r">Limit (ETB)</th><th class="ld-r">Owed (ETB)</th><th>Until</th><th>Status</th><th></th></tr></thead><tbody>${rows.map(r => `<tr><td><b>${esc(r.number)}</b><div class="as-sub">Account ${esc(r.account)}</div></td>${member ? `<td><b>${esc(r.member)}</b><div class="as-sub">${esc(r.branch)}</div></td>` : ''}<td class="ld-r"><b>${money(r.limit)}</b></td><td class="ld-r">${owed(r) ? `<b>${money(owed(r))}</b>` : '0.00'}</td><td>${r.ends ? day(r.ends) : months(r.months)}</td><td>${pill(...state(r))}</td><td><button type="button" class="as-btn${r.can ? '' : ' alt'} sm" data-${act}="odopen" data-id="${esc(r.id)}">${r.can ? 'Decide' : 'Open'}</button></td></tr>`).join('')}</tbody></table></div>`;

  function ask(D, done, accounts) {
    const r = D.rules, from = accounts ? `<select class="pay-input" name="account" required>${opts(accounts.map(a => [a.number, `${a.number}, ${a.category}`]), accounts.length === 1 ? accounts[0].number : '', accounts.length === 1 ? undefined : 'Choose')}</select>` : '<input class="pay-input" name="account" inputmode="numeric" required autocomplete="off" placeholder="Account number">';
    const d = dialog('New overdraft', `<div class="as-form"><label>Savings account${from}<small data-who role="status"></small></label><label>Limit (ETB)<input class="pay-input" name="amount" type="number" min="1" max="${r.max}" step="0.01" required><small>Up to ${etb(r.max)}. Above ${etb(r.gm_above)} the General Manager decides</small></label><label>How long<select class="pay-input" name="months">${opts([...Array(r.months)].map((_, i) => [i + 1, months(i + 1)]), r.months)}</select></label>
      <label>Number of the signed paper<input class="pay-input" name="paper" minlength="2" maxlength="60" required></label><label class="full">What it is for<textarea class="pay-input" name="reason" rows="2" minlength="5" maxlength="300" required></textarea></label></div>
      <p class="as-sub" style="margin-top:12px">When the member takes out or transfers more than there is, the system adds the missing money, up to the limit. It costs ${Number(r.rate)}% interest a year, counted by days on what is used. Money that comes into the account pays it back first.</p>`, {
      save: 'Send for approval', onSave: async (_, f) => { const x = await rpc('ask_overdraft', { p: Object.fromEntries(f) }); say(`${x.number} waits for approval`); window.vxRefreshBadges?.(); done(); } });
    const a = d.querySelector('[name=account]'), who = d.querySelector('[data-who]'); let turn = 0, timer;
    const look = async () => { const mine = ++turn; who.textContent = ''; if (!a.value.trim()) return; let x; try { x = await rpc('look_overdraft', { p_account: a.value }); } catch (e) { x = { problem: e.message }; } if (mine !== turn) return; who.style.color = x.problem ? '#b42318' : ''; who.textContent = x.problem ? `${x.member ? x.member + '. ' : ''}${x.problem}.` : `${accounts ? '' : x.member + '. '}${etb(x.came_in)} came in a month on average, in the last 3 months`; };
    a.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(look, 350); }); if (accounts?.length === 1) look();
  }

  const why = '<label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="200" required></textarea></label>';
  async function open(r, done) {
    const over = () => { window.vxRefreshBadges?.(); done(); }; let moves = []; if (r.starts) try { moves = await rpc('overdraft_moves', { p_id: r.id }); } catch (e) { return say(e.message, true); }
    const KIND = { loan_disbursement: 'Used', loan_repayment: 'Paid back', loan_interest: 'Interest paid' };
    const d = dialog(`Overdraft ${r.number}`, facts([['Status', state(r)[0]], ['Member', `${r.member}, ${r.member_number || ''}`], ['Account', r.account], r.balance != null && ['Balance of the account', etb(r.balance)], ['Limit', etb(r.limit)], r.starts && ['Used now', etb(r.used)], r.starts && ['Interest up to today', etb(r.interest)], r.starts && ['Can still be used', etb(r.room)], ['Interest', `${Number(r.rate)}% a year`], r.starts ? ['First day', day(r.starts)] : ['How long', months(r.months)], r.ends && ['Last day', day(r.ends)], ['What it is for', r.reason], ['Signed paper', r.paper], ['Asked by', `${r.by || ''}, ${when(r.at)}`], r.reviewer && ['Decided by', `${r.reviewer}, ${when(r.reviewed_at)}`], r.ended_how && ['Ended', `${r.ended_on ? day(r.ended_on) + ', ' : ''}${r.ended_how}`]])
      + (r.note ? `<p class="as-sub" style="margin-top:10px">${esc(r.note)}</p>` : '') + (r.status === 'Pending' && r.high && !r.can ? '<p class="as-sub" style="margin-top:10px">The General Manager decides on a limit this high.</p>' : '')
      + (r.starts ? `<h4 style="margin:18px 0 8px;font-size:13px">Movements</h4>${moves.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Time</th><th>What</th><th>Reference</th><th class="ld-r">Amount (ETB)</th></tr></thead><tbody>${moves.map(m => `<tr><td>${esc(when(m.at))}</td><td>${KIND[m.kind] || ''}</td><td>${esc(m.ref)}</td><td class="ld-r"><b>${money(m.amount)}</b></td></tr>`).join('')}</tbody></table></div>` : '<p class="as-empty">Not used yet.</p>'}` : '')
      + `<div class="as-row" style="margin-top:14px">${r.can ? btn('yes', 'Approve', 0) + btn('no', 'Refuse') : r.mine ? btn('no', 'Take back') : ''}${r.can_stop ? btn('stop', 'Stop the overdraft') : ''}</div>`);
    d.addEventListener('click', async e => {
      const b = e.target.closest('[data-od]'); if (!b) return; const k = b.dataset.od;
      if (k === 'yes') { b.disabled = true; try { const x = await rpc('review_overdraft', { p_id: r.id, p_yes: true }); d.close(); say(`Approved. Open until ${day(x.ends)}`); over(); } catch (x) { b.disabled = false; say(x.message, true); } return; }
      d.close();
      if (k === 'no') return dialog(r.can ? 'Refuse the overdraft' : 'Take back', `<div class="as-form">${why}</div>`, { save: 'Save', onSave: async (_, f) => { await rpc('review_overdraft', { p_id: r.id, p_yes: false, p_note: f.get('note') }); say('Saved'); over(); } });
      dialog(`Stop ${r.number}`, `<p style="margin:0 0 12px">${owed(r) ? `Nothing more can be used. ${etb(owed(r))} stays owed, with interest, until it is paid back.` : 'Nothing is owed, so the overdraft ends today.'}</p><div class="as-form">${why}</div>`, { save: 'Stop it', onSave: async (_, f) => { await rpc('stop_overdraft', { p_id: r.id, p_note: f.get('note') }); say('The overdraft is stopped'); over(); } });
    });
  }

  const st = { branch: '', show: 'open' };
  K.overdrafts = async box => {
    const branches = K.isSuper() ? await K.loadBranches().catch(() => []) : [], D = await rpc('overdraft_list', { p_branch: st.branch || null }), again = () => window.renderAllFinanceModules();
    const on = D.rows.filter(r => r.status === 'Active'), used = on.filter(owed), late = used.filter(r => r.over), sum = (l, f) => l.reduce((s, r) => s + Number(f(r) || 0), 0), rows = st.show === 'all' ? D.rows : st.show === 'used' ? used : D.rows.filter(r => r.status === 'Pending' || (r.status === 'Active' && (!r.over || owed(r))));
    box.innerHTML = K.tiles([['Open overdrafts', String(on.filter(r => !r.over).length), `${etb(sum(on.filter(r => !r.over), r => r.limit))} in limits`], ['Owed now', etb(sum(used, owed)), `${used.length} in use, ${etb(sum(used, r => r.interest))} interest`], ['Waiting for approval', String(D.rows.filter(r => r.status === 'Pending').length), 'By another person'], ['Time is over, still owed', String(late.length), etb(sum(late, owed))]])
      + K.card('Overdrafts', D.rules.on ? 'A member can take out or transfer more than there is on the account, up to a limit. Money that comes in pays it back first.' : 'They are switched off in Admin, Transactions. Nothing more can be used, and what is owed is still paid back.',
        `<div class="as-tools">${branches?.length ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), st.branch, 'All branches')}</select></label>` : ''}<label class="ld-f">Show<select class="pay-input" name="show">${opts([['open', 'Open ones'], ['used', 'In use'], ['all', 'All, with ended ones']], st.show)}</select></label></div>` + (rows.length ? table(rows, 'od-row', true) : '<p class="as-empty">No overdraft here.</p>'), D.ask ? '<button type="button" class="as-btn sm" data-od-new>New overdraft</button>' : '');
    box.onclick = e => { if (e.target.closest('[data-od-new]')) return ask(D, again); const b = e.target.closest('[data-od-row]'); if (b) open(D.rows.find(r => r.id === b.dataset.id), again); };
    box.onchange = e => { if (e.target.name in st) { st[e.target.name] = e.target.value; again(); } };
  };

  /* ---------- in the profile of a member, under the accounts ---------- */
  const fit = P => P.accounts.filter(a => a.status === 'Verified' && ['Voluntary Saving', 'Regular Saving'].includes(a.category) && !P.joint?.mine.some(j => j.account === a.number) && !P.overdrafts.rows.some(r => r.account === a.number && (r.status === 'Pending' || (r.status === 'Active' && (!r.over || owed(r))))));
  K.overdraftPart = P => {
    const D = P.overdrafts; if (!D) return ''; const may = D.ask && fit(P).length; if (!D.rows.length && !may) return '';
    return `<h4 style="margin:22px 0 8px;font-size:13px;color:var(--pri)">Overdraft</h4>${may ? '<div class="as-row" style="margin-bottom:10px"><button type="button" class="as-btn alt sm" data-do="od" data-id="">New overdraft</button></div>' : ''}` + (D.rows.length ? table(D.rows, 'do') : '<p class="as-empty">No overdraft.</p>');
  };
  if (K.extras) Object.assign(K.extras.DO, { od: (_, P, load) => ask(P.overdrafts, load, fit(P)), odopen: (id, P, load) => open(P.overdrafts.rows.find(r => r.id === id), load) });

  /* ---------- one settings card: a few fields, one function that saves them ---------- */
  // fields: [name, label, value, 'onoff' | attributes of a number field, small text]
  K.ruleCard = (el, title, sub, fields, fn, done) => {
    const box = document.createElement('form'); box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>${title}</h2>${sub ? `<p class="as-sub" style="margin-bottom:12px">${sub}</p>` : ''}<div class="as-form">${fields.map(([n, l, v, how, small]) => `<label>${l}${how === 'onoff' ? `<select class="pay-input" name="${n}">${opts([['true', 'Yes'], ['false', 'No']], String(v))}</select>` : `<input class="pay-input" name="${n}" type="number" ${how} required value="${esc(v)}">`}${small ? `<small>${small}</small>` : ''}</label>`).join('')}</div><div class="as-row" style="margin-top:14px"><button class="as-btn">Save</button></div></section>`;
    el.appendChild(box); const err = box.querySelector('.as-err'), b = box.querySelector('.as-btn'); box.dataset.rule = fn;
    box.onsubmit = async e => { e.preventDefault(); b.disabled = true; err.hidden = true; try { await rpc(fn, { p: Object.fromEntries(new FormData(box)) }); K.applyOrg(await rpc('org_profile')); say(done); } catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); } b.disabled = false; };
  };
  K.overdraftRules = (el, o) => { const r = o.overdraft_rules; if (r) K.ruleCard(el, 'Overdrafts', '', [['on', 'Members can have an overdraft', r.on, 'onoff', 'What is owed is always paid back'], ['max', 'Highest limit (ETB)', r.max, 'min="1" step="1"'], ['rate', 'Interest (% a year)', r.rate, 'min="0" max="99.99" step="0.01"', 'For new overdrafts'], ['months', 'Longest time (months)', r.months, 'min="1" max="60" step="1"'], ['gm_above', 'The General Manager decides above (ETB)', r.gm_above, 'min="0" step="1"']], 'save_overdraft_rules', 'Rules for overdrafts saved'); };
})();
