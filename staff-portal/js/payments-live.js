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
  // Who stands at the counter: the member, or a person the member allowed. Then the same payment goes through its own check.
  const postBy = (rep, args) => rep?.joint ? sbc().rpc('pay_joint', { p_signers: rep.joint, p_checked: true, ...args }) : rep ? sbc().rpc('pay_by_representative', { p_rep: rep.id, p_checked: true, ...args }) : post(args), at = rep => rep ? [rep.joint ? ['Signed by', rep.name] : ['At the counter', `${rep.name} for the member`]] : [];
  const key = p => p + '-' + Date.now() + '-' + Math.random().toString(36).slice(2, 8);
  const note = (m, bad) => { try { if (typeof showModuleNotice === 'function') return showModuleNotice(m); } catch (_) {} if (typeof showToast === 'function') showToast(m, !!bad); };
  const num = v => Number(String(v == null ? 0 : v).replace(/,/g, '')) || 0;
  const TYPE = { deposit: 'Deposit', withdrawal: 'Withdraw', transfer: 'Transfer', share_purchase: 'Share Purchase', share_refund: 'Shares Paid Back', fee: 'Fee', loan_disbursement: 'Loan Disbursement', loan_repayment: 'Loan Repayment', loan_interest: 'Loan Interest', savings_interest: 'Savings Interest', dividend: 'Dividend', reversal: 'Reversal' };
  const REVERSIBLE = ['Deposit', 'Withdraw', 'Transfer', 'Fee', 'Loan Repayment', 'Loan Interest', 'Savings Interest'];

  // ---- which account: the officer chooses it, the system never picks one of several ----
  // preview: [search box, question, what the person does there]
  const PICK = { depAcctPreview: ['depMem', 'Deposit into which account *'], wdAcctPreview: ['wdMem', 'Withdraw from which account *'], trSenderPreview: ['trFrom', 'From which account *'], trReceiverPreview: ['trTo', 'To which account *'] };
  const picked = {}, typed = {}, esc = v => window.vxKit.esc(v);
  const css = document.createElement('style');
  css.textContent = `.vx-accs{border:0;margin:0 0 10px;padding:0;min-width:0}.vx-accs legend{padding:0;margin-bottom:6px;font-size:12.5px;font-weight:700;color:var(--pri)}.vx-accs .vx-acc{display:flex;width:100%;box-sizing:border-box;text-transform:none;letter-spacing:0;font-weight:400;align-items:center;gap:10px;padding:10px 12px;margin-bottom:6px;border:1px solid rgba(21,79,75,.18);border-radius:10px;background:#fff;cursor:pointer;font-size:13px}
    .vx-acc:hover{border-color:var(--pri)}.vx-acc:has(input:checked){border-color:var(--pri);background:#EBF4F3;box-shadow:inset 0 0 0 1px var(--pri)}.vx-acc:has(input:focus-visible){outline:2px solid var(--acc);outline-offset:2px}.vx-acc.off{cursor:not-allowed;opacity:.6}.vx-accs .vx-acc input[type=radio]{appearance:auto;accent-color:var(--pri);margin:0;padding:0;flex:0 0 18px;width:18px;min-width:0;height:18px;min-height:0;box-shadow:none;outline:0}.vx-acc span{flex:1 1 0;min-width:0;overflow-wrap:anywhere}.vx-acc b{display:block;color:var(--ink)}.vx-acc small{color:var(--mut)}.vx-acc strong{white-space:nowrap;color:var(--pri)}
    .vx-accs p{margin:2px 0 0;font-size:12.5px;color:#B45309;font-weight:600}[data-acc-no].vx-can{cursor:pointer}[data-acc-no].vx-can:hover{border-color:var(--pri)!important}[data-acc-no].vx-on{border-color:var(--pri)!important;background:#EBF4F3!important;box-shadow:inset 0 0 0 1px var(--pri)}`;
  document.head.appendChild(css);
  const amount = v => typeof v === 'number' ? 'ETB ' + v.toLocaleString() : v;

  function drawAccounts(id) {
    const st = picked[id], field = document.getElementById(PICK[id][0])?.closest('.pay-field'); if (!field) return;
    let box = document.querySelector(`[data-accs="${id}"]`);
    if (!box) { box = document.createElement('fieldset'); box.className = 'vx-accs'; box.dataset.accs = id; field.after(box); box.addEventListener('change', e => choose(id, e.target.value)); }
    box.hidden = !st;
    const way = { wdAcctPreview: 'withdraw', trSenderPreview: 'transfer' }[id]; if (way) st ? window.vxKit.counter?.draw(id, way, st.obj._dbId, box, st.acc?.id) : window.vxKit.counter?.hide(id);
    if (!st) return;
    const open = st.list.filter(a => a.status === 'Verified');
    box.innerHTML = `<legend>${PICK[id][1]}</legend>` + st.list.map(a => { const off = a.status !== 'Verified'; return `<label class="vx-acc${off ? ' off' : ''}"><input type="radio" name="acc-${id}" value="${esc(a.id)}" ${off ? 'disabled' : ''} ${st.acc?.id === a.id ? 'checked' : ''}><span><b>${esc(a.category)}</b><small>${esc(a.account_number)}${off ? ', ' + esc(a.status) : ''}</small></span><strong>${esc(amount(a.balance))}</strong></label>`; }).join('')
      + (!open.length ? '<p>This customer has no active (Verified) account yet.</p>' : !st.acc ? '<p>Choose one of the accounts.</p>' : '');
    document.querySelectorAll(`#${id} [data-acc-no]`).forEach(r => { const a = st.list.find(x => x.account_number === r.dataset.accNo); r.classList.toggle('vx-can', a?.status === 'Verified'); r.classList.toggle('vx-on', !!a && st.acc?.id === a.id); });
  }
  function choose(id, accId) { const st = picked[id], a = st?.list.find(x => x.id === accId && x.status === 'Verified'); if (a) { st.acc = a; drawAccounts(id); } }
  // The accounts in the member card can be pressed too.
  document.addEventListener('click', e => {
    const r = e.target.closest('[data-acc-no].vx-can'), id = r && Object.keys(PICK).find(k => r.closest('#' + k)), a = id && picked[id]?.list.find(x => x.account_number === r.dataset.accNo);
    if (a) choose(id, a.id);
  });

  // ---- lookups: load the real accounts of the customer and their balances ----
  // Choosing a name from the list replaces what was typed, so a typed account number is kept for the choice.
  const origPick = window.selectPaySearchResult;
  window.selectPaySearchResult = function (inputId) { typed[inputId] = (document.getElementById(inputId)?.value || '').trim(); try { return origPick.apply(this, arguments); } finally { delete typed[inputId]; } };
  const origLookup = window.lookupPayAccount;
  let relooking = false;
  window.lookupPayAccount = function (inputId, previewId) {
    const r = origLookup.apply(this, arguments);
    if (relooking || !live() || !PICK[previewId]) return r;
    const obj = activeLookups[previewId], q = typed[inputId] || (document.getElementById(inputId)?.value || '').trim(), before = picked[previewId]?.obj === obj ? picked[previewId]?.acc : null;
    const st = picked[previewId] = obj ? { obj, list: null, acc: null } : null;
    const old = document.querySelector(`[data-accs="${previewId}"]`); if (old) old.hidden = true;
    if (!obj) return r;
    (async () => {
      const { data, error } = await sbc().from('accounts').select('id, account_number, status, category').eq('member_id', obj._dbId).neq('status', 'Closed').order('created_at');
      if (picked[previewId] !== st) return;
      if (error) return note('The accounts could not be loaded: ' + error.message, true);
      const list = data || [], bal = list.length ? (await sbc().rpc('account_balances', { p_ids: list.map(a => a.id) })).data || {} : {};
      if (picked[previewId] !== st) return;
      list.forEach(a => { a.balance = bal[a.id] ? Number(bal[a.id].balance) : HIDDEN; const own = (obj.accounts || []).find(x => x.no === a.account_number); if (own) own.balance = a.balance; });
      st.list = list;
      const open = list.filter(a => a.status === 'Verified');
      // Known without asking: the only account, the account number that was typed, or the choice made a moment ago for the same customer.
      st.acc = open.length === 1 ? open[0] : open.find(a => a.account_number === q) || open.find(a => a.id === before?.id) || null;
      setTotal(obj, open[0]?.balance);
      if (!open.length) note('This customer has no active (Verified) account yet. Create and approve one under Member Management.');
      relooking = true; try { origLookup.call(window, inputId, previewId); } finally { relooking = false; }
      activeLookups[previewId] = obj; drawAccounts(previewId);
    })();
    return r;
  };

  // The preview shows all accounts of the member together; posting uses the balance of the one account.
  function setTotal(obj, one) {
    const list = (obj.accounts || []).map(a => a.balance);
    obj.totalBalance = obj.bal = !list.length ? one : list.some(v => typeof v !== 'number') ? HIDDEN : list.reduce((a, b) => a + b, 0);
  }
  async function freshBalance(st) {
    const now = st.acc.balance = await balanceOf(st.acc.id), own = (st.obj.accounts || []).find(a => a.no === st.acc.account_number);
    if (own) own.balance = now;
    setTotal(st.obj, now);
    return now;
  }
  const who = o => `${o.name} (${o.id})`;
  const accName = a => `${a.account_number}, ${a.category}`, after = (v, n) => typeof v === 'number' ? 'ETB ' + (Math.round((v + n) * 100) / 100).toLocaleString() : null;
  // The chosen customer and account of a form, or null after saying what is missing.
  function needAccount(id, whom = 'account') {
    const st = picked[id];
    if (!st) { note('Please enter Account Number and click Lookup first'); return null; }
    if (!st.list) { note('The accounts are still loading. Try again in a moment.'); return null; }
    if (!st.acc) {
      note(st.list.some(a => a.status === 'Verified') ? `Choose the ${whom} first` : 'This customer has no active (Verified) account.', true);
      const box = document.querySelector(`[data-accs="${id}"]`); box?.scrollIntoView({ block: 'center', behavior: 'smooth' }); box?.querySelector('input:not(:disabled)')?.focus({ preventScroll: true });
      return null;
    }
    return st;
  }

  // ---- the receipt of a finished payment ----
  const receipt = ref => window.vxReceipt.open(ref).catch(e => note('The receipt could not be opened: ' + e.message, true));
  window.vxShowReceipt = receipt;

  // ---- posting ----
  // What the overdraft must give: 0 when the balance is enough, null when it cannot give it. The database counts reserved money too and has the last word.
  const overdraft = async (acc, amt, prev) => { if (!(amt > prev)) return 0; const r = await sbc().rpc('overdraft_room', { p_account: acc.id }); return !r.error && Number(r.data) >= amt - prev ? amt - prev : null; };
  const etbText = v => typeof v === 'number' ? 'ETB ' + v.toLocaleString() : v, etbOf = n => 'ETB ' + Number(n).toLocaleString(), askFirst = (title, list, yes, text) => window.vxKit.sure(title, { list, yes, text });
  window.submitPayAction = async function (type, isApproved) {
    if (!live()) return note('Sign in first. Nothing was saved.');
    if (type === 'Deposit') {
      const st = needAccount('depAcctPreview'); if (!st) return;
      const o = st.obj, acc = st.acc;
      const amt = parseFloat(document.getElementById('depAmt')?.value) || 0;
      if (amt <= 0) return note('Enter a valid deposit amount');
      const ch = document.getElementById('depCh')?.value || 'Cash';
      const gref = document.getElementById('depRef')?.value.trim() || null;
      if (!gref && window.vxOrg?.reference_required) return note('Enter the reference number');
      const prev = await freshBalance(st);
      if (!await askFirst('Record this deposit?', [['Member', who(o)], ['Into account', accName(acc)], ['Amount', etbOf(amt)], ['Paid with', ch], ['Balance now', etbText(prev)], ['Balance after', after(prev, amt)], ['Reference', gref], ['Description', text('depDesc')]], 'Record deposit')) return;
      const { data, error } = await post({ p_type: 'deposit', p_key: key('dep'), p_account_id: acc.id, p_amount: amt, p_gateway: gw(ch), p_gateway_ref: gref, p_note: text('depDesc') });
      if (error) return note('Deposit failed: ' + error.message, true);
      const ref = data.tx_ref, waits = data.status === 'Pending', status = waits ? 'Needs Auth' : 'Completed', more = { gref, note: data.narration };
      const next = await freshBalance(st);
      PAY_TRXNS.unshift({ ref, type: 'Deposit', member: who(o), ch: gw(ch), amt, status, _dbId: data.id, ...more });
      renderPayTables(); lookupPayAccount('depMem', 'depAcctPreview');
      if (gref) document.getElementById('depRef').value = '';
      if (document.getElementById('depDesc')) document.getElementById('depDesc').value = '';
      note(waits ? `Deposit ${ref} waits for approval under Authorize Trxns. The balance has not changed yet.` : `Deposit (${ref}): Completed`);
      return showPayReceipt({ ref, type: 'Deposit', member: `${who(o)}, account ${accName(acc)}`, ch: gw(ch), amt, status, prevBal: prev, newBal: next, ...more });
    }
    if (type === 'Withdraw') {
      const st = needAccount('wdAcctPreview'); if (!st) return;
      const o = st.obj, acc = st.acc, rep = window.vxKit.counter?.who('wdAcctPreview'); if (typeof rep === 'string') return note(rep, true);
      const amt = parseFloat(document.getElementById('wdAmt')?.value) || 0;
      if (amt <= 0) return note('Enter a valid withdrawal amount');
      const ch = document.getElementById('wdCh')?.value || 'Cash';
      const gref = document.getElementById('wdRef')?.value.trim() || null;
      if (!gref && window.vxOrg?.reference_required) return note('Enter the reference number');
      const prev = await freshBalance(st);
      const od = await overdraft(acc, amt, prev); if (od === null) return note(`Insufficient balance (Available: ETB ${prev.toLocaleString()})`);
      if (!await askFirst('Request this withdrawal?', [['Member', who(o)], ...at(rep), ['From account', accName(acc)], ['Amount', etbOf(amt)], ['Paid with', ch], ['Balance now', etbText(prev)], ...(od ? [['From the overdraft', `About ${etbOf(od)}`]] : []), ['Balance after', after(prev, od ? -prev : -amt)], ['Reference', gref], ['Description', text('wdDesc')]], 'Send request', 'Another officer must authorize it before the money is paid.')) return;
      const { data, error } = await postBy(rep, { p_type: 'withdrawal', p_key: key('wd'), p_account_id: acc.id, p_amount: amt, p_gateway: gw(ch), p_gateway_ref: gref, p_note: text('wdDesc') });
      if (error) return note('Withdrawal request failed: ' + error.message, true);
      if (rep) window.vxKit.counter.clear('wdAcctPreview');
      const t = { ref: data.tx_ref, type: 'Withdraw', member: who(o), ch: gw(ch), amt, status: 'Needs Auth', _dbId: data.id, gref, note: data.narration };
      PAY_TRXNS.unshift(t);
      pendingWdTrxn = { ...t, member: `${who(o)}, account ${accName(acc)}`, prevBal: prev, newBal: prev };
      const btn = document.getElementById('btnWdRequest');
      if (btn) { btn.disabled = true; btn.textContent = 'Waiting for approval under Authorize Trxns'; btn.style.background = '#F59E0B'; btn.style.color = '#fff'; }
      renderPayTables();
      if (gref) document.getElementById('wdRef').value = '';
      note(`Withdrawal ${t.ref} sent for authorization`);
      return showPayReceipt({ ...t, member: `${who(o)}, account ${accName(acc)}`, prevBal: prev, newBal: prev });
    }
    // Transfer
    const from = needAccount('trSenderPreview', 'account of the sender'); if (!from) return;
    const to = needAccount('trReceiverPreview', 'account of the receiver'); if (!to) return;
    const s = from.obj, r = to.obj, rep = window.vxKit.counter?.who('trSenderPreview'); if (typeof rep === 'string') return note(rep, true);
    if (from.acc.id === to.acc.id) return note('Sender and receiver accounts must be different');
    const amt = parseFloat(document.getElementById('trAmt')?.value) || 0;
    if (amt <= 0) return note('Enter a valid transfer amount');
    const prev = await freshBalance(from);
    const od = await overdraft(from.acc, amt, prev); if (od === null) return note('Insufficient sender balance');
    if (!await askFirst('Transfer this money?', [['From', who(s)], ...at(rep), ['From account', accName(from.acc)], ['To', who(r)], ['To account', accName(to.acc)], ['Amount', etbOf(amt)], ...(od ? [['From the overdraft', `About ${etbOf(od)}`]] : []), ['Sender balance after', after(prev, od ? -prev : -amt)], ['Description', text('trNote')]], 'Transfer now', 'The money moves at once.')) return;
    const { data, error } = await postBy(rep, { p_type: 'transfer', p_key: key('trf'), p_account_id: from.acc.id, p_to_account_id: to.acc.id, p_amount: amt, p_note: text('trNote') });
    if (error) return note('Transfer failed: ' + error.message, true);
    if (rep) window.vxKit.counter.clear('trSenderPreview');
    const ref = data.tx_ref;
    const next = await freshBalance(from); await freshBalance(to);
    const member = `${who(s)} → ${who(r)}`;
    PAY_TRXNS.unshift({ ref, type: 'Transfer', member, ch: 'Internal', amt, status: 'Completed', _dbId: data.id, note: data.narration });
    renderPayTables(); lookupPayAccount('trFrom', 'trSenderPreview'); lookupPayAccount('trTo', 'trReceiverPreview');
    note(`Transfer (${ref}): Completed`);
    showPayReceipt({ ref, type: 'Transfer', member: `${who(s)}, account ${accName(from.acc)} → ${who(r)}, account ${accName(to.acc)}`, ch: 'Internal', amt, status: 'Completed', prevBal: prev, newBal: next, note: data.narration });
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
