// Transaction > Claims (what branches owe each other) and Finance > Closing (day, month, year). Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K || !K.card) return;
  const { esc, say, rpc, rows, dialog, download, opts, isSuper, isTop, can, pill, card } = K;
  const money = n => Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const fmt = (v, o) => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', ...o });
  const dayOf = v => fmt(v, { day: '2-digit', month: 'short', year: 'numeric' }), monthOf = v => fmt(v, { month: 'long', year: 'numeric' });
  const when = v => v ? new Date(v).toLocaleString('en-GB', { timeZone: 'Africa/Addis_Ababa', dateStyle: 'medium', timeStyle: 'short' }) : '';
  const iso = (y, m) => new Date(Date.UTC(y, m, 1)).toISOString().slice(0, 10);
  const period = (kind, s) => { if (kind === 'day') return dayOf(s); if (kind === 'month') return monthOf(s); const [y, m] = s.split('-').map(Number); return m === 1 ? String(y) : `${monthOf(s)} to ${monthOf(iso(y + 1, m - 2))}`; };
  const STATUS = { Pending: ['Waiting', 'wait'], Completed: ['Done', 'ok'], Rejected: ['Refused', 'bad'], Reopened: ['Opened again', 'review'] };
  const again = () => window.renderAllFinanceModules();
  const btn = (key, id, text, alt) => `<button type="button" class="as-btn sm${alt ? ' alt' : ''}" data-${key}="${id}">${text}</button>`;
  const reason = '<div class="as-form"><label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>';
  const grid = (head, body, empty) => `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${head.map(h => `<th${/ETB/.test(h) ? ' class="ld-r"' : ''}>${h}</th>`).join('')}</tr></thead><tbody>${body.join('') || `<tr><td colspan="${head.length}" class="as-empty">${empty}</td></tr>`}</tbody></table></div>`;

  /* ---------- claims between branches ---------- */
  K.claims = async box => {
    const d = await rpc('branch_claims');
    box.innerHTML = card('What branches owe each other', 'Counted from transfers and gifts of shares between members of different branches, less the payments below.', grid(['Branch that owes', 'Branch that gets the money', 'Amount (ETB)', ''],
        d.debts.map((x, i) => `<tr><td><b>${esc(x.from_name)}</b></td><td>${esc(x.to_name)}</td><td class="ld-r"><b>${money(x.amount)}</b>${Number(x.waiting) ? `<br><small>${money(x.waiting)} waiting</small>` : ''}</td><td>${x.can_pay ? btn('pay', i, 'Record payment') : ''}</td></tr>`), 'No branch owes another branch.'))
      + card('Payments between branches', 'The finance officer of the paying branch records a payment. The manager of the receiving branch confirms it.', grid(['Payment', 'From', 'To', 'Amount (ETB)', 'Status', ''],
        d.payments.map(p => `<tr><td><span class="cbs-code-chip">${esc(p.number)}</span><br>${esc(p.method)}, ${esc(p.reference)}<br><small>${when(p.at)}${p.by ? ', ' + esc(p.by) : ''}</small></td><td>${esc(p.from_name)}</td><td>${esc(p.to_name)}</td><td class="ld-r">${money(p.amount)}</td>
          <td>${pill(...STATUS[p.status])}${p.reviewer ? `<br><small>${esc(p.reviewer)}</small>` : ''}</td><td>${p.status !== 'Pending' ? esc(p.note || '') : (p.can_review && !p.own ? btn('yes', p.id, 'Confirm') + ' ' : '') + (p.own ? btn('no', p.id, 'Take back', 1) : p.can_review ? btn('no', p.id, 'Refuse', 1) : 'Waiting for the receiving branch')}</td></tr>`), 'No payment between branches is recorded.'));
    box.onclick = e => {
      const b = e.target.closest('[data-pay],[data-yes],[data-no]'); if (!b) return;
      if (b.dataset.pay) {
        const x = d.debts[b.dataset.pay], max = Number(x.amount) - Number(x.waiting);
        return dialog(`Payment from ${x.from_name} to ${x.to_name}`, `<div class="as-form"><label>Amount (ETB)<input class="pay-input" name="amount" type="number" min="0.01" max="${max}" step="0.01" required value="${max}"></label><label>Paid by<select class="pay-input" name="method">${opts([['Bank Transfer', 'Bank transfer'], ['Cash', 'Cash']], 'Bank Transfer')}</select></label>
          <label class="full">Receipt or bank reference<input class="pay-input" name="ref" maxlength="60" required></label></div>`, { save: 'Send for confirmation', onSave: async (_, f) => { await rpc('record_settlement', { p_from: x.from, p_to: x.to, p_amount: Number(f.get('amount')), p_method: f.get('method'), p_reference: f.get('ref') }); say('Payment sent for confirmation'); again(); } });
      }
      const yes = !!b.dataset.yes, p = d.payments.find(x => x.id === (b.dataset.yes || b.dataset.no));
      dialog(yes ? 'Confirm this payment' : p.own ? 'Take the payment back' : 'Refuse this payment', `<p>ETB ${money(p.amount)} from <b>${esc(p.from_name)}</b> to <b>${esc(p.to_name)}</b>. ${esc(p.method)}, ${esc(p.reference)}.</p>${yes ? '<p>Confirm only when the money has arrived.</p>' : reason}`, { save: yes ? 'Confirm' : p.own ? 'Take back' : 'Refuse',
        onSave: async (_, f) => { await rpc('review_settlement', { p_id: p.id, p_approve: yes, p_note: f.get('note') || null }); say(yes ? 'Payment confirmed' : 'Payment refused'); again(); } });
    };
  };

  /* ---------- closing ---------- */
  const MONTHS = Array.from({ length: 12 }, (_, i) => [i + 1, fmt(iso(2026, i), { month: 'long' })]);
  function choices(kind, today, first) {
    const [y, m] = today.split('-').map(Number);
    if (kind === 'day') return Array.from({ length: 8 }, (_, i) => new Date(Date.parse(today) - i * 864e5).toISOString().slice(0, 10));
    if (kind === 'month') return Array.from({ length: 12 }, (_, i) => iso(y, m - 2 - i));
    const last = (m >= first ? y : y - 1) - 1;
    return [0, 1, 2].map(i => iso(last - i, first - 1));
  }
  function trial(c) {
    const f = c.figures;
    return grid(['Account', 'Group', 'Debit (ETB)', 'Credit (ETB)'], [...f.rows.map(r => `<tr><td>${esc(r[0])}</td><td>${esc(r[1])}</td><td class="ld-r">${money(r[4])}</td><td class="ld-r">${money(r[5])}</td></tr>`), `<tr><td><b>Total</b></td><td></td><td class="ld-r"><b>${money(f.debit)}</b></td><td class="ld-r"><b>${money(f.credit)}</b></td></tr>`], '');
  }
  K.closing = async box => {
    const [d, branches] = await Promise.all([rpc('closing_list'), isSuper() ? rows(window.vertexSupabase.from('branches').select('id, name').eq('is_active', true).order('name')) : []]);
    const may = isSuper() || can('branch.reports');
    box.innerHTML = card('Closing the day, month and year', 'The finance officer prepares the closing and the branch manager approves it. For all branches together, one Super Admin prepares and another approves.',
      `<p class="ld-note">Closing a day stops cash entries in that branch for the rest of the day. A month or year keeps a copy of all balances. Income, costs and profit are shown.</p>
      ${may ? `<form class="as-tools" data-prepare style="margin-top:12px"><label class="ld-f">Close<select class="pay-input" name="kind">${opts([['day', 'Day'], ['month', 'Month'], ['year', 'Year']], 'day')}</select></label>${isSuper() ? '<label class="ld-f">Branch<select class="pay-input" name="branch"></select></label>' : ''}
        <label class="ld-f">Period<select class="pay-input" name="start"></select></label><label class="ld-f" data-cash>Cash counted (ETB)<input class="pay-input" name="cash" type="number" min="0" step="0.01" style="width:100%;box-sizing:border-box"></label><label class="ld-f grow">Note<input class="pay-input" name="note" maxlength="300"></label><button class="as-btn">Prepare closing</button></form><p class="as-err" role="alert" data-err hidden></p>` : ''}
      ${isTop() ? `<form class="as-tools" data-year><label class="ld-f">The financial year starts in<select class="pay-input" name="month">${opts(MONTHS, d.year_month)}</select></label><button class="as-btn alt">Save month</button></form>` : ''}`)
      + card('Closings', '', grid(['Period', 'Branch', 'Cash counted (ETB)', 'Prepared by', 'Status', ''], d.rows.map(c => { const diff = c.kind === 'day' ? Number(c.counted) - Number(c.expected) : 0; return `<tr><td><b>${esc(period(c.kind, c.starts))}</b><br><small>${{ day: 'Day', month: 'Month', year: 'Year' }[c.kind]}</small></td><td>${esc(c.branch)}</td>
        <td class="ld-r">${c.kind === 'day' ? money(c.counted) + (diff ? `<br><small>${money(Math.abs(diff))} ${diff < 0 ? 'missing' : 'too much'}</small>` : '') : ''}</td><td>${esc(c.by || '')}<br><small>${when(c.at)}</small></td><td>${pill(...(c.status === 'Completed' ? ['Closed', 'ok'] : STATUS[c.status]))}${c.reviewer ? `<br><small>${esc(c.reviewer)}</small>` : ''}</td><td>${btn('view', c.id, 'Open', 1)}</td></tr>`; }), 'Nothing is closed yet.'));
    const form = box.querySelector('[data-prepare]');
    if (form) {
      const E = form.elements, err = box.querySelector('[data-err]');
      const kind = () => {
        const k = E.kind.value; form.querySelector('[data-cash]').hidden = k !== 'day'; E.cash.required = k === 'day';
        E.start.innerHTML = opts(choices(k, d.today, d.year_month).map(s => [s, period(k, s)]));
        if (E.branch) E.branch.innerHTML = opts([...(k === 'day' ? [] : [['', 'All branches']]), ...branches.map(b => [b.id, b.name])]);
      };
      E.kind.onchange = kind; kind();
      form.onsubmit = async e => {
        e.preventDefault(); err.hidden = true; const b = form.querySelector('button'); b.disabled = true;
        try { await rpc('prepare_closing', { p_kind: E.kind.value, p_start: E.start.value, p_branch: E.branch ? E.branch.value || null : d.branch, p_counted: E.kind.value === 'day' ? Number(E.cash.value) : null, p_note: E.note.value || null }); say('Closing sent for approval'); again(); }
        catch (x) { err.textContent = x.message; err.hidden = false; }
        b.disabled = false;
      };
    }
    const year = box.querySelector('[data-year]');
    if (year) year.onsubmit = async e => { e.preventDefault(); try { await rpc('set_financial_year', { p_month: Number(year.elements.month.value) }); say('Financial year saved'); again(); } catch (x) { say(x.message, true); } };
    box.addEventListener('click', e => {
      const b = e.target.closest('[data-view]'), c = b && d.rows.find(x => x.id === b.dataset.view); if (!c) return;
      const act = c.status === 'Pending' ? (c.can_review && !c.own ? btn('yes', 1, 'Approve') + ' ' : '') + (c.own ? btn('no', 1, 'Take back', 1) : c.can_review ? btn('no', 1, 'Refuse', 1) : '') : c.status === 'Completed' && c.can_reopen ? btn('reopen', 1, 'Open again', 1) : '';
      const title = `${period(c.kind, c.starts)}, ${c.branch}`;
      const w = dialog(title, `${c.kind === 'day' ? `<p>Cash counted: <b>ETB ${money(c.counted)}</b>. In the system: <b>ETB ${money(c.expected)}</b>.</p>` : ''}${c.note ? `<p>Note: ${esc(c.note)}</p>` : ''}${c.review_note ? `<p>${esc(c.reviewer || '')}: ${esc(c.review_note)}</p>` : ''}
        <p class="as-sub">Income in this period: ETB ${money(c.figures.income)}. Costs: ETB ${money(c.figures.expense)}. ${Number(c.figures.income) < Number(c.figures.expense) ? 'Loss' : 'Profit'}: ETB ${money(Math.abs(c.figures.income - c.figures.expense))}.</p>${trial(c)}<div class="as-tools" style="margin-top:12px">${act}<button type="button" class="as-btn alt sm" data-csv>Export CSV</button></div>`);
      w.addEventListener('click', ev => {
        const t = ev.target.closest('button'); if (!t) return;
        if ('csv' in t.dataset) return download(`closing-${c.kind}-${c.starts}`, ['Account', 'Group', 'Debit in period', 'Credit in period', 'Debit balance', 'Credit balance'], c.figures.rows);
        const k = ['yes', 'no', 'reopen'].find(x => x in t.dataset); if (!k) return;
        w.close();
        dialog({ yes: 'Approve closing', no: c.own ? 'Take the closing back' : 'Refuse closing', reopen: 'Open the period again' }[k], `<p>${esc(title)}</p>${k === 'yes' ? '' : reason}`, { save: { yes: 'Approve', no: c.own ? 'Take back' : 'Refuse', reopen: 'Open again' }[k],
          onSave: async (_, f) => { await (k === 'reopen' ? rpc('reopen_closing', { p_id: c.id, p_note: f.get('note') }) : rpc('review_closing', { p_id: c.id, p_approve: k === 'yes', p_note: f.get('note') || null })); say({ yes: 'Period closed', no: 'Closing refused', reopen: 'Period opened again' }[k]); again(); } });
      });
    });
  };
})();
