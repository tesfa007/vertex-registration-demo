// Loan > Customer Loan Requests: instant credit asked for in the app. The branch of the member decides first, then a
// Super Admin (another person). The money is paid when both said yes. Load after live-data.js and loans-live.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, say, when, dialog, pill } = K;
  const etb = v => 'ETB ' + Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const state = r => r.status === 'Pending' ? [r.stage === 'branch' ? 'Waiting for the branch' : 'Waiting for a Super Admin', 'review'] : ({ Active: ['Paid out', 'ok'], Closed: ['Repaid', 'ok'], Rejected: ['Refused', 'bad'], 'Written off': ['Written off', 'bad'] })[r.status] || [r.status, ''];
  const people = r => (r.people || []).map(p => `${p.name} (${K.roleName(p.role)})`).join(', ');
  // Who the branch step waits for, so nobody has to guess.
  const waits = r => r.stage !== 'branch' ? '' : r.people?.length ? `Can decide at ${r.branch}: ${people(r)}.` : `Nobody at ${r.branch} can decide yet. Add an active branch manager or loan officer for this branch under Admin, Users.`;
  const term = r => `${r.months} month${r.months === 1 ? '' : 's'}`;
  let list = [];

  const refresh = () => { window.vxRefreshBadges?.(); window.vertexLoadLoans?.(); paint(); };
  async function paint() { const el = document.querySelector('[data-instant]'); if (el) try { await fill(el); } catch (e) { say(e.message, true); } }

  function decide(r) {
    const c = r.credit || {}, last = r.stage === 'office', pays = last || r.one_step, kv = [['Member', `${esc(r.member)} (${esc(r.member_number || '')})`], ['Phone', esc(r.phone || '')], ['Branch', esc(r.branch || '')], ['Amount', etb(r.amount)], ['Time', term(r)], ['Interest', `${Number(r.rate)}% a year`], ['Wallet or bank of the member', esc(r.to || 'None given')], ['Asked on', esc(when(r.at))],
      ['Credit score', r.points == null ? 'None yet' : `${Number(r.points).toLocaleString()} of 1,000 points`], ...(c.step ? [['Step', String(c.step)]] : []), ['ID check', r.id_ok ? 'Done' : 'Not finished'], ...(last ? [['Approved by the branch', `${esc(r.branch_by || '')}, ${esc(when(r.branch_at))}`]] : [])];
    const d = dialog('Request ' + r.number, `<div class="as-kv">${kv.map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div>
      <div class="as-row" style="margin:12px 0"><button type="button" class="as-btn alt sm" data-plan>Payment dates</button>${window.vxMemberCheck ? `<button type="button" class="as-btn alt sm" data-id>${r.id_ok ? 'Member and ID' : 'Check ID'}</button>` : ''}</div>
      ${r.id_ok ? '' : '<p class="as-sub" style="margin:12px 0"><b>The ID of this member is not checked yet.</b> Check it first. Until then the request can only be refused.</p>'}
      ${waits(r) ? `<p class="as-sub" data-people style="margin:0 0 12px">${esc(waits(r))}</p>` : ''}
      <div class="as-form"><label class="full">Decision<select class="pay-input" name="d" required><option value="">Choose</option>${r.id_ok ? `<option value="yes">${pays ? `Approve and pay ${etb(r.amount)}` : 'Approve and send to a Super Admin'}</option>` : ''}<option value="no">Refuse</option></select><small>${r.one_step ? 'All rights are open, so your approval counts for the branch and for Head Office. The money goes to the savings account of the member at once.' : last ? 'The money goes to the savings account of the member at once.' : 'After you, a Super Admin decides. Then the money is paid.'}</small></label>
      <label class="full">Reason<textarea class="pay-input" name="note" rows="2" maxlength="300"></textarea><small>Needed when you refuse. The member reads it.</small></label></div>`, {
      save: 'Save decision', onSave: async (_, f) => {
        const yes = f.get('d') === 'yes', x = await rpc('decide_instant_credit', { p_loan: r.id, p_yes: yes, p_note: f.get('note') });
        say(!yes ? 'Request refused. The member gets a message' : x.stage === 'office' ? 'Approved. A Super Admin decides now' : 'Approved and paid out'); refresh(); if (x.tx) window.vxShowReceipt?.(x.tx);
      }
    });
    return d;
  }

  async function fill(box) {
    list = await rpc('instant_requests');
    const open = list.filter(r => r.status === 'Pending'), old = list.filter(r => r.status !== 'Pending');
    const row = r => `<tr><td><span class="cbs-code-chip">${esc(r.number)}</span><br><small>${esc(when(r.at))}</small></td><td><b>${esc(r.member)}</b><br><small>${esc(r.member_number || '')}, ${esc(r.phone || '')}</small></td><td>${esc(r.branch || '')}</td><td class="ld-r"><b>${etb(r.amount).slice(4)}</b><br><small>${term(r)}</small></td>`;
    const who = r => [r.branch_by && `Branch: ${esc(r.branch_by)}`, r.office_by && r.status !== 'Rejected' && `Head Office: ${esc(r.office_by)}`, r.note && esc(r.note)].filter(Boolean).join('<br>');
    const wrap = (title, sub, head, body, none) => `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">${title}</h3><p class="dash-card-sub">${sub}</p></div></div>${body ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Request</th><th>Member</th><th>Branch</th><th class="ld-r">Amount (ETB)</th>${head}</tr></thead><tbody>${body}</tbody></table></div>` : `<p class="ld-note">${none}</p>`}</section>`;
    box.innerHTML = wrap('Instant credit requests', 'From the app. The branch of the member approves first, then a Super Admin. Other loan requests from the app are under Credit Committee.', '<th>ID check</th><th>Status</th><th></th>',
      open.map(r => `${row(r)}<td>${r.id_ok ? pill('Done', 'ok') : pill('Not finished', 'bad')}</td><td>${pill(...state(r))}${who(r) ? `<br><small>${who(r)}</small>` : ''}${r.stage === 'branch' ? `<br><small>${r.people?.length ? esc(people(r)) : 'Nobody in this branch can decide'}</small>` : ''}</td><td>${r.can ? `<button type="button" class="as-btn sm" data-ask="${r.id}">Decide</button>` : ''}</td></tr>`).join(''), 'No request is waiting.')
      + (old.length ? wrap('Decided requests', 'The latest first', '<th>Status</th><th>Decided by</th>', old.map(r => `${row(r)}<td>${pill(...state(r))}</td><td><small>${who(r)}</small></td></tr>`).join('')) : '');
    box.onclick = e => {
      const b = e.target.closest('[data-ask]'), r = b && list.find(x => x.id === b.dataset.ask); if (!r) return;
      decide(r); const d = [...document.querySelectorAll('dialog.as-dialog')].pop();
      d.querySelector('[data-plan]').onclick = () => window.vxLoanSchedule({ id: r.number, customer: `${r.member} (${r.member_number || ''})`, _dbId: r.id }).catch(x => say(x.message, true));
      const id = d.querySelector('[data-id]'); if (id) id.onclick = () => { d.close(); window.vxMemberCheck(r.member_id); };
    };
  }
  window.vxInstantRequests = async box => { const el = document.createElement('div'); el.dataset.instant = ''; await fill(el); box.replaceChildren(el); };
})();
