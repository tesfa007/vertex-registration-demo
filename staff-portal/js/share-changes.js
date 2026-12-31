// Shares > Transfers and refunds: a member sells or gives shares to another member, or Vertex pays them back. Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit, bar = document.getElementById('shareSubBar');
  if (!K || !K.tiles || !bar) return;
  const { esc, say, rpc, dialog, download, isSuper, can, pill } = K;
  const num = n => Number(n || 0).toLocaleString('en-US'), etb = n => 'ETB ' + Number(n || 0).toLocaleString('en-US', { maximumFractionDigits: 2 });
  const day = v => v ? new Date(v.length === 10 ? v + 'T00:00:00+03:00' : v).toLocaleDateString('en-GB', { timeZone: 'Africa/Addis_Ababa', day: '2-digit', month: 'short', year: 'numeric' }) : '';
  const KIND = r => r.kind === 'refund' ? 'Refund' : r.paid ? 'Sale' : 'Gift', STATUS = { Pending: ['Waiting', 'wait'], Completed: ['Done', 'ok'], Rejected: ['Refused', 'bad'] };
  const mayAsk = () => isSuper() || can('members.create_branch');
  let list = [], turn = 0;

  const head = bar.nextElementSibling, body = head.nextElementSibling, pane = document.createElement('div');
  pane.hidden = true; pane.id = 'sharePaneChanges';
  body.after(pane);
  const filter = window.filterShareTab;
  window.filterShareTab = function (status) {
    const mine = status === 'Changes';
    pane.hidden = !mine; head.hidden = body.hidden = mine;
    head.style.display = mine ? 'none' : 'flex';
    filter.apply(this, arguments);
    if (mine) load();
  };

  async function load() {
    const mine = ++turn;
    if (!pane.childElementCount) pane.innerHTML = '<p class="as-empty">Loading</p>';
    try { const l = await rpc('share_request_list'); if (mine === turn) { list = l; draw(); } }
    catch (e) { if (mine === turn) pane.innerHTML = `<p class="as-err" role="alert">${esc(e.message)}</p>`; }
  }
  const buttons = r => {
    if (r.status !== 'Pending') return esc(r.note || '');
    const b = (k, t, alt = '') => `<button type="button" class="as-btn sm${alt}" data-${k}="${r.id}">${t}</button>`;
    return (r.can_review && !r.own && r.ready ? b('yes', 'Approve') : '') + ' ' + (r.own ? b('no', 'Take back', ' alt') : r.can_review ? b('no', 'Refuse', ' alt') : 'Waiting for the branch manager');
  };
  const view = r => K.detail(`${KIND(r)} ${r.number}`, [['From', `${r.member} (${r.member_number || ''})`], ['To', r.to ? `${r.to} (${r.to_number || ''})` : 'Vertex pays the member'], ['Branch', r.branch], ['Branch of the receiver', r.to_branch], ['Shares', num(r.count)], ['Amount', etb(r.amount)], Number(r.fee) && ['Fee', etb(r.fee)], ['Paid', r.kind === 'refund' ? '' : r.paid ? 'Yes, from savings' : 'No, it is a gift'], ['Can be done from', day(r.pay_from)], ['Reason', r.reason]], [
    ['Asked', [r.by, K.when(r.at)].filter(Boolean).join(', ')], r.status === 'Pending' ? ['Waits for the branch manager', r.ready ? '' : `From ${day(r.pay_from)}`, 'now'] : [r.status === 'Completed' ? 'Approved and done' : 'Refused', [r.reviewer, r.reviewed_at && K.when(r.reviewed_at)].filter(Boolean).join(', '), r.status === 'Completed' ? '' : 'no', r.note]]);
  function draw() {
    const w = list.filter(r => r.status === 'Pending').length;
    pane.innerHTML = `<div class="dash-card-header" style="flex-wrap:wrap;gap:10px"><div><h3 class="dash-card-title">Share transfers and refunds</h3><p class="dash-card-sub">${w ? `${num(w)} waiting for a decision. ` : ''}The oldest shares leave first, at the price that was paid for them.</p></div>
      <div style="display:flex;gap:6px"><button type="button" class="btn-table-action" data-csv>Export</button>${mayAsk() ? '<button type="button" class="btn-dash-primary" style="padding:7px 14px;font-size:12px" data-new>+ New request</button>' : ''}</div></div>
      <div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Request</th><th>From</th><th>To</th><th class="ld-r">Shares</th><th class="ld-r">Amount (ETB)</th><th>Status</th><th></th></tr></thead><tbody>${list.map(r => `<tr>
        <td><b>${KIND(r)}</b><br><span class="cbs-code-chip">${esc(r.number)}</span><br><small>${day(r.at)}${r.by ? ', ' + esc(r.by) : ''}</small></td><td><b>${esc(r.member)}</b><br>${esc(r.member_number || '')}${isSuper() ? `<br><small>${esc(r.branch)}</small>` : ''}</td>
        <td>${r.to ? `<b>${esc(r.to)}</b><br>${esc(r.to_number || '')}${r.to_branch ? `<br><small>${esc(r.to_branch)}</small>` : ''}` : 'Vertex pays the member'}</td><td class="ld-r">${num(r.count)}</td>
        <td class="ld-r">${num(r.amount)}${Number(r.fee) ? `<br><small>Fee ${num(r.fee)}</small>` : ''}</td>
        <td>${pill(...STATUS[r.status])}${r.status === 'Pending' && !r.ready ? `<br><small>From ${day(r.pay_from)}</small>` : r.reviewer ? `<br><small>${esc(r.reviewer)}</small>` : ''}</td><td style="min-width:150px">${buttons(r)} <button type="button" class="as-btn alt sm" data-view="${r.id}">View</button><br><small>${esc(r.reason)}</small></td></tr>`).join('')
        || '<tr><td colspan="7" class="as-empty">No transfer or refund has been requested.</td></tr>'}</tbody></table></div>`;
  }

  // Shows whose number was typed, so the officer can check the name.
  function finder(input, out, find) {
    const st = { hit: null }; let t, n = 0;
    input.oninput = () => {
      clearTimeout(t); st.hit = null; const mine = ++n, q = input.value.trim();
      out.textContent = q ? 'Searching' : '';
      if (q) t = setTimeout(async () => {
        let r; try { r = await find(q); } catch (e) { r = e.message; }
        if (mine !== n) return;
        st.hit = r && typeof r === 'object' ? r : null; out.textContent = st.hit ? st.hit.label : r || 'No member with this number';
        input.dispatchEvent(new Event('found'));
      }, 250);
    };
    return st;
  }
  function own(q) {
    const s = q.toLowerCase(), all = REG_CUSTOMERS.filter(c => c._dbId), exact = all.find(c => String(c.memberNumber || '').toLowerCase() === s);
    const l = exact ? [exact] : all.filter(c => [c.name, c.phone, c.memberNumber].some(v => String(v || '').toLowerCase().includes(s)));
    if (l.length > 1) return `${num(l.length)} members match. Write more, or the full member number`;
    return l.length ? { id: l[0]._dbId, name: l[0].name, shares: Number(l[0].shares) || 0, label: `${l[0].name}, ${l[0].memberNumber}, ${num(l[0].shares)} approved shares` } : null;
  }
  function ask() {
    const R = window.vxOrg?.share_rules || {};
    const kinds = [...(R.transfer ? [['sale', 'Sell to another member'], ['gift', 'Give to another member']] : []), ...(R.refund ? [['refund', 'Vertex pays the shares back']] : [])];
    if (!kinds.length) return say('Share transfers and refunds are switched off in Admin, Transactions', true);
    let from, to;
    dialog('Transfer or refund shares', `<div class="as-form"><label class="full">Request<select class="pay-input" name="kind">${K.opts(kinds, kinds[0][0])}</select><small data-info></small></label>
      <label class="full">Member who gives up the shares<input class="pay-input" name="from" autocomplete="off" required placeholder="Member number, phone or name"><small data-from aria-live="polite"></small></label>
      <label class="full" data-to>Member who receives them<input class="pay-input" name="to" autocomplete="off" placeholder="Full member number, any branch"><small data-to-name aria-live="polite"></small></label>
      <label>Number of shares<input class="pay-input" name="count" type="number" min="1" step="1" required></label>
      <label class="full">Reason<textarea class="pay-input" name="reason" rows="2" minlength="5" maxlength="300" required></textarea></label></div>`, {
      save: 'Send for approval',
      onOpen: form => {
        const E = form.elements, info = form.querySelector('[data-info]'), box = form.querySelector('[data-to]');
        const show = () => {
          const k = E.kind.value; box.hidden = k === 'refund'; E.to.required = k !== 'refund';
          info.textContent = k === 'refund' ? `Paid into the savings account${R.refund_wait ? ` after ${R.refund_wait} days` : ''}${Number(R.refund_fee) ? `, less ${Number(R.refund_fee)}%` : ''}.`
            : (k === 'sale' ? 'The price moves from the savings account of the receiver to the member.' : 'Only the shares move, no money.') + (Number(R.transfer_fee) ? ` Fee: ${etb(R.transfer_fee)}, paid by the member who gives up the shares.` : '');
        };
        E.kind.onchange = show; show();
        from = finder(E.from, form.querySelector('[data-from]'), own);
        E.from.addEventListener('found', () => { if (from.hit) { E.count.max = from.hit.shares || 1; if (!E.count.value) E.count.value = from.hit.shares || ''; } });
        to = finder(E.to, form.querySelector('[data-to-name]'), async q => { const r = await rpc('share_receiver', { p_number: q }); return r && { ...r, label: `${r.name}, ${r.branch}${r.verified ? '' : ', ID check not approved'}` }; });
      },
      onSave: async (_, f) => {
        const k = f.get('kind');
        if (!from.hit) throw new Error('Find the member who gives up the shares first');
        if (k !== 'refund' && !to.hit) throw new Error('Find the member who receives the shares first');
        const r = await rpc('request_share_change', { p_kind: k === 'refund' ? 'refund' : 'transfer', p_member: from.hit.id, p_count: Number(f.get('count')), p_to: k === 'refund' ? null : to.hit.id, p_paid: k === 'sale', p_reason: f.get('reason') });
        say(`Request ${r.number} sent for approval (${etb(r.amount)})`); load();
      }
    });
  }
  pane.addEventListener('click', e => {
    const b = e.target.closest('button'); if (!b) return;
    if ('new' in b.dataset) return ask();
    if ('csv' in b.dataset) return list.length ? download('share-transfers-refunds', ['Request', 'Kind', 'From', 'Member number', 'To', 'Receiver number', 'Shares', 'Amount', 'Fee', 'Status', 'Asked by', 'Asked on', 'Decided by', 'Reason', 'Note'],
      list.map(r => [r.number, KIND(r), r.member, r.member_number, r.to, r.to_number, r.count, r.amount, r.fee, STATUS[r.status][0], r.by, day(r.at), r.reviewer, r.reason, r.note])) : say('There is nothing to export', true);
    if (b.dataset.view) return view(list.find(x => x.id === b.dataset.view));
    const yes = !!b.dataset.yes, r = list.find(x => x.id === (b.dataset.yes || b.dataset.no));
    if (!r) return;
    const done = async note => { await rpc('review_share_change', { p_id: r.id, p_approve: yes, p_note: note || null }); say(yes ? 'Approved' : r.own ? 'Request taken back' : 'Request refused'); load(); window.vertexFinanceOps?.refresh(); };
    const what = `${KIND(r)} of ${num(r.count)} shares (${etb(r.amount)}) by <b>${esc(r.member)}</b>${r.to ? ` to <b>${esc(r.to)}</b>` : ''}.`;
    dialog(yes ? 'Approve this request' : r.own ? 'Take the request back' : 'Refuse this request', `<p>${what}</p><p class="as-sub">${esc(r.reason)}</p>${yes ? `<p>${r.kind === 'refund' ? `${etb(r.amount - r.fee)} goes into the savings account of the member.` : r.paid ? `${etb(r.amount)} moves from ${esc(r.to)} to ${esc(r.member)}.` : 'No money moves between the members.'}</p>`
      : '<div class="as-form"><label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>'}`, { save: yes ? 'Approve' : r.own ? 'Take back' : 'Refuse', onSave: (_, f) => done(f.get('note')) });
  });
})();
