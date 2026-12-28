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

  async function fill(box) {
    const [d, all] = await Promise.all([rpc('loan_desk'), rpc('instant_requests').catch(() => [])]);
    list = d.list; credits = all.filter(r => r.status === 'Pending' && r.stage !== 'branch').map(r => ({ ...r, instant: true, product: 'Instant Credit', payers: (r.people || []).map(p => p.name) }));
    const rows = [...list, ...credits];
    const row = r => `<tr><td><span class="cbs-code-chip">${esc(r.number)}</span><br><small>${esc(when(r.at))}</small></td><td><b>${esc(r.member)}</b><br><small>${esc(r.member_number || '')}, ${esc(r.branch || '')}</small></td><td>${esc(r.product)}</td><td class="ld-r"><b>${etb(r.amount).slice(4)}</b><br><small>${months(r.months)}</small></td>
      <td>${r.stage === 'manager' ? (r.instant ? `Branch: ${esc(r.branch_by || '')}` : `Committee: ${r.votes.filter(v => v.vote === 'approve').length} approved`) : `General Manager: ${esc(r.manager_by || 'not recorded')}`}</td>
      <td><div class="as-row">${!r.can ? '' : r.instant ? `<button type="button" class="as-btn sm" data-do="credit" data-id="${r.id}">${r.stage === 'manager' ? 'Decide' : 'Pay out'}</button>` : r.stage === 'manager' ? `<button type="button" class="as-btn sm" data-do="yes" data-id="${r.id}">Approve</button><button type="button" class="as-btn alt sm" data-do="no" data-id="${r.id}">Refuse</button>` : `<button type="button" class="as-btn sm" data-do="pay" data-id="${r.id}">Pay out</button>`}<button type="button" class="as-btn alt sm" data-do="plan" data-id="${r.id}">Payment dates</button></div></td></tr>`;
    const card = (title, sub, l, none) => `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">${title} ${l.length ? pill(String(l.length), 'wait') : ''}</h3><p class="dash-card-sub">${sub}</p></div></div>${l.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Loan</th><th>Member</th><th>Product</th><th class="ld-r">Amount (ETB)</th><th>Approved so far</th><th></th></tr></thead><tbody>${l.map(row).join('')}</tbody></table></div>` : `<p class="ld-note">${none}</p>`}</section>`;
    const wait = rows.filter(r => r.stage === 'manager'), pay = rows.filter(r => r.stage === 'finance'), nobody = pay.some(r => !r.payers.length);
    box.innerHTML = card('Waiting for the General Manager', d.manager ? `General Manager: ${esc(d.manager)}` : '<b>No General Manager is chosen yet.</b> A Super Admin chooses the person in Admin, Transactions.', wait, 'No loan is waiting for the General Manager.')
      + card('Ready for Finance to pay out', nobody ? '<b>A loan here has no active finance officer in its branch or in the Head Office.</b> Add one under Admin, Users.' : 'The committee or the branch and the General Manager have approved these.', pay, 'No loan is ready to be paid out.');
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

  /* ---------- Admin, Transactions: who is the General Manager ---------- */
  window.vxGeneralManager = async (el, o) => {
    if (!('general_manager' in o)) return;
    const people = (await K.rows(window.vertexSupabase.from('profiles').select('id, full_name, role, account_status').neq('role', 'customer').order('full_name'))).filter(p => p.role !== 'super_admin' && (p.account_status === 'active' || p.id === o.general_manager));
    const box = document.createElement('form'); box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>General Manager</h2><div class="as-form"><label class="full">Approves every loan after the credit committee<select class="pay-input" name="gm">${K.opts(people.map(p => [p.id, `${p.full_name}, ${K.roleName(p.role)}${p.account_status === 'active' ? '' : ' (not active)'}`]), o.general_manager, 'Nobody chosen')}</select><small>Order of a loan: credit committee, General Manager, then Finance pays out. The person sees the loans of all branches under Loan, Manager and Finance. You can also tick General Manager for a person under Admin, Users.</small></label></div></section><button class="as-btn">Save General Manager</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      try { await rpc('save_general_manager', { p_user: box.elements.gm.value || null }); K.applyOrg(await rpc('org_profile')); say('General Manager saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; }
      btn.disabled = false;
    };
  };
})();
