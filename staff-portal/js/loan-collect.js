// Loan > Loan Performance: savings used for a loan that is not repaid, of the borrower or of a member who guarantees.
// The branch asks, the member gets notice, the General Manager decides. The database checks everything
// (collect_options, ask_collection, decide_collection, collection_list). Load after live-data.js and write-offs.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, say, when, dialog, pill } = K;
  const etb = v => 'ETB ' + Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const day = v => new Date(v + 'T00:00:00+03:00').toLocaleDateString('en-GB', { timeZone: 'Africa/Addis_Ababa', day: 'numeric', month: 'short', year: 'numeric' });
  const STATE = { Taken: ['Used', 'ok'], Refused: ['Not used', ''], Ended: ['Ended', ''], 'Taken back': ['Reversed', 'bad'] };
  const after = done => { window.vxRefreshBadges?.(); window.vertexLoadLoans?.(); window.vertexSyncFinancialData?.(); done(); };

  /* ---------- the branch asks ---------- */
  window.vxUseSavings = async (loan, done) => {
    let s; try { s = await rpc('collect_options', { p_loan: loan }); } catch (x) { return say(x.message, true); }
    const all = s.sources.flatMap(m => m.accounts.map(a => ({ ...a, m }))), usable = a => a.free > 0 && !a.asked, own = all.filter(a => !a.m.guarantee && usable(a)).reduce((t, a) => t + Number(a.free), 0);
    const why = a => a.asked ? 'already asked' : a.locked ? 'locked time deposit' : a.free > 0 ? `up to ${etb(a.free)}` : 'nothing free';
    if (!s.ready) return dialog('Use savings for loan ' + s.number, `<p class="as-sub">Savings can be used when the loan is ${s.days} days late. It is ${s.late} days late now. A Super Admin changes this in Admin, Transactions.</p>`);
    if (!all.some(usable)) return dialog('Use savings for loan ' + s.number, '<p class="as-sub">Neither the borrower nor a guarantor has savings that can be used now. Record the next step, or ask for a write-off.</p>');
    const d = dialog('Use savings for loan ' + s.number, `<div class="as-form"><div class="gu-box full"><b>${esc(s.member)}</b> owes ${etb(s.owed)}. ${etb(s.overdue)} of it is late.</div>
      <label class="full">Take from<select class="pay-input" name="account" required><option value="">Choose</option>${s.sources.map(m => `<optgroup label="${esc(`${m.guarantee ? 'Guarantor' : 'Borrower'}: ${m.member} (${m.number})`)}">${m.accounts.map(a => `<option value="${a.id}" ${usable(a) ? '' : 'disabled'}>${esc(a.number)}, ${esc(a.category)}, ${why(a)}</option>`).join('') || '<option disabled>No account</option>'}</optgroup>`).join('')}</select><small data-hint></small></label>
      <label class="full">Amount (ETB)<input class="pay-input" name="amount" type="number" min="0.01" step="0.01" inputmode="decimal" required></label>
      <label class="full">What was tried to collect the money<textarea class="pay-input" name="reason" rows="3" minlength="10" maxlength="500" required></textarea></label>
      <div class="gu-box full"><b>What happens next</b><ul><li>The member gets a message now, with the amount and the day.</li><li>The General Manager of the branch can approve from ${day(s.from)} on. Nothing moves before that.</li><li>If the loan is repaid first, this ends by itself.</li></ul></div></div>`, {
      save: 'Send the request', onSave: async (_, f) => {
        const r = await rpc('ask_collection', { p: { loan: s.id, account: f.get('account'), amount: f.get('amount'), reason: f.get('reason') } }); after(done);
        K.finished('Request sent', [`${r.app ? `${r.name} got a message in the app.` : `${r.name} does not use the app. Please call ${r.phone || 'the member'} and tell them.`} The General Manager can decide from ${day(r.from)} on.`]);
      }
    });
    const f = d.querySelector('form').elements;
    f.account.onchange = () => {
      const a = all.find(x => x.id === f.account.value); if (!a) return;
      const most = Math.min(a.free, s.owed); f.amount.max = most; f.amount.value = Math.min(most, s.overdue || most).toFixed(2);
      d.querySelector('[data-hint]').textContent = a.m.guarantee ? `${a.m.member} guarantees ${etb(a.m.left)} of this loan.${own > 0 ? ` The borrower still has ${etb(own)} in savings. Use that first.` : ''}` : '';
    };
  };

  /* ---------- the General Manager decides ---------- */
  function decide(c, done) {
    const kv = [['Loan', `${esc(c.loan)} of ${esc(c.borrower)}`], ['Still owed', etb(c.owed)], [c.guarantor ? 'Guarantor' : 'Borrower', `${esc(c.member)} (${esc(c.number)})`], ['Account', esc(c.account)], ['Asked for', etb(c.amount)], ['Can be taken now', etb(Math.min(c.free, c.amount, c.owed))], ['Asked by', `${esc(c.by || '')}, ${esc(when(c.at))}`], ['Notice ends', day(c.from)]];
    const stop = !c.due ? `The member has time until ${day(c.from)}. You can approve from that day on.` : c.mine ? 'You asked for this, so another person must approve it.' : !c.late ? 'This loan is not late any more. Refuse the request.' : '';
    dialog(c.can ? 'Use savings for a late loan' : 'Take the request back', `<div class="as-kv">${kv.map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div><p class="as-sub" style="margin:12px 0"><b>What was tried:</b> ${esc(c.reason)}</p>${c.app ? '' : `<p class="as-sub" style="margin:12px 0"><b>${esc(c.member)} does not use the app.</b> Make sure the branch called${c.phone ? ' ' + esc(c.phone) : ''}.</p>`}${stop && c.can ? `<p class="as-sub" style="margin:12px 0"><b>${stop}</b></p>` : ''}
      <div class="as-form"><label class="full">Decision<select class="pay-input" name="d" required>${c.can ? `<option value="">Choose</option>${stop ? '' : `<option value="yes">Approve: the money pays the loan now</option>`}<option value="no">Refuse: nothing is taken</option>` : '<option value="no">Take it back: nothing is taken</option>'}</select></label>
      <label class="full">Note<textarea class="pay-input" name="note" rows="2" maxlength="300"></textarea><small>Needed when you refuse</small></label></div>`, {
      save: 'Save decision', onSave: async (_, f) => {
        const r = await rpc('decide_collection', { p_id: c.id, p_yes: f.get('d') === 'yes', p_note: f.get('note') }); after(done);
        if (r.status === 'Taken') K.finished('Savings used for the loan', [`${etb(r.taken)} of ${c.member} paid loan ${c.loan}. ${r.loan === 'Closed' ? 'The loan is repaid.' : `${etb(r.left)} is still owed.`}`]); else K.finished('Nothing is taken', ['The member gets a message.'], { no: true });
      }
    });
  }

  window.vxCollections = async (box, done) => {
    const list = await rpc('collection_list').catch(() => []); if (!list.length) { box.innerHTML = ''; return; }
    box.innerHTML = `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">Savings used for late loans</h3><p class="dash-card-sub">The member gets notice first. Then the General Manager of the branch decides. The money goes straight into the loan.</p></div></div>
      <div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Loan</th><th>Taken from</th><th class="ld-r">Amount (ETB)</th><th>Status</th><th></th></tr></thead><tbody>${list.map(c => `<tr><td><span class="cbs-code-chip">${esc(c.loan)}</span><br>${esc(c.borrower)}</td>
        <td><b>${esc(c.member)}</b><br><small>${c.guarantor ? 'Guarantor' : 'Borrower'}, account ${esc(c.account)}</small></td><td class="ld-r">${etb(c.taken ?? c.amount).slice(4)}${c.taken && Number(c.taken) !== Number(c.amount) ? `<br><small>asked ${etb(c.amount).slice(4)}</small>` : ''}</td>
        <td>${c.status === 'Waiting' ? pill(c.due ? 'Waiting for approval' : 'Notice until ' + day(c.from), c.due ? 'review' : 'wait') : pill(...STATE[c.status])}<br><small>${c.status === 'Waiting' ? `Asked by ${esc(c.by || '')}` : [c.decided_by, c.decided_at && when(c.decided_at)].filter(Boolean).map(esc).join(', ')}${c.note ? `<br>${esc(c.note)}` : ''}</small></td>
        <td>${c.can ? `<button type="button" class="as-btn sm" data-c="${c.id}">Decide</button>` : c.status === 'Waiting' && c.own ? `<button type="button" class="as-btn alt sm" data-c="${c.id}">Take back</button>` : ''}</td></tr>`).join('')}</tbody></table></div></section>`;
    box.onclick = e => { const b = e.target.closest('[data-c]'); if (b) decide(list.find(c => c.id === b.dataset.c), done); };
  };
})();
