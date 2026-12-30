// The member's pages with the real account: fills appState from my_account() and draws the pages.
// Load after customer-account.js. The windows and buttons themselves are in js/app/06-main.js.
(function () {
  'use strict';
  const $ = id => document.getElementById(id), A = window.vxApp, { esc, etb, day, text, rpc } = A;
  const OPEN = 'Verified', ic = (n, s) => `<svg class="vi" width="${s}" height="${s}" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-${n}"/></svg>`;
  const KYC = { pending: 'ID check waiting', kyc_waiting: 'ID check waiting', verified: 'Verified member', rejected: 'ID not accepted' };
  const KIND = { deposit: ['Deposit', 'savings'], withdrawal: ['Withdrawal', 'savings'], fee: ['Fee', 'fee'], reversal: ['Correction', 'savings'], loan_interest: ['Loan interest', 'loans'], savings_interest: ['Savings interest', 'savings'],
    dividend: ['Dividend', 'shares'], share_purchase: ['Shares bought', 'shares'], share_refund: ['Shares paid back', 'shares'], loan_disbursement: ['Loan received', 'loans'], loan_repayment: ['Loan repayment', 'loans'] };
  const FOR = { savings: ['Payment to savings', 'savings'], shares: ['Payment for shares', 'shares'], loan: ['Loan payment', 'loans'], registration: ['First payment', 'savings'] };
  const pct = r => +Number(r || 0).toFixed(2) + '%', sum = (l, f) => l.reduce((n, x) => n + Number(f(x) || 0), 0);

  /* ---------- a small window with one message ---------- */
  function tell(title, body, action) {
    $('vxTell')?.remove();
    const s = document.createElement('div'); s.id = 'vxTell'; s.setAttribute('role', 'dialog'); s.setAttribute('aria-label', title);
    s.style.cssText = 'position:absolute;inset:0;background:rgba(18,34,20,0.45);z-index:270;display:flex;align-items:flex-end;justify-content:center';
    s.innerHTML = `<div class="vxr-panel"><div class="vxr-handle"></div><div class="vxr-head"><div><b class="vxr-title">${esc(title)}</b></div><button type="button" class="sheet-circle-btn" aria-label="Close" data-x>${ic('close', 14)}</button></div>
      <p style="margin:0 0 16px;font-size:14px;line-height:1.5;white-space:pre-line">${esc(body)}</p><button type="button" class="vxr-pay" data-go>${esc(action ? action[0] : 'OK')}</button></div>`;
    s.onclick = e => { const go = e.target.closest('[data-go]'); if (e.target === s || go || e.target.closest('[data-x]')) s.remove(); if (go && action) action[1](); };
    $('phoneStage').appendChild(s);
  }
  // Messages are part of the member pages. Before that, the way to them is to log in.
  const branch = ['Write to my branch', () => appState.currentPane === 'stepDashboard' ? vxOpenChat() : tell('Log in first', 'Members write to their branch after they log in. You can also call or visit the branch.')];
  const later = what => tell(what, 'This is not open yet. Your branch can help you with it.', branch);

  /* ---------- payments ---------- */
  function cannotPay(target) {
    const d = A.data; if (!d?.member) return ['Log in first', 'Please log in to your account.'];
    // With the switch in Admin the first money that comes in opens the membership and the account.
    const auto = A.settings().auto && d.member.kyc !== 'rejected' && (d.member.kind || 'individual') === 'individual';
    if (d.member.kyc !== 'verified' && !auto) return ['ID check first', `${d.member.branch} checks your ID before you can pay in. Bring your ID to the branch if you did not do that yet.`];
    if (!A.settings().payment_accounts.length && !A.settings().direct_pay) return ['Pay at your branch', 'Paying in from the app is not open yet. Please pay at your branch.'];
    if (!d.accounts.some(a => a.status === OPEN) && !auto) return ['No savings account yet', 'Your branch opens your savings account first. After that you can pay in here.', branch];
    if (target === 'savings' && !appState.member.accountId && !(auto && !d.accounts.some(a => a.status === OPEN))) return ['Not possible for this account', 'You cannot pay into this account at the moment. Please ask your branch.', branch];
  }
  const banks = () => [...document.querySelectorAll('#depositGatewayGrid .gateway-opt:not(.vx-off)')].map(b => {
    const code = b.getAttribute('onclick').match(/'(\w+)', this\)/)[1], v = VERTEX_BANK_ACCOUNTS[code] || { name: A.payName(code), acc: code === 'CH' ? 'Chapa checkout' : '' }; return { code, name: v.name, acc: v.acc, short: b.textContent.trim(), logo: b.querySelector('img')?.outerHTML || '' };
  });

  /* ---------- the figures ---------- */
  function read() {
    const { member: m, name, email, accounts, shares, loans, saving, notices, transactions } = A.data, st = A.settings() || {}, d = appState.dashboard;
    const open = accounts.filter(a => a.status !== 'Closed'), main = open.find(a => /compulsory/i.test(a.category)) || open.find(a => !a.matures) || open[0], own = shares.filter(s => s.status === OPEN), active = loans.filter(l => l.status === 'Active');
    d.savingsBalance = Number(main?.balance || 0); d.savingsTotal = sum(open, a => a.balance); d.sharesCount = sum(own, s => s.count); d.sharesTotal = sum(own, s => s.total);
    d.sharePrice = Number(st.share_price) || (d.sharesCount ? d.sharesTotal / d.sharesCount : 0); d.loanBalance = sum(active, l => l.outstanding);
    if (d.activeSavingsId && !open.some(a => a.number === d.activeSavingsId)) d.activeSavingsId = null;
    Object.assign(appState.member, { fullName: name, email, memberNumber: m.number, phone: m.phone, state: m.id_sent ? 'ID check waiting' : m.id_waiting ? 'ID check to do' : KYC[m.kyc] || m.kyc, accountNumber: main?.number || '', accountId: main?.status === OPEN && !main.matures ? main.id : null,
      savingRate: Number(main?.rate || 0), monthlySavings: Number(saving?.monthly || 0), behind: Number(saving?.behind || 0),
      savingLine: !main ? 'No savings account yet' : Number(saving?.behind) ? `${etb(saving.behind, 0)} monthly saving to pay` : saving ? 'Monthly saving is up to date' : pct(main.rate) + ' a year' });
    const state = a => a.status === OPEN ? 'Active' : a.status === 'New' || a.status === 'Pending' ? 'Waiting' : a.status;
    CUSTOM_SAVING_ACCOUNTS.splice(0, Infinity, ...open.filter(a => a !== main).map(a => ({ id: a.number, uid: a.id, name: a.category, rate: pct(a.rate) + ' a year', rateShort: pct(a.rate), balance: Number(a.balance), status: state(a), canPay: a.status === OPEN && !a.matures,
      note: a.matures ? `Locked until ${day(a.matures + 'T12:00:00')}` : Number(a.reserved) ? `Reserved: ${etb(a.reserved)}` : '' })));
    const LOAN = { Active: 'Active', Closed: 'Paid off', Approved: 'Approved', Pending: 'Pending Review' };
    MOBILE_USER_LOANS.splice(0, Infinity, ...loans.map(l => {
      const extra = l.status === 'Active' ? Number(l.interest_due) + Number(l.penalty_due) : 0, paid = ['Active', 'Closed'].includes(l.status) ? Number(l.principal) - Number(l.outstanding) : 0;
      return { id: l.number, uid: l.id, asks: l.status === 'Pending' && l.product !== 'Instant Credit', purpose: l.product, loaned: Number(l.principal), interest: extra, paid, toCome: Number(l.to_come || 0), overdue: Number(l.overdue || 0), due: Number(l.overdue || 0) || extra, dueDate: l.next_due, stage: l.stage, note: l.note, months: l.months, status: l.status === 'Approved' && l.stage === 'manager' ? LOAN.Pending : LOAN[l.status] || 'Not accepted' };
    }));
    // Payments that Vertex still checks, or did not accept, stand above the posted transactions.
    d.transactions = notices.filter(n => n.status !== 'accepted').map((n, i) => ({ id: 'P-' + n.reference + '-' + i, ref: n.reference, title: FOR[n.purpose]?.[0] || 'Payment', category: FOR[n.purpose]?.[1] || 'savings', amount: Number(n.amount), at: n.at, time: day(n.at, true), positive: true,
      method: A.payName(n.provider), account: 'Vertex SACCO', status: n.status === 'waiting' ? 'Vertex checks it' : 'Not accepted', reason: n.reason }))
      .concat(transactions.map(t => ({ id: t.ref, ref: t.ref, receipt: true, title: t.type === 'transfer' ? (t.into ? 'Transfer received' : 'Transfer sent') : (KIND[t.type] || [t.type])[0], category: (KIND[t.type] || [0, 'savings'])[1], type: t.type, amount: Number(t.amount), at: t.at, time: day(t.at, true),
        positive: t.into, method: t.channel || 'Internal', account: t.account, status: t.status === 'Pending' ? 'Waiting for approval' : t.status })));
    return { m, main, open, own, active, saving, state };
  }

  function paint() {
    if (!A.data?.member) return;
    const { m, main, open, active, saving, state } = read(), d = appState.dashboard, me = appState.member, words = me.fullName.trim().split(/\s+/), first = words[0] || 'Member', letter = first[0]?.toUpperCase() || '';
    const hour = +new Date().toLocaleString('en-GB', { timeZone: 'Africa/Addis_Ababa', hour: '2-digit', hour12: false });
    text('dashGreetingTime', hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening'); text('dashGreetingName', first); text('dashAvatarInitial', letter); text('profAvatarInitial', letter);
    A.hide(document.querySelector('.sacco-verified-glyph'), m.kyc !== 'verified' || m.id_waiting);
    if (!photoOf) $('phoneStage').style.setProperty('--vx-me', `url("data:image/svg+xml;utf8,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 96"><rect width="96" height="96" fill="#79FB8F"/><text x="48" y="64" text-anchor="middle" font-family="sans-serif" font-size="44" font-weight="700" fill="#0A140B">${esc(letter)}</text></svg>`)}")`);
    window.vxLook?.(m.number);

    // Accounts
    A.hide('accMainCard', !main); text('accMainName', main ? main.category : ''); text('accMainRate', main ? `${pct(main.rate)} a year • ${main.number}` : ''); text('accMainState', main ? state(main) : '');
    text('accPledgeLbl', saving ? 'Monthly saving' : ''); text('accMonthlyPledge', saving ? `${etb(saving.monthly, 0)}${me.behind ? ` · ${etb(me.behind, 0)} to pay` : ''}` : '');
    const waiting = sum(A.data.shares.filter(s => ['New', 'Pending'].includes(s.status) && s.count > 0), s => s.count);
    text('accShareRate', waiting ? `${waiting} more waiting for approval` : `${etb(d.sharePrice, 0)} per share`); text('accShareCount', d.sharesCount.toLocaleString());
    const div = A.data.transactions.filter(t => t.type === 'dividend' && t.status === 'Completed'); text('accDividends', etb(sum(div, t => t.amount)));
    text('divTotal', etb(sum(div, t => t.amount))); text('divLast', div[0] ? `Last one on ${day(div[0].at)}` : 'Vertex decides the dividend each year');
    text('accEmergencyVal', etb(sum(open.filter(x => /volunt/i.test(x.category)), x => x.balance)));
    renderCustomSavingsCards();

    // Loans
    const late = active.find(l => Number(l.overdue)), next = active.map(l => l.next_due).filter(Boolean).sort()[0], lent = sum(active, l => l.principal), back = lent ? Math.round((lent - d.loanBalance) / lent * 100) : 0;
    loanLine = late ? `${etb(late.overdue)} is late` : next ? `Next payment ${day(next + 'T12:00:00')}` : ''; $('dashLoanGaugeFill').style.width = back + '%'; text('dashLoanGaugeLabel', active.length ? back + '% paid' : ''); drawCredit();
    renderMobileLoansList();

    // Profile and passbook
    const none = 'Not added', person = !m.kind || m.kind === 'individual';
    text('profName', me.fullName); text('profLocation', [m.subcity, m.city].filter(Boolean).join(', ') || m.branch); text('profCheck', me.state); text('profMemberId', m.number); text('profPhone', m.phone); text('profBranch', m.branch);
    text('profNominee', m.nominee ? `${m.nominee}${m.nominee_relationship ? ` (${m.nominee_relationship})` : ''}` : none); text('profKyc', m.kyc === 'verified' && !m.id_waiting ? `Checked${m.fan ? ', with Fayda number' : ''}` : me.state);
    text('profEmail', me.email); text('profDob', m.dob ? day(m.dob + 'T12:00:00') : none); text('profJob', m.occupation || none); text('profNomPhone', m.nominee_phone || none);
    if (!person) $('profNominee').previousElementSibling.textContent = 'Contact person';
    text('pbBranch', m.branch); text('pbCertNum', day(m.since)); text('pbState', m.kyc === 'verified' ? 'Active' : 'Waiting');

    // Deposit window and savings plans
    text('depRateSavings', main ? pct(main.rate) : ''); text('depRateShares', etb(d.sharePrice, 0));
    const rates = Object.entries(A.settings()?.savings_rates || {});
    Object.keys(SAVINGS_PLANS).forEach(k => delete SAVINGS_PLANS[k]);
    rates.forEach(([n, r]) => { SAVINGS_PLANS[n] = { name: n, apy: +Number(r).toFixed(2) }; });
    const pick = n => /kid|child|minor/i.test(n) ? 'smile' : /time|fixed/i.test(n) ? 'lock' : /volunt|flex/i.test(n) ? 'bolt' : 'shield-check';
    $('savingsPlanList').innerHTML = rates.map(([n, r]) => `<button type="button" class="vxs-plan" data-plan="${esc(n)}" onclick="selectSavingsProduct(this.dataset.plan)"><span class="vxs-ico">${ic(pick(n), 22)}</span><span class="vxs-mid"><b>${esc(n)}</b><i>${/time/i.test(n) ? 'Locked for a fixed time' : 'Interest each year'}</i></span><span class="vxs-rate">${+Number(r).toFixed(2)}<small>%</small></span>${ic('chev-r', 16).replace('class="vi"', 'class="vxs-chev vi"')}</button>`).join('')
      || '<p class="vx-p">Ask your branch about our savings accounts.</p>';
    $('savingsPlanList').insertAdjacentHTML('beforeend', `<button type="button" class="vxs-plan" onclick="closeSavingsAccountsModal();openNewSavingSheet()"><span class="vxs-ico">${ic('sparkle', 22)}</span><span class="vxs-mid"><b>New saving account</b><i>For a goal, with a monthly pledge</i></span>${ic('chev-r', 16).replace('class="vi"', 'class="vxs-chev vi"')}</button>`);

    notice(m); refreshDashboardBalances(); window.vxSyncOutlook?.(); history(); credit(); loans().catch(() => { }); window.vxRecent?.();
  }

  /* ---------- credit score, level and borrowing limit ---------- */
  let loanLine = '', photoOf = null;
  // Instant credit has its own limit, without the committee, as long as it is switched on in Admin.
  const least = c => Number(c?.instant?.smallest || 500);
  const WHY = c => c.instant ? { id: 'Opens with your first payment', account: 'Opens with your first payment', check: 'Opens after your ID check', late: 'Pay the late loan first' }[c.instant.reason] || (c.instant.waiting ? 'Your request is being checked' : Number(c.instant.limit) >= least(c) ? '' : 'Used by your loan') : ({ id: 'Opens after your ID check', late: 'Pay the late loan first', months: `Opens after ${c.min_months} months of saving`, account: 'Opens with your savings account' }[c.reason]) || (Number(c.credit_limit) ? '' : Number(c.owed) ? 'Used by your loan' : 'Save more to raise it');
  const canBorrow = () => { const c = appState.dashboard.credit, v = c?.instant?.waiting ? 0 : Number((c?.instant ? c.instant.limit : c?.credit_limit) || 0); return v >= least(c) ? v : 0; };
  // The whole limit, as on the card of the design. What a loan already uses is written under it.
  const top = () => { const c = appState.dashboard.credit, own = Number(c?.credit_limit || 0); return Math.max(own ? own + Number(c.owed || 0) : 0, Number(c?.instant?.top || 0)); };
  const left = () => { const c = appState.dashboard.credit, v = Math.max(Number(c?.credit_limit || 0), Number(c?.instant?.limit || 0)); return c && Number(c.owed) > 0 && !c.instant?.reason ? `${etb(v, 0)} left` : ''; };
  // The step of the member and what raises the limit.
  const step = () => { const i = appState.dashboard.credit?.instant; if (!i?.step || i.reason) return ''; const n = i.next, num = v => Number(v).toLocaleString('en-US'); return `Step ${i.step} of ${i.steps}. ` + (!n ? 'You have the highest limit.' : n.by === 'repay' ? `Repay ${n.amount ? num(n.amount) + '+' : 'a loan'} on time for ${num(n.limit)}.` : n.points ? `A score of ${Math.ceil(n.points / 10)} opens ${num(n.limit)}.` : 'Pay on time to keep your limit.'); };
  async function credit() {
    let c; try { c = await rpc('my_credit'); } catch (_) { return; }
    appState.dashboard.credit = c; appState.dashboard.loanLimit = top(); drawCredit(); refreshDashboardBalances(); window.vxSyncOutlook?.();
    if (c?.photo && c.photo !== photoOf) try {
      const r = await A.sb().storage.from('member-docs').download(c.photo); if (r.error) return;
      const f = new FileReader(); f.onload = () => { photoOf = c.photo; vxAccount.face(f.result, false); $('phoneStage').style.setProperty('--vx-me', `url("${f.result}")`); }; f.readAsDataURL(r.data);
    } catch (_) { }
  }
  function drawCredit() {
    const c = appState.dashboard.credit, st = $('vxStats'), q = k => st?.querySelector(`[data-${k}]`), why = c ? WHY(c) : 'Ask your branch';
    text('dashLoanSub', [left(), loanLine].filter(Boolean).join(' · ') || why || `${c.level} level · ${+c.times}x savings`); text('loanTabCount', why || `${c.level} level`); text('loanTabTimes', c ? `${+c.times}x Savings` : 'None');
    if (st) st.style.display = c ? '' : 'none';
    if (!c) return;
    const score = Math.round(c.points / 10);
    if (st) { q('cs').textContent = score; q('csb').style.width = score + '%'; q('rk').textContent = c.rank ? '#' + c.rank : 'None yet'; q('rkb').style.width = (c.rank ? Math.max(4, 100 * (c.members - c.rank + 1) / c.members) : 0) + '%'; q('cs').parentElement.onclick = explain; q('cs').parentElement.style.cursor = 'pointer'; }
    const tick = $('profPerks').querySelector('.perk-item-check').outerHTML;
    $('profPerks').innerHTML = [`${+c.times}× borrowing limit`, ...c.benefits].map(x => `<div class="perk-item">${tick}<span>${esc(x)}</span></div>`).join('');
  }
  function explain() {
    const c = appState.dashboard.credit, NAME = { start: 'First deposit', shares: 'Shares', time: 'Time as a saver', regular: 'Saving every month', balance: 'Savings balance', repay: 'Paying loans on time' };
    tell('How your score is made', `${Object.keys(NAME).map(k => `${NAME[k]}: ${c.parts?.[k] || 0} of ${c.full[k]}`).join('\n')}\n\nMore points give a higher level, and a higher level a higher borrowing limit. ${c.instant ? `Instant credit: Vertex SACCO checks every request, up to your limit. A loan repaid on time raises the limit, a late one lowers it. ${step()} We also check every other loan.` : 'We check every loan request.'}`);
  }

  // One line at the top while the branch still has to check the member.
  function notice(m) {
    let n = $('vxNote'); if (!n) { n = document.createElement('div'); n.id = 'vxNote'; n.setAttribute('role', 'status'); n.style.cssText = 'margin:12px 0;padding:14px 16px;border-radius:18px;background:var(--s,#101312);color:var(--tx,#F4F6F4);font:600 13px/1.45 "Plus Jakarta Sans",sans-serif'; $('dashTabHome').prepend(n); }
    n.hidden = m.kyc === 'verified' && !m.id_waiting; n.onclick = m.kyc === 'rejected' ? null : () => vxId(); n.style.cursor = m.kyc === 'rejected' ? '' : 'pointer'; n.style.display = n.hidden ? 'none' : 'block';
    n.textContent = m.id_sent ? `${m.branch} is checking your ID. Credit and transfers open after that.` : m.id_waiting ? 'Add your ID to open credit and transfers. Press here.' : m.kyc === 'rejected' ? `${m.branch} did not accept your ID check. Please contact the branch.` : `${m.branch} still has to check your ID. ${A.settings()?.auto && (m.kind || 'individual') === 'individual' ? 'Your account opens with your first payment: press Deposit.' : 'Bring it to the branch if you did not do that yet.'}`;
  }
  let drawn = '';
  async function history() {
    const key = A.data.member.number + A.data.transactions.length + A.data.shares.length + appState.dashboard.savingsTotal; if (key === drawn) return;
    try { const rows = await rpc('my_history'); if (rows?.length) window.vxSetHistory(rows); drawn = key; } catch (_) { }
  }
  async function loans(again) {
    if (SACCO_LOAN_PRODUCTS.length && !again) return;
    setLoanProducts(await rpc('loan_catalogue')); const l = SACCO_LOAN_PRODUCTS;
    text('loanCatalogCount', l.length ? `${l.length} loans` : 'None open');
    $('loanCatalogRows').innerHTML = l.slice(0, 4).map(p => `<div class="sacco-loan-row" data-loan="${esc(p.id)}" onclick="vxHome.loan(this.dataset.loan)"><div class="sacco-loan-row-left"><div class="sacco-loan-badge-icon">${loanIcon(p, 17)}</div><div class="sacco-loan-row-info"><span class="sacco-loan-row-name">${esc(p.title)}</span><span class="sacco-loan-row-sub">Up to ETB ${loanBig(p.maxLimit)}${p.maxMonths ? ` · ${p.maxMonths} months` : ''}</span></div></div>
      <div class="sacco-loan-row-right"><span class="sacco-loan-row-rate">${p.myRate}%</span>${ic('chev-r', 11)}</div></div>`).join('');
  }
  const showLoans = window.openLoanCatalogModal;
  window.openLoanCatalogModal = async () => { try { await loans(true); showLoans(); } catch (e) { showToast(A.words(e)); } };
  const loan = async id => { await openLoanCatalogModal(); selectLoanProduct(id); };
  async function reload() { if (await A.load()) paint(); }

  /* ---------- statement, invitation, requests ---------- */
  function statement() {
    const cell = v => { v = String(v ?? ''); if (/^[=+@\t\r-]/.test(v)) v = "'" + v; return `"${v.replace(/"/g, '""')}"`; }, l = appState.dashboard.transactions.filter(t => t.receipt);
    if (!l.length) return showToast('No transactions yet');
    const lines = [['Date', 'Type', 'Account', 'Reference', 'Status', 'In (ETB)', 'Out (ETB)'], ...l.map(t => [day(t.at, true), t.title, t.account, t.ref, t.status, t.positive ? t.amount : '', t.positive ? '' : t.amount])];
    const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob(['\ufeff' + lines.map(x => x.map(cell).join(',')).join('\r\n')], { type: 'text/csv' })); a.download = `vertex-statement-${A.data.member.number}.csv`; a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 5000); closePassbookModal();
  }
  function invite() {
    tell('Invite a friend', 'Send the link to this app. Your friend can apply for membership with it. Rewards for invitations are not open yet.', ['Share the link', async () => {
      const url = location.origin + location.pathname;
      try { if (navigator.share) return await navigator.share({ title: 'Vertex SACCO', text: 'Join me at Vertex SACCO.', url }); await navigator.clipboard.writeText(url); showToast('Link copied'); } catch (e) { if (e.name !== 'AbortError') showToast(url); }
    }]);
  }
  const askFreeze = a => tell('Freeze this account', `Your branch freezes ${a.name} (${a.id}), so that no money can leave it. Send the request now?`, ['Send the request', async () => {
    try { await rpc('write_to_branch', { p_body: `Please freeze my account ${a.name} (${a.id}).` }); showToast('Request sent to your branch'); } catch (e) { showToast(A.words(e)); }
  }]);

  try { if (localStorage.getItem('vx-hide-balance')) { $('togglePrivacyMask').checked = true; toggleBalancePrivacy(); } } catch (_) { }
  window.vxHome = { ic, paint, reload, tell, later, canBorrow, top: () => top() || 3000, least: () => least(appState.dashboard.credit), step, whyNot: () => appState.dashboard.credit ? WHY(appState.dashboard.credit) : 'Ask your branch', credit, cannotPay, banks, loan, invite, askFreeze, statement };
})();
