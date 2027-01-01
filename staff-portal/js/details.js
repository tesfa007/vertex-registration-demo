// More details for every transaction, loan and request: a small line in the lists, a View button, and a window that shows
// who did what and when. It only reads; what a person may read is decided by the database. Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, when, dialog, pill, nice, say } = K, sb = () => window.vertexSupabase;
  const css = document.createElement('style');
  css.textContent = `:is(#loanFilesTbody,#loanCommTbody,#payTrxnsTbody,#payAuthTbody,#payPendingTbody) :is(.cbs-code-chip,.btn-table-action){white-space:nowrap}.vd-sub{font-size:11.5px;line-height:1.45;color:var(--mut);font-weight:400;margin-top:3px;max-width:260px;overflow-wrap:anywhere}
    :is(#loanCommTbody,#payAuthTbody,#payPendingTbody) td:last-child{display:table-cell!important}:is(#loanCommTbody,#payAuthTbody,#payPendingTbody,#payTrxnsTbody) td:last-child:not([colspan]){white-space:nowrap}:is(#loanCommTbody,#payAuthTbody,#payPendingTbody) td .btn-table-action+.btn-table-action{margin-left:6px}
    .vd h4{margin:0 0 8px;font-size:13.5px}.vd .as-kv+h4{margin-top:16px}.vd-steps{list-style:none;margin:0;padding:0;font-size:13px;line-height:1.5}.vd-steps li{position:relative;padding:0 0 14px 24px}.vd-steps li:last-child{padding-bottom:0}.vd-steps li::before{content:"";position:absolute;left:3px;top:5px;width:10px;height:10px;border-radius:50%;background:#0B7F5F}.vd-steps li.no::before{background:#C2372E}.vd-steps li.now::before{background:#fff;box-shadow:inset 0 0 0 2px #B45309}
    .vd-steps li:not(:last-child)::after{content:"";position:absolute;left:7.5px;top:17px;bottom:-3px;width:1px;background:rgba(21,79,75,.25)}.vd-steps small{display:block;color:var(--mut);font-size:12px}.vd-steps q{display:block;quotes:none;margin-top:2px}`;
  document.head.appendChild(css);
  const etb = v => 'ETB ' + Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const day = v => new Date(v.length === 10 ? v + 'T12:00:00+03:00' : v).toLocaleDateString('en-GB', { timeZone: 'Africa/Addis_Ababa', day: '2-digit', month: 'short', year: 'numeric' });
  const months = n => `${n} month${Number(n) === 1 ? '' : 's'}`;
  const kv = list => `<div class="as-kv">${list.filter(x => x && x[1] != null && x[1] !== '').map(([k, v]) => `<div><span>${esc(k)}</span>${esc(v)}</div>`).join('')}</div>`;
  // Each step: [what, who and when, 'no' or 'now' or nothing, a comment].
  const steps = list => `<h4>Steps</h4><ol class="vd-steps">${list.filter(Boolean).map(([a, b, c, d]) => `<li class="${c || ''}"><b>${esc(a)}</b>${b ? `<small>${esc(b)}</small>` : ''}${d ? `<q>${esc(d)}</q>` : ''}</li>`).join('')}</ol>`;
  let names; const staff = () => names || (names = rpc('staff_names').catch(() => { names = null; return {}; }));
  const by = (n, id, at) => [id ? n[id] || 'Somebody outside this branch' : '', at ? when(at) : ''].filter(Boolean).join(', ');
  // Adds the block below what the window shows, if it still shows the same thing.
  const body = document.getElementById('detModalBody'), title = document.getElementById('detModalTitle');
  const add = (name, html) => { if (title.textContent !== name) return; body.querySelector('.vd')?.remove(); body.insertAdjacentHTML('beforeend', `<div class="vd">${html}</div>`); };
  const button = (label, data) => `<button type="button" class="btn s" style="padding:8px 14px;font-size:12.5px" ${data}>${label}</button>`;
  // A window for a request that is not a loan or a transaction.
  K.detail = (name, facts, list) => dialog(name, `<div class="vd">${kv(facts)}${steps(list)}</div>`);

  /* ---------- transactions ---------- */
  const TYPE = { deposit: 'Deposit', withdrawal: 'Withdrawal', transfer: 'Transfer', share_purchase: 'Share purchase', share_refund: 'Shares paid back or sold', loan_disbursement: 'Loan payout', loan_repayment: 'Loan repayment', fee: 'Fee', loan_interest: 'Loan interest', savings_interest: 'Savings interest', dividend: 'Dividend', reversal: 'Reversal' };
  async function transaction(ref, decide) {
    const T = cols => sb().from('transactions').select(cols), n = staff();
    const { data: t, error } = await T('id, tx_ref, tx_type, amount, payment_gateway, gateway_ref, narration, status, created_at, entered_at, maker_id, checker_id, reverses, members(full_name, member_number, phone), accounts(account_number, category), branches(name)').eq('tx_ref', ref).maybeSingle();
    if (error || !t) return say(error ? error.message : 'This transaction was not found', true);
    const known = PAY_TRXNS.find(x => x.ref === ref), member = `${t.members?.full_name || 'Member'} (${t.members?.member_number || ''})`;
    const acts = decide && t.status === 'Pending' ? `<button type="button" class="btn p" style="padding:8px 14px;font-size:12.5px" onclick="authorizePayTrxn('${esc(ref)}',true);$('#cbsDetailModal').hidden=true">Authorize</button><button type="button" class="btn s" style="color:#DC2626;padding:8px 14px;font-size:12.5px" onclick="authorizePayTrxn('${esc(ref)}',false);$('#cbsDetailModal').hidden=true">Reject</button>` : t.status === 'Completed' ? button('Receipt', `data-vd-receipt="${esc(ref)}"`) : '';
    openDetailModal('TRANSACTION', ref, [['Type', TYPE[t.tx_type] || nice(t.tx_type)], ['Amount', etb(t.amount)], ['Status', known?.status === 'Needs Auth' ? 'Waits for a second person' : known?.status || t.status], ['Date', when(t.created_at)]], acts, member);
    const [who, other, undone] = await Promise.all([n, t.reverses ? T('tx_ref').eq('id', t.reverses).maybeSingle().then(r => r.data) : null, T('tx_ref, status, created_at, maker_id, checker_id, narration').eq('reverses', t.id).neq('status', 'Rejected').maybeSingle().then(r => r.data)]);
    // Entered today for an earlier day.
    const late = t.entered_at && Math.abs(new Date(t.entered_at) - new Date(t.created_at)) > 6e4;
    add(ref, `<h4>More details</h4>${kv([['Member', member], ['Phone', t.members?.phone], ['Account', [t.accounts?.account_number, t.accounts?.category].filter(Boolean).join(', ')], ['Branch', t.branches?.name], ['Paid through', t.payment_gateway || 'Internal'], ['Reference of the bank', t.gateway_ref], ['Description', t.narration], late && ['Entered later, on', when(t.entered_at)], other && ['Corrects', other.tx_ref]])}
      ${steps([[t.maker_id ? 'Entered' : 'Booked by the app or the system', by(who, t.maker_id, late ? t.entered_at : t.created_at)],
        t.status === 'Pending' ? ['Waits for a second person', 'Under Authorize Trxns', 'now'] : t.status === 'Rejected' ? ['Rejected', by(who, t.checker_id), 'no'] : t.checker_id && t.checker_id !== t.maker_id ? ['Approved', by(who, t.checker_id)] : null,
        t.status === 'Completed' && ['Posted', 'The money is booked'], undone && [undone.status === 'Completed' ? 'Reversed' : 'Reversal waits for a second person', [undone.tx_ref, by(who, undone.maker_id, undone.created_at)].join(', '), undone.status === 'Completed' ? 'no' : 'now', undone.narration]])}`);
  }
  // Accounts and shares: everything the list knows.
  window.vxAccountDetail = a => openDetailModal('ACCOUNT', a.accNo, [['Category', a.cat], ['Kind of account', a.type], ['Balance (ETB)', a.balance], ['Reserved (ETB)', a.reserved], ['Money in (ETB)', a.credits], ['Money out (ETB)', a.debits], ['Interest a year', a.interest], ['Status', a.status], ['Branch', a.office], ['Opened on', a.date]].filter(x => x[1]), '', a.custNo);
  window.vxShareDetail = s => openDetailModal('SHARES', s.name, [['Member number', s.custNo], ['Account', s.accNo || 'None'], ['Category', s.cat], ['Shares', s.shares], ['Amount (ETB)', s.amt], ['Dividends so far (ETB)', s.div], ['Status', s.status], ['Branch', s.office || s.branch], ['Entered by', s.regBy], ['Entered on', s.date]].filter(x => x[1]), '', s.custNo);
  const open = (f, ...a) => f(...a).catch(e => say(e.message, true));
  window.viewPayDetail = (ref, decide) => { open(transaction, ref, decide); };
  K.txDetail = ref => open(transaction, ref);

  /* ---------- loans ---------- */
  const LOAN = 'id, loan_number, product_type, principal, paid_out, payout_ended_on, outstanding_balance, interest_owed, penalty_owed, term_months, interest_rate, status, purpose, created_at, disbursed_on, plan_from, plan_made, from_app, requested_by, branch_approved_by, branch_approved_at, gm_approved_by, gm_approved_at, gm_needed, approved_by, decision_note, payout_note, extensions, policy_notes, members(full_name, member_number, phone), accounts(account_number, category), branches(name), loan_committee_votes(voter_id, vote, comment, created_at)';
  const VOTE = { approve: ['Committee: approved', ''], reject: ['Committee: refused', 'no'], abstain: ['Committee: no opinion', ''] };
  async function readLoan(id) {
    const [r, who, plan] = await Promise.all([sb().from('loans').select(LOAN).eq('id', id).maybeSingle(), staff(), rpc('loan_schedule', { p_loan: id }).catch(() => null)]);
    if (r.error || !r.data) throw new Error(r.error?.message || 'This loan was not found');
    return { l: r.data, who, plan };
  }
  const paid = l => ['Active', 'Closed', 'Written off'].includes(l.status);
  function loanMore({ l, who, plan }, terms) {
    const instant = l.product_type === 'Instant Credit' && l.from_app, wait = f => LOAN_FILES.find(x => x._dbId === l.id)?.stage || f, votes = [...(l.loan_committee_votes || [])].sort((a, b) => a.created_at < b.created_at ? -1 : 1);
    const owed = l.status === 'Active' || l.status === 'Written off';
    return `<h4>More details</h4>${kv([...(terms ? [['Time', months(l.term_months)], ['Interest', `${Number(l.interest_rate)}% a year`], ['Purpose', l.purpose]] : []), plan && ['Each month', etb(plan.payment)], ['Asked on', when(l.created_at)], ['Entered', l.from_app ? 'By the member, in the app' : 'By staff'], ['Phone', l.members?.phone], ['Branch', l.branches?.name], ['Account', [l.accounts?.account_number, l.accounts?.category].filter(Boolean).join(', ')],
      paid(l) && ['Paid out', etb(l.paid_out ?? l.principal)], l.disbursed_on && ['Paid out on', day(l.disbursed_on)], plan?.new_from && ['New payment dates', `From ${day(plan.new_from)}, agreed on ${day(plan.new_made)}`], owed && ['Loan still owed', etb(l.outstanding_balance)], owed && Number(l.interest_owed) > 0 && ['Interest still owed', etb(l.interest_owed)], owed && Number(l.penalty_owed) > 0 && ['Penalty still owed', etb(l.penalty_owed)], plan?.late?.days > 0 && l.status === 'Active' && ['Late', `${plan.late.days} days, ${etb(plan.late.overdue)}`], Number(l.extensions) > 0 && ['Extended', `${l.extensions} time${Number(l.extensions) === 1 ? '' : 's'}`], ['Note', l.payout_note]])}
      ${terms && l.policy_notes?.length ? `<div class="lv-info" style="margin:14px 0"><h5 style="margin-top:0">Loan policy: conditions not met when it was asked</h5><ul>${l.policy_notes.map(t => `<li>${esc(t)}</li>`).join('')}</ul></div>` : ''}
      ${steps([['Asked', by(who, l.from_app ? null : l.requested_by, l.created_at)], ...votes.map(v => [VOTE[v.vote]?.[0] || nice(v.vote), by(who, v.voter_id, v.created_at), VOTE[v.vote]?.[1], v.comment]),
        l.branch_approved_at && ['Approved by the branch', by(who, l.branch_approved_by, l.branch_approved_at)],
        l.gm_approved_at && (l.gm_approved_by || !instant) && ['Approved by the General Manager', by(who, l.gm_approved_by, l.gm_approved_at)],
        l.status === 'Rejected' && ['Refused', by(who, l.approved_by), 'no', l.decision_note],
        ['Pending', 'Approved'].includes(l.status) && [wait(l.status === 'Pending' ? 'Waits for a decision' : 'Ready for Finance to pay out'), '', 'now'],
        paid(l) && ['Paid out', l.disbursed_on ? day(l.disbursed_on) : ''], l.status === 'Closed' && ['Fully repaid', ''], l.status === 'Written off' && ['Written off', '', 'no']])}`;
  }
  async function loan(id) {
    const d = await readLoan(id), l = d.l, name = l.loan_number || 'LN-' + l.id.slice(0, 8).toUpperCase(), f = LOAN_FILES.find(x => x._dbId === id);
    openDetailModal(['Pending', 'Approved'].includes(l.status) ? 'LOAN REQUEST' : 'LOAN', name, [['Product', l.product_type], ['Amount', etb(l.principal)], ['Status', f?.status || l.status], ['Stage', f?.stage || l.status]],
      (l.status === 'Rejected' ? '' : button('Payment dates', `data-vd-plan="${esc(id)}"`)) + (l.status === 'Pending' && !(l.from_app && l.product_type === 'Instant Credit') ? button('Loan policy and guarantee', `data-policy="${esc(id)}"`) : ''), `${l.members?.full_name || 'Member'} (${l.members?.member_number || ''})`);
    add(name, loanMore(d, true));
    window.vxLoanChangeButtons?.(l);
  }
  K.loanDetail = id => open(loan, id);
  // The committee window keeps its buttons, the policy and the credit score, and gets the rest below.
  const committee = window.viewLoanCommDetail;
  window.viewLoanCommDetail = function (id) {
    committee.apply(this, arguments); const f = LOAN_FILES.find(x => x.id === id);
    if (f?._dbId) readLoan(f._dbId).then(d => add(id, loanMore(d, false))).catch(() => { });
  };
  document.addEventListener('click', e => {
    const r = e.target.closest('[data-vd-receipt]'), p = e.target.closest('[data-vd-plan]'), v = e.target.closest('[data-vd-loan]'), t = e.target.closest('[data-vd-tx]');
    if (r) window.vxShowReceipt(r.dataset.vdReceipt);
    if (v) K.loanDetail(v.dataset.vdLoan);
    if (t) K.txDetail(t.dataset.vdTx);
    if (p) { const f = LOAN_FILES.find(x => x._dbId === p.dataset.vdPlan); window.vxLoanSchedule(f || { id: title.textContent, customer: '', _dbId: p.dataset.vdPlan }).catch(x => say(x.message, true)); }
  });

  /* ---------- small lines in the lists ---------- */
  const line = (cell, text) => { if (cell && text) cell.insertAdjacentHTML('beforeend', `<div class="vd-sub">${esc(text)}</div>`); };
  const chip = tr => tr.querySelector('.cbs-code-chip')?.textContent;
  const pay = window.renderPayTables;
  window.renderPayTables = function () {
    const r = pay.apply(this, arguments), map = new Map(PAY_TRXNS.map(t => [t.ref, t]));
    ['payTrxnsTbody', 'payAuthTbody', 'payPendingTbody'].forEach(id => [...document.getElementById(id)?.rows || []].forEach(tr => {
      const t = map.get(chip(tr)); if (!t) return;
      const auth = id === 'payAuthTbody';
      line(tr.cells[0], t.at && when(t.at)); line(tr.cells[1], t.maker ? 'By ' + t.maker : t.auto ? 'By the app or the system' : ''); line(tr.cells[auth ? 2 : 3], [auth && t.ch, t.branch].filter(Boolean).join(', '));
      if (id === 'payPendingTbody') line(tr.cells[2], t.note);
      if (id === 'payTrxnsTbody' && t._dbId) tr.cells[5].insertAdjacentHTML('beforeend', ` <button type="button" class="btn-table-action" style="margin-left:8px" data-vd-tx="${esc(t.ref)}">View</button>`);
    }));
    return r;
  };
  const loans = window.renderLoanTables;
  window.renderLoanTables = function () {
    const r = loans.apply(this, arguments), map = new Map(LOAN_FILES.map(f => [f.id, f]));
    ['loanFilesTbody', 'loanCommTbody'].forEach(id => [...document.getElementById(id)?.rows || []].forEach(tr => {
      const f = map.get(chip(tr)); if (!f?._dbId) return;
      line(tr.cells[0], f.at && day(f.at)); line(tr.cells[1], f.branch); line(tr.cells[2], `${months(f.term)}, ${f.rate}% a year`); line(tr.cells[3], f.purpose);
      if (id === 'loanFilesTbody') { const td = tr.cells[7]; if (!td) return; if (td.textContent.trim() === '—') td.textContent = ''; td.insertAdjacentHTML('afterbegin', `<button type="button" class="btn-table-action" data-vd-loan="${esc(f._dbId)}">View</button> `); }
    }));
    return r;
  };
})();
