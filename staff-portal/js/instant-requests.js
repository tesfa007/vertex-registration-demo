// Loan > Customer Loan Requests: instant credit asked for in the app. The branch of the member decides first, then the
// General Manager, and Finance pays it out. Load after live-data.js and loans-live.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, say, when, dialog, pill } = K;
  const etb = v => 'ETB ' + Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const state = r => r.status === 'Pending' ? [{ branch: 'Waiting for the branch manager', manager: 'Waiting for the General Manager', finance: 'Ready for Finance to pay out' }[r.stage], 'review'] : ({ Active: ['Paid out', 'ok'], Closed: ['Repaid', 'ok'], Rejected: ['Refused', 'bad'], 'Written off': ['Written off', 'bad'] })[r.status] || [r.status, ''];
  const people = r => (r.people || []).map(p => `${p.name} (${K.roleName(p.role)})`).join(', ');
  // Who the branch step waits for, so nobody has to guess.
  const waits = r => { const p = r.people?.length; return r.status !== 'Pending' ? '' : r.stage === 'branch' ? (p ? `Can decide at ${r.branch}: ${people(r)}.` : `Nobody at ${r.branch} can decide yet. Add an active branch manager for this branch under Admin, Users.`)
    : r.stage === 'manager' ? (p ? `General Manager: ${r.people[0].name}.` : `No General Manager is chosen for ${r.branch} yet. A Super Admin chooses the person in Admin, Transactions.`) : p ? `Can pay it out: ${people(r)}.` : 'No active finance officer can pay it out yet. Add one under Admin, Users.'; };
  const term = r => `${r.months} month${r.months === 1 ? '' : 's'}`;
  let list = [];

  const refresh = () => { window.vxRefreshBadges?.(); window.vertexLoadLoans?.(); paint(); };
  async function paint() { const el = document.querySelector('[data-instant]'); if (el) try { await fill(el); } catch (e) { say(e.message, true); } }

  function decide(r, after = refresh) {
    const c = r.credit || {}, pays = r.stage === 'finance', kv = [['Member', `${esc(r.member)} (${esc(r.member_number || '')})`], ['Phone', esc(r.phone || '')], ['Branch', esc(r.branch || '')], ['Amount', etb(r.amount)], ['Time', term(r)], ['Interest', `${Number(r.rate)}% a year`], ['Wallet or bank of the member', esc(r.to || 'None given')], ['Asked on', esc(when(r.at))],
      ['Credit score', r.points == null ? 'None yet' : `${Number(r.points).toLocaleString()} of 1,000 points`], ...(c.step ? [['Step', String(c.step)]] : []), ['ID check', r.id_ok ? 'Done' : 'Not finished'], ...(r.stage !== 'branch' ? [['Approved by the branch', `${esc(r.branch_by || '')}, ${esc(when(r.branch_at))}`]] : []), ...(pays && r.gm_needed ? [['Approved by the General Manager', esc(r.manager_by || '')]] : [])];
    const d = dialog('Request ' + r.number, `<div class="as-kv">${kv.map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div>
      <div class="as-row" style="margin:12px 0"><button type="button" class="as-btn alt sm" data-plan>Payment dates</button>${window.vxMemberCheck ? `<button type="button" class="as-btn alt sm" data-id>${r.id_ok ? 'Member and ID' : 'Check ID'}</button>` : ''}</div>
      ${r.id_ok ? '' : '<p class="as-sub" style="margin:12px 0"><b>The ID of this member is not checked yet.</b> Check it first. Until then the request can only be refused.</p>'}
      ${waits(r) ? `<p class="as-sub" data-people style="margin:0 0 12px">${esc(waits(r))}</p>` : ''}
      <div class="as-form"><label class="full">Decision<select class="pay-input" name="d" required><option value="">Choose</option>${r.id_ok ? `<option value="yes">${pays ? `Pay out ${etb(r.amount)}` : r.stage === 'manager' || r.one_step || !r.gm_needed ? 'Approve and send to Finance' : 'Approve and send to the General Manager'}</option>` : ''}<option value="no">Refuse</option></select><small>${pays ? 'The money goes to the savings account of the member at once.' : !r.gm_needed ? 'After you, Finance pays the money. This amount does not need the General Manager.' : r.one_step ? 'All rights are open, so your approval counts for the branch and for the General Manager. Finance pays the money after that.' : r.stage === 'manager' ? 'After you, Finance pays the money.' : 'This is a large amount, so the General Manager decides after you. Then Finance pays the money.'}</small></label>
      <label class="full">Reason<textarea class="pay-input" name="note" rows="2" maxlength="300"></textarea><small>Needed when you refuse. The member reads it.</small></label></div>`, {
      save: 'Save decision', onSave: async (_, f) => {
        const yes = f.get('d') === 'yes', x = await rpc('decide_instant_credit', { p_loan: r.id, p_yes: yes, p_note: f.get('note') });
        say(!yes ? 'Request refused. The member gets a message' : x.stage === 'manager' ? 'Approved. The General Manager decides now' : x.stage === 'finance' ? 'Approved. Finance pays it out now' : 'Paid out'); after(); if (x.tx) window.vxShowReceipt?.(x.tx);
      }
    });
    return d;
  }

  // Also used by the Manager and Finance page.
  function open(r, after) {
    decide(r, after); const d = [...document.querySelectorAll('dialog.as-dialog')].pop();
    d.querySelector('[data-plan]').onclick = () => window.vxLoanSchedule({ id: r.number, customer: `${r.member} (${r.member_number || ''})`, _dbId: r.id }).catch(x => say(x.message, true));
    const id = d.querySelector('[data-id]'); if (id) id.onclick = () => { d.close(); window.vxMemberCheck(r.member_id); };
  }
  window.vxInstantDecide = open;

  async function fill(box) {
    list = await rpc('instant_requests');
    const waiting = list.filter(r => r.status === 'Pending'), old = list.filter(r => r.status !== 'Pending');
    const row = r => `<tr><td><span class="cbs-code-chip">${esc(r.number)}</span><br><small>${esc(when(r.at))}</small></td><td><b>${esc(r.member)}</b><br><small>${esc(r.member_number || '')}, ${esc(r.phone || '')}</small></td><td>${esc(r.branch || '')}</td><td class="ld-r"><b>${etb(r.amount).slice(4)}</b><br><small>${term(r)}</small></td>`;
    const who = r => [r.branch_by && `Branch: ${esc(r.branch_by)}`, r.manager_by && r.status !== 'Rejected' && `General Manager: ${esc(r.manager_by)}`, r.paid_by && `Paid out: ${esc(r.paid_by)}`, r.note && esc(r.note)].filter(Boolean).join('<br>');
    const wrap = (title, sub, head, body, none) => `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">${title}</h3><p class="dash-card-sub">${sub}</p></div></div>${body ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Request</th><th>Member</th><th>Branch</th><th class="ld-r">Amount (ETB)</th>${head}</tr></thead><tbody>${body}</tbody></table></div>` : `<p class="ld-note">${none}</p>`}</section>`;
    box.innerHTML = wrap('Instant credit requests', 'From the app. The branch manager approves, large amounts also need the General Manager, and Finance pays it out. Other loan requests from the app are under Credit Committee.', '<th>ID check</th><th>Status</th><th></th>',
      waiting.map(r => `${row(r)}<td>${r.id_ok ? pill('Done', 'ok') : pill('Not finished', 'bad')}</td><td>${pill(...state(r))}${who(r) ? `<br><small>${who(r)}</small>` : ''}<br><small>${r.people?.length ? esc(people(r)) : r.stage === 'branch' ? 'Nobody in this branch can decide' : r.stage === 'manager' ? 'No General Manager for this branch' : 'No finance officer'}</small></td><td>${r.can ? `<button type="button" class="as-btn sm" data-ask="${r.id}">${r.stage === 'finance' ? 'Pay out' : 'Decide'}</button> ` : ''}<button type="button" class="as-btn alt sm" data-vd-loan="${r.id}">View</button></td></tr>`).join(''), 'No request is waiting.')
      + (old.length ? wrap('Decided requests', 'The latest first', '<th>Status</th><th>Decided by</th><th></th>', old.map(r => `${row(r)}<td>${pill(...state(r))}</td><td><small>${who(r)}</small></td><td><button type="button" class="as-btn alt sm" data-vd-loan="${r.id}">View</button></td></tr>`).join('')) : '');
    box.onclick = e => {
      const b = e.target.closest('[data-ask]'), r = b && list.find(x => x.id === b.dataset.ask); if (!r) return;
      open(r);
    };
  }
  window.vxInstantRequests = async box => { const el = document.createElement('div'); el.dataset.instant = ''; await fill(el); box.replaceChildren(el); };
})();
