// Loan > Manager and Finance: loans after the credit committee. First the General Manager approves, then Finance pays out.
// The database decides who may do which step (loan_desk, decide_loan_manager, pay_loan_part). Load after instant-requests.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, say, when, pill } = K;
  const etb = v => 'ETB ' + Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const months = n => `${n} month${n === 1 ? '' : 's'}`;
  let list = [], credits = [];
  const refresh = () => { window.vxRefreshBadges?.(); window.vertexLoadLoans?.(); paint(); };
  async function paint() { const el = document.querySelector('[data-desk]'); if (el) try { await fill(el); } catch (e) { say(e.message, true); } }
  const facts = r => [['Loan', r.number], ['Member', `${r.member} (${r.member_number || ''})`], ['Branch', r.branch], ['Product', r.product], ['Amount', etb(r.amount)], ['Time', months(r.months)], ['Interest', `${Number(r.rate)}% a year`], ['Purpose', r.purpose], ['Entered by', r.entered_by]];

  async function manager(r, yes) {
    const votes = r.votes.map(v => `<li>${esc(v.name)}: ${esc(({ approve: 'approved', reject: 'refused', abstain: 'no opinion' })[v.vote] || v.vote)}${v.comment ? `. ${esc(v.comment)}` : ''}</li>`).join('');
    const x = await K.sure(yes ? 'Approve this loan?' : 'Refuse this loan?', {
      list: facts(r), yes: yes ? 'Yes, approve' : 'Refuse', red: !yes, reason: yes ? undefined : 'The member and the person who entered the loan read this.',
      html: `<div class="as-sub" style="margin-top:12px"><b>Credit committee</b><ul style="margin:4px 0 0;padding-left:18px">${votes || '<li>No votes recorded</li>'}</ul>${r.notes.length ? `<b>Loan policy: conditions not met</b><ul style="margin:4px 0 0;padding-left:18px">${r.notes.map(n => `<li>${esc(n)}</li>`).join('')}</ul>` : ''}</div>${yes ? '<p style="margin-top:12px">Finance pays it out after this.</p>' : ''}`,
      run: a => rpc('decide_loan_manager', { p_loan: r.id, p_yes: yes, p_note: a.note || null })
    });
    if (!x) return;
    refresh();
    K.finished(yes ? 'Loan approved' : 'Loan refused', yes ? [`${r.number} of ${r.member} is approved.`, r.payers.length ? `Finance was told: ${r.payers.join(', ')}.` : 'No active finance officer can pay it yet. Add one under Admin, Users.'] : `${r.number} of ${r.member} was refused. The member gets a message.`, { no: !yes });
  }
  const payout = r => window.vxLoanPayout({ id: r.number, _dbId: r.id, status: 'Approved', customer: `${r.member} (${r.member_number || ''})`, product: r.product, reqAmt: Number(r.amount), toCome: Number(r.amount), disbursed: 0 });

  // Who approves for which branch, with the branches that still have nobody.
  const gmLine = l => {
    const by = {}; l.filter(x => x.name).forEach(x => (by[x.name] ||= []).push(x.branch)); const none = l.filter(x => !x.name).map(x => x.branch);
    return [...Object.entries(by).map(([n, b]) => `${esc(n)} (${esc(b.length > 4 ? b.length + ' branches' : b.join(', '))})`), ...(none.length ? [`<b>Nobody is chosen for ${esc(none.length > 4 ? none.length + ' branches' : none.join(', '))}.</b> A Super Admin chooses the person in Admin, Transactions.`] : [])].join('. ') || 'Each branch has its own General Manager.';
  };

  async function fill(box) {
    const [d, all] = await Promise.all([rpc('loan_desk'), rpc('instant_requests').catch(() => [])]);
    list = d.list; credits = all.filter(r => r.status === 'Pending' && r.stage !== 'branch').map(r => ({ ...r, instant: true, product: 'Instant Credit', payers: (r.people || []).map(p => p.name) }));
    const rows = [...list, ...credits];
    const row = r => `<tr><td><span class="cbs-code-chip">${esc(r.number)}</span><br><small>${esc(when(r.at))}</small></td><td><b>${esc(r.member)}</b><br><small>${esc(r.member_number || '')}, ${esc(r.branch || '')}</small></td><td>${esc(r.product)}</td><td class="ld-r"><b>${etb(r.amount).slice(4)}</b><br><small>${months(r.months)}</small></td>
      <td>${r.stage === 'manager' ? (r.instant ? `Branch: ${esc(r.branch_by || '')}` : `Committee: ${r.votes.filter(v => v.vote === 'approve').length} approved`) : r.instant && !r.gm_needed ? `Branch: ${esc(r.branch_by || '')}` : `General Manager: ${esc(r.manager_by || 'not recorded')}`}</td>
      <td><div class="as-row">${!r.can ? '' : r.instant ? `<button type="button" class="as-btn sm" data-do="credit" data-id="${r.id}">${r.stage === 'manager' ? 'Decide' : 'Pay out'}</button>` : r.stage === 'manager' ? `<button type="button" class="as-btn sm" data-do="yes" data-id="${r.id}">Approve</button><button type="button" class="as-btn alt sm" data-do="no" data-id="${r.id}">Refuse</button>` : `<button type="button" class="as-btn sm" data-do="pay" data-id="${r.id}">Pay out</button>`}<button type="button" class="as-btn alt sm" data-vd-loan="${r.id}">View</button><button type="button" class="as-btn alt sm" data-do="plan" data-id="${r.id}">Payment dates</button>${r.instant ? '' : `<button type="button" class="as-btn alt sm" data-policy="${r.id}">Guarantees</button>`}</div></td></tr>`;
    const card = (title, sub, l, none) => `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">${title} ${l.length ? pill(String(l.length), 'wait') : ''}</h3><p class="dash-card-sub">${sub}</p></div></div>${l.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Loan</th><th>Member</th><th>Product</th><th class="ld-r">Amount (ETB)</th><th>Approved so far</th><th></th></tr></thead><tbody>${l.map(row).join('')}</tbody></table></div>` : `<p class="ld-note">${none}</p>`}</section>`;
    const wait = rows.filter(r => r.stage === 'manager'), pay = rows.filter(r => r.stage === 'finance'), nobody = pay.some(r => !r.payers.length);
    box.innerHTML = card('Waiting for the General Manager', gmLine(d.managers || []), wait, 'No loan is waiting for the General Manager.')
      + card('Ready for Finance to pay out', nobody ? '<b>A loan here has no active finance officer in its branch or in the Head Office.</b> Add one under Admin, Users.' : 'These have every approval they need.', pay, 'No loan is ready to be paid out.');
    box.onclick = async e => {
      const b = e.target.closest('[data-do]'), r = b && rows.find(x => x.id === b.dataset.id); if (!r) return;
      const k = b.dataset.do;
      try {
        if (k === 'plan') await window.vxLoanSchedule({ id: r.number, customer: `${r.member} (${r.member_number || ''})`, _dbId: r.id });
        else if (k === 'credit') window.vxInstantDecide(r, refresh);
        else if (k === 'pay') await payout(r);
        else await manager(r, k === 'yes');
      } catch (x) { say(x.message, true); }
    };
  }
  window.vxLoanDesk = async box => { const el = document.createElement('div'); el.dataset.desk = ''; await fill(el); box.replaceChildren(el); };
  window.vxLoanDeskPaint = paint;
  // The General Manager needs the Loan menu, also when the role or group of the person has no loan rights.
  // The access check hides the menu whenever it runs, so it is watched and not only set once.
  const nav = document.getElementById('cbsNavLoan'); let gm = false;
  const keep = () => { if (gm && nav.hidden) nav.hidden = false; };
  const ask = async () => { gm = false; if (window.vertexAuthProfile) { gm = !!await rpc('is_general_manager').catch(() => false); keep(); } };
  if (nav) { new MutationObserver(keep).observe(nav, { attributes: true, attributeFilter: ['hidden'] }); document.addEventListener('vx:access', ask); if (window.vxAccess) ask(); }

  /* ---------- Admin, Transactions: the General Manager of each branch ---------- */
  window.vxGeneralManager = async (el, o) => {
    if (!o.general_managers) return;
    const now = o.general_managers, used = [o.general_manager, ...Object.values(now)];
    const [all, places] = await Promise.all([K.rows(window.vertexSupabase.from('profiles').select('id, full_name, role, account_status, branch_id').neq('role', 'customer').order('full_name')), K.loadBranches()]);
    const people = all.filter(p => p.role !== 'super_admin' && (p.account_status === 'active' || used.includes(p.id)));
    const name = p => `${p.full_name}, ${K.roleName(p.role)}${p.account_status === 'active' ? '' : ' (not active)'}`;
    // People of the branch come first, they are the usual choice.
    const pick = (id, b, empty) => K.opts([...people.filter(p => p.branch_id === b), ...people.filter(p => p.branch_id !== b)].map(p => [p.id, name(p)]), id, empty);
    const box = document.createElement('form'); box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>General Managers</h2><p class="as-sub" style="margin:0 0 12px">Order of a loan: credit committee, General Manager of the branch, then Finance pays out. The person finds the loans of the branch under Loan, Manager and Finance.</p>
      <div class="as-form">${places.filter(b => b.is_active).map(b => `<label>${esc(b.name)}<select class="pay-input" data-branch="${esc(b.id)}">${pick(now[b.id], b.id, 'The person for all other branches')}</select></label>`).join('')}
      <label>All other branches<select class="pay-input" name="other">${pick(o.general_manager, null, 'Nobody chosen')}</select><small>Approves for every branch without its own General Manager.</small></label>
      <label>Instant credit above this amount also needs the General Manager (ETB)<input class="pay-input" name="above" type="number" min="0" step="0.01" required value="${Number(o.instant_gm_above)}"><small>Up to this amount the branch manager approves alone. 0 sends every request to the General Manager too.</small></label></div></section><button class="as-btn">Save General Managers</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      try {
        const branches = Object.fromEntries([...box.querySelectorAll('[data-branch]')].map(s => [s.dataset.branch, s.value || null]));
        await rpc('save_general_managers', { p: { branches, other: box.elements.other.value || null, above: box.elements.above.value } }); K.applyOrg(await rpc('org_profile')); say('General Managers saved');
      } catch (x) { err.textContent = x.message; err.hidden = false; }
      btn.disabled = false;
    };
  };
})();
