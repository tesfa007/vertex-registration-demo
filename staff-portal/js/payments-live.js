// Transaction module -> Supabase. Deposits, withdrawal requests (maker-checker), authorization and
// transfers go through server-side functions; the ledger list is loaded from the database.
(function () {
  'use strict';
  const GATEWAYS = ['Telebirr SuperApp', 'CBE Birr', 'AwashBirr', 'Dashen Amole', 'Chapa Gateway', 'Cash', 'Internal', 'Bank Transfer'];
  const sbc = () => window.vertexSupabase;
  const live = () => !!(sbc() && window.vertexAuthProfile);
  const gw = v => GATEWAYS.includes(v) ? v : ([[/internal/i, 'Internal'], [/telebirr/i, 'Telebirr SuperApp'], [/transfer/i, 'Bank Transfer'], [/awash/i, 'AwashBirr']].find(x => x[0].test(v || '')) || [0, 'Cash'])[1];
  // Balances come from the server only for people who may see them. Everyone else sees "Hidden".
  const HIDDEN = 'Hidden';
  async function balanceOf(id) {
    const { data } = await sbc().rpc('account_balances', { p_ids: [id] });
    return data && data[id] ? Number(data[id].balance) : HIDDEN;
  }
  const text = id => (document.getElementById(id)?.value || '').trim() || null;
  const post = args => sbc().rpc('record_transaction', args);
  const key = p => p + '-' + Date.now() + '-' + Math.random().toString(36).slice(2, 8);
  const note = (m, bad) => { try { if (typeof showModuleNotice === 'function') return showModuleNotice(m); } catch (_) {} if (typeof showToast === 'function') showToast(m, !!bad); };
  const num = v => Number(String(v == null ? 0 : v).replace(/,/g, '')) || 0;
  const TYPE = { deposit: 'Deposit', withdrawal: 'Withdraw', transfer: 'Transfer', share_purchase: 'Share Purchase', share_refund: 'Shares Paid Back', fee: 'Fee', loan_disbursement: 'Loan Disbursement', loan_repayment: 'Loan Repayment', loan_interest: 'Loan Interest', savings_interest: 'Savings Interest', dividend: 'Dividend', reversal: 'Reversal' };
  const REVERSIBLE = ['Deposit', 'Withdraw', 'Transfer', 'Fee', 'Loan Repayment', 'Loan Interest', 'Savings Interest'];

  async function loadAccountFor(cust) {
    const { data, error } = await sbc().from('accounts').select('id, account_number, status, category').eq('member_id', cust._dbId).order('created_at');
    if (error) return null;
    const rows = data || [];
    const acc = rows.find(a => a.status === 'Verified') || null;
    if (acc) acc.balance = await balanceOf(acc.id);
    return acc;
  }

  // ---- lookups: bind the selected customer to a real, active account and its real balance ----
  const origLookup = window.lookupPayAccount;
  let relooking = false;
  window.lookupPayAccount = function (inputId, previewId) {
    const r = origLookup.apply(this, arguments);
    if (relooking || !live()) return r;
    const obj = activeLookups[previewId];
    if (!obj) return r;
        loadAccountFor(obj).then(acc => {
      if (activeLookups[previewId] !== obj) return;
      obj._acc = acc;
      if (!acc) { note('This customer has no active (Verified) account yet. Create and approve one under Member Management.'); return; }
      const own = (obj.accounts || []).find(a => a.no === acc.account_number);
      if (own) own.balance = acc.balance;
      setTotal(obj, acc.balance);
      relooking = true; try { origLookup.call(window, inputId, previewId); } finally { relooking = false; }
      activeLookups[previewId] = obj;
    });
    return r;
  };

  // The preview shows all accounts of the member together; posting uses the balance of the one account.
  function setTotal(obj, one) {
    const list = (obj.accounts || []).map(a => a.balance);
    obj.totalBalance = obj.bal = !list.length ? one : list.some(v => typeof v !== 'number') ? HIDDEN : list.reduce((a, b) => a + b, 0);
  }
  async function freshBalance(obj) {
    const now = await balanceOf(obj._acc.id), own = (obj.accounts || []).find(a => a.no === obj._acc.account_number);
    if (own) own.balance = now;
    setTotal(obj, now);
    return now;
  }
  const who = o => `${o.name} (${o.id})`;
  function needAccount(o) {
    if (!o) { note('Please enter Account Number and click Lookup first'); return false; }
    if (o._acc === undefined) { note('The account is still loading. Try again in a moment.'); return false; }
    if (!o._acc) { note('This customer has no active (Verified) account.'); return false; }
    return true;
  }

  // ---- the receipt of a finished payment ----
  const receipt = ref => window.vxReceipt.open(ref).catch(e => note('The receipt could not be opened: ' + e.message, true));
  window.vxShowReceipt = receipt;

  // ---- posting ----
  const etbOf = n => 'ETB ' + Number(n).toLocaleString(), askFirst = (title, list, yes, text) => window.vxKit.sure(title, { list, yes, text });
  window.submitPayAction = async function (type, isApproved) {
    if (!live()) return note('Sign in first. Nothing was saved.');
    if (type === 'Deposit') {
      const o = activeLookups.depAcctPreview;
      if (!needAccount(o)) return;
      const amt = parseFloat(document.getElementById('depAmt')?.value) || 0;
      if (amt <= 0) return note('Enter a valid deposit amount');
      const ch = document.getElementById('depCh')?.value || 'Cash';
      const gref = document.getElementById('depRef')?.value.trim() || null;
      if (!gref && window.vxOrg?.reference_required) return note('Enter the reference number');
      if (!await askFirst('Record this deposit?', [['Member', who(o)], ['Account', o._acc.account_number], ['Amount', etbOf(amt)], ['Paid with', ch], ['Reference', gref]], 'Record deposit')) return;
      const prev = await freshBalance(o);
      const { data, error } = await post({ p_type: 'deposit', p_key: key('dep'), p_account_id: o._acc.id, p_amount: amt, p_gateway: gw(ch), p_gateway_ref: gref, p_note: text('depDesc') });
      if (error) return note('Deposit failed: ' + error.message, true);
      const ref = data.tx_ref, waits = data.status === 'Pending', status = waits ? 'Needs Auth' : 'Completed', more = { gref, note: data.narration };
      const next = await freshBalance(o);
      PAY_TRXNS.unshift({ ref, type: 'Deposit', member: who(o), ch: gw(ch), amt, status, _dbId: data.id, ...more });
      renderPayTables(); lookupPayAccount('depMem', 'depAcctPreview');
      if (gref) document.getElementById('depRef').value = '';
      if (document.getElementById('depDesc')) document.getElementById('depDesc').value = '';
      note(waits ? `Deposit ${ref} waits for approval under Authorize Trxns. The balance has not changed yet.` : `Deposit (${ref}): Completed`);
      return showPayReceipt({ ref, type: 'Deposit', member: who(o), ch: gw(ch), amt, status, prevBal: prev, newBal: next, ...more });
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
      if (!await askFirst('Request this withdrawal?', [['Member', who(o)], ['Account', o._acc.account_number], ['Amount', etbOf(amt)], ['Balance now', etbOf(prev)], ['Paid with', ch], ['Reference', gref]], 'Send request', 'Another officer must authorize it before the money is paid.')) return;
      const { data, error } = await post({ p_type: 'withdrawal', p_key: key('wd'), p_account_id: o._acc.id, p_amount: amt, p_gateway: gw(ch), p_gateway_ref: gref, p_note: text('wdDesc') });
      if (error) return note('Withdrawal request failed: ' + error.message, true);
      const t = { ref: data.tx_ref, type: 'Withdraw', member: who(o), ch: gw(ch), amt, status: 'Needs Auth', _dbId: data.id, gref, note: data.narration };
      PAY_TRXNS.unshift(t);
      pendingWdTrxn = { ...t, prevBal: prev, newBal: prev };
      const btn = document.getElementById('btnWdRequest');
      if (btn) { btn.disabled = true; btn.textContent = 'Waiting for approval under Authorize Trxns'; btn.style.background = '#F59E0B'; btn.style.color = '#fff'; }
      renderPayTables();
      if (gref) document.getElementById('wdRef').value = '';
      note(`Withdrawal ${t.ref} sent for authorization`);
      return showPayReceipt({ ...t, prevBal: prev, newBal: prev });
    }
    // Transfer
    const s = activeLookups.trSenderPreview, r = activeLookups.trReceiverPreview;
    if (!needAccount(s) || !needAccount(r)) return;
    if (s._acc.id === r._acc.id) return note('Sender and receiver accounts must be different');
    const amt = parseFloat(document.getElementById('trAmt')?.value) || 0;
    if (amt <= 0) return note('Enter a valid transfer amount');
    const prev = await freshBalance(s);
    if (amt > prev) return note('Insufficient sender balance');
    if (!await askFirst('Transfer this money?', [['From', who(s)], ['From account', s._acc.account_number], ['To', who(r)], ['To account', r._acc.account_number], ['Amount', etbOf(amt)]], 'Transfer now', 'The money moves at once.')) return;
    const { data, error } = await post({ p_type: 'transfer', p_key: key('trf'), p_account_id: s._acc.id, p_to_account_id: r._acc.id, p_amount: amt, p_note: text('trNote') });
    if (error) return note('Transfer failed: ' + error.message, true);
    const ref = data.tx_ref;
    const next = await freshBalance(s); await freshBalance(r);
    const member = `${who(s)} → ${who(r)}`;
    PAY_TRXNS.unshift({ ref, type: 'Transfer', member, ch: 'Internal', amt, status: 'Completed', _dbId: data.id, note: data.narration });
    renderPayTables(); lookupPayAccount('trFrom', 'trSenderPreview'); lookupPayAccount('trTo', 'trReceiverPreview');
    note(`Transfer (${ref}): Completed`);
    showPayReceipt({ ref, type: 'Transfer', member, ch: 'Internal', amt, status: 'Completed', prevBal: prev, newBal: next, note: data.narration });
  };

  // ---- authorize / reject (checker) ----
  window.authorizePayTrxn = async function (ref, approve) {
    const t = PAY_TRXNS.find(x => x.ref === ref);
    if (!live() || !t) return note('Reload the page and try again. Nothing was saved.');
    const said = await window.vxKit.sure(approve ? 'Authorize this transaction?' : 'Refuse this transaction?', {
      list: [['Reference', t.ref], ['Type', t.type], ['Member', t.member], ['Amount', 'ETB ' + Number(t.amt).toLocaleString()], ['Channel', t.ch]],
      text: approve ? 'The money is booked at once.' : 'Nothing is booked.', yes: approve ? 'Yes, authorize' : 'Refuse', red: !approve, reason: approve ? undefined : 'The person who entered it reads this.'
    });
    if (!said) return;
    const reason = approve ? null : said.note;
    const { error } = await sbc().rpc('review_pending_transaction', { p_tx_id: t._dbId, p_decision: approve ? 'approve' : 'reject', p_reason: reason });
    if (error) return note(error.message, true);
    t.status = approve ? 'Completed' : 'Rejected';
    renderPayTables();
    note(`${ref} ${approve ? 'Authorized & Posted' : 'Rejected'}`);
    if (typeof window.vertexFinanceOps?.refresh === 'function') window.vertexFinanceOps.refresh();
    if (t.type === 'Reversal') return loadLedger();
    if (pendingWdTrxn && pendingWdTrxn.ref === ref) {
      if (approve) {
        pendingWdTrxn.status = 'Completed';
        const btn = document.getElementById('btnWdRequest');
        if (btn) { btn.disabled = false; btn.textContent = 'Authorized: Print Receipt'; btn.style.background = 'var(--acc)'; btn.style.color = '#fff'; btn.onclick = printAuthorizedWd; }
      } else resetWdBtn();
    }
    if (approve) showPayReceipt({ ref: t.ref, type: t.type, member: t.member, ch: t.ch, amt: t.amt, status: 'Completed', prevBal: 0, newBal: 0, gref: t.gref, note: t.note });
  };

  // ---- ask to reverse a posted transaction; another person approves it under Authorize Trxns ----
  function askReversal(t) {
    const { dialog, esc } = window.vxKit;
    dialog('Reverse ' + t.ref, `<div class="as-kv"><div><span>Transaction</span>${esc(t.type)}</div><div><span>Amount</span>ETB ${esc(t.amt.toLocaleString())}</div><div><span>Member</span>${esc(t.member)}</div></div>
      <label style="display:grid;gap:4px;margin-top:14px;font-size:13px;font-weight:600">Reason<input class="pay-input" name="reason" required minlength="5" maxlength="150" placeholder="For example: wrong amount entered"></label>
      <p class="as-sub">Another person must approve it. The money moves only then. The original transaction stays in the list, marked as reversed.</p>`, {
      save: 'Send for approval', onSave: async (_, f) => {
        const { data, error } = await sbc().rpc('request_reversal', { p_tx: t._dbId, p_reason: f.get('reason') });
        if (error) throw new Error(error.message);
        note(`Reversal ${data.tx_ref} waits for approval under Authorize Trxns. The balance has not changed yet.`); loadLedger();
      }
    });
  }

  // ---- show the description under the customer in the lists ----
  const origTables = window.renderPayTables;
  window.renderPayTables = function () {
    const r = origTables.apply(this, arguments);
    document.querySelectorAll('#payTrxnsTbody tr, #payAuthTbody tr').forEach(tr => {
      const t = tr.cells[2] && PAY_TRXNS.find(x => x._dbId && x.ref === tr.cells[0].textContent.trim());
      if (!t) return;
      if (['Completed', 'Reversed', 'Reversal waiting'].includes(t.status) && tr.cells.length === 6) {
        const p = document.createElement('button'); p.type = 'button'; p.className = 'btn-table-action'; p.style.marginLeft = '8px'; p.textContent = 'Receipt'; p.onclick = () => receipt(t.ref); tr.cells[5].append(p);
      }
      if (t.status === 'Completed' && tr.cells.length === 6 && REVERSIBLE.includes(t.type) && window.vxAccess?.permissions?.includes('finance.reverse')) {
        const b = document.createElement('button'); b.type = 'button'; b.className = 'btn-table-action'; b.style.marginLeft = '8px'; b.textContent = 'Reverse'; b.onclick = () => askReversal(t); tr.cells[5].append(b);
      }
      if (!t.note) return;
      const d = document.createElement('div'); d.style.cssText = 'font-size:11.5px;color:var(--mut)'; d.textContent = t.note + (t.gref ? ', ref. ' + t.gref : '');
      tr.cells[2].append(d);
    });
    return r;
  };

  // ---- ledger list from the database ----
  let loading = false;
  async function loadLedger() {
    if (!live() || loading) return;
    loading = true;
    try {
      const list = () => sbc().from('transactions')
        .select('id, tx_ref, tx_type, amount, payment_gateway, gateway_ref, narration, status, created_at, maker_id, members(full_name, member_number), accounts(account_number), branches(name)')
        .order('created_at', { ascending: false });
      // Waiting transactions are always loaded, however old they are.
      const [{ data, error }, wait, names, undone] = await Promise.all([list().limit(300), list().eq('status', 'Pending').limit(1000), sbc().rpc('staff_names').then(r => r.data || {}),
        sbc().from('transactions').select('reverses, status').eq('tx_type', 'reversal').neq('status', 'Rejected').order('created_at', { ascending: false }).limit(1000).then(r => r.data || [])]);
      const back = Object.fromEntries(undone.map(r => [r.reverses, r.status === 'Completed' ? 'Reversed' : 'Reversal waiting']));
      if (error || wait.error) return note('Could not load transactions: ' + (error || wait.error).message, true);
      const seen = new Set(data.map(r => r.id));
      const rows = [...data, ...wait.data.filter(r => !seen.has(r.id))].map(r => ({
        ref: r.tx_ref, type: TYPE[r.tx_type] || r.tx_type,
        member: `${r.members?.full_name || 'Member'} (${r.members?.member_number || r.accounts?.account_number || ''})`,
        ch: r.payment_gateway || 'Internal', amt: Number(r.amount),
        status: r.status === 'Pending' ? (['withdrawal', 'deposit', 'reversal'].includes(r.tx_type) ? 'Needs Auth' : 'Pending') : r.status === 'Completed' && back[r.id] || r.status,
        _dbId: r.id, gref: r.gateway_ref, note: r.narration, at: r.created_at, branch: r.branches?.name, maker: names[r.maker_id], auto: !r.maker_id
      }));
      PAY_TRXNS.splice(0, PAY_TRXNS.length, ...rows);
      renderPayTables();
      window.vxRefreshBadges?.();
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
