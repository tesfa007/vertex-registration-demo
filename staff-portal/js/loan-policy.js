// Loan, Credit Committee: which conditions of the loan policy a request does not meet today, what helps, and the guarantee.
// The database checks the policy (loan_policy_state, set_loan_guarantee). Load after confirmations.js and loans-live.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, say, dialog, opts } = K;
  const css = document.createElement('style');
  css.textContent = `.pol-link{all:unset;cursor:pointer;font-size:11.5px;line-height:1.4;color:var(--err);text-decoration:underline;text-underline-offset:2px}.pol-link.ok{color:var(--pri)}.pol-link:focus-visible{outline:2px solid var(--pri);outline-offset:2px}
    .pol-list{list-style:none;margin:14px 0 0;padding:0;display:grid;gap:10px}.pol-list li{padding:12px 14px;border-radius:12px;border:1px solid rgba(21,79,75,.16);font-size:13px;line-height:1.5}.pol-list b{display:block}.pol-list li.no{border-color:#F0C8C4;background:#FFF9F8}.pol-list li.ok{background:#F1FAF6}
    .pol-note{margin:14px 0 0;padding:12px 14px;border-radius:12px;background:#F1FAF6;font-size:13px;line-height:1.5}.pol-note.no{background:#FFF7EA}.pol-guar{margin-top:18px}.pol-guar h3{margin:0 0 8px;font-size:14px}`;
  document.head.appendChild(css);
  const etb = v => 'ETB ' + Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const day = d => new Date(d + 'T12:00:00').toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric' });
  const gap = t => { const n = [...t.matchAll(/ETB ([\d,]+\.\d\d)/g)].map(m => Number(m[1].replace(/,/g, ''))); return n.length === 2 ? n[1] - n[0] : 0; };
  // A plain title and what helps, for each sentence of the database.
  function help(t, s) {
    const m = /^Saved for (\d+) of the (\d+) months/.exec(t);
    if (m) {
      if (!s.saves_since) return ['Saving time', 'The member has no deposit yet. The time starts with the first deposit.'];
      const d = new Date(s.saves_since + 'T12:00:00'), at = d.getDate(); d.setDate(1); d.setMonth(d.getMonth() + Number(m[2])); d.setDate(Math.min(at, new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate()));
      return ['Saving time', `Met by itself on ${d.toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric' })}. The first deposit was on ${day(s.saves_since)}.`];
    }
    if (/^Savings are/.test(t)) return ['Savings', `The member deposits ${etb(gap(t))} more, or asks for a smaller loan.`];
    if (/^Shares are/.test(t)) return ['Shares', `The member buys shares for ${etb(gap(t))} more, or asks for a smaller loan.`];
    if (/^Collateral .*papers are missing/.test(t)) return ['Papers of the collateral', 'Add them under the collateral below. The General Manager can allow an exception.'];
    if (/^Collateral .*waits for the approval/.test(t)) return ['Approval of the collateral', 'The manager opens the collateral below and approves it.'];
    if (/^Collateral .*was refused/.test(t)) return ['Refused collateral', 'Take it away and use another guarantee, or change it and ask again.'];
    if (/^No guarantee/.test(t)) return ['Guarantee', s.can_link ? 'Add collateral or a guarantor below. The member can also do it in the app, under Guarantor.' : 'A loan officer or the branch manager adds it here, or the member in the app.'];
    if (/^The guarantee/.test(t)) return ['Guarantee', `Another guarantee for ${etb(gap(t))}, or a smaller loan.`];
    if (/gender/.test(t)) return ['Member record', 'Complete the gender in the member record.'];
    if (/staff/.test(t)) return ['Staff product', 'Link the member to the staff user in Admin, Users, or choose another product.'];
    if (/^No level/.test(t)) return ['Amount and time', 'The member asks for a smaller amount or a shorter time.'];
    return ['Loan policy', ''];
  }
  const after = () => window.vertexLoadLoans?.();

  window.vxLoanPolicy = async id => {
    let s = await rpc('loan_policy_state', { p_loan: id });
    const d = dialog('Loan policy, ' + s.number, '<div data-policy-body></div>'), box = d.querySelector('[data-policy-body]');
    const set = x => { s = x; draw(); after(); };
    const STATE = { Asked: ['Waits for the answer of the member', 'wait'], Offered: ['To check by the branch', 'wait'], Accepted: ['Accepted', 'ok'], Refused: ['Refused', 'bad'], Withdrawn: ['Ended', ''] };
    const one = g => {
      const open = ['Asked', 'Offered', 'Accepted'].includes(g.status), more = Object.entries(g.details || {});
      return `<li class="${open ? '' : 'off'}"><div class="gu-top"><b>${esc(g.name)}</b>${K.pill(...STATE[g.status])}</div>
        <div>${g.kind === 'collateral' ? `${esc(g.type || 'No type')}${g.code ? ` (${esc(g.code)})` : ''}, owner ${esc(g.owner || '')}, value ${etb(g.value)}` : `${g.kind === 'own' ? 'Own savings and shares' : 'Member who guarantees'}, ${etb(g.value)}`}</div>
        ${g.status === 'Accepted' ? `<div>Covers <b style="font-size:13px">${etb(g.cover)}</b>${Number(g.cover) < Number(g.value) && g.kind !== 'collateral' ? '. The savings and shares of the member do not reach the whole amount now' : ''}</div>` : ''}
        ${more.length ? `<div class="gu-kv">${more.map(([k, v]) => `${esc(k)}: ${esc(v)}`).join('. ')}</div>` : ''}${g.note ? `<div class="gu-kv">Note: ${esc(g.note)}</div>` : ''}
        ${g.status === 'Accepted' && g.by ? `<div class="gu-kv">${g.by_member ? 'Accepted in the app' : 'Entered or accepted'} by ${esc(g.by)}, ${esc(K.when(g.at))}</div>` : ''}${g.docs.length ? `<div data-pics="${g.id}"></div>` : ''}${g.check ? `<div class="as-row" style="margin-top:8px">${K.paperPill(g.check, g.files)}${K.checkPill(g.check)}<button type="button" class="as-btn alt sm" data-see="${g.id}">Papers and approval</button></div>` : ''}
        ${open && (s.can_link || s.can_release && g.status === 'Accepted' && ['Approved', 'Active', 'Written off'].includes(s.status)) ? `<div class="as-row" style="margin-top:8px">${g.status === 'Offered' ? `<button type="button" class="as-btn sm" data-check="${g.id}">Check</button>` : ''}<button type="button" class="as-btn alt sm" data-end="${g.id}">${g.status === 'Offered' ? 'Refuse' : s.can_link ? 'Take away' : 'Release'}</button></div>` : ''}</li>`;
    };
    function draw() {
      const g = s.guarantee, small = s.fits > 0 && s.fits < Number(s.amount), needs = s.notes.some(t => /^Sav|^Shares/.test(t));
      box.innerHTML = `<p class="as-sub" style="margin:0">${esc(s.member)}, ${esc(s.product)}, ${etb(s.amount)} for ${s.months} months</p>
        ${s.notes.length ? `<ul class="pol-list">${s.notes.map(t => { const [a, b] = help(t, s); return `<li class="no"><b>${esc(a)}</b>${esc(t)}.${b ? `<br><span style="color:var(--mut)">What helps: ${esc(b)}</span>` : ''}</li>`; }).join('')}</ul>` : '<ul class="pol-list"><li class="ok"><b>All conditions are met</b>The committee can approve this loan under the policy.</li></ul>'}
        ${needs && small ? `<p class="pol-note">With the savings and shares of today, the policy allows up to <b>${etb(s.fits)}</b> for this product and time.</p>` : ''}
        ${s.stopped.length ? `<p class="pol-note no">This loan <b>cannot be approved</b> until the collateral is in order. The committee cannot make an exception for this.</p>` : s.notes.length && s.status === 'Pending' ? `<p class="pol-note">This is checked again every time it is opened. ${s.strict ? 'The rules are strict (Admin, Transactions), so the committee can approve only when nothing is missing.' : 'The committee can also approve the loan as an exception. What is missing then stays written on the loan.'}</p>` : ''}
        ${s.limit !== null && Number(s.amount) > Number(s.limit) ? `<p class="pol-note no">Your own loan approval limit is ${etb(s.limit)}, so you cannot vote to approve this loan. A Super Admin can raise it in Admin, Users.</p>` : ''}
        <div class="pol-guar"><h3>Guarantees</h3><p class="as-sub" style="margin:0">They cover ${etb(Math.min(s.cover, s.amount))} of ${etb(s.amount)}</p><div class="gu-bar"><i style="width:${Math.min(100, Math.round(s.cover / s.amount * 100))}%"></i></div>
        ${s.guarantees.length ? `<ul class="gu-list">${s.guarantees.map(one).join('')}</ul>` : '<p class="as-sub" style="margin:0">None yet.</p>'}
        ${s.can_link ? `<div class="as-row" style="margin-top:12px"><button type="button" class="as-btn sm" data-add="collateral">Add collateral</button>${s.percent === null ? '' : '<button type="button" class="as-btn sm" data-add="member">Add a guarantor</button>'}</div>
          ${s.registered.length ? `<div class="as-form" style="margin-top:12px"><label class="full">Or use collateral that is already registered<div class="as-row" style="flex-wrap:nowrap"><select class="pay-input" data-g>${opts(s.registered.map(x => [x.id, `${x.name} (${x.code}), ${x.owner || ''}, ${etb(x.value)}`]), '', 'Choose')}</select><button type="button" class="as-btn alt" data-link>Link</button></div></label></div>` : ''}` : ''}</div>`;
      box.querySelectorAll('[data-pics]').forEach(x => window.vxGuaranteePics(x, s.guarantees.find(g => g.id === x.dataset.pics).docs, false));
      const again = async () => set(await rpc('loan_policy_state', { p_loan: id }));
      box.onclick = async e => {
        const b = e.target.closest('button'); if (!b) return; const loan = { id: s.id, number: s.number, member: s.member, member_id: s.member_id, amount: s.amount };
        try {
          if (b.dataset.add === 'collateral') window.vxCollateralForm({ kinds: s.kinds, loan, done: again });
          else if (b.dataset.add === 'member') window.vxGuarantorForm(s, again);
          else if ('link' in b.dataset) { const g = box.querySelector('[data-g]').value; if (!g) return say('Choose the collateral first', true); b.disabled = true; set(await rpc('set_loan_guarantee', { p_loan: s.id, p_guarantee: g })); say('Collateral linked'); }
          else if (b.dataset.see) { const g = s.guarantees.find(x => x.id === b.dataset.see); K.collateralPapers({ id: g.item_id, name: g.name, code: g.code, value: g.value, member: s.member_id, papers: g.papers, files: g.files, check: g.check, can: s.can_link, done: again, again: async () => (await rpc('loan_policy_state', { p_loan: id })).guarantees.find(x => x.id === g.id) }); }
          else if (b.dataset.check) { const g = s.guarantees.find(x => x.id === b.dataset.check); window.vxCollateralForm({ kinds: s.kinds, offer: { id: g.id, member_id: s.member_id, member: s.member, number: s.number, amount: s.amount, data: { name: g.name, category: g.type, owner: g.owner, value: g.value, details: g.details, docs: g.docs } }, done: again }); }
          else if (b.dataset.end) { const g = s.guarantees.find(x => x.id === b.dataset.end), x = await K.sure(g.status === 'Offered' ? 'Refuse this collateral?' : s.status === 'Pending' ? 'Take this guarantee away?' : 'Release this guarantee?', { yes: g.status === 'Offered' ? 'Refuse' : s.status === 'Pending' ? 'Take away' : 'Release', red: true, reason: 'The member reads this.', list: [['Guarantee', g.name], ['Loan', s.number]], run: a => rpc('end_guarantee', { p_id: g.id, p_note: a.note }) }); if (x) await again(); }
        } catch (x) { b.disabled = false; say(x.message, true); }
      };
    }
    draw(); after();
  };
  document.addEventListener('click', e => { const b = e.target.closest('[data-policy]'); if (b) window.vxLoanPolicy(b.dataset.policy).catch(x => say(x.message, true)); });
})();
