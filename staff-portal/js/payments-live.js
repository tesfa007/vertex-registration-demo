// Transaction module -> Supabase. Deposits, withdrawal requests (maker-checker), authorization and
// transfers go through server-side functions; the ledger list is loaded from the database.
(function () {
  'use strict';
  const GATEWAYS = ['Telebirr SuperApp', 'CBE Birr', 'AwashBirr', 'Dashen Amole', 'Chapa Gateway', 'Cash', 'Internal'];
  const sbc = () => window.vertexSupabase;
  const live = () => !!(sbc() && window.vertexAuthProfile);
  const gw = v => GATEWAYS.includes(v) ? v : (/internal/i.test(v || '') ? 'Internal' : 'Cash');
  const key = p => p + '-' + Date.now() + '-' + Math.random().toString(36).slice(2, 8);
  const note = (m, bad) => { try { if (typeof showModuleNotice === 'function') return showModuleNotice(m); } catch (_) {} if (typeof showToast === 'function') showToast(m, !!bad); };
  const num = v => Number(String(v == null ? 0 : v).replace(/,/g, '')) || 0;
  const TYPE = { deposit: 'Deposit', withdrawal: 'Withdraw', transfer: 'Transfer', share_purchase: 'Share Purchase', fee: 'Fee', loan_disbursement: 'Loan Disbursement', loan_repayment: 'Loan Repayment' };

  async function loadAccountFor(cust) {
    const { data, error } = await sbc().from('accounts').select('id, account_number, balance, status, category').eq('member_id', cust._dbId).order('created_at');
    if (error) return null;
    const rows = data || [];
    return rows.find(a => a.status === 'Verified') || null;
  }

  // ---- lookups: bind the selected customer to a real, active account and its real balance ----
  const origLookup = window.lookupPayAccount;
  let relooking = false;
  window.lookupPayAccount = function (inputId, previewId) {
    const r = origLookup.apply(this, arguments);
    if (relooking || !live()) return r;
    const obj = activeLookups[previewId];
    if (!obj) return r;
    if (!obj._dbId) { obj._acc = null; note('This is a demo record that is not in the database. Register a real customer and open an account first.'); return r; }
    loadAccountFor(obj).then(acc => {
      if (activeLookups[previewId] !== obj) return;
      obj._acc = acc;
      if (!acc) { note('This customer has no active (Verified) account yet. Create and approve one under Member Management.'); return; }
      obj.bal = Number(acc.balance); obj.totalBalance = obj.bal;
      relooking = true; try { origLookup.call(window, inputId, previewId); } finally { relooking = false; }
      activeLookups[previewId] = obj;
    });
    return r;
  };

  async function freshBalance(obj) {
    const { data } = await sbc().from('accounts').select('balance').eq('id', obj._acc.id).maybeSingle();
    if (data) { obj.bal = Number(data.balance); obj.totalBalance = obj.bal; }
    return obj.bal;
  }
  async function txRef(id) {
    const { data } = await sbc().from('transactions').select('tx_ref').eq('id', id).maybeSingle();
    return (data && data.tx_ref) || ('TXN-' + String(id).slice(0, 8).toUpperCase());
  }
  const who = o => `${o.name} (${o.id})`;
  function needAccount(o) {
    if (!o) { note('Please enter Account Number and click Lookup first'); return false; }
    if (!o._dbId) { note('Demo record: not in the database. Use a registered customer.'); return false; }
    if (!o._acc) { note('This customer has no active (Verified) account.'); return false; }
    return true;
  }

  // ---- posting ----
  const origSubmit = window.submitPayAction;
  window.submitPayAction = async function (type, isApproved) {
    if (!live() || !['Deposit', 'Withdraw', 'Transfer'].includes(type)) return origSubmit.apply(this, arguments);
    const sb = sbc();
    if (type === 'Deposit') {
      const o = activeLookups.depAcctPreview;
      if (!needAccount(o)) return;
      const amt = parseFloat(document.getElementById('depAmt')?.value) || 0;
      if (amt <= 0) return note('Enter a valid deposit amount');
      const ch = document.getElementById('depCh')?.value || 'Cash';
      const gref = document.getElementById('depRef')?.value.trim() || null;
      if (!gref && window.vxOrg?.reference_required) return note('Enter the reference number');
      const prev = await freshBalance(o);
      const { data, error } = await sb.rpc('post_financial_transaction', { p_idempotency_key: key('dep'), p_account_id: o._acc.id, p_tx_type: 'deposit', p_amount: amt, p_gateway: gw(ch), p_gateway_ref: gref });
      if (error) return note('Deposit failed: ' + error.message, true);
      const ref = await txRef(data);
      const next = await freshBalance(o);
      PAY_TRXNS.unshift({ ref, type: 'Deposit', member: who(o), ch: gw(ch), amt, status: 'Completed', _dbId: data });
      renderPayTables(); lookupPayAccount('depMem', 'depAcctPreview');
      if (gref) document.getElementById('depRef').value = '';
      note(`Deposit (${ref}): Completed`);
      return showPayReceipt({ ref, type: 'Deposit', member: who(o), ch: gw(ch), amt, status: 'Completed', prevBal: prev, newBal: next, gref });
    }
    if (type === 'Withdraw') {
      const o = activeLookups.wdAcctPreview;
      if (!needAccount(o)) return;
      const amt = parseFloat(document.getElementById('wdAmt')?.value) || 0;
      if (amt <= 0) return note('Enter a valid withdrawal amount');
      const ch = document.getElementById('wdCh')?.value || 'Cash';
      const gref = document.getElementById('wdRef')?.value.trim() || null;
      if (!gref && window.vxOrg?.reference_required) return note('Enter the reference number');
      const prev = await freshBalance(o);
      if (amt > prev) return note(`Insufficient balance (Available: ETB ${prev.toLocaleString()})`);
      const { data, error } = await sb.rpc('request_withdrawal', { p_idempotency_key: key('wd'), p_account_id: o._acc.id, p_amount: amt, p_gateway: gw(ch), p_gateway_ref: gref });
      if (error) return note('Withdrawal request failed: ' + error.message, true);
      const t = { ref: data.tx_ref, type: 'Withdraw', member: who(o), ch: gw(ch), amt, status: 'Needs Auth', _dbId: data.id };
      PAY_TRXNS.unshift(t);
      pendingWdTrxn = { ...t, prevBal: prev, newBal: prev };
      const btn = document.getElementById('btnWdRequest');
      if (btn) { btn.disabled = true; btn.textContent = 'Waiting for Authorization (another officer must approve)'; btn.style.background = '#F59E0B'; btn.style.color = '#fff'; }
      renderPayTables();
      if (gref) document.getElementById('wdRef').value = '';
      note(`Withdrawal ${t.ref} sent for authorization`);
      return showPayReceipt({ ...t, prevBal: prev, newBal: prev, gref });
    }
    // Transfer
    const s = activeLookups.trSenderPreview, r = activeLookups.trReceiverPreview;
    if (!needAccount(s) || !needAccount(r)) return;
    if (s._acc.id === r._acc.id) return note('Sender and receiver accounts must be different');
    const amt = parseFloat(document.getElementById('trAmt')?.value) || 0;
    if (amt <= 0) return note('Enter a valid transfer amount');
    const prev = await freshBalance(s);
    if (amt > prev) return note('Insufficient sender balance');
    const { data, error } = await sb.rpc('transfer_between_accounts', { p_idempotency_key: key('trf'), p_from_account_id: s._acc.id, p_to_account_id: r._acc.id, p_amount: amt });
    if (error) return note('Transfer failed: ' + error.message, true);
    const ref = await txRef(data);
    const next = await freshBalance(s); await freshBalance(r);
    const member = `${who(s)} → ${who(r)}`;
    PAY_TRXNS.unshift({ ref, type: 'Transfer', member, ch: 'Internal', amt, status: 'Completed', _dbId: data });
    renderPayTables(); lookupPayAccount('trFrom', 'trSenderPreview'); lookupPayAccount('trTo', 'trReceiverPreview');
    note(`Transfer (${ref}): Completed`);
    showPayReceipt({ ref, type: 'Transfer', member, ch: 'Internal', amt, status: 'Completed', prevBal: prev, newBal: next });
  };

  // ---- authorize / reject (checker) ----
  const origAuth = window.authorizePayTrxn;
  window.authorizePayTrxn = async function (ref, approve) {
    const t = PAY_TRXNS.find(x => x.ref === ref);
    if (!live() || !t || !t._dbId) return origAuth.apply(this, arguments);
    let reason = null;
    if (!approve) { reason = (prompt('Reason for rejection (required):') || '').trim(); if (!reason) return note('A rejection reason is required'); }
    const { error } = await sbc().rpc('review_pending_transaction', { p_tx_id: t._dbId, p_decision: approve ? 'approve' : 'reject', p_reason: reason });
    if (error) return note(error.message, true);
    t.status = approve ? 'Completed' : 'Rejected';
    renderPayTables();
    note(`${ref} ${approve ? 'Authorized & Posted' : 'Rejected'}`);
    if (typeof window.vertexFinanceOps?.refresh === 'function') window.vertexFinanceOps.refresh();
    if (pendingWdTrxn && pendingWdTrxn.ref === ref) {
      if (approve) {
        pendingWdTrxn.status = 'Completed';
        const btn = document.getElementById('btnWdRequest');
        if (btn) { btn.disabled = false; btn.textContent = 'Authorized: Print Receipt'; btn.style.background = 'var(--acc)'; btn.style.color = '#fff'; btn.onclick = printAuthorizedWd; }
      } else resetWdBtn();
    }
    if (approve) showPayReceipt({ ref: t.ref, type: t.type, member: t.member, ch: t.ch, amt: t.amt, status: 'Completed', prevBal: 0, newBal: 0 });
  };

  // Demo "Complete" button must not pretend to post database rows.
  const origComplete = window.completePendingTrxn;
  window.completePendingTrxn = function (ref) {
    const t = PAY_TRXNS.find(x => x.ref === ref);
    if (live() && t && t._dbId) return note('Withdrawals are completed through Authorize by a second officer.');
    return origComplete.apply(this, arguments);
  };

  // ---- ledger list from the database ----
  let loading = false;
  async function loadLedger() {
    if (!live() || loading) return;
    loading = true;
    try {
      const { data, error } = await sbc().from('transactions')
        .select('id, tx_ref, tx_type, amount, payment_gateway, status, created_at, members(full_name, member_number), accounts(account_number)')
        .order('created_at', { ascending: false }).limit(200);
      if (error) return note('Could not load transactions: ' + error.message, true);
      for (let i = PAY_TRXNS.length - 1; i >= 0; i--) if (!PAY_TRXNS[i]._dbId) PAY_TRXNS.splice(i, 1);
      const rows = (data || []).map(r => ({
        ref: r.tx_ref, type: TYPE[r.tx_type] || r.tx_type,
        member: `${r.members?.full_name || 'Member'} (${r.members?.member_number || r.accounts?.account_number || ''})`,
        ch: r.payment_gateway || 'Internal', amt: Number(r.amount),
        status: r.status === 'Pending' ? (r.tx_type === 'withdrawal' ? 'Needs Auth' : 'Pending') : r.status,
        _dbId: r.id
      }));
      PAY_TRXNS.splice(0, PAY_TRXNS.length, ...rows);
      renderPayTables();
    } finally { loading = false; }
  }
  window.vertexLoadLedger = loadLedger;
  const origTab = window.openPayTab;
  window.openPayTab = function () { const r = origTab.apply(this, arguments); loadLedger(); return r; };
  const origNav = window.navTo;
  window.navTo = function (t) { const r = origNav.apply(this, arguments); if (t === 'paymentView') loadLedger(); return r; };
  window.addEventListener('focus', () => { if (live()) loadLedger(); });
  const iv = setInterval(() => { if (live()) { clearInterval(iv); loadLedger(); } }, 800);
})();
