// Finance > Bad Loans: open loans in groups by the days they are late, and the money set aside for them. The groups are also shown in Loan > Loan Performance.
// Finance prepares the amount, the General Manager of the branch approves it, and then it is a cost in the ledger. No member account changes.
// The database counts and checks everything (loan_aging, prepare_provision, review_provision, save_provision_rules). Load after costs.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !document.getElementById('finPaneBadLoans')) return;
  const { esc, rpc, say, when, dialog, pill, opts } = K;
  const num = v => Number(v || 0).toLocaleString('en-US'), money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), etb = v => (Number(v) < 0 ? '-' : '') + 'ETB ' + money(Math.abs(v));
  const day = v => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' });
  const share = (part, all) => Number(all) ? (Number(part) / Number(all) * 100).toLocaleString('en-US', { maximumFractionDigits: 1 }) + '%' : '0%';
  const css = document.createElement('style');
  css.textContent = '.bl-bar{display:block;height:6px;border-radius:3px;background:rgba(21,79,75,.12);min-width:90px;margin-top:5px;overflow:hidden}.bl-bar i{display:block;height:100%;border-radius:3px;background:#0B7F5F}';
  document.head.append(css);
  FIN_PANES.badLoans = 'finPaneBadLoans';
  const state = { branch: '', day: '' };
  const again = () => { window.vxRefreshBadges?.(); window.renderAllFinanceModules(); };
  const facts = list => `<div class="as-kv">${list.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div>`;
  const what = v => Number(v) < 0 ? 'Give back' : 'Set aside';
  const status = e => e.status === 'Pending' ? pill('Waiting', 'wait') : e.status === 'Rejected' ? pill('Refused', 'bad') : pill('Approved', 'ok');

  const span = (c, i, all) => all[i + 1] ? c.from === 0 ? `On time, or up to ${num(all[1].from - 1)} days late` : `${num(c.from)} to ${num(all[i + 1].from - 1)} days late` : `${num(c.from)} days late or more`;
  const tiles = d => K.tiles([['Still owed by members', etb(d.owed), `${num(d.loans)} open loans, ${num(d.late)} late`], ['30 days late or more', share(d.over30, d.owed), etb(d.over30)], ['90 days late or more', share(d.over90, d.owed), etb(d.over90)], ...(d.on ? [['To set aside for bad loans', etb(d.needed), `${share(d.needed, d.owed)} of what is owed`]] : [])]);
  const picture = d => K.card('What members owe, by how late it is', 'In ETB', K.round(d.classes.map((c, i) => ({ name: c.name, value: c.owed, note: `${num(c.loans)} loan${Number(c.loans) === 1 ? '' : 's'}`, c: i < 6 ? [1, 4, 3, 2, 5, 6][i] : '0' })), { fmt: money, unit: 'ETB', empty: 'No open loans.' }));
  const groups = d => K.card('Late loans by age', d.day === d.today ? 'Every open loan is in one group, by the days it is late today.' : `As it was at the end of ${day(d.day)}.`,
    `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Group</th><th class="ld-r">Loans</th><th class="ld-r">Still owed (ETB)</th><th>Share</th>${d.on ? '<th class="ld-r">Percent</th><th class="ld-r">To set aside (ETB)</th>' : ''}<th></th></tr></thead><tbody>${d.classes.map((c, i) => `<tr><td><b>${esc(c.name)}</b><div class="as-sub">${span(c, i, d.classes)}</div></td><td class="ld-r">${num(c.loans)}</td><td class="ld-r">${money(c.owed)}</td><td>${share(c.owed, d.owed)}<span class="bl-bar" aria-hidden="true"><i style="width:${Number(d.owed) ? Number(c.owed) / Number(d.owed) * 100 : 0}%"></i></span></td>${d.on ? `<td class="ld-r">${num(c.percent)}%</td><td class="ld-r">${money(c.needed)}</td>` : ''}<td>${d.list.some(l => l.pos === c.pos) ? `<button type="button" class="as-btn alt sm" data-group="${c.pos}">Show late loans</button>` : ''}</td></tr>`).join('')}</tbody>
    <tfoot><tr><td><b>Total</b></td><td class="ld-r"><b>${num(d.loans)}</b></td><td class="ld-r"><b>${money(d.owed)}</b></td><td></td>${d.on ? `<td></td><td class="ld-r"><b>${money(d.needed)}</b></td>` : ''}<td></td></tr></tfoot></table></div>`);
  function openGroup(d, pos) {
    const c = d.classes.find(x => x.pos === pos), list = d.list.filter(l => l.pos === pos);
    dialog(`${c.name}, late loans`, `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Loan</th><th>Member</th>${d.choose.length > 1 ? '<th>Branch</th>' : ''}<th class="ld-r">Days late</th><th class="ld-r">Still owed (ETB)</th></tr></thead><tbody>${list.map(l => `<tr><td><span class="cbs-code-chip">${esc(l.number)}</span><div class="as-sub">${esc(l.product)}</div></td><td><b>${esc(l.member)}</b><div class="as-sub">${esc(l.phone || '')}</div></td>${d.choose.length > 1 ? `<td>${esc(l.branch)}</td>` : ''}<td class="ld-r">${num(l.days)}</td><td class="ld-r">${money(l.owed)}</td></tr>`).join('')}</tbody></table></div>${d.list.length >= 500 ? '<p class="as-foot">Only the 500 loans that are late the longest are listed. Reports, Late loans by age has more.</p>' : ''}`);
  }

  // In Loan > Loan Performance, for the branches this person can see.
  K.aging = async box => {
    let d; try { d = await rpc('loan_aging', { p_branch: null, p_day: null }); } catch (_) { return; }
    box.innerHTML = picture(d) + groups(d);
    box.onclick = e => { const g = e.target.closest('[data-group]'); if (g) openGroup(d, Number(g.dataset.group)); };
  };

  /* ---------- the page in Finance ---------- */
  // Today, and the last day of the three months before.
  const days = today => { const [y, m] = today.split('-').map(Number); return [today, ...[1, 2, 3].map(k => new Date(Date.UTC(y, m - k, 0)).toISOString().slice(0, 10))].filter((v, i, a) => a.indexOf(v) === i); };
  function prepare(d, b) {
    const w = dialog(b ? `Set aside for ${b.name}` : 'Set aside for all branches', `<div class="as-form"><label class="full">Up to<select class="pay-input" name="day">${opts(days(d.today).map(v => [v, v === d.today ? `Today, ${day(v)}` : day(v)]), days(d.today).includes(d.day) ? d.day : d.today)}</select></label></div><div data-sum aria-live="polite" style="margin-top:14px"></div><p class="as-sub" style="margin-top:12px">The General Manager of the branch approves it. After that it is a cost of that day. The money stays in Vertex, and no member account changes.</p>`, {
      save: 'Send for approval', onSave: async (_, f) => {
        const r = await rpc('prepare_provision', { p_branch: b?.id || null, p_day: f.get('day') }); again();
        K.finished(r.made ? 'Sent for approval' : 'Nothing to set aside', [r.made ? `${num(r.made)} ${r.made === 1 ? 'branch waits' : 'branches wait'} for approval now.` : r.left.length ? '' : 'The right amounts are already set aside.', ...r.left.map(esc)].filter(Boolean));
      }
    });
    const sel = w.querySelector('[name=day]'), sum = w.querySelector('[data-sum]');
    const show = async () => {
      const v = sel.value; sum.innerHTML = '<p class="as-sub">Counting</p>';
      try {
        const x = v === d.day && !state.branch ? d : await rpc('loan_aging', { p_branch: b?.id || null, p_day: v }); if (v !== sel.value) return;
        const list = b ? x.branches.filter(y => y.id === b.id) : x.branches, need = list.reduce((s, y) => s + Number(y.needed), 0), has = list.reduce((s, y) => s + Number(y.booked), 0), diff = Math.round((need - has) * 100) / 100;
        sum.innerHTML = facts([['Needed', etb(need)], ['Already set aside', etb(has)], [diff < 0 ? 'To give back' : 'To set aside now', `<b>${etb(Math.abs(diff))}</b>`]]);
      } catch (e) { if (v === sel.value) sum.innerHTML = `<p class="as-err">${esc(e.message)}</p>`; }
    };
    sel.onchange = show; show();
  }
  function open(e) {
    const yes = e.status === 'Pending' && e.can && !e.blocked, no = e.status === 'Pending' && (e.can || e.mine);
    const w = dialog(`${what(e.amount)}, ${e.number}`, facts([['Branch', esc(e.branch)], ['Up to', day(e.day)], ['Needed', etb(e.needed)], ['Set aside before', etb(e.before)], [what(e.amount), `<b>${etb(Math.abs(e.amount))}</b>`], ['Status', status(e)], ['Prepared by', `${esc(e.by || 'Not recorded')}, ${esc(when(e.at))}`], e.reviewed_at && [e.status === 'Rejected' ? 'Refused by' : 'Approved by', `${esc(e.reviewer || 'Not recorded')}, ${esc(when(e.reviewed_at))}`]])
      + `<div class="as-table-wrap" style="margin-top:14px"><table class="dash-table"><thead><tr><th>Group</th><th class="ld-r">Loans</th><th class="ld-r">Still owed (ETB)</th><th class="ld-r">Percent</th><th class="ld-r">Needed (ETB)</th></tr></thead><tbody>${e.classes.map(c => `<tr><td>${esc(c.name)}</td><td class="ld-r">${num(c.loans)}</td><td class="ld-r">${money(c.owed)}</td><td class="ld-r">${num(c.percent)}%</td><td class="ld-r">${money(c.needed)}</td></tr>`).join('') || '<tr><td colspan="5" class="as-empty">No open loans.</td></tr>'}</tbody></table></div>`
      + (e.note ? `<p class="as-sub">${esc(e.note)}</p>` : '') + (e.status === 'Pending' && !yes ? `<p class="as-sub">${e.can ? 'You prepared this amount, so another person must approve it.' : 'The General Manager of the branch decides.'}</p>` : '')
      + (yes || no ? `<div class="as-row" style="margin-top:14px">${yes ? '<button type="button" class="as-btn sm" data-do="yes">Approve</button>' : ''}${no ? `<button type="button" class="as-btn alt sm" data-do="no">${e.mine ? 'Take back' : 'Refuse'}</button>` : ''}</div>` : ''));
    w.addEventListener('click', async ev => {
      const b = ev.target.closest('[data-do]'); if (!b) return;
      if (b.dataset.do === 'yes') { b.disabled = true; try { await rpc('review_provision', { p_id: e.id, p_yes: true }); w.close(); say('Money for bad loans approved'); again(); } catch (x) { b.disabled = false; say(x.message, true); } return; }
      w.close();
      dialog(e.mine ? 'Take back' : 'Refuse the amount', '<div class="as-form"><label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>', { save: e.mine ? 'Take back' : 'Refuse', onSave: async (_, f) => { await rpc('review_provision', { p_id: e.id, p_yes: false, p_note: f.get('note') }); say('Saved'); again(); } });
    });
  }
  K.badLoans = async box => {
    const d = await rpc('loan_aging', { p_branch: state.branch || null, p_day: state.day || null }), now = d.day === d.today;
    const has = d.branches.reduce((s, b) => s + Number(b.booked), 0), changed = b => Number(b.needed) !== Number(b.booked);
    const pick = `<form class="as-tools" style="margin-bottom:14px">${d.choose.length > 1 ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(d.choose.map(b => [b.id, b.name]), state.branch, 'All branches')}</select></label>` : ''}<label class="ld-f">Day<input class="pay-input" type="date" name="day" value="${d.day}" max="${d.today}"></label></form>`;
    const aside = d.on ? K.card('Set aside for bad loans', `Already set aside: ${etb(has)}. When less is needed, the rest is given back to the profit.`,
      `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Branch</th><th class="ld-r">Still owed (ETB)</th><th class="ld-r">30 days late or more</th><th class="ld-r">Needed (ETB)</th><th class="ld-r">Already set aside (ETB)</th><th class="ld-r">Difference (ETB)</th><th></th></tr></thead><tbody>${d.branches.map(b => `<tr><td><b>${esc(b.name)}</b><div class="as-sub">${b.last ? `Up to ${day(b.last)}` : 'Nothing set aside yet'}</div></td><td class="ld-r">${money(b.owed)}</td><td class="ld-r">${share(b.over30, b.owed)}</td><td class="ld-r">${money(b.needed)}</td><td class="ld-r">${money(b.booked)}</td><td class="ld-r"><b>${money(b.needed - b.booked)}</b></td><td>${b.waits ? pill('Waits for approval', 'wait') : !changed(b) ? pill('Right', 'ok') : d.can_prepare ? `<button type="button" class="as-btn alt sm" data-put="${b.id}">${what(b.needed - b.booked)}</button>` : pill('Not set aside yet', 'wait')}</td></tr>`).join('')}</tbody></table></div>`,
      d.can_prepare && d.branches.filter(b => changed(b) && !b.waits).length > 1 ? '<button type="button" class="as-btn" data-put="">Set aside for all branches</button>' : '') : '';
    const log = d.entries.length ? K.card('Amounts set aside or given back', '', `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Up to</th><th>Number</th><th>Branch</th><th>What</th><th class="ld-r">Amount (ETB)</th><th>Status</th><th></th></tr></thead><tbody>${d.entries.map(e => { const act = e.status === 'Pending' && e.can && !e.blocked; return `<tr><td>${day(e.day)}</td><td>${esc(e.number)}</td><td>${esc(e.branch)}</td><td>${what(e.amount)}</td><td class="ld-r">${money(Math.abs(e.amount))}</td><td>${status(e)}</td><td><button type="button" class="as-btn${act ? '' : ' alt'} sm" data-entry="${e.id}">${act ? 'Decide' : 'Open'}</button></td></tr>`; }).join('')}</tbody></table></div>`) : '';
    // What waits for this person comes first.
    const mine = d.entries.some(e => e.status === 'Pending' && e.can && !e.blocked);
    box.innerHTML = pick + tiles(d) + (mine ? log : '') + picture(d) + groups(d) + aside + (mine ? '' : log);
    const f = box.querySelector('form'); f.onsubmit = e => e.preventDefault();
    f.onchange = e => { if (e.target.name === 'day' && !e.target.checkValidity()) return; state[e.target.name] = e.target.value === d.today ? '' : e.target.value; window.renderAllFinanceModules(); };
    box.onclick = e => {
      const g = e.target.closest('[data-group]'), p = e.target.closest('[data-put]'), x = e.target.closest('[data-entry]');
      if (g) openGroup(d, Number(g.dataset.group)); if (p) prepare(d, d.branches.find(b => b.id === p.dataset.put)); if (x) open(d.entries.find(v => v.id === x.dataset.entry));
    };
  };

  /* ---------- settings, in Admin, Transactions ---------- */
  K.provisionRules = (el, o) => {
    const r = o.loan_provision; if (!r) return;
    const box = document.createElement('form'), on = (name, label, val, a, b, hint) => `<label>${label}<select class="pay-input" name="${name}"><option value="yes">${a}</option><option value="no" ${val === false ? 'selected' : ''}>${b}</option></select><small>${hint}</small></label>`;
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Bad loans</h2><div class="as-form">${on('prov_on', 'Set money aside for bad loans', r.on, 'Yes', 'No, only show the groups', 'It lowers the profit. No member account changes.')}${on('prov_month', 'Closing a month', r.month, 'Only after the money is set aside', 'Do not check this', 'Finance does it under Finance, Bad Loans.')}</div>
      <div class="as-table-wrap" style="margin-top:14px"><table class="dash-table"><thead><tr><th>Group</th><th>From days late</th><th>Set aside (%)</th></tr></thead><tbody>${r.classes.map((c, i) => `<tr><td><input class="pay-input" name="prov_name" style="min-width:130px" aria-label="Name of group ${i + 1}" required minlength="2" maxlength="30" value="${esc(c[0])}"></td><td><input class="pay-input" name="prov_from" style="min-width:92px" aria-label="Group ${i + 1}, from days late" type="number" required min="0" max="9999" ${i ? '' : 'readonly'} value="${esc(c[1])}"></td><td><input class="pay-input" name="prov_pct" style="min-width:92px" aria-label="Group ${i + 1}, percent" type="number" required min="0" max="100" step="0.01" value="${esc(c[2])}"></td></tr>`).join('')}</tbody></table></div></section><button class="as-btn">Save rules for bad loans</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true; const f = new FormData(box), from = f.getAll('prov_from'), pct = f.getAll('prov_pct');
      try { await rpc('save_provision_rules', { p: { on: f.get('prov_on') === 'yes', month: f.get('prov_month') === 'yes', classes: f.getAll('prov_name').map((t, i) => [t, from[i], pct[i]]) } }); K.applyOrg(await rpc('org_profile')); say('Rules for bad loans saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  };
})();
