// Loan > Loan Performance: collateral of a loan that is not repaid. The system never sells anything: people sell the property outside,
// and here is the record of it. The branch asks, the member gets notice, the General Manager agrees, Finance records the money.
// The database checks everything (recovery_options, ask_recovery, decide_recovery, record_recovery, recovery_list). Load after loan-collect.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, say, when, dialog, pill } = K;
  const etb = v => 'ETB ' + Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const day = v => new Date(v + 'T00:00:00+03:00').toLocaleDateString('en-GB', { timeZone: 'Africa/Addis_Ababa', day: 'numeric', month: 'short', year: 'numeric' });
  const today = () => new Date(Date.now() + 3 * 36e5).toISOString().slice(0, 10);
  const CHANNEL = { Cash: 'Cash at the branch', 'Telebirr SuperApp': 'Telebirr' };
  const after = done => { window.vxRefreshBadges?.(); window.vertexLoadLoans?.(); window.vertexSyncFinancialData?.(); done(); };
  const facts = list => `<div class="as-kv">${list.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div>`;
  const people = c => c.own ? '' : `<p class="as-sub" style="margin:12px 0"><b>The owner is ${esc(c.owner)}, not the borrower.</b> The app cannot tell them. Make sure they got a letter.</p>`;

  /* ---------- the branch asks ---------- */
  window.vxUseCollateral = async (loan, done) => {
    let s; try { s = await rpc('recovery_options', { p_loan: loan }); } catch (x) { return say(x.message, true); }
    const title = 'Use collateral for loan ' + s.number, usable = i => !i.others && !i.asked && i.value > 0, stop = !s.on ? 'Using collateral is switched off. A Super Admin changes this in Admin, Transactions.'
      : !s.ready ? `Collateral can be used when the loan is ${s.days} days late. It is ${s.late} days late now.` : s.first >= s.owed ? `The savings and shares of the borrower cover what is owed. Press Use savings or shares first.`
      : !s.items.length ? 'This loan has no collateral that can be used.' : s.items.some(usable) ? '' : 'The collateral of this loan is already asked for, has no value yet, or covers another loan too.';
    if (stop) return dialog(title, `<p class="as-sub">${stop}</p>`);
    const why = i => i.asked ? 'already asked' : i.others ? 'also covers ' + i.others : i.value > 0 ? etb(i.value) : 'no value yet';
    const d = dialog(title, `<div class="as-form"><div class="gu-box full"><b>${esc(s.member)}</b> owes ${etb(s.owed)}.${s.first > 0 ? ` Savings and shares can still pay ${etb(s.first)} of it.` : ''}</div>
      <label class="full">Collateral<select class="pay-input" name="col" required><option value="">Choose</option>${s.items.map(i => `<option value="${i.id}" ${usable(i) ? '' : 'disabled'}>${esc(i.code)}, ${esc(i.name)}, ${esc(why(i))}</option>`).join('')}</select><small data-hint></small></label>
      <label class="full">What was tried to collect the money<textarea class="pay-input" name="reason" rows="3" minlength="10" maxlength="500" required></textarea></label>
      <div class="gu-box full"><b>What happens next</b><ul><li>The member gets a message now. They have time until ${day(s.from)}.</li><li>From that day the General Manager can agree.</li><li>Your staff then sells the property outside this system. The system sells nothing.</li><li>Finance records the money, and it pays the loan. What is left over goes back to the owner.</li></ul></div></div>`, {
      save: 'Send the request', onSave: async (_, f) => {
        const r = await rpc('ask_recovery', { p: { loan: s.id, item: f.get('col'), reason: f.get('reason') } }); after(done);
        K.finished('Request sent', [`${r.app ? `${r.name} got a message in the app.` : `${r.name} does not use the app. Please call ${r.phone || 'the member'} and tell them.`}${r.own ? '' : ` The owner is ${r.owner}. Please send them a letter.`} The General Manager can decide from ${day(r.from)} on.`]);
      }
    });
    const f = d.querySelector('form').elements;
    f.col.onchange = () => { const i = s.items.find(x => x.id === f.col.value); d.querySelector('[data-hint]').textContent = i ? `Owner: ${i.owner || 'not written'}. Lowest price ${etb(i.lowest)}, which is ${Number(s.percent)}% of the value.` : ''; };
  };

  /* ---------- the General Manager decides ---------- */
  function decide(c, done) {
    const open = c.status === 'Approved', stop = open || !c.can ? '' : !c.due ? `The member has time until ${day(c.from)}. You can agree from that day on.` : c.mine ? 'You asked for this, so another person must agree.' : !c.late ? 'This loan is not late any more. Refuse the request.' : c.first ? 'The savings and shares of the borrower cover the loan now. Use them first.' : '';
    const yes = c.can && !stop && !(open && c.mine);
    const d = dialog(!c.can ? 'Take the request back' : open ? 'Change or stop' : 'Use collateral for a late loan', facts([['Loan', `${esc(c.loan)} of ${esc(c.member)}`], ['Still owed', etb(c.owed)], ['Collateral', `${esc(c.code)}, ${esc(c.name)}`], ['Owner', esc(c.owner || 'Not written')], ['Estimated value', etb(c.value)], ['Lowest price', etb(c.lowest)], ['Asked by', `${esc(c.by || '')}, ${esc(when(c.at))}`], ['Notice ends', day(c.from)]]) +
      `<p class="as-sub" style="margin:12px 0"><b>What was tried:</b> ${esc(c.reason)}</p>${people(c)}${c.app || open ? '' : `<p class="as-sub" style="margin:12px 0"><b>${esc(c.member)} does not use the app.</b> Make sure the branch called${c.phone ? ' ' + esc(c.phone) : ''}.</p>`}${stop ? `<p class="as-sub" style="margin:12px 0"><b>${stop}</b></p>` : ''}
      <div class="as-form"><label class="full">Decision<select class="pay-input" name="d" required>${c.can ? '<option value="">Choose</option>' : ''}${yes ? `<option value="yes">${open ? 'Change the lowest price' : 'Agree: staff can sell it outside the system'}</option>` : ''}<option value="no">${!c.can ? 'Take it back: it is not used' : open ? 'Stop: it must not be sold' : 'Refuse: it is not used'}</option></select></label>
      ${yes ? `<label class="full" data-low hidden>Lowest price (ETB)<input class="pay-input" name="low" type="number" min="0" step="0.01" inputmode="decimal" value="${Number(c.lowest).toFixed(2)}"><small>Finance cannot record a sale below this. Write a note when you lower it.</small></label>` : ''}
      <label class="full">Note<textarea class="pay-input" name="note" rows="2" maxlength="300"></textarea><small>Needed when it is not used</small></label></div>`, {
      save: 'Save decision', onSave: async (_, f) => {
        const y = f.get('d') === 'yes', r = await rpc('decide_recovery', { p_id: c.id, p_yes: y, p_note: f.get('note'), p_lowest: y ? f.get('low') : null }); after(done);
        if (y) K.finished(open ? 'Lowest price changed' : 'Collateral can be used', [`Lowest price ${etb(r.lowest)}. Nothing is sold by the system. After the sale, Finance records the money here.`]); else K.finished('The collateral is not used', ['The member and the staff get a message.'], { no: true });
      }
    });
    const f = d.querySelector('form').elements, low = d.querySelector('[data-low]'); if (low) f.d.onchange = () => { low.hidden = f.d.value !== 'yes'; };
  }

  /* ---------- Finance records the money ---------- */
  function record(c, done) {
    if (c.agreed_by_me) return dialog('Record the money', '<p class="as-sub">You agreed to this, so another person must record the money.</p>');
    const ch = window.vxOrg?.channels || ['Cash'];
    const d = dialog('Record the money of the sale', facts([['Loan', `${esc(c.loan)} of ${esc(c.member)}`], ['Still owed', etb(c.owed)], ['Collateral', `${esc(c.code)}, ${esc(c.name)}`], ['Owner', esc(c.owner || 'Not written')], ['Lowest price', etb(c.lowest)], ['Agreed by', esc(c.decided_by || '')]]) +
      `<div class="as-form" style="margin-top:14px"><label>Price (ETB)<input class="pay-input" name="price" type="number" min="${c.lowest}" step="0.01" inputmode="decimal" required></label><label>Costs of the sale (ETB)<input class="pay-input" name="costs" type="number" min="0" step="0.01" inputmode="decimal" value="0"><small>Transport, papers, auction</small></label>
      <label>Day of the sale<input class="pay-input" name="day" type="date" min="${c.from}" max="${today()}" value="${today()}" required></label><label>Money came in by<select class="pay-input" name="channel">${ch.map(x => `<option value="${esc(x)}">${esc(CHANNEL[x] || x)}</option>`).join('')}</select></label>
      <label>Name of the buyer<input class="pay-input" name="buyer" minlength="3" maxlength="100" required></label><label>Number of the sale paper<input class="pay-input" name="paper" minlength="2" maxlength="60" required></label>
      <div class="gu-box full" data-sum aria-live="polite">Enter the price to see what is paid.</div>
      <div class="full" data-rest hidden><div class="as-form"><label class="full">How does the owner get the rest?<select class="pay-input" name="rest"><option value="">Choose</option>${c.own ? '<option value="account">Into the savings account of the loan</option>' : ''}<option value="owner">Given to the owner outside the system</option></select></label><label class="full" data-rp hidden>Number of the paper the owner signed<input class="pay-input" name="rest_paper" maxlength="60"></label></div></div></div>`, {
      save: 'Record the money', onSave: async (_, f) => {
        const r = await rpc('record_recovery', { p: { id: c.id, ...Object.fromEntries(['price', 'costs', 'day', 'channel', 'buyer', 'paper', 'rest', 'rest_paper'].map(k => [k, f.get(k)])) } }); after(done);
        K.finished('Money recorded', [`${etb(r.paid)} paid loan ${c.loan}. ${r.loan === 'Closed' ? 'The loan is repaid.' : `${etb(r.left)} is still owed.`}${r.rest > 0 ? ` ${etb(r.rest)} is left over${r.rest_to === 'account' ? ' and is in the account' : ' for the owner'}.` : ''}`]);
      }
    });
    const f = d.querySelector('form').elements, $ = s => d.querySelector(s);
    const show = () => {
      const net = Number(f.price.value) - Number(f.costs.value || 0), rest = Math.max(0, Math.round((net - c.owed) * 100) / 100);
      $('[data-sum]').innerHTML = !f.price.value ? 'Enter the price to see what is paid.' : Number(f.price.value) < Number(c.lowest) ? `The lowest price is ${etb(c.lowest)}. The General Manager can change it.` : net <= 0 ? 'The costs must be smaller than the price.' : `<b>${etb(Math.min(net, c.owed))}</b> pays the loan. ${rest ? `<b>${etb(rest)}</b> is left over and belongs to ${esc(c.owner || 'the owner')}.` : `${etb(c.owed - net)} is still owed after it.`}`;
      $('[data-rest]').hidden = !rest; f.rest.required = !!rest; $('[data-rp]').hidden = f.rest.value !== 'owner'; f.rest_paper.required = !!rest && f.rest.value === 'owner';
    };
    ['price', 'costs', 'rest'].forEach(k => { f[k].oninput = f[k].onchange = show; });
  }

  const see = c => dialog(`Collateral ${c.code} for loan ${c.loan}`, facts([['Collateral', esc(c.name)], ['Owner', esc(c.owner || 'Not written')], ['Buyer', esc(c.buyer)], ['Day of the sale', day(c.sold_on)], ['Price', etb(c.price)], ['Costs', etb(c.costs)], ['Paid the loan', etb(c.paid)], ['Left over', Number(c.rest) ? `${etb(c.rest)}, ${c.rest_to === 'account' ? 'in the account' : 'given to the owner'}` : 'Nothing'], ['Sale paper', esc(c.paper)], c.rest_paper && ['Paper of the owner', esc(c.rest_paper)], ['Asked by', esc(c.by || '')], ['Agreed by', esc(c.decided_by || '')], ['Recorded by', `${esc(c.done_by || '')}, ${esc(when(c.done_at))}`]]));

  window.vxRecoveries = async (box, done) => {
    const list = await rpc('recovery_list').catch(() => []); if (!list.length) { box.innerHTML = ''; return; }
    const state = c => c.status === 'Waiting' ? pill(c.due ? 'Waiting for the General Manager' : 'Notice until ' + day(c.from), c.due ? 'review' : 'wait') : pill(...({ Approved: ['Agreed, money not recorded', 'review'], Done: ['Paid the loan', 'ok'], Refused: ['Not used', ''], Ended: ['Ended', ''] })[c.status]);
    box.innerHTML = `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">Collateral used for late loans</h3><p class="dash-card-sub">The system sells nothing. After the General Manager agrees, staff sells the property outside, and Finance records the money here.</p></div></div>
      <div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Loan</th><th>Collateral</th><th class="ld-r">Value (ETB)</th><th class="ld-r">Paid the loan (ETB)</th><th>Status</th><th></th></tr></thead><tbody>${list.map(c => `<tr><td><span class="cbs-code-chip">${esc(c.loan)}</span><br>${esc(c.member)}</td><td><b>${esc(c.name)}</b><br><small>${esc(c.code)}, owner ${esc(c.owner || 'not written')}</small></td>
        <td class="ld-r">${etb(c.value).slice(4)}<br><small>lowest ${etb(c.lowest).slice(4)}</small></td><td class="ld-r">${c.status === 'Done' ? etb(c.paid).slice(4) : ''}</td><td>${state(c)}<br><small>${c.status === 'Waiting' ? `Asked by ${esc(c.by || '')}` : [c.done_by || c.decided_by, (c.done_at || c.decided_at) && when(c.done_at || c.decided_at)].filter(Boolean).map(esc).join(', ')}${c.note ? `<br>${esc(c.note)}` : ''}</small></td>
        <td><div class="as-row">${c.can_record ? `<button type="button" class="as-btn sm" data-rec="${c.id}">Record the money</button>` : ''}${c.can ? `<button type="button" class="as-btn ${c.status === 'Waiting' ? '' : 'alt '}sm" data-dec="${c.id}">${c.status === 'Waiting' ? 'Decide' : 'Change or stop'}</button>` : c.own_request ? `<button type="button" class="as-btn alt sm" data-dec="${c.id}">Take back</button>` : ''}${c.status === 'Done' ? `<button type="button" class="as-btn alt sm" data-see="${c.id}">View</button>` : ''}</div></td></tr>`).join('')}</tbody></table></div></section>`;
    box.onclick = e => { const b = e.target.closest('button'); if (!b) return; const c = list.find(x => x.id === (b.dataset.rec || b.dataset.dec || b.dataset.see)); if (c) (b.dataset.rec ? record : b.dataset.dec ? decide : see)(c, done); };
  };
})();
