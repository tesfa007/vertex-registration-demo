// Loan > Top-up and Waiving: more money on a running loan (committee, General Manager, Finance), new payment dates, and interest or penalty forgiven after a second person agrees.
// The database checks every step (loan_changes, request_topup, vote_topup, decide_topup, request_waiver, decide_waiver, look_redate, request_redate, decide_redate; Finance pays with pay_loan_part). Load after loan-desk.js and details.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !document.getElementById('loanPaneChanges')) return;
  const { esc, rpc, say, when, dialog, pill, opts } = K;
  if (typeof LOAN_PANES === 'object') LOAN_PANES.changes = 'loanPaneChanges';
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), etb = v => 'ETB ' + money(v), months = n => `${n} month${Number(n) === 1 ? '' : 's'}`;
  const facts = list => `<div class="as-kv">${list.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div>`;
  const again = () => { window.vxRefreshBadges?.(); window.vertexLoadLoans?.(); window.renderAllFinanceModules(); };
  const works = () => K.isSuper() || K.can('loans.process_branch') || K.can('loans.extend');
  const stop = (title, why) => dialog(title, `<p>${esc(why)}.</p>`);
  const TOP = { Committee: ['For the committee', 'wait'], Manager: ['For the General Manager', 'wait'], Approved: ['Ready to pay out', 'review'], Paid: ['Paid out', 'ok'], Rejected: ['Refused', 'bad'], Ended: ['Ended', ''] };
  const WAV = { Pending: ['Waiting for approval', 'wait'], Completed: ['Forgiven', 'ok'], Rejected: ['Refused', 'bad'] };

  const NPD = { Pending: ['Waiting for approval', 'wait'], Completed: ['New dates', 'ok'], Rejected: ['Refused', 'bad'] }, day = v => v ? new Date(String(v).slice(0, 10) + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' }) : '', pays = n => `${n} payment${Number(n) === 1 ? '' : 's'}`;

  async function askRedate(id) {
    const s = await rpc('look_redate', { p_loan: id });
    if (s.no) return stop('New payment dates for loan ' + s.number, s.no);
    const at = (d, n) => { const x = new Date(d + 'T00:00:00Z'); x.setUTCMonth(x.getUTCMonth() + n); return x.toISOString().slice(0, 10); }, soon = at(s.today, 1), first = Number(soon.slice(8)) > 28 ? soon.slice(0, 8) + '28' : soon;
    const w = dialog('New payment dates for loan ' + s.number, facts([['Member', esc(s.member)], ['Still owed', `<b>${etb(s.outstanding)}</b>`], ['Late', Number(s.days) ? `${Number(s.days).toLocaleString()} days` : 'No'], ['Payment now', `${etb(s.payment)} a month`], ['Payments left', `${s.left}, until ${day(s.ends)}`], Number(s.interest) + Number(s.penalty) > 0 && ['Interest and penalty owed', etb(Number(s.interest) + Number(s.penalty))]])
      + `<div class="as-form" style="margin-top:12px"><label>Number of payments<input class="pay-input" name="months" type="number" min="1" max="${s.most}" step="1" value="${Math.max(1, Math.min(s.most, Number(s.left) || 1))}" required><small>One every month, 1 to ${s.most}</small></label><label>First payment day<input class="pay-input" name="first" type="date" min="${s.today}" max="${at(s.today, Number(s.rules.wait))}" value="${first}" required><small>A day from 1 to 28. All payments are on this day.</small></label>
      <label class="full">Reason<textarea class="pay-input" name="reason" rows="2" minlength="10" maxlength="500" required></textarea></label><label>Number of the signed paper<input class="pay-input" name="paper" minlength="2" maxlength="60" required></label></div><div style="margin:12px 0" role="status" data-sum></div>
      <label class="as-check"><input type="checkbox" name="agreed" required> <span>The member and the guarantors agree to the new dates</span></label><p class="as-sub" style="margin-top:12px">Another person must approve it: the branch manager up to ${etb(s.rules.gm_above)}, the General Manager above that. Nothing is forgiven. Interest and penalty up to today are paid with the first payment.</p>`, {
      save: 'Send for approval', onSave: async (_, f) => { const r = await rpc('request_redate', { p: { loan: id, months: f.get('months'), first: f.get('first'), reason: f.get('reason'), paper: f.get('paper'), agreed: String(f.get('agreed') === 'on') } }); say(`${r.number} waits for approval`); again(); }
    });
    const m = w.querySelector('[name=months]'), f = w.querySelector('[name=first]'), out = w.querySelector('[data-sum]'); let turn = 0, timer;
    const look = async () => { const mine = ++turn; if (!m.value || !f.value) return; let r; try { r = await rpc('look_redate', { p_loan: id, p_months: Number(m.value), p_first: f.value }); } catch (e) { r = { problem: e.message }; } if (mine !== turn) return;
      out.innerHTML = r.problem ? `<p class="as-err" style="margin:0">${esc(r.problem)}.</p>` : facts([['First payment', `<b>${etb(r.new_first)}</b> on ${day(f.value)}`], Number(m.value) > 1 && ['After that', `<b>${etb(r.new_payment)}</b> a month`], ['Last payment', day(r.new_ends)]]); };
    [m, f].forEach(i => i.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(look, 350); })); look();
  }
  async function askTopup(id) {
    const s = await rpc('loan_change_state', { p_loan: id });
    if (s.topup_no) return stop('Top-up of loan ' + s.number, s.topup_no);
    const w = dialog('Top-up of loan ' + s.number, facts([['Member', esc(s.member)], ['Product', esc(s.product)], ['Paid out', etb(s.paid_out)], ['Still owed', `<b>${etb(s.outstanding)}</b>`]]) + `<div class="as-form" style="margin-top:12px"><label>More money (ETB)<input class="pay-input" name="amount" type="number" min="0.01" step="0.01" required></label>
      <label>More time (months)<input class="pay-input" name="months" type="number" min="0" max="${s.max_months}" step="1" value="0" required><small>0 to ${s.max_months}. The term is ${months(s.term)} now.</small></label><label class="full">What the money is for<textarea class="pay-input" name="purpose" rows="2" minlength="5" maxlength="300" required></textarea></label></div>
      <p style="margin:12px 0" role="status" data-sum></p><label class="as-check"><input type="checkbox" name="agreed" required> <span>The member and the guarantors agree to the larger loan</span></label><p class="as-sub" style="margin-top:12px">The credit committee decides first, then the General Manager. After that Finance pays it out.${s.fees ? ' The percent charges of a loan are taken from the new money too.' : ''}</p>`, {
      save: 'Send to the committee', onSave: async (_, f) => { const r = await rpc('request_topup', { p_loan: id, p_amount: Number(f.get('amount')), p_months: Number(f.get('months')), p_purpose: f.get('purpose'), p_agreed: f.get('agreed') === 'on' }); say(`${r.number} is with the credit committee`); again(); if (r.notes.length) K.finished('Top-up sent', ['The committee sees that these conditions are not met:', ...r.notes]); }
    });
    const inp = w.querySelector('[name=amount]'); inp.addEventListener('input', () => { w.querySelector('[data-sum]').innerHTML = Number(inp.value) > 0 ? `The member will owe <b>${etb(Number(s.outstanding) + Number(inp.value))}</b>.` : ''; });
  }
  async function askWaiver(id) {
    const s = await rpc('loan_change_state', { p_loan: id });
    if (s.waive_no) return stop('Forgive interest or penalty', s.waive_no);
    const box = (n, label, max) => `<label>${label}<input class="pay-input" name="${n}" type="number" min="0" max="${max}" step="0.01" value="0" required><small>Owed now: ${etb(max)}</small></label>`;
    dialog('Forgive interest or penalty, ' + s.number, facts([['Member', esc(s.member)], ['Loan still owed', etb(s.outstanding)], ['Late', Number(s.days) ? `${Number(s.days).toLocaleString()} days` : 'No']]) + `<div class="as-form" style="margin-top:12px">${box('penalty', 'Penalty to forgive (ETB)', s.penalty)}${box('interest', 'Interest to forgive (ETB)', s.interest)}
      <label class="full">Reason<textarea class="pay-input" name="reason" rows="3" minlength="10" maxlength="500" required></textarea></label></div><p class="as-sub" style="margin-top:12px">Another person must approve it: the branch manager up to ${etb(s.gm_above)}, the General Manager above that. The loan itself stays owed.</p>`, {
      save: 'Send for approval', onSave: async (_, f) => { const r = await rpc('request_waiver', { p_loan: id, p_interest: Number(f.get('interest')), p_penalty: Number(f.get('penalty')), p_reason: f.get('reason') }); say(`${r.number} waits for approval`); again(); }
    });
  }
  const safe = p => Promise.resolve(p).catch(e => say(e.message, true));

  // The buttons in the window of a running loan.
  window.vxLoanChangeButtons = l => {
    if (!works() || !['Active', 'Written off'].includes(l.status)) return;
    const plan = document.querySelector(`#cbsDetailModal [data-vd-plan="${CSS.escape(l.id)}"]`); if (!plan) return;
    plan.insertAdjacentHTML('afterend', (l.status === 'Active' && l.product_type !== 'Instant Credit' ? `<button type="button" class="btn s" style="padding:8px 14px;font-size:12.5px" data-topup="${esc(l.id)}">Top-up</button>` : '') + (l.status === 'Active' ? `<button type="button" class="btn s" style="padding:8px 14px;font-size:12.5px" data-redate="${esc(l.id)}">New payment dates</button>` : '') + `<button type="button" class="btn s" style="padding:8px 14px;font-size:12.5px" data-waive="${esc(l.id)}">Forgive interest or penalty</button>`);
  };
  document.addEventListener('click', e => {
    const t = e.target.closest('[data-topup]'), w = e.target.closest('[data-waive]'), r = e.target.closest('[data-redate]'); if (!t && !w && !r) return;
    document.getElementById('cbsDetailModal').hidden = true; safe(t ? askTopup(t.dataset.topup) : r ? askRedate(r.dataset.redate) : askWaiver(w.dataset.waive));
  });

  const NAME = { topup: 'New top-up', waive: 'Forgive interest or penalty', redate: 'New payment dates' };
  function pick(kind) {
    const list = (typeof LOAN_FILES === 'undefined' ? [] : LOAN_FILES).filter(f => f._dbId && (kind === 'topup' ? f.status === 'Active' && f.product !== 'Instant Credit' : kind === 'redate' ? f.status === 'Active' : ['Active', 'Written off'].includes(f.status)));
    if (!list.length) return stop(NAME[kind], 'There is no running loan');
    dialog(NAME[kind], `<div class="as-form"><label class="full">Find the loan<input class="pay-input" name="q" type="search" placeholder="Name or loan number" autocomplete="off"></label><label class="full">Loan<select class="pay-input" name="loan" required size="6" style="height:auto"></select></label></div>`, {
      save: 'Continue', onOpen: d => {
        const q = d.querySelector('[name=q]'), s = d.querySelector('select'), show = () => { const t = q.value.trim().toLowerCase(); s.innerHTML = opts(list.filter(f => !t || `${f.customer} ${f.id}`.toLowerCase().includes(t)).slice(0, 100).map(f => [f._dbId, `${f.customer}, ${f.id}, ${f.product}`])); };
        q.addEventListener('input', show); show();
      }, onSave: async (_, f) => { const id = f.get('loan'); if (!id) throw new Error('Choose a loan'); await { topup: askTopup, waive: askWaiver, redate: askRedate }[kind](id); }
    });
  }

  const reason = '<div class="as-form"><label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>';
  function showTopup(t, quorum) {
    const votes = t.votes.map(v => `<li>${esc(v.name)}: ${v.vote === 'approve' ? 'approved' : 'refused'}${v.comment ? `. ${esc(v.comment)}` : ''}</li>`).join(''), act = t.can && ['Committee', 'Manager'].includes(t.status);
    const w = dialog('Top-up ' + t.number, facts([['Member', `${esc(t.member)} (${esc(t.member_number || '')})`], ['Loan', `${esc(t.loan)}, ${esc(t.product)}`], ['More money', `<b>${etb(t.amount)}</b>`], ['More time', Number(t.months) ? months(t.months) : 'None'], ['Owed when asked', etb(t.owed)], ['Owed after it', etb(Number(t.owed) + Number(t.amount))], ['Status', pill(...TOP[t.status])], ['Asked by', `${esc(t.by || '')}, ${esc(when(t.at))}`], t.gm && ['General Manager', `${esc(t.gm)}, ${esc(when(t.gm_at))}`], t.closed_at && [t.status === 'Paid' ? 'Paid out' : t.status === 'Ended' ? 'Ended' : 'Refused', `${esc(t.closed_by || 'The system')}, ${esc(when(t.closed_at))}`]])
      + `<p style="margin:12px 0"><b>For:</b> ${esc(t.purpose)}</p>${t.notes.length ? `<div class="as-sub"><b>Loan policy: conditions not met</b><ul style="margin:4px 0 0;padding-left:18px">${t.notes.map(n => `<li>${esc(n)}</li>`).join('')}</ul></div>` : ''}<div class="as-sub" style="margin-top:8px"><b>Credit committee, ${quorum} approvals needed</b><ul style="margin:4px 0 0;padding-left:18px">${votes || '<li>No votes yet</li>'}</ul></div>${t.note ? `<p class="as-sub" style="margin-top:8px"><b>Note:</b> ${esc(t.note)}</p>` : ''}
      <div class="as-row" style="margin-top:14px">${act ? '<button type="button" class="as-btn sm" data-do="yes">Approve</button><button type="button" class="as-btn alt sm" data-do="no">Refuse</button>' : ''}${t.back && !act ? '<button type="button" class="as-btn alt sm" data-do="back">Take back</button>' : ''}<button type="button" class="as-btn alt sm" data-vd-loan="${t.loan_id}">Open the loan</button></div>`);
    w.addEventListener('click', async e => {
      const b = e.target.closest('button'); if (!b) return; if (b.dataset.vdLoan) return w.close(); const k = b.dataset.do; if (!k) return;
      const send = (yes, note) => t.status === 'Committee' && k !== 'back' ? rpc('vote_topup', { p_id: t.id, p_vote: yes ? 'approve' : 'reject', p_comment: note }) : rpc('decide_topup', { p_id: t.id, p_yes: yes, p_note: note });
      if (k === 'yes') { b.disabled = true; try { const r = await send(true, null); w.close(); say({ Committee: 'Vote saved', Manager: 'Approved. The General Manager decides next', Approved: 'Approved. Finance pays it out next' }[r] || 'Saved'); again(); } catch (x) { b.disabled = false; say(x.message, true); } return; }
      w.close(); dialog(k === 'back' ? 'Take the top-up back' : 'Refuse the top-up', reason, { save: k === 'back' ? 'Take back' : 'Refuse', onSave: async (_, f) => { await send(false, f.get('note')); say('Saved'); again(); } });
    });
  }
  function showWaiver(x) {
    const wait = x.status === 'Pending', act = x.can && !x.own;
    const w = dialog('Forgive ' + x.number, facts([['Member', `${esc(x.member)} (${esc(x.member_number || '')})`], ['Loan', `${esc(x.loan)}, ${esc(x.product)}`], ['Loan still owed', etb(x.owed_now)], ['Penalty to forgive', `<b>${etb(x.penalty)}</b>${wait ? ` of ${etb(x.penalty_now)}` : ''}`], ['Interest to forgive', `<b>${etb(x.interest)}</b>${wait ? ` of ${etb(x.interest_now)}` : ''}`], ['Status', pill(...WAV[x.status])], ['Asked by', `${esc(x.by || '')}, ${esc(when(x.at))}`], x.reviewed_at && [x.status === 'Completed' ? 'Approved by' : 'Refused by', `${esc(x.reviewer || 'The system')}, ${esc(when(x.reviewed_at))}`]])
      + `<p style="margin:12px 0"><b>Reason:</b> ${esc(x.reason)}</p>${x.note ? `<p class="as-sub"><b>Note:</b> ${esc(x.note)}</p>` : ''}${wait && x.can && x.own ? '<p class="as-sub">You asked for this, or it is your own loan, so another person must approve it.</p>' : ''}
      <div class="as-row" style="margin-top:14px">${wait && act ? '<button type="button" class="as-btn sm" data-do="yes">Approve</button><button type="button" class="as-btn alt sm" data-do="no">Refuse</button>' : ''}${x.back && !act ? '<button type="button" class="as-btn alt sm" data-do="back">Take back</button>' : ''}<button type="button" class="as-btn alt sm" data-vd-loan="${x.loan_id}">Open the loan</button></div>`);
    w.addEventListener('click', async e => {
      const b = e.target.closest('button'); if (!b) return; if (b.dataset.vdLoan) return w.close(); const k = b.dataset.do; if (!k) return;
      if (k === 'yes') { b.disabled = true; try { const r = await rpc('decide_waiver', { p_id: x.id, p_yes: true }); w.close(); say(r.closed ? 'Forgiven. The loan is fully paid now' : `${etb(Number(r.interest) + Number(r.penalty))} forgiven`); again(); } catch (y) { b.disabled = false; say(y.message, true); } return; }
      w.close(); dialog(k === 'back' ? 'Take the request back' : 'Refuse', reason, { save: k === 'back' ? 'Take back' : 'Refuse', onSave: async (_, f) => { await rpc('decide_waiver', { p_id: x.id, p_yes: false, p_note: f.get('note') }); say('Saved'); again(); } });
    });
  }
  function showRedate(x) {
    const wait = x.status === 'Pending', act = x.can && !x.own;
    const w = dialog('New payment dates ' + x.number, facts([['Member', `${esc(x.member)} (${esc(x.member_number || '')})`], ['Loan', `${esc(x.loan)}, ${esc(x.product)}`], ['Still owed', etb(wait ? x.owed_now : x.owed)], ['Late when asked', Number(x.late) ? `${Number(x.late).toLocaleString()} days` : 'No'], wait && x.old_payment != null && ['Now', `${etb(x.old_payment)} a month, until ${day(x.old_ends)}`], ['New', `<b>${pays(x.months)}</b>${x.payment != null ? ` of about ${etb(x.payment)}` : ''}`], ['First payment', `<b>${day(x.first)}</b>`], ['Last payment', day(x.ends)], ['Signed paper', esc(x.paper)], ['Status', pill(...NPD[x.status])], ['Asked by', `${esc(x.by || '')}, ${esc(when(x.at))}`], x.reviewed_at && [x.status === 'Completed' ? 'Approved by' : 'Refused by', `${esc(x.reviewer || 'The system')}, ${esc(when(x.reviewed_at))}`]])
      + `<p style="margin:12px 0"><b>Reason:</b> ${esc(x.reason)}</p>${x.note ? `<p class="as-sub"><b>Note:</b> ${esc(x.note)}</p>` : ''}${wait && x.can && x.own ? '<p class="as-sub">You asked for this, or it is your own loan, so another person must approve it.</p>' : ''}
      <div class="as-row" style="margin-top:14px">${wait && act ? '<button type="button" class="as-btn sm" data-do="yes">Approve</button><button type="button" class="as-btn alt sm" data-do="no">Refuse</button>' : ''}${x.back && !act ? '<button type="button" class="as-btn alt sm" data-do="back">Take back</button>' : ''}<button type="button" class="as-btn alt sm" data-vd-loan="${x.loan_id}">Open the loan</button></div>`);
    w.addEventListener('click', async e => {
      const b = e.target.closest('button'); if (!b) return; if (b.dataset.vdLoan) return w.close(); const k = b.dataset.do; if (!k) return;
      if (k === 'yes') { b.disabled = true; try { const r = await rpc('decide_redate', { p_id: x.id, p_yes: true }); w.close(); say(`The new dates count now. First payment ${etb(r.first)} on ${day(x.first)}`); again(); } catch (y) { b.disabled = false; say(y.message, true); } return; }
      w.close(); dialog(k === 'back' ? 'Take the request back' : 'Refuse', reason, { save: k === 'back' ? 'Take back' : 'Refuse', onSave: async (_, f) => { await rpc('decide_redate', { p_id: x.id, p_yes: false, p_note: f.get('note') }); say('Saved'); again(); } });
    });
  }
  async function pay(t) {
    await window.vertexLoadLoans?.(); const f = LOAN_FILES.find(x => x._dbId === t.loan_id);
    if (!f) return say('Open Loan Files to pay this loan out', true);
    await window.vxLoanPayout(f);
  }

  window.vxLoanChanges = async box => {
    const d = await rpc('loan_changes'), open = d.topups.filter(t => ['Committee', 'Manager', 'Approved'].includes(t.status)), pend = d.waivers.filter(w => w.status === 'Pending'), done = d.waivers.filter(w => w.status === 'Completed'), dates = d.redates || [];
    const who = x => `<td><b>${esc(x.member)}</b><div class="as-sub">${esc(x.member_number || '')}, ${esc(x.branch)}</div></td>`, head = x => `<td><span class="cbs-code-chip">${esc(x.number)}</span><div class="as-sub">${esc(when(x.at))}</div></td>`;
    const top = t => `<tr>${head(t)}${who(t)}<td>${esc(t.loan)}<div class="as-sub">${esc(t.product)}</div></td><td class="ld-r"><b>${money(t.amount)}</b><div class="as-sub">${Number(t.months) ? months(t.months) + ' more' : ''}</div></td><td>${pill(...TOP[t.status])}${t.status === 'Committee' ? `<div class="as-sub">${t.votes.filter(v => v.vote === 'approve').length} of ${d.quorum} approved</div>` : t.status === 'Approved' && Number(t.paid) ? `<div class="as-sub">${money(t.paid)} paid out</div>` : ''}</td><td><div class="as-row">${t.can && t.status === 'Approved' ? `<button type="button" class="as-btn sm" data-pay="${t.id}">Pay out</button>` : ''}<button type="button" class="as-btn${t.can && t.status !== 'Approved' ? '' : ' alt'} sm" data-top="${t.id}">${t.can && t.status !== 'Approved' ? 'Decide' : 'Open'}</button></div></td></tr>`;
    const wav = w => `<tr>${head(w)}${who(w)}<td>${esc(w.loan)}<div class="as-sub">${esc(w.product)}</div></td><td class="ld-r">${money(w.penalty)}</td><td class="ld-r">${money(w.interest)}</td><td>${pill(...WAV[w.status])}</td><td><button type="button" class="as-btn${w.can && !w.own ? '' : ' alt'} sm" data-wav="${w.id}">${w.can && !w.own ? 'Decide' : 'Open'}</button></td></tr>`;
    const npd = x => `<tr>${head(x)}${who(x)}<td>${esc(x.loan)}<div class="as-sub">${esc(x.product)}</div></td><td class="ld-r">${money(x.status === 'Pending' ? x.owed_now : x.owed)}</td><td><b>${pays(x.months)}</b><div class="as-sub">from ${day(x.first)}</div></td><td>${pill(...NPD[x.status])}</td><td><button type="button" class="as-btn${x.can && !x.own ? '' : ' alt'} sm" data-npd="${x.id}">${x.can && !x.own ? 'Decide' : 'Open'}</button></td></tr>`;
    const grid = (cols, rows, none) => rows.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${cols.map(c => `<th${/ETB/.test(c) ? ' class="ld-r"' : ''}>${c}</th>`).join('')}</tr></thead><tbody>${rows.join('')}</tbody></table></div>` : `<p class="as-empty">${none}</p>`;
    box.innerHTML = K.tiles([['Top-ups on their way', String(open.length), etb(open.reduce((s, t) => s + Number(t.amount) - Number(t.paid), 0))], ['To pay out', String(open.filter(t => t.status === 'Approved').length), 'Approved, for Finance'], ['To forgive', String(pend.length), etb(pend.reduce((s, w) => s + Number(w.interest) + Number(w.penalty), 0))], ['New payment dates', String(dates.filter(x => x.status === 'Pending').length), 'Waiting for approval'], ['Forgiven', etb(done.reduce((s, w) => s + Number(w.interest) + Number(w.penalty), 0)), `${done.length} time${done.length === 1 ? '' : 's'}`]])
      + K.card('Top-ups', 'More money on a running loan. The committee decides first, then the General Manager, then Finance pays it out.', grid(['Top-up', 'Member', 'Loan', 'Amount (ETB)', 'Status', ''], d.topups.map(top), 'No top-ups yet.'), d.may_ask ? '<button type="button" class="as-btn" data-new="topup">New top-up</button>' : '')
      + K.card('New payment dates', 'For a member who cannot pay as agreed. What is still owed is spread over new payment days. Nothing is forgiven.', grid(['Request', 'Member', 'Loan', 'Still owed (ETB)', 'New dates', 'Status', ''], dates.map(npd), 'No loan has new payment dates.'), d.may_ask ? '<button type="button" class="as-btn" data-new="redate">New payment dates</button>' : '')
      + K.card('Forgiven interest and penalty', 'The loan itself is never forgiven here. A loan that cannot be collected is a write-off, under Loan Performance.', grid(['Request', 'Member', 'Loan', 'Penalty (ETB)', 'Interest (ETB)', 'Status', ''], d.waivers.map(wav), 'Nothing was forgiven yet.'), d.may_ask ? '<button type="button" class="as-btn" data-new="waive">Forgive interest or penalty</button>' : '');
    box.onclick = e => {
      const n = e.target.closest('[data-new]'), t = e.target.closest('[data-top]'), w = e.target.closest('[data-wav]'), p = e.target.closest('[data-pay]'), r = e.target.closest('[data-npd]');
      if (n) pick(n.dataset.new); if (t) showTopup(d.topups.find(x => x.id === t.dataset.top), d.quorum); if (r) showRedate(dates.find(x => x.id === r.dataset.npd)); if (w) showWaiver(d.waivers.find(x => x.id === w.dataset.wav)); if (p) safe(pay(d.topups.find(x => x.id === p.dataset.pay)));
    };
  };

  /* ---------- settings, in Admin, Transactions ---------- */
  K.loanChangeRules = (el, o) => {
    const t = o.topup_rules, w = o.waive_rules; if (!t || !w) return;
    const box = document.createElement('form'), yes = (n, label, v, hint) => `<label>${label}<select class="pay-input" name="${n}">${opts([['yes', 'Yes'], ['no', 'No']], v === false ? 'no' : 'yes')}</select>${hint ? `<small>${hint}</small>` : ''}</label>`, num = (n, label, v, more, hint) => `<label>${label}<input class="pay-input" name="${n}" type="number" required value="${esc(v)}" ${more}><small>${hint}</small></label>`;
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Loan top-up and waiving</h2><div class="as-form">${yes('topup', 'A running loan can get more money', t.on)}${num('min_paid', 'Paid back before a top-up (% of the loan)', t.min_paid, 'min="0" max="100" step="0.01"', 'The member must also be on time.')}${num('max_months', 'Most months a top-up can add', t.max_months, 'min="0" max="120" step="1"', 'The longest term of the product always counts.')}${yes('fees', 'Take the percent charges from a top-up', t.fees, 'Fixed charges are taken only once, at the first payout.')}
      ${yes('waive', 'Interest and penalty can be forgiven', w.on)}${num('gm_above', 'Above this amount the General Manager decides (ETB)', w.gm_above, 'min="0" step="0.01"', 'Up to this amount the branch manager decides.')}</div><div class="as-row" style="margin-top:14px"><button class="as-btn">Save</button></div></section>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), b = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); b.disabled = true; err.hidden = true; const f = new FormData(box), y = n => f.get(n) === 'yes';
      try { await rpc('save_loan_change_rules', { p: { topup: y('topup'), min_paid: f.get('min_paid'), max_months: f.get('max_months'), fees: y('fees'), waive: y('waive'), gm_above: f.get('gm_above') } }); K.applyOrg(await rpc('org_profile')); say('Top-up and waiving rules saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      b.disabled = false;
    };
  };
  K.redateRules = (el, o) => {
    const r = o.redate_rules; if (!r) return; const box = document.createElement('form'), num = (n, label, more, hint) => `<label>${label}<input class="pay-input" name="npd_${n}" type="number" required value="${esc(r[n])}" ${more}><small>${hint}</small></label>`; box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>New payment dates for a loan</h2><div class="as-form"><label>A running loan can get new payment dates<select class="pay-input" name="npd_on">${opts([['true', 'Yes'], ['false', 'No']], String(r.on))}</select></label>${num('times', 'How often for one loan', 'min="1" max="10" step="1"', 'Times')}${num('max_months', 'Most months added', 'min="0" max="120" step="1"', 'More than the payments that are left')}${num('wait', 'Longest wait for the first payment (months)', 'min="1" max="12" step="1"', 'Counted from today')}${num('hold', 'Payments on time before it counts as good', 'min="0" max="12" step="1"', 'Until then a late loan keeps its group in Bad Loans')}${num('gm_above', 'Above this amount the General Manager decides (ETB)', 'min="0" step="0.01"', 'Counted on what is still owed')}</div><div class="as-row" style="margin-top:14px"><button class="as-btn">Save</button></div></section>`;
    el.appendChild(box); const err = box.querySelector('.as-err'), b = box.querySelector('.as-btn');
    box.onsubmit = async e => { e.preventDefault(); b.disabled = true; err.hidden = true; const f = new FormData(box); try { await rpc('save_redate_rules', { p: Object.fromEntries(['on', 'times', 'max_months', 'wait', 'hold', 'gm_above'].map(n => [n, f.get('npd_' + n)])) }); K.applyOrg(await rpc('org_profile')); say('Rules for new payment dates saved'); } catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); } b.disabled = false; };
  };
})();
