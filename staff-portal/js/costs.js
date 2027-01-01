// Finance > Running Costs and the year figures on top of Finance > Profit Loss.
// Finance records a cost, the branch manager or the General Manager approves it, and then it is in the ledger and in every report.
// The database checks everything (record_cost, review_cost, ask_cost_cancel, cost_list, profit_overview, prepare_reserve, review_reserve). Load after branch-closing.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !document.getElementById('finPaneCosts')) return;
  const { esc, rpc, say, when, dialog, pill, opts, isSuper, can } = K;
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), etb = v => (Number(v) < 0 ? '-' : '') + 'ETB ' + money(Math.abs(v));
  const day = v => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' });
  const facts = list => `<div class="as-kv">${list.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div>`;
  const reason = label => `<div class="as-form"><label class="full">${label}<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>`;
  const PAID = { Cash: 'Cash of the branch', 'Bank Transfer': 'Bank transfer', 'Telebirr SuperApp': 'Telebirr' };
  FIN_PANES.costs = 'finPaneCosts';
  const again = () => { window.vxRefreshBadges?.(); window.renderAllFinanceModules(); };
  const state = { branch: '', show: 'all' };
  const status = c => c.status === 'Pending' ? pill('Waiting', 'wait') : c.status === 'Rejected' ? pill('Refused', 'bad') : c.status === 'Cancelled' ? pill('Cancelled', '') : c.cancel ? pill('Cancel asked', 'review') : pill('Approved', 'ok');

  /* ---------- running costs ---------- */
  async function record(d) {
    let branches = [];
    if (d.can_choose) try { branches = await K.rows(window.vertexSupabase.from('branches').select('id, name').eq('is_active', true).order('name')); } catch (x) { return say(x.message, true); }
    const first = new Date(Date.parse(d.today) - d.back_days * 864e5).toISOString().slice(0, 10);
    const w = dialog('Record a cost', `<div class="as-form">${d.can_choose ? `<label>Branch<select class="pay-input" name="branch" required>${opts(branches.map(b => [b.id, b.name]), state.branch, 'Choose')}</select></label>` : ''}
      <label>Kind of cost<select class="pay-input" name="type" required>${opts(d.types.map(t => [t.id, t.name]), '', 'Choose')}</select><small data-what></small></label>
      <label>Amount (ETB)<input class="pay-input" name="amount" type="number" min="0.01" step="0.01" required><small data-who></small></label>
      <label>Paid to<input class="pay-input" name="payee" minlength="2" maxlength="100" required></label>
      <label>Paid with<select class="pay-input" name="method">${opts(Object.entries(PAID), 'Bank Transfer')}</select></label>
      <label>Receipt or bank reference<input class="pay-input" name="reference" maxlength="60" required></label>
      <label>Day it was paid<input class="pay-input" name="day" type="date" min="${first}" max="${d.today}" value="${d.today}" required></label>
      <label class="full">Note (if needed)<textarea class="pay-input" name="detail" rows="2" maxlength="300"></textarea></label></div>`, {
      save: 'Send for approval', onSave: async (_, f) => {
        const r = await rpc('record_cost', { p: Object.fromEntries(f) }); again();
        K.finished('Cost sent for approval', [`${r.number} waits for the ${r.gm ? 'General Manager' : 'branch manager'}. It is in the reports after the approval.`, r.over && 'This cost is above the budget of the year.'].filter(Boolean));
      }
    });
    const E = w.querySelector('form').elements;
    E.type.onchange = () => { w.querySelector('[data-what]').textContent = d.types.find(t => t.id === E.type.value)?.what || ''; };
    const who = () => { w.querySelector('[data-who]').textContent = Number(E.amount.value) > Number(d.gm_above) ? 'The General Manager approves this amount.' : 'The branch manager approves this amount.'; };
    E.amount.oninput = who; who();
  }
  function open(c) {
    const act = [], add = (k, t, alt) => act.push(`<button type="button" class="as-btn sm${alt ? ' alt' : ''}" data-do="${k}">${t}</button>`);
    if (c.waits && c.can && !c.blocked) add('yes', c.cancel ? 'Agree and cancel the cost' : 'Approve');
    if (c.waits && (c.own || c.can)) add('no', c.own ? 'Take back' : c.cancel ? 'Keep the cost' : 'Refuse', 1);
    if (c.can_cancel) add('cancel', 'Cancel this cost', 1);
    if (c.status === 'Completed' && K.printVoucher) add('paper', 'Print voucher', 1);
    const w = dialog(`${c.type}, ${c.number}`, facts([['Amount', `<b>${etb(c.amount)}</b>`], ['Status', status(c)], ['Paid to', esc(c.payee)], ['Day', day(c.day)], ['Paid with', PAID[c.method]], ['Receipt', esc(c.reference)], ['Branch', esc(c.branch)], c.budget && ['Budget for the year', `${etb(c.budget.plan)}, ${etb(c.budget.left)} left before this cost${Number(c.budget.left) < Number(c.amount) ? ' ' + pill('Above the budget', 'bad') : ''}`], ['Recorded by', `${esc(c.by || 'Not recorded')}, ${esc(when(c.at))}`],
        c.reviewed_at && [c.status === 'Rejected' ? 'Refused by' : 'Approved by', `${esc(c.reviewer || 'Not recorded')}, ${esc(when(c.reviewed_at))}`], c.cancelled_at && ['Cancelled by', `${esc(c.cancelled_by || 'Not recorded')}, ${esc(when(c.cancelled_at))}`]])
      + (c.detail ? `<p>${esc(c.detail)}</p>` : '') + (c.note ? `<p class="as-sub">${esc(c.note)}</p>` : '') + (c.cancel_note ? `<div class="gu-box"><b>${esc(c.cancel_by || 'Somebody')} asked to cancel this cost</b><br>${esc(c.cancel_note)}</div>` : '')
      + (c.waits && c.blocked && c.can ? `<p class="as-sub">You ${c.cancel ? 'asked for this' : 'recorded this cost'}, so another person must approve it.</p>` : c.waits && !c.can ? `<p class="as-sub">The ${c.gm ? 'General Manager' : 'branch manager'} decides.</p>` : '')
      + (act.length ? `<div class="as-row" style="margin-top:14px">${act.join('')}</div>` : ''));
    w.addEventListener('click', async e => {
      const b = e.target.closest('[data-do]'); if (!b) return; const k = b.dataset.do;
      if (k === 'yes') { b.disabled = true; try { const r = await rpc('review_cost', { p_id: c.id, p_yes: true }); w.close(); say(r.status === 'Cancelled' ? 'Cost cancelled' : 'Cost approved'); again(); } catch (x) { b.disabled = false; say(x.message, true); } return; }
      if (k === 'paper') { b.disabled = true; try { say(`${(await K.printVoucher('cost', c.id)).number} is ready to print`); } catch (x) { say(x.message, true); } b.disabled = false; return; }
      w.close();
      if (k === 'cancel') return dialog('Cancel ' + c.number, `<p class="as-sub">The cost stays in the list. After another person agrees, the opposite entry is posted.</p>${reason('Why is it wrong?')}`, { save: 'Ask to cancel', onSave: async (_, f) => { await rpc('ask_cost_cancel', { p_id: c.id, p_note: f.get('note') }); say('Another person must agree now'); again(); } });
      dialog(c.own ? 'Take back' : c.cancel ? 'Keep the cost' : 'Refuse the cost', `<p>${esc(c.type)}, <b>${etb(c.amount)}</b> to ${esc(c.payee)}.</p>${reason('Reason')}`, { save: c.own ? 'Take back' : c.cancel ? 'Keep it' : 'Refuse', onSave: async (_, f) => { await rpc('review_cost', { p_id: c.id, p_yes: false, p_note: f.get('note') }); say('Saved'); again(); } });
    });
  }
  K.costs = async box => {
    const d = await rpc('cost_list', { p_branch: state.branch || null }), branches = d.can_choose ? await K.rows(window.vertexSupabase.from('branches').select('id, name').order('name')) : [];
    const SHOW = { all: ['All', () => true], wait: ['Waiting', c => c.waits], ok: ['Approved', c => c.status === 'Completed'], out: ['Refused and cancelled', c => ['Rejected', 'Cancelled'].includes(c.status)] };
    const list = d.rows.filter(SHOW[state.show][1]), top = d.by_type[0];
    const change = Number(d.last_month) ? `${etb(d.last_month)} last month` : 'Nothing last month';
    box.innerHTML = K.tiles([['Costs this month', etb(d.month), change], ['Largest kind this month', top ? top[0] : 'None yet', top ? etb(top[1]) : ''], ['Waiting for approval', etb(d.waiting_sum), `${d.waiting} to decide`]])
      + (d.by_type.length ? K.card('Costs of this month by kind', 'Approved, in ETB', K.round(d.by_type.map(t => ({ name: t[0], value: t[1] })), { group: 'costs', fmt: money, unit: 'ETB' })) : '')
      + K.card('Running costs', 'Salaries, rent, bills and everything else Vertex pays to work.', `<form class="as-tools">${d.can_choose ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), state.branch, 'All branches')}</select></label>` : ''}<label class="ld-f">Show<select class="pay-input" name="show">${opts(Object.entries(SHOW).map(([k, v]) => [k, v[0]]), state.show)}</select></label></form>
        <div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Paid on</th><th>Cost</th><th>Paid to</th>${d.can_choose ? '<th>Branch</th>' : ''}<th class="ld-r">Amount (ETB)</th><th>Status</th><th></th></tr></thead><tbody>${list.map(c => `<tr><td>${day(c.day)}</td><td><b>${esc(c.type)}</b><div class="as-sub">${esc(c.number)}</div></td><td>${esc(c.payee)}<div class="as-sub">${PAID[c.method]}</div></td>${d.can_choose ? `<td>${esc(c.branch)}</td>` : ''}<td class="ld-r">${money(c.amount)}</td><td>${status(c)}</td><td><button type="button" class="as-btn${c.waits && c.can && !c.blocked ? '' : ' alt'} sm" data-cost="${c.id}">${c.waits && c.can && !c.blocked ? 'Decide' : 'Open'}</button></td></tr>`).join('') || `<tr><td colspan="7" class="as-empty">${d.rows.length ? 'Nothing here.' : 'No costs recorded yet.'}</td></tr>`}</tbody></table></div>${d.more ? '<p class="as-foot">The latest 300 are shown. Reports, Costs shows any period.</p>' : ''}`,
        d.can_record ? '<button type="button" class="as-btn" data-new>Record a cost</button>' : '');
    box.onchange = e => { if (e.target.name in state) { state[e.target.name] = e.target.value; window.renderAllFinanceModules(); } };
    box.onsubmit = e => e.preventDefault();
    box.onclick = e => { const b = e.target.closest('[data-cost]'); if (b) return open(d.rows.find(c => c.id === b.dataset.cost)); if (e.target.closest('[data-new]')) record(d); };
    if (isSuper()) { const kinds = document.createElement('div'); box.append(kinds); await K.costKinds?.(kinds); }
  };

  /* ---------- profit per year, legal reserve ---------- */
  const R = { Pending: ['Waiting', 'wait'], Completed: ['Set aside', 'ok'] };
  K.profit = async box => {
    let d; try { d = await rpc('profit_overview'); } catch (_) { return; }  // Who sees only one branch still has the report below.
    const y = d.years[0], r = d.rules, pct = v => Number(v) + '%';
    const rule = Number(r.reserve) ? `${pct(r.reserve)} of the profit of a finished year goes to the legal reserve${Number(r.cap) ? `, until the reserve is ${pct(r.cap)} of the share capital` : ''}.` : 'No legal reserve is set aside.';
    const act = x => x.reserve_id ? `${pill(...R[x.reserve_status])}${x.reserve_status === 'Pending' ? `<div class="as-row" style="margin-top:6px">${d.can_review && !x.blocked ? `<button type="button" class="as-btn sm" data-yes="${x.reserve_id}">Approve</button>` : ''}${d.can_review || x.own ? `<button type="button" class="as-btn alt sm" data-no="${x.reserve_id}">${x.own ? 'Take back' : 'Refuse'}</button>` : ''}</div>` : ''}`
      : x.running ? '<span class="as-sub">After the year ends</span>' : Number(x.reserve) > 0 ? d.can_prepare ? `<button type="button" class="as-btn alt sm" data-put="${x.starts}">Set aside</button>` : pill('Not set aside yet', 'wait') : '<span class="as-sub">Nothing to set aside</span>';
    box.innerHTML = K.tiles([[Number(y.profit) < 0 ? 'Loss this year' : 'Profit this year', etb(Math.abs(y.profit)), `${y.name}, all branches, up to today`], ['Income this year', etb(y.income), 'Loan interest, fees and money recovered'], ['Costs this year', etb(y.costs), 'Running costs, savings interest and loan losses'], ['Legal reserve', etb(d.kept_reserve), 'Set aside so far']])
      + K.card('Income and costs per year', 'In ETB', K.bars([...d.years].reverse().map(x => ({ label: x.name, short: x.name, income: Math.max(0, x.income), costs: Math.max(0, x.costs) })), [{ key: 'income', name: 'Income', cls: 'a' }, { key: 'costs', name: 'Costs', cls: 'b' }], money))
      + K.card('Profit per year', `${rule} ${r.limit === false ? 'Dividends are not compared with the profit.' : 'Dividends can only be paid from the profit that is left.'}`,
        `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Year</th><th class="ld-r">Income</th><th class="ld-r">Costs</th><th class="ld-r">Profit</th><th class="ld-r">Reserve</th><th class="ld-r">Dividends</th><th class="ld-r">Left at the end</th><th>Legal reserve</th></tr></thead><tbody>${d.years.map(x => `<tr><td><b>${esc(x.name)}</b>${x.running ? '<div class="as-sub">Not over yet</div>' : ''}</td><td class="ld-r">${money(x.income)}</td><td class="ld-r">${money(x.costs)}</td><td class="ld-r"><b>${money(x.profit)}</b></td><td class="ld-r">${money(x.reserve)}</td><td class="ld-r">${money(x.dividends)}</td><td class="ld-r"><b>${money(x.kept)}</b></td><td>${act(x)}</td></tr>`).join('')}</tbody></table></div><p class="as-foot">Left at the end also counts what was left from the years before. The amounts are in ETB. Wear of buildings and equipment is not counted.</p>`);
    box.onclick = e => {
      const put = e.target.closest('[data-put]'), yes = e.target.closest('[data-yes]'), no = e.target.closest('[data-no]'); if (!put && !yes && !no) return;
      const x = d.years.find(v => put ? v.starts === put.dataset.put : v.reserve_id === (yes || no).dataset[yes ? 'yes' : 'no']), box2 = `<div class="gu-box">Profit of ${esc(x.name)}: <b>${etb(x.profit)}</b><br>Legal reserve: <b>${etb(x.reserve)}</b></div>`;
      if (put) return dialog('Set the legal reserve aside', `${box2}<p class="as-sub">A Super Admin approves it. After that no more costs can be recorded for that year.</p>`, { save: 'Send for approval', onSave: async () => { await rpc('prepare_reserve', { p_day: x.starts }); say('The reserve waits for approval'); again(); } });
      if (yes) return dialog('Approve the legal reserve', `${box2}<p class="as-sub">Prepared by ${esc(x.by || 'the system')}. After that no more costs can be recorded for that year.</p>`, { save: 'Approve', onSave: async () => { await rpc('review_reserve', { p_id: x.reserve_id, p_yes: true }); say('Legal reserve set aside'); again(); } });
      dialog(x.own ? 'Take the reserve back' : 'Refuse the reserve', box2 + reason('Reason'), { save: x.own ? 'Take back' : 'Refuse', onSave: async (_, f) => { await rpc('review_reserve', { p_id: x.reserve_id, p_yes: false, p_note: f.get('note') }); say('Saved'); again(); } });
    };
  };

  /* ---------- settings, in Admin, Transactions ---------- */
  K.costRules = (el, o) => {
    const c = o.cost_rules || {}, r = o.profit_rules || {}, box = document.createElement('form'), n = (name, label, val, more, hint) => `<label>${label}<input class="pay-input" name="${name}" type="number" required value="${esc(val)}" ${more}><small>${hint}</small></label>`;
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Costs, profit and dividends</h2><div class="as-form">${n('gm_above', 'Costs above this go to the General Manager (ETB)', c.gm_above ?? 50000, 'min="0" step="0.01"', 'Smaller costs are approved by the branch manager.')}${n('back_days', 'How far back a cost can be dated (days)', c.back_days ?? 31, 'min="0" max="365"', 'A closed month always stays closed.')}${n('reserve', 'Legal reserve (% of the profit)', r.reserve ?? 30, 'min="0" max="100" step="0.01"', 'Set aside when a financial year is over. 0 means no reserve.')}${n('cap', 'The reserve stops at (% of the share capital)', r.cap ?? 30, 'min="0" max="9999" step="0.01"', '0 means it never stops.')}<label>Dividends<select class="pay-input" name="limit"><option value="yes">Only from the profit that is left</option><option value="no" ${r.limit === false ? 'selected' : ''}>Do not compare with the profit</option></select><small>A list that is too large is refused, and the highest possible percent is shown.</small></label></div></section><button class="as-btn">Save cost and profit rules</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true; const f = new FormData(box);
      try { await rpc('save_cost_rules', { p: { gm_above: f.get('gm_above'), back_days: f.get('back_days'), reserve: f.get('reserve'), cap: f.get('cap'), limit: f.get('limit') === 'yes' } }); K.applyOrg(await rpc('org_profile')); say('Cost and profit rules saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  };
})();
