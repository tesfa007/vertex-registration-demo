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
    if (/^No guarantee/.test(t)) return ['Guarantee', s.can_link ? 'Choose or register the guarantee below.' : 'A loan officer or the branch manager adds it here.'];
    if (/^The guarantee/.test(t) || /covers loans up to/.test(t)) return ['Guarantee', 'Choose a guarantee that covers the whole loan.'];
    if (/gender/.test(t)) return ['Member record', 'Complete the gender in the member record.'];
    if (/staff/.test(t)) return ['Staff product', 'Link the member to the staff user in Admin, Users, or choose another product.'];
    if (/^No level/.test(t)) return ['Amount and time', 'The member asks for a smaller amount or a shorter time.'];
    return ['Loan policy', ''];
  }
  const after = () => window.vertexLoadLoans?.();

  function newGuarantee(s, done) {
    const d = dialog('Register a guarantee', `<div class="as-form">
      <label class="full">Type<select class="pay-input" name="category" required>${opts(s.kinds.map(k => [k.name, k.name]), '', 'Choose')}</select><small data-need style="white-space:pre-line"></small></label>
      <label class="full">What it is<input class="pay-input" name="name" required minlength="3" maxlength="100" placeholder="For example: house in Bole, title deed 1234"></label>
      <label>Owner<input class="pay-input" name="owner" required maxlength="100" value="${esc(s.member_name)}"></label>
      <label>Value (ETB)<input class="pay-input" name="estimated" type="number" min="1" step="0.01" inputmode="decimal" required></label></div>`, {
      save: 'Register and link', onSave: async (f, x) => {
        const code = `G-${s.number.replace(/[^A-Za-z0-9-]/g, '')}`.slice(0, 22) + '-' + Date.now().toString(36).slice(-4);
        const id = await rpc('save_register_item', { p_id: null, p_kind: 'collateral', p_data: { code, name: x.get('name'), category: x.get('category'), owner: x.get('owner'), estimated: x.get('estimated'), branch_id: s.branch_id } });
        done(await rpc('set_loan_guarantee', { p_loan: s.id, p_guarantee: id })); say('Guarantee registered and linked');
      }
    });
    const el = d.querySelector('form').elements;
    el.category.onchange = () => { const k = s.kinds.find(x => x.name === el.category.value); d.querySelector('[data-need]').textContent = !k ? '' : `Needed: ${String(k.documents || 'nothing entered').replace(/\n/g, ', ')}.${k.max_ltv ? ` Covers ${k.max_ltv}% of its value.` : ''}${k.max_loan ? ` Loans up to ${etb(k.max_loan)}.` : ''}`; };
  }

  window.vxLoanPolicy = async id => {
    let s = await rpc('loan_policy_state', { p_loan: id });
    const d = dialog('Loan policy, ' + s.number, '<div data-policy-body></div>'), box = d.querySelector('[data-policy-body]');
    const set = x => { s = x; draw(); after(); };
    function draw() {
      const g = s.guarantee, small = s.fits > 0 && s.fits < Number(s.amount), needs = s.notes.some(t => /^Sav|^Shares/.test(t));
      box.innerHTML = `<p class="as-sub" style="margin:0">${esc(s.member)}, ${esc(s.product)}, ${etb(s.amount)} for ${s.months} months</p>
        ${s.notes.length ? `<ul class="pol-list">${s.notes.map(t => { const [a, b] = help(t, s); return `<li class="no"><b>${esc(a)}</b>${esc(t)}.${b ? `<br><span style="color:var(--mut)">What helps: ${esc(b)}</span>` : ''}</li>`; }).join('')}</ul>` : '<ul class="pol-list"><li class="ok"><b>All conditions are met</b>The committee can approve this loan under the policy.</li></ul>'}
        ${needs && small ? `<p class="pol-note">With the savings and shares of today, the policy allows up to <b>${etb(s.fits)}</b> for this product and time.</p>` : ''}
        ${s.notes.length && s.status === 'Pending' ? '<p class="pol-note">This is checked again every time it is opened. The committee can also approve the loan as an exception. What is missing then stays written on the loan.</p>' : ''}
        ${s.limit !== null && Number(s.amount) > Number(s.limit) ? `<p class="pol-note no">Your own loan approval limit is ${etb(s.limit)}, so you cannot vote to approve this loan. A Super Admin can raise it in Admin, Users.</p>` : ''}
        <div class="pol-guar"><h3>Guarantee</h3>${g ? `<p class="as-sub" style="margin:0 0 10px"><b>${esc(g.name)}</b> (${esc(g.code)}), ${esc(g.category || 'no type')}, owner ${esc(g.owner || '')}, value ${etb(g.value)}</p>` : '<p class="as-sub" style="margin:0 0 10px">None yet.</p>'}
        ${s.can_link ? `<div class="as-form"><label class="full">Registered in this branch<select class="pay-input" data-g>${opts(s.guarantees.map(x => [x.id, `${x.name} (${x.code}), ${x.owner || ''}, ${etb(x.value)}${x.loans ? `, already used for ${x.loans} other loan${x.loans === 1 ? '' : 's'}` : ''}`]), g?.id, 'No guarantee')}</select></label></div>
          <div class="as-row" style="margin-top:10px"><button type="button" class="as-btn sm" data-link>Save guarantee</button><button type="button" class="as-btn alt sm" data-new>Register a new guarantee</button></div>` : ''}</div>`;
      const link = box.querySelector('[data-link]'); if (!link) return;
      link.onclick = async () => { link.disabled = true; try { set(await rpc('set_loan_guarantee', { p_loan: s.id, p_guarantee: box.querySelector('[data-g]').value || null })); say('Guarantee saved'); } catch (x) { link.disabled = false; say(x.message, true); } };
      box.querySelector('[data-new]').onclick = () => newGuarantee(s, set);
    }
    draw(); after();
  };
  document.addEventListener('click', e => { const b = e.target.closest('[data-policy]'); if (b) window.vxLoanPolicy(b.dataset.policy).catch(x => say(x.message, true)); });
})();
