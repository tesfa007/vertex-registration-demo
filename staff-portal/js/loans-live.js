// Loan module -> Supabase: applications, committee votes (quorum enforced server-side),
// disbursement and repayment. The lists the form uses (products, collateral) are kept in live-data.js.
(function () {
  'use strict';
  const sbc = () => window.vertexSupabase;
  const live = () => !!(sbc() && window.vertexAuthProfile);
  const note = (m, bad) => { try { if (typeof showModuleNotice === 'function') return showModuleNotice(m); } catch (_) {} if (typeof showToast === 'function') showToast(m, !!bad); };
  const key = p => p + '-' + Date.now() + '-' + Math.random().toString(36).slice(2, 8);
  const STAGE = { Pending: 'Committee Review', Approved: 'Approved, awaiting disbursement', Active: 'Disbursed', Rejected: 'Committee Rejected', Closed: 'Fully repaid' };

  async function loadLoans() {
    if (!live()) return;
    let data = [];
    for (let from = 0; ; from += 1000) {
      const r = await sbc().from('loans').select('id, loan_number, product_type, principal, outstanding_balance, term_months, status, created_at, purpose, members(full_name, member_number), accounts(account_number), loan_committee_votes(vote)').order('created_at', { ascending: false }).order('id').range(from, from + 999);
      if (r.error) return note('Could not load loans: ' + r.error.message, true);
      data.push(...r.data);
      if (r.data.length < 1000) break;
    }
    const rows = (data || []).map(l => {
      const approves = (l.loan_committee_votes || []).filter(v => v.vote === 'approve').length;
      return {
        id: l.loan_number || 'LN-' + String(l.id).slice(0, 8).toUpperCase(),
        customer: `${l.members?.full_name || 'Member'} (${l.members?.member_number || ''})`,
        product: l.product_type, reqAmt: Number(l.principal),
        disbursed: ['Active', 'Closed'].includes(l.status) ? Number(l.principal) : 0,
        stage: l.status === 'Pending' ? `Committee Review (${approves} approval${approves === 1 ? '' : 's'})` : (STAGE[l.status] || l.status),
        status: l.status, _dbId: l.id, _outstanding: Number(l.outstanding_balance), _acct: l.accounts?.account_number, purpose: l.purpose
      };
    });
    LOAN_FILES.splice(0, LOAN_FILES.length, ...rows);
    renderLoanTables();
    window.vxRefreshBadges?.();
  }
  window.vertexLoadLoans = loadLoans;

  // ---- render: add real actions + real KPI ----
  const origRender = window.renderLoanTables;
  window.renderLoanTables = function () {
    const r = origRender.apply(this, arguments);
    if (!live()) return r;
    const tb = document.getElementById('loanFilesTbody');
    if (tb) {
      const head = tb.closest('table')?.querySelector('thead tr');
      if (head && !head.querySelector('[data-vx-act]')) { const th = document.createElement('th'); th.dataset.vxAct = '1'; th.style.textAlign = 'right'; th.textContent = 'Action'; head.appendChild(th); }
      const q = (document.getElementById('loanFileSearch')?.value || '').trim().toLowerCase();
      const shown = q ? LOAN_FILES.filter(f => f.id.toLowerCase().includes(q) || f.customer.toLowerCase().includes(q)) : LOAN_FILES;
      [...tb.rows].forEach((tr, i) => {
        const f = shown[i];
        if (!f) return;
        const td = document.createElement('td'); td.style.textAlign = 'right';
        if (f && f.status === 'Approved') td.innerHTML = `<button type="button" class="btn-table-action" data-vx-loan="disburse" data-lid="${f._dbId}">Disburse</button>`;
        else if (f && f.status === 'Active') td.innerHTML = `<button type="button" class="btn-table-action" data-vx-loan="repay" data-lid="${f._dbId}">Record Repayment</button> <span style="font-size:11px;color:var(--mut)">Owed: ETB ${(f._outstanding || 0).toLocaleString()}</span>`;
        else td.textContent = '—';
        tr.appendChild(td);
      });
    }
    return r;
  };

  document.addEventListener('click', async e => {
    const b = e.target.closest('[data-vx-loan]');
    if (!b || !live()) return;
    const f = LOAN_FILES.find(x => x._dbId === b.dataset.lid);
    if (!f) return;
    b.disabled = true;
    try {
      if (b.dataset.vxLoan === 'disburse') {
        if (!confirm(`Disburse ETB ${f.reqAmt.toLocaleString()} to ${f.customer}'s account?`)) return;
        const { error } = await sbc().rpc('disburse_approved_loan', { p_idempotency_key: 'disb-' + f._dbId, p_loan_id: f._dbId, p_gateway: 'Internal' });
        if (error) return note('Disbursement failed: ' + error.message, true);
        note(`${f.id} disbursed to the member's account`);
      } else {
        const v = parseFloat(prompt(`Repayment amount (ETB). Outstanding: ${(f._outstanding || 0).toLocaleString()}`) || '');
        if (!(v > 0)) return;
        const { error } = await sbc().rpc('repay_loan', { p_idempotency_key: key('rep'), p_loan_id: f._dbId, p_amount: v });
        if (error) return note('Repayment failed: ' + error.message, true);
        note(`Repayment of ETB ${v.toLocaleString()} recorded for ${f.id}`);
      }
      await loadLoans();
      if (window.vertexFinanceOps?.refresh) window.vertexFinanceOps.refresh();
      if (window.vertexLoadLedger) window.vertexLoadLedger();
    } finally { b.disabled = false; }
  });

  // ---- create application ----
  window.submitLoanApp = async function () {
    if (!live()) return note('Sign in first. Nothing was saved.');
    const q = (document.getElementById('loanAppMem')?.value || '').trim().toLowerCase();
    const prodTxt = document.getElementById('loanAppProd')?.value || '';
    if (!prodTxt) return note('Choose a loan product');
    const prod = prodTxt.split(' (')[0];
    const rate = parseFloat((prodTxt.match(/(\d+(?:\.\d+)?)%/) || [])[1]) || 0;
    const amt = parseFloat(document.getElementById('loanAppAmt')?.value) || 0;
    const term = parseInt(document.getElementById('loanAppTerm')?.value, 10) || 0;
    if (!q) return note('Enter the member number, phone or name');
    if (amt <= 0) return note('Enter a valid loan amount');
    if (term < 1) return note('Enter a valid term in months');
    // An exact match first; a part of the number only when it fits one member.
    const part = REG_CUSTOMERS.filter(c => String(c.id).toLowerCase().includes(q) || c.accounts?.some(a => a.no === q));
    const cust = REG_CUSTOMERS.find(c => [c.id, c.phone, c.name].some(x => String(x || '').toLowerCase() === q)) || (part.length === 1 ? part[0] : null);
    if (!cust) return note('No single member matches that. Enter the full member number.');
    const { data: accs, error: aerr } = await sbc().from('accounts').select('id, status').eq('member_id', cust._dbId).eq('status', 'Verified').order('created_at').limit(1);
    if (aerr) return note(aerr.message, true);
    if (!accs || !accs.length) return note('This member has no active (Verified) account to link the loan to.');
    const { error } = await sbc().rpc('create_loan_application', { p_account_id: accs[0].id, p_product_type: prod, p_principal: amt, p_term_months: term, p_interest_rate: rate,
      p_purpose: (document.getElementById('loanAppPurpose')?.value || '').trim() || null, p_collateral: document.getElementById('loanAppCol')?.value || null });
    if (error) return note('Could not submit application: ' + error.message, true);
    note(`Application for ${cust.name} submitted to the Credit Committee`);
    ['loanAppMem', 'loanAppAmt', 'loanAppTerm', 'loanAppPurpose'].forEach(id => { const x = document.getElementById(id); if (x) x.value = ''; });
    await loadLoans();
    openLoanTab('committee');
  };

  // ---- committee vote ----
  window.decideLoanApp = async function (id, approve) {
    const f = LOAN_FILES.find(x => x.id === id);
    if (!live() || !f) return note('Reload the page and try again. Nothing was saved.');
    let comment = null;
    if (!approve) { comment = (prompt('Reason for rejecting (optional):') || '').trim() || null; }
    const { data, error } = await sbc().rpc('cast_loan_committee_vote', { p_loan_id: f._dbId, p_vote: approve ? 'approve' : 'reject', p_comment: comment });
    if (error) return note(/duplicate|unique/i.test(error.message) ? 'You have already voted on this application.' : error.message, true);
    note(data === 'Approved' ? `${id} approved by the committee. Finance can now disburse it.` : data === 'Rejected' ? `${id} rejected by the committee.` : `Your vote on ${id} is recorded. More committee votes are needed.`);
    await loadLoans();
  };

  const origTab = window.openLoanTab;
  window.openLoanTab = function () { const r = origTab.apply(this, arguments); loadLoans(); return r; };
  const origNav = window.navTo;
  window.navTo = function (t) { const r = origNav.apply(this, arguments); if (t === 'loanView') loadLoans(); return r; };
  window.addEventListener('focus', () => { if (live()) loadLoans(); });
  const iv = setInterval(() => { if (live()) { clearInterval(iv); loadLoans(); } }, 800);
})();
