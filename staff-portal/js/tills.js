// Transaction > Tills: the vault of a branch and the tills of the tellers, and the cash count at the end.
// The database counts and checks everything (till_page, open_till, move_cash, review_move, count_till, review_till, money_report). Load after equipment.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !document.getElementById('payPaneDop')) return;
  const { esc, rpc, say, when, dialog, pill, opts } = K;
  if (typeof FIN_PANES === 'object') FIN_PANES.balance = 'finPaneBalance';
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), etb = v => 'ETB ' + money(v);
  const again = () => { window.vxRefreshBadges?.(); window.renderAllFinanceModules(); };
  const facts = list => `<div class="as-kv">${list.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div>`;
  const grid = (head, rows, empty) => rows.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${head.map(h => `<th${/ETB/.test(h) ? ' class="ld-r"' : ''}>${h}</th>`).join('')}</tr></thead><tbody>${rows.join('')}</tbody></table></div>` : `<p class="as-empty">${empty}</p>`;
  const btn = (act, id, text, alt) => `<button type="button" class="as-btn sm${alt ? ' alt' : ''}" data-act="${act}" data-id="${id}">${text}</button>`;
  const diff = d => !Number(d) ? pill('Exact', 'ok') : pill(`${money(Math.abs(d))} ${d < 0 ? 'missing' : 'too much'}`, d < 0 ? 'bad' : 'review');
  const NOTES = [200, 100, 50, 10, 5, 1];
  const noteField = '<label class="full">Note (optional)<input class="pay-input" name="note" maxlength="300"></label>';
  const amount = (label, more = '', hint = '') => `<label>${label}<input class="pay-input" name="amount" type="number" step="0.01" required ${more}>${hint ? `<small>${hint}</small>` : ''}</label>`;
  const counted = n => n ? NOTES.filter(v => Number(n[v])).map(v => `${Number(n[v]).toLocaleString('en-US')} × ${v}`).concat(Number(n.coins) ? [`coins ${money(n.coins)}`] : []).join(', ') : '';

  function open(tills) {
    dialog('Open a till', `<div class="as-form"><label>Till<select class="pay-input" name="till">${opts(tills.map(t => [t.id, t.label]))}</select></label>${amount('Cash to start with (ETB)', 'min="0" value="0"', 'Asked from the vault. The till has it after the vault confirms.')}${noteField}</div>`, {
      save: 'Open till', onSave: async (_, f) => { await rpc('open_till', { p_till: f.get('till'), p_amount: Number(f.get('amount')), p_note: f.get('note') || null }); say('Till opened'); again(); }
    });
  }
  function move(t, kind, others) {
    const ask = kind === 'ask';
    dialog(ask ? 'Ask for cash from the vault' : 'Give cash away', (ask ? '' : `<p class="as-sub">${esc(t.name)} has ${etb(t.free)} free.</p>`) + `<div class="as-form">${amount('Amount (ETB)', `min="0.01"${ask ? '' : ` max="${t.free}"`}`)}${ask ? '' : `<label>To<select class="pay-input" name="to">${opts([['', 'Vault'], ...others.map(o => [o.session, `${o.name}, ${o.officer}`])], '')}</select></label>`}${noteField}</div>`, {
      save: 'Send', onSave: async (_, f) => { await rpc('move_cash', { p_session: t.session, p_kind: kind, p_amount: Number(f.get('amount')), p_to: f.get('to') || null, p_note: f.get('note') || null }); say('Sent for confirmation'); again(); }
    });
  }
  function count(t) {
    const w = dialog(`Count ${t.name}`, `${t.review_note ? `<p class="as-err">Count again: ${esc(t.review_note)}</p>` : ''}<p class="as-sub">Count all cash in the till. After this no cash can go in or out until the count is checked.</p>
      <div class="as-form" data-notes>${NOTES.map(v => `<label>ETB ${v}, how many<input class="pay-input" name="n${v}" type="number" min="0" step="1" inputmode="numeric" placeholder="0"></label>`).join('')}<label>Small coins, as an amount (ETB)<input class="pay-input" name="coins" type="number" min="0" step="0.01" placeholder="0.00"></label></div>
      <p style="margin:14px 0" role="status">Counted: <b data-sum>${etb(0)}</b></p><div class="as-form"><label class="full">Note<input class="pay-input" name="note" maxlength="300"><small>Needed only when the count is not the same as in the system.</small></label></div>`, {
      save: 'Send the count', onSave: async (_, f) => {
        const n = { coins: f.get('coins') || '0' }; NOTES.forEach(v => { n[v] = f.get('n' + v) || '0'; });
        const r = await rpc('count_till', { p_session: t.session, p_notes: n, p_note: f.get('note') || null }); say(Number(r.counted) === Number(r.expected) ? 'The count is exact. It waits for the check' : 'Count sent for the check'); again();
      }
    });
    const form = w.querySelector('form');
    form.addEventListener('input', () => { w.querySelector('[data-sum]').textContent = etb(NOTES.reduce((s, v) => s + v * Number(form.elements['n' + v].value || 0), Number(form.elements.coins.value || 0))); });
  }
  const refuse = (title, save, run) => dialog(title, '<div class="as-form"><label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>', { save, onSave: async (_, f) => { await run(f.get('note')); say('Saved'); again(); } });
  function check(t) {
    dialog(`Check the count, ${t.name}`, facts([['Officer', esc(t.officer)], ['Counted', `<b>${etb(t.counted)}</b>`], ['In the system', etb(t.expected)], ['Result', diff(t.difference)], ['Banknotes', esc(counted(t.notes) || 'None')], t.note && ['Note', esc(t.note)]])
      + `<p class="as-sub" style="margin-top:12px">Count the cash yourself first. Then it goes back to the vault and the till is closed.${Number(t.difference) ? ` The difference is booked as ${t.difference < 0 ? 'a cost' : 'income'}.` : ''}</p>`, {
      save: 'The count is right', onSave: async () => { await rpc('review_till', { p_session: t.session, p_yes: true }); say('Till closed'); again(); }
    });
  }
  async function detail(id) {
    try {
      const d = await rpc('till_detail', { p_session: id }), closed = d.status === 'Closed';
      const w = dialog(`${d.till}, ${d.number}`, facts([['Officer', esc(d.officer)], ['Branch', esc(d.branch)], ['Opened', esc(when(d.opened_at))], closed ? ['Checked by', `${esc(d.reviewer || 'Not recorded')}, ${esc(when(d.reviewed_at))}`] : ['Cash now', `<b>${etb(d.cash)}</b>`], d.counted != null && ['Counted', `<b>${etb(d.counted)}</b>`], d.counted != null && ['In the system', etb(d.expected)], d.counted != null && ['Result', diff(d.difference)], d.notes && ['Banknotes', esc(counted(d.notes) || 'None')], d.note && ['Note', esc(d.note)]])
        + `<div style="margin-top:14px">${grid(['Time', 'What', 'Reference', 'Status', 'Amount (ETB)'], d.lines.map(l => `<tr><td>${esc(when(l[0]))}</td><td>${esc(l[1])}</td><td><span class="cbs-code-chip">${esc(l[2])}</span></td><td>${l[3] === 'Completed' ? pill('Done', 'ok') : l[3] === 'Pending' ? pill('Waiting', 'wait') : pill('Refused', 'bad')}</td><td class="ld-r">${money(l[4])}</td></tr>`), 'No cash went in or out.')}</div>${d.lines.length ? '<div class="as-row" style="margin-top:12px"><button type="button" class="as-btn alt sm" data-csv>Export</button></div>' : ''}`);
      w.querySelector('[data-csv]')?.addEventListener('click', () => K.download(`till-${d.number}`, ['Time', 'What', 'Reference', 'Status', 'Amount (ETB)'], d.lines.map(l => [when(l[0]), ...l.slice(1)])));
    } catch (e) { say(e.message, true); }
  }
  function till(t, branches) {
    dialog(t ? 'Change the till' : 'Add a till', `<div class="as-form">${t || branches.length < 2 ? '' : `<label>Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]))}</select></label>`}<label>Name<input class="pay-input" name="name" required minlength="2" maxlength="40" value="${esc(t?.name || '')}" placeholder="Till 1"></label>${t ? `<label>Status<select class="pay-input" name="active">${opts([['yes', 'In use'], ['no', 'Not used']], t.active ? 'yes' : 'no')}</select></label>` : ''}</div>`, {
      save: 'Save', onSave: async (_, f) => { await rpc('save_till', { p_id: t?.id || null, p_branch: t?.branch || f.get('branch') || branches[0].id, p_name: f.get('name'), p_active: !t || f.get('active') === 'yes' }); say('Till saved'); again(); }
    });
  }

  let chosen = '';
  K.tills = async box => {
    const d = await rpc('till_page', { p_branch: null }), all = d.branches.length > 1;
    if (!d.branches.some(b => b.id === chosen)) chosen = '';
    const here = x => !chosen || x === chosen, B = d.branches.filter(b => here(b.id)), nameOf = id => d.branches.find(b => b.id === id)?.name || '';
    const T = d.tills.filter(t => here(t.branch)), M = d.moves.filter(m => here(m.branch)), mine = T.filter(t => t.mine), H = d.history.filter(h => !chosen || h.branch === nameOf(chosen));
    const keep = B.filter(b => b.keep), inTills = T.reduce((s, t) => s + (t.session ? Number(t.cash || 0) : 0), 0), sum = k => B.reduce((s, b) => s + Number(b[k] || 0), 0);
    const free = T.filter(t => t.active && !t.session && d.branches.find(b => b.id === t.branch && b.use && !b.closed) && !d.tills.some(o => o.mine && o.branch === t.branch)).map(t => ({ ...t, label: all ? `${t.name}, ${nameOf(t.branch)}` : t.name }));
    const state = t => !t.active ? pill('Not used', '') : !t.session ? pill('Closed', '') : t.status === 'Counted' ? pill('Count to check', 'wait') : pill('Open', 'ok');
    const toCheck = T.filter(t => t.status === 'Counted' && B.find(b => b.id === t.branch).keep);
    const waiting = [...M.map(m => `<tr><td><b>${m.ask ? 'Cash asked' : 'Cash given'}</b><div class="as-sub">${esc(m.number)}${all ? `, ${esc(nameOf(m.branch))}` : ''}</div></td><td>${esc(m.from)} to ${esc(m.to)}</td><td>${esc(m.by || '')}<div class="as-sub">${esc(when(m.at))}${m.note ? `. ${esc(m.note)}` : ''}</div></td><td class="ld-r"><b>${money(m.amount)}</b></td><td><div class="as-row">${m.can && !m.own ? btn('yes', m.id, m.ask ? 'Cash given' : 'Cash received') : ''}${m.mine ? btn('no', m.id, 'Take back', 1) : m.can ? btn('no', m.id, 'Refuse', 1) : ''}${!m.can && !m.mine ? '<span class="as-sub">Waits for the other person</span>' : ''}</div></td></tr>`),
      ...toCheck.map(t => `<tr><td><b>Till count</b><div class="as-sub">${esc(t.number)}${all ? `, ${esc(nameOf(t.branch))}` : ''}</div></td><td>${esc(t.name)}</td><td>${esc(t.officer)}<div style="margin-top:4px">${diff(t.difference)}</div></td><td class="ld-r"><b>${money(t.counted)}</b></td><td><div class="as-row">${t.own ? '<span class="as-sub">Another person must check it</span>' : btn('check', t.session, 'Check')}${btn('recount', t.session, 'Count again', 1)}</div></td></tr>`)];
    const card = t => K.card(`My till: ${t.name}`, `${all ? `${nameOf(t.branch)}. ` : ''}Open since ${when(t.opened_at)}`, K.tiles([['Cash in the till', etb(t.cash), Number(t.free) !== Number(t.cash) ? `${etb(t.free)} free` : 'All free'], ['Deposits', etb(t.in), 'Since the till was opened'], ['Withdrawals', etb(t.out), t.waiting ? `${t.waiting} still ${t.waiting === 1 ? 'waits' : 'wait'} for a second person` : 'Nothing waits']])
      + (t.status === 'Open' ? `${t.review_note ? `<p class="as-err">Count again: ${esc(t.review_note)}</p>` : ''}<div class="as-row" style="margin-top:12px">${btn('ask', t.session, 'Ask for cash', 1)}${btn('give', t.session, 'Give cash away', 1)}${btn('count', t.session, 'Count and close')}${btn('detail', t.session, 'Open details', 1)}</div>`
        : `<p class="as-sub" style="margin-top:12px">You counted ${etb(t.counted)}. It waits for the check of the person who keeps the vault.</p><div class="as-row" style="margin-top:8px">${t.counted_mine ? btn('recount', t.session, 'Take the count back', 1) : ''}${btn('detail', t.session, 'Open details', 1)}</div>`));
    const closed = B.length === 1 && B[0].closed;
    box.innerHTML = (all ? `<div class="as-tools"><label class="ld-f">Branch<select class="pay-input" name="branch">${opts(d.branches.map(b => [b.id, b.name]), chosen, 'All branches')}</select></label></div>` : '')
      + (closed ? '<p class="ld-note" style="margin-bottom:12px">The cash desk of this branch is closed for today.</p>' : '')
      + (d.see ? K.tiles([['Cash of the branch', etb(sum('cash')), 'Vault and tills together'], ['In the vault', etb(sum('vault')), 'What is not in a till'], ['In the tills', etb(inTills), `${T.filter(t => t.session).length} of ${T.filter(t => t.active).length} tills open`], ['Waiting', String(waiting.length), 'To confirm or check']]) : '')
      + mine.map(card).join('')
      + (free.length ? K.card('Open a till', d.need ? 'In a branch with tills, cash is only taken in or paid out from an open till.' : 'Cash you take in or pay out is counted in your till.', '<button type="button" class="as-btn" data-act="open">Open a till</button>') : '')
      + (waiting.length ? K.card('Waiting', 'The cash moves when the other person confirms it.', grid(['What', 'Where', 'Who', 'Amount (ETB)', ''], waiting, '')) : '')
      + (d.see || T.length ? K.card('Tills', '', grid(['Till', 'Officer', 'Status', ...(d.see ? ['Cash (ETB)'] : []), ''], T.map(t => `<tr><td><b>${esc(t.name)}</b>${all ? `<div class="as-sub">${esc(nameOf(t.branch))}</div>` : ''}</td><td>${t.officer ? `${esc(t.officer)}<div class="as-sub">Since ${esc(when(t.opened_at))}</div>` : ''}</td><td>${state(t)}</td>${d.see ? `<td class="ld-r">${t.session ? money(t.cash) : ''}</td>` : ''}<td><div class="as-row">${t.session && (d.see || t.mine) ? btn('detail', t.session, 'Open', 1) : ''}${t.session && t.status === 'Open' && !t.mine && B.find(b => b.id === t.branch).keep ? btn('count', t.session, 'Count', 1) : ''}${B.find(b => b.id === t.branch).keep ? btn('edit', t.id, 'Edit', 1) : ''}</div></td></tr>`), 'No tills yet. Without tills the branch works with one cash desk, as before.'), keep.length ? '<button type="button" class="as-btn" data-act="add">Add a till</button>' : '') : '<p class="as-empty">This branch has no tills. It works with one cash desk.</p>')
      + (H.length ? K.card('Closed tills', 'The latest 40 counts', grid(['Counted', 'Till', 'Officer', 'Counted (ETB)', 'Result', ''], H.map(h => `<tr><td>${esc(when(h.counted_at))}</td><td><b>${esc(h.till)}</b>${all ? `<div class="as-sub">${esc(h.branch)}</div>` : ''}</td><td>${esc(h.officer)}<div class="as-sub">Checked by ${esc(h.reviewer || 'not recorded')}</div></td><td class="ld-r">${money(h.counted)}</td><td>${diff(h.difference)}</td><td>${btn('detail', h.id, 'Open', 1)}</td></tr>`), ''), '<button type="button" class="as-btn alt" data-act="export">Export</button>') : '');
    box.onchange = e => { if (e.target.name === 'branch') { chosen = e.target.value; again(); } };
    box.onclick = e => {
      const b = e.target.closest('[data-act]'); if (!b) return;
      const id = b.dataset.id, t = d.tills.find(x => x.session === id && id), m = d.moves.find(x => x.id === id);
      ({
        open: () => open(free), add: () => till(null, keep), edit: () => till(d.tills.find(x => x.id === id)), detail: () => detail(id), count: () => count(t), check: () => check(t),
        ask: () => move(t, 'ask'), give: () => move(t, 'give', d.tills.filter(o => o.branch === t.branch && o.session && o.session !== id && o.status === 'Open')),
        recount: () => refuse(t.counted_mine ? 'Take the count back' : 'Count again', t.counted_mine ? 'Take back' : 'Count again', n => rpc('review_till', { p_session: id, p_yes: false, p_note: n })),
        no: () => refuse(m.mine ? 'Take back' : 'Refuse', m.mine ? 'Take back' : 'Refuse', n => rpc('review_move', { p_id: id, p_yes: false, p_note: n })),
        yes: async () => { if (await K.sure(m.ask ? 'Cash given' : 'Cash received', { list: [['From', m.from], ['To', m.to], ['Amount', etb(m.amount)]], text: m.ask ? 'Confirm only when you handed over this cash.' : 'Confirm only when you counted this cash.', yes: 'Confirm', run: () => rpc('review_move', { p_id: id, p_yes: true }) })) { say('Cash moved'); again(); } },
        export: () => K.download('closed-tills', ['Number', 'Till', 'Branch', 'Officer', 'Opened', 'Counted at', 'Counted (ETB)', 'In the system (ETB)', 'Difference (ETB)', 'Note', 'Checked by'], H.map(h => [h.number, h.till, h.branch, h.officer, when(h.opened_at), when(h.counted_at), h.counted, h.expected, h.difference, h.note, h.reviewer]))
      })[b.dataset.act]();
    };
  };

  /* ---------- settings, in Admin, Transactions ---------- */
  K.tillRules = (el, o) => {
    const r = o.till_rules; if (!r) return;
    const box = document.createElement('form'); box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Tills and cash</h2><div class="as-form"><label>Cash in a branch with tills<select class="pay-input" name="need">${opts([['yes', 'Only with an open till'], ['no', 'Also without an open till']], r.need === false ? 'no' : 'yes')}</select><small>A branch without tills works with one cash desk.</small></label>
      <label>Cash and bank money to keep (% of the savings)<input class="pay-input" name="liquidity" type="number" min="0" max="100" step="0.01" required value="${esc(o.liquidity_min ?? 20)}"><small>Used in the report Cash kept for savings.</small></label></div><div class="as-row" style="margin-top:14px"><button class="as-btn">Save</button></div></section>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), b = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); b.disabled = true; err.hidden = true; const f = new FormData(box);
      try { await rpc('save_till_rules', { p: { need: f.get('need') === 'yes', liquidity: f.get('liquidity') } }); K.applyOrg(await rpc('org_profile')); say('Till and cash rules saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      b.disabled = false;
    };
  };
})();
