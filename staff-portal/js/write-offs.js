// Loan > Loan Performance: write-off of a loan that cannot be collected. One person asks, another approves. Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, say, when, dialog, pill } = K;
  const etb = v => 'ETB ' + Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const STATE = { Pending: ['Waiting for approval', 'review'], Completed: ['Written off', 'bad'], Rejected: ['Refused', ''] };

  const tab = document.querySelector('[data-loan-tab=performance]');
  if (tab) tab.insertAdjacentHTML('beforeend', ' <span class="pay-sub-badge" data-ld-badge="write_offs" hidden></span>');

  window.vxAskWriteOff = (l, done) => dialog('Write off loan ' + l.number, `<p class="as-sub" style="margin-bottom:12px"><b>${esc(l.member)}</b> still owes ${etb(l.outstanding)} of the loan and is ${Number(l.late.days).toLocaleString()} days late. ${l.steps.length ? `Steps taken so far: ${l.steps.length}.` : 'No step was recorded for this loan yet.'}</p>
    <p class="as-sub" style="margin-bottom:12px">Another person must approve this. After that the loan is a loss in the accounts. The member still owes the money and cannot take a new loan until it is paid.</p>
    <div class="as-form"><label class="full">Reason, and what was tried to collect the money<textarea class="pay-input" name="reason" rows="4" minlength="10" maxlength="500" required></textarea></label></div>`, {
    save: 'Ask for the write-off', onSave: async (_, d) => { const r = await rpc('request_write_off', { p_loan: l.id, p_reason: d.get('reason') }); say(`${r.number} waits for another person`); window.vxRefreshBadges?.(); done(); }
  });

  function review(w, done) {
    const kv = [['Member', `${esc(w.member)} (${esc(w.member_number || '')})`], ['Phone', esc(w.phone || '')], ['Loan', `${esc(w.loan)}, ${esc(w.product)}`], ['Late', `${Number(w.days).toLocaleString()} days`], ['Loan still owed', etb(w.amount)], ['Interest and penalty', etb(Number(w.interest) + Number(w.penalty))],
      ['Steps recorded', String(w.steps)], ['Asked by', `${esc(w.by || '')}, ${esc(when(w.at))}`], ...(w.savings === null ? [] : [['Savings of the member', etb(w.savings)], ['Shares of the member', etb(w.shares)]])];
    const left = Number(w.savings) + Number(w.shares) > 0;
    dialog('Write-off ' + w.number, `<div class="as-kv">${kv.map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div><p class="as-sub" style="margin:12px 0"><b>Reason:</b> ${esc(w.reason)}</p>
      ${left ? '<p class="as-sub" style="margin:12px 0"><b>This member still has savings or shares.</b> Check first if the loan can be collected from them.</p>' : ''}
      <div class="as-form"><label class="full">Decision<select class="pay-input" name="d" required><option value="">Choose</option>${w.mine ? '' : `<option value="yes">Approve: ${etb(w.amount)} becomes a loss</option>`}<option value="no">Refuse: the loan stays open</option></select>${w.mine ? '<small>You asked for it, so another person must approve it. You can take it back with Refuse.</small>' : ''}</label>
      <label class="full">Note<textarea class="pay-input" name="note" rows="2" maxlength="300"></textarea><small>Needed when you refuse</small></label></div>`, {
      save: 'Save decision', onSave: async (_, d) => { const yes = d.get('d') === 'yes'; await rpc('decide_write_off', { p_id: w.id, p_approve: yes, p_note: d.get('note') }); say(yes ? 'Loan written off' : 'Write-off refused'); window.vxRefreshBadges?.(); window.vertexLoadLoans?.(); done(); }
    });
  }

  // The list under the late loans.
  window.vxWriteOffs = async (box, done) => {
    const list = await rpc('write_off_list').catch(() => []); if (!list.length) return list;
    const shown = list.filter(w => w.status !== 'Rejected').concat(list.filter(w => w.status === 'Rejected').slice(0, 10));
    box.innerHTML = `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">Write-offs</h3><p class="dash-card-sub">Loans that cannot be collected. The members still owe them. Payments are recorded under Loan Files and count as recovered money.</p></div></div>
      <div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Write-off</th><th>Member</th><th class="ld-r">Loan (ETB)</th><th class="ld-r">Recovered (ETB)</th><th class="ld-r">Still owed (ETB)</th><th>Status</th><th></th></tr></thead><tbody>${shown.map(w => `<tr><td><span class="cbs-code-chip">${esc(w.number)}</span><br>${esc(w.loan)}, ${esc(w.product)}</td><td><b>${esc(w.member)}</b><br>${esc(w.phone || '')}</td>
        <td class="ld-r">${etb(w.amount).slice(4)}</td><td class="ld-r">${w.status === 'Completed' ? etb(w.recovered).slice(4) : ''}</td><td class="ld-r">${w.status === 'Completed' ? etb(w.owed).slice(4) : ''}</td>
        <td>${w.status === 'Completed' && !Number(w.owed) ? pill('Paid back', 'ok') : pill(...STATE[w.status])}<br><small>${w.status === 'Pending' ? `Asked by ${esc(w.by || '')}` : `${esc(w.decided_by || '')}, ${esc(when(w.decided_at))}`}${w.note ? `<br>${esc(w.note)}` : ''}</small></td>
        <td>${w.can ? `<button type="button" class="as-btn sm" data-wo="${w.id}">Decide</button>` : ''}${w.status === 'Completed' && Number(w.owed) && ['loans.process_branch', 'loans.extend', 'finance.disburse_loan'].some(K.can) ? `<button type="button" class="as-btn alt sm" data-use="${w.loan_id}">Use savings or shares</button> <button type="button" class="as-btn alt sm" data-col="${w.loan_id}">Use collateral</button>` : ''}</td></tr>`).join('')}</tbody></table></div></section>`;
    box.onclick = e => { const u = e.target.closest('[data-use]'); if (u) return window.vxUseSavings(u.dataset.use, done); const x = e.target.closest('[data-col]'); if (x) return window.vxUseCollateral(x.dataset.col, done); const b = e.target.closest('[data-wo]'); if (b) review(list.find(w => w.id === b.dataset.wo), done); };
    return list;
  };
})();
