// Menu badges, dashboard, overviews, reports, auditing and lists, all read from the database.
// Load last. Where the system does not record something, the screen says so instead of showing figures.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K || !document.getElementById('ldDash')) return;
  const { esc, rpc, rows, dialog, opts, pill, nice, can, isSuper, isTop, me, say, download } = K;
  const $id = id => document.getElementById(id);
  const num = n => Number(n || 0).toLocaleString('en-US');
  const money = n => n == null || isNaN(n) ? 'Hidden' : Number(n).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const etb = n => n == null || isNaN(n) ? 'Hidden' : 'ETB ' + Number(n).toLocaleString('en-US', { maximumFractionDigits: 2 });
  const sum = (list, key, test) => list.reduce((t, x) => t + (!test || test(x) ? Number(x[key] || 0) : 0), 0);
  const TZ = { timeZone: 'Africa/Addis_Ababa' };
  const timeOf = v => new Date(v).toLocaleString('en-GB', { ...TZ, dateStyle: 'medium', timeStyle: 'short' });
  const dayOf = v => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: '2-digit', month: 'short', year: 'numeric' });
  const monthOf = v => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', month: 'short', year: 'numeric' });
  const todayIso = () => new Date().toLocaleDateString('en-CA', TZ);
  const TYPES = [['deposit', 'Deposits'], ['withdrawal', 'Withdrawals'], ['transfer', 'Transfers'], ['share_purchase', 'Share purchases'], ['share_refund', 'Shares paid back or sold'], ['loan_disbursement', 'Loan payouts'], ['loan_repayment', 'Loan repayments'], ['fee', 'Fees'], ['loan_interest', 'Loan interest'], ['savings_interest', 'Savings interest'], ['dividend', 'Dividends'], ['reversal', 'Reversals']];
  const typeName = t => (TYPES.find(x => x[0] === t) || [0, nice(t)])[1];
  const CHANNEL = { fayda: 'Fayda ID', phone: 'Mobile app', manual: 'Branch, manual documents' };
  const KYC = { verified: ['Verified', 'ok'], pending: ['Pending', 'wait'], kyc_waiting: ['KYC waiting', 'wait'], rejected: ['Rejected', 'bad'] };

  /* ---------- building blocks ---------- */
  const card = (title, sub, body, tools = '') => `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">${esc(title)}</h3>${sub ? `<p class="dash-card-sub">${esc(sub)}</p>` : ''}</div>${tools}</div>${body}</section>`;
  const note = (title, text) => card(title, '', `<p class="ld-note">${esc(text)}</p>`);
  const tile = (label, value, foot) => `<div class="dash-stat-card"><div class="dash-stat-header"><span class="dash-stat-label">${esc(label)}</span></div><div class="dash-stat-value">${esc(value)}</div><div class="dash-stat-footer">${esc(foot || '')}</div></div>`;
  const tiles = list => `<div class="dash-stats-grid">${list.map(t => tile(...t)).join('')}</div>`;
  // cols: [label, right-aligned]; cells are HTML and must already be escaped.
  const table = (cols, list, empty, total) => `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${cols.map(([l, r]) => `<th${r ? ' class="ld-r"' : ''}>${esc(l)}</th>`).join('')}</tr></thead><tbody>${
    list.map(r => `<tr>${r.map((c, i) => `<td${cols[i][1] ? ' class="ld-r"' : ''}>${c}</td>`).join('')}</tr>`).join('') || `<tr><td colspan="${cols.length}" class="as-empty">${esc(empty)}</td></tr>`}</tbody>${
    total && list.length ? `<tfoot><tr>${total.map((c, i) => `<td${cols[i][1] ? ' class="ld-r"' : ''}><b>${c}</b></td>`).join('')}</tr></tfoot>` : ''}</table></div>`;

  // One or two series on a single axis. Each column is a hover and keyboard target; the table below holds the same numbers.
  function bars(points, series, fmt) {
    const raw = Math.max(0, ...points.flatMap(p => series.map(s => Number(p[s.key]))));
    if (!raw) return '<p class="as-empty">Nothing recorded in this period.</p>';
    const step = 10 ** Math.floor(Math.log10(raw)), top = [1, 2, 4, 5, 10].map(k => k * step).find(v => v >= raw && (fmt !== num || v / 2 === Math.round(v / 2))) || Math.max(2, 10 * step);
    const short = v => v >= 1e6 ? v / 1e6 + 'M' : v >= 1e4 ? v / 1e3 + 'K' : num(v);
    return `${series.length > 1 ? `<div class="ld-legend">${series.map(s => `<span><i class="${s.cls}"></i>${s.name}</span>`).join('')}</div>` : ''}
      <div class="ld-chart"><div class="ld-axis"><span>${short(top)}</span><span>${short(top / 2)}</span><span>0</span></div><div class="ld-plot">${points.map(p => {
        const tip = series.map(s => `${s.name}: ${fmt(p[s.key])}`).join('\n');
        return `<div class="ld-col" tabindex="0" role="img" aria-label="${esc(p.label + ', ' + tip.replace('\n', ', '))}"><div class="ld-tip"><b>${esc(p.label)}</b>\n${esc(tip)}</div><div class="ld-bars">${series.map(s => `<i class="${s.cls}" style="height:${Number(p[s.key]) / top * 100}%"></i>`).join('')}</div><span>${esc(p.short)}</span></div>`;
      }).join('')}</div></div>
      <details class="ld-data"><summary>Show as table</summary>${table([['Period'], ...series.map(s => [s.name, 1])], points.map(p => [esc(p.label), ...series.map(s => fmt(p[s.key]))]), '')}</details>`;
  }

  Object.assign(K, { bars, tiles, card });
  const { round, rank, split, line } = K;
  const two = (...cards) => `<div class="ld-two">${cards.join('')}</div>`;
  // The same status has the same colour on every page.
  const LOAN_STATUS = { Active: 1, Pending: 4, Approved: 3, Closed: 5, Rejected: 2, 'Written off': 6 };
  const byName = (list, name, value) => Object.entries(list.reduce((t, x) => { t[x[name]] = (t[x[name]] || 0) + Number(x[value] || 0); return t; }, {})).map(([n, v]) => ({ name: n, value: v }));
  // Savings per category; who may not see balances gets the number of accounts.
  const savingsRound = s => s.balances ? card('Savings by account type', 'Balances now, in ETB', round(byName(s.accounts, 'category', 'balance'), { group: 'accounts', fmt: money, unit: 'ETB', empty: 'No savings yet.' }))
    : card('Accounts by type', 'Number of accounts', round(byName(s.accounts, 'category', 'n'), { group: 'accounts', unit: 'accounts', empty: 'No accounts yet.' }));
  const loanRound = s => card('Loans by status', 'All loans and requests', round(byName(s.loans, 'status', 'n').map(x => ({ ...x, c: LOAN_STATUS[x.name] || '0' })), { unit: 'loans', empty: 'No loans yet.' }));

  /* ---------- data ---------- */
  let cache = {}, branches = [];
  const summary = branch => {
    const k = branch || '', c = cache[k];
    if (c && Date.now() - c.at < 10000) return c.p;
    const p = rpc('live_summary', { p_branch: branch || null });
    cache[k] = { at: Date.now(), p };
    p.catch(() => { delete cache[k]; });
    return p;
  };
  const branchPick = (sel, all = 'All branches') => isSuper() ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), sel, all)}</select></label>` : '';
  const S = {
    savings: s => s.balances ? sum(s.accounts, 'balance') : null,
    shares: s => sum(s.shares, 'amount', x => x.status === 'Verified'),
    owed: s => sum(s.loans, 'outstanding', x => x.status === 'Active'),
    loans: (s, st) => sum(s.loans, 'n', x => x.status === st),
    accounts: (s, ...st) => sum(s.accounts, 'n', x => !st.length || st.includes(x.status)),
    today: (s, t, k = 'today') => sum(s.transactions, k, x => x.type === t && x.status === 'Completed')
  };

  /* ---------- menu badges ---------- */
  const BADGES = {
    standing: w => [w.standing, 'standing orders waiting for you'],
    deposits: w => [w.deposits, 'fixed deposits to approve or to pay'],
    overdrafts: w => [w.overdrafts, 'overdrafts waiting for you'],
    partners: w => [w.partners, 'agents, shops and commissions waiting for you'],
    fees: w => [w.fees, 'lists of account fees waiting for you'],
    transactions: w => [(w.transactions || 0) + (w.notices || 0) + (w.transfers || 0) + (w.tills || 0) + (w.standing || 0) + (w.deposits || 0) + (w.partners || 0), `${w.transactions || 0} for a second person, ${w.notices || 0} payments from the app, ${w.transfers || 0} transfer files, ${w.standing || 0} standing orders, ${w.deposits || 0} fixed deposits, ${w.partners || 0} agents, shops and commissions, ${w.tills || 0} times cash or a till count to confirm`],
    tills: w => [w.tills, 'times cash or a till count to confirm'],
    transfers: w => [w.transfers, 'transfer files waiting for another person'],
    notices: w => [w.notices, 'payments from the app to check'],
    loans: w => [(w.loans_committee || 0) + (w.loans_manager || 0) + (w.loans_payout || 0) + (w.write_offs || 0) + (w.instant || 0) + (w.guarantees || 0) + (w.collaterals || 0) + (w.collections || 0) + (w.recoveries || 0) + (w.topups || 0) + (w.waivers || 0) + (w.overdrafts || 0), `${w.overdrafts || 0} overdrafts, ${w.loans_committee || 0} for the committee, ${w.topups || 0} top-ups, ${w.waivers || 0} times interest or penalty to forgive, ${w.loans_manager || 0} for the General Manager, ${w.instant || 0} instant credit requests to decide, ${w.loans_payout} to pay out${w.loans_parts ? ` (${w.loans_parts} more partly paid out)` : ''}, ${w.write_offs || 0} write-offs to approve, ${(w.guarantees || 0) + (w.collaterals || 0)} collateral to check or approve, ${w.collections || 0} times savings or shares to use for a late loan, ${w.recoveries || 0} times collateral to decide or record`],
    write_offs: w => [(w.write_offs || 0) + (w.collections || 0) + (w.recoveries || 0), `${w.write_offs || 0} write-offs, ${w.collections || 0} times savings or shares to use for a late loan, ${w.recoveries || 0} times collateral to decide or record`],
    entries: w => [w.entries, 'ledger entries waiting for you'], banks: w => [w.banks, 'bank checks waiting for you'],
    costs: w => [w.costs, 'costs waiting for you'], postings: w => [w.postings, 'interest or dividend lists waiting for you'], reserves: w => [w.reserves, 'legal reserve waiting for you'], provisions: w => [w.provisions, 'amounts for bad loans waiting for you'], equipment: w => [w.equipment, 'losses of value of equipment waiting for you'],
    finance: w => [(w.costs || 0) + (w.budgets || 0) + (w.postings || 0) + (w.reserves || 0) + (w.provisions || 0) + (w.equipment || 0) + (w.entries || 0) + (w.banks || 0) + (w.openings || 0) + (w.fees || 0), `${w.costs || 0} costs, ${w.fees || 0} lists of account fees, ${w.openings || 0} files with opening balances, ${w.entries || 0} ledger entries, ${w.banks || 0} bank checks, ${w.postings || 0} interest or dividend lists, ${w.reserves || 0} legal reserves, ${w.provisions || 0} amounts for bad loans and ${w.equipment || 0} losses of value of equipment waiting for you`],
    reports: w => [(w.reports_mine || 0) + (w.reports_check || 0), `${w.reports_mine || 0} of my daily reports to submit, ${w.reports_check || 0} to approve`],
    loan_changes: w => [(w.topups || 0) + (w.waivers || 0) + (w.redates || 0), `${w.topups || 0} top-ups, ${w.redates || 0} new payment dates and ${w.waivers || 0} requests to forgive interest or penalty waiting for you`],
    loan_steps: w => [(w.loans_manager || 0) + (w.loans_payout || 0), `${w.loans_manager || 0} for the General Manager, ${w.loans_payout || 0} ready to pay out`],
    guarantees: w => [(w.guarantees || 0) + (w.collaterals || 0), `${w.guarantees || 0} collateral from the app to check, ${w.collaterals || 0} to approve`],
    instant: w => [w.instant, 'instant credit requests waiting for you'],
    members: w => [(w.members || 0) + (w.accounts || 0) + (w.wakeups || 0) + (w.holds || 0) + (w.reps || 0) + (w.joint || 0) + (w.shares || 0) + (w.exits || 0), `${w.members || 0} members, ${(w.accounts || 0) + (w.wakeups || 0) + (w.holds || 0) + (w.reps || 0) + (w.joint || 0)} accounts, ${w.shares || 0} share requests and ${w.exits || 0} leaving members waiting`],
    exits: w => [w.exits, 'leaving members to check, decide or pay'],
    kyc: w => [w.members, 'members waiting for the ID check'],
    accounts: w => [(w.accounts || 0) + (w.wakeups || 0) + (w.holds || 0) + (w.reps || 0) + (w.joint || 0), `${w.accounts || 0} accounts waiting for approval, ${w.wakeups || 0} dormant accounts to open again, ${w.holds || 0} times reserved money ${w.reps || 0} representatives and ${w.joint || 0} joint accounts`],
    openings: w => [w.openings, 'files with opening balances waiting for you'],
    budgets: w => [w.budgets, 'budgets waiting for you'],
    aml: w => [w.aml, 'payments to look at'],
    shares: w => [w.shares, 'share requests waiting for approval'],
    shares_new: () => [newShares(), 'share purchases waiting for approval'],
    share_changes: w => [(w.shares || 0) - newShares(), 'transfers and refunds waiting for a decision']
  };
  const newShares = () => CBS_SHARES_DATA.filter(s => s.status === 'Pending').length;
  // Account tabs: a quiet count per status, and one line that says what waits and opens it.
  const tabOf = s => document.querySelector(`#accSubBar [onclick^="filterAccTab('${s}'"]`);
  let waitingAccounts = 0;
  function accountLine() {
    const box = document.getElementById('accWaiting'), n = waitingAccounts;
    if (!box) return;
    box.hidden = !n || tabOf('Pending').classList.contains('active');
    box.innerHTML = n ? `<span><b>${n}</b> ${n === 1 ? 'account is' : 'accounts are'} waiting for approval.</span><button type="button" class="as-btn sm">Show ${n === 1 ? 'it' : 'them'}</button>` : '';
    if (n) box.querySelector('button').onclick = () => filterAccTab('Pending', tabOf('Pending'));
  }
  const accountTab = window.filterAccTab;
  // The menu under Suspension: it closes with every other tab, a choice in it, a click elsewhere and Escape.
  const susp = document.querySelector('#accSubBar [data-susp]'), suspMenu = $id('suspSubMenu');
  const suspOpen = on => { suspMenu.hidden = !on; susp.setAttribute('aria-expanded', on); };
  window.filterAccTab = function (status, btn) {
    const open = btn === susp && suspMenu.hidden;
    accountTab.apply(this, arguments); suspOpen(open);
    if (suspMenu.contains(btn)) susp.classList.add('active');
    accountLine();
  };
  document.addEventListener('click', e => { if (!suspMenu.hidden && !susp.contains(e.target) && !suspMenu.contains(e.target)) suspOpen(false); });
  document.addEventListener('keydown', e => { if (e.key === 'Escape' && !suspMenu.hidden) { suspOpen(false); susp.focus(); } });
  function accountTabs(w) {
    ['Verified', 'Inactive', 'Dormant', 'Closed'].forEach(s => count(tabOf(s), a => a.status === s));
    count(document.querySelector('#accSubBar [data-susp]'), a => /suspen/i.test(a.status));
    waitingAccounts = w.accounts || 0;
    accountLine();
  }
  function count(tab, test) {
    if (!tab) return;
    const n = CBS_ACCOUNTS_DATA.filter(test).length;
    let c = tab.querySelector('.ld-count');
    if (!c) { tab.insertAdjacentHTML('beforeend', ' <span class="ld-count"></span>'); c = tab.querySelector('.ld-count'); }
    c.hidden = !n; c.textContent = n.toLocaleString();
  }
  async function badges() {
    if (!me() || window.vxAccess?.mode === 'blocked') return;
    let w;
    try { w = await rpc('work_waiting'); } catch (_) { w = {}; }
    document.querySelectorAll('[data-ld-badge]').forEach(b => {
      const [n, text] = BADGES[b.dataset.ldBadge](w);
      b.hidden = !(n > 0);
      b.textContent = n > 99 ? '99+' : n || '';
      b.title = n > 0 ? `${text}` : '';
    });
    accountTabs(w);
    // A General Manager without the finance menu still gets it when a cost waits for them.
    if (w.costs) $id('cbsNavFinance').hidden = false;
    if (w.fees) $id('cbsNavFinance').hidden = document.querySelector('[data-fin-tab=fees]').hidden = false;
    if (w.deposits || w.partners) $id('cbsNavPayment').hidden = false;
    if (w.overdrafts) $id('cbsNavLoan').hidden = false;
    if (w.entries) $id('cbsNavFinance').hidden = document.querySelector('[data-fin-tab=entries]').hidden = false;
    if (w.banks) $id('cbsNavFinance').hidden = document.querySelector('[data-fin-tab=bank]').hidden = false;
    if (w.provisions) $id('cbsNavFinance').hidden = document.querySelector('[data-fin-tab=badLoans]').hidden = false;
    if (w.equipment) $id('cbsNavFinance').hidden = document.querySelector('[data-fin-tab=assets]').hidden = false;
  }
  let badgeTimer = null;
  window.vxRefreshBadges = () => { cache = {}; clearTimeout(badgeTimer); badgeTimer = setTimeout(badges, 250); };

  /* ---------- reports ---------- */
  // id: [title, what it shows, kind of period]
  const REPORTS = {
    balance_sheet: ['Balance sheet', 'What Vertex has, what it owes, and the capital of the members. Both sides are always equal.', 'to', 'money_report'],
    cash_flow: ['Cash flow', 'Money that came in and went out, in cash, banks and wallets. Loans are paid into savings accounts, so they show as withdrawals when the member takes the money.', 'range', 'money_report'],
    liquidity: ['Cash kept for savings', 'Cash and bank money compared with the savings of the members. The part that is needed is set in Admin, Transactions.', 'to', 'money_report'],
    trial: ['Trial balance', 'Every ledger account on the last date. Debits and credits must be equal.', 'to'],
    movement: ['Daily movement by ledger account', 'What each ledger account received and paid per day.', 'range'],
    journal: ['Posting journal', 'Both sides of every completed transaction.', 'range'],
    cash_channel: ['Cash and channel position', 'Money in and out of the cash desk and each payment channel.', 'range'],
    cash_officer: ['Cash per officer', 'Cash each officer took in and paid out. Corrections are the cash moved back by approved reversals.', 'range'],
    income: ['Income', 'Fees and loan interest per month.', 'range'],
    profit: ['Profit and loss', 'All income less all costs. Dividends and the legal reserve are taken from the profit, so they are not in it.', 'range'],
    costs: ['Costs', 'Approved running costs. A cancelled cost is shown but not counted.', 'range'],
    savings: ['Savings by account category', 'Accounts and balances now.'],
    top_savers: ['Accounts by balance', 'Highest balance first.'],
    branches: ['Branches compared', 'Members, savings, shares and loans now.'],
    loan_status: ['Loans by status', 'All loans requested up to the last date.', 'to'],
    loan_product: ['Loans by product', 'All loans requested up to the last date.', 'to'],
    loan_gender: ['Loans by gender', 'All loans requested up to the last date.', 'to'],
    loans_topups: ['Loan top-ups', 'More money approved on running loans.', 'range', 'loan_change_report'],
    loans_waived: ['Forgiven interest and penalty', 'Interest and penalty that members no longer have to pay. They were never income, so the profit does not change.', 'range', 'loan_change_report'],
    loans_active: ['Active loans', 'Paid out and not fully repaid.'],
    loans_parts: ['Loans paid out in parts', 'Approved money that is still to be paid out now.'],
    loans_closed: ['Closed loans', 'Fully repaid.'],
    loans_written_off: ['Written-off loans', 'What was lost, and what members paid back later.', 'range'],
    loans_aging: ['Late loans by age', 'Every open loan on the last date, how late it was, and what to set aside for it.', 'to'],
    loans_past_term: ['Loans past their term', 'Still owed on the last date although the term has ended.', 'to'],
    top_borrowers: ['Largest borrowers', 'The 50 members who owe the most.'],
    tx_deposit: ['Deposits', '', 'range'], tx_withdrawal: ['Withdrawals', '', 'range'], tx_transfer: ['Transfers', '', 'range'],
    tx_loan_disbursement: ['Loan payouts', '', 'range'], tx_loan_repayment: ['Loan repayments', '', 'range'], tx_share_purchase: ['Share purchases', '', 'range'], tx_share_refund: ['Shares paid back or sold', '', 'range'], tx_fee: ['Fees', '', 'range'], tx_loan_interest: ['Loan interest', '', 'range'], tx_savings_interest: ['Savings interest', '', 'range'], tx_dividend: ['Dividends', '', 'range'], tx_reversal: ['Reversals', 'Corrections of posted transactions, with the reference of the correction.', 'range'],
    tx_not_posted: ['Waiting and rejected transactions', 'Entered but not posted.', 'range'],
    large_cash: ['Large cash transactions', 'Cash payments at or above the limit of the rule. Limits are under Auditing, Money Laundering.', 'range', 'aml_report'],
    many_cash: ['Repeated cash deposits', 'Members with many cash deposits on one day. The number is set under Auditing, Money Laundering.', 'range', 'aml_report'],
    tx_member: ['Activity per member', '', 'range'], tx_day: ['Activity per day', '', 'range'],
    member_gender: ['Members by gender', ''], member_kind: ['Persons and institutions', 'Persons, workers of member institutions, institutions and mini-SACCOs.'], unchecked_accounts: ['Accounts without an approved ID check', 'Check the ID of these members, or close the account.'], member_month: ['New members per month', ''], member_channel: ['Members by registration channel', ''],
    members_left: ['Members who left', 'Members who are inactive now, why, and what was paid.', 'range'],
    shareholders: ['Shareholders', 'Approved shares per member.']
  };
  const cell = (v, type) => v == null || v === '' ? '' : type === 'money' ? money(v) : type === 'num' ? num(v) : type === 'time' ? esc(timeOf(v)) : type === 'date' ? esc(dayOf(v)) : type === 'month' ? esc(monthOf(v)) : esc(v);
  // The total row starts with the word "Total", whatever the column type is.
  const totalCell = (v, type) => typeof v === 'number' ? cell(v, type) : esc(v ?? '');
  // The table of a report, also for the reports that staff build themselves.
  K.resultTable = (r, none) => { const right = t => t === 'money' || t === 'num'; return table(r.columns.map(c => [c[0], right(c[1])]), r.rows.map(x => x.map((v, i) => cell(v, r.columns[i][1]))), none, r.total && r.total.map((v, i) => totalCell(v, r.columns[i][1]))) + (r.cut ? '<p class="as-foot">Only the first 1,000 rows are shown. Choose a shorter period, one branch or more conditions to see the rest.</p>' : ''); };
  // Reports with a picture above the table: the column with the figure, and pie or bars.
  const PICTURE = { savings: [3, 'pie'], loan_status: [1, 'pie'], loan_product: [1, 'pie'], loan_gender: [1, 'pie'], member_gender: [1, 'pie'], member_kind: [1, 'pie'], member_channel: [1, 'pie'], branches: [1, 'bars'], cash_channel: [4, 'bars'] };
  function picture(id, r) {
    const p = PICTURE[id]; if (!p || r.rows.length < 2) return '';
    const col = r.columns[p[0]], fmt = col[1] === 'money' ? money : num, items = r.rows.map(x => ({ name: String(x[0]), value: x[p[0]], c: id === 'loan_status' ? LOAN_STATUS[x[0]] : undefined }));
    return `<div class="vc-top" data-picture><p class="dash-card-sub" style="margin-bottom:8px">${esc(col[0])}</p>${p[1] === 'pie' ? round(items, { group: id, pie: true, fmt }) : rank(items, { fmt })}</div>`;
  }
  const reportState = {};
  function reportPane(key, ids, { before = '', today = false } = {}) {
    return async box => {
      const st = reportState[key] || (reportState[key] = { id: ids[0], from: today ? todayIso() : todayIso().slice(0, 8) + '01', to: todayIso(), branch: '' });
      box.innerHTML = before + `<section class="dash-card ld-card"><form class="as-tools">
        ${ids.length > 1 ? `<label class="ld-f grow">Report<select class="pay-input" name="id">${opts(ids.map(i => [i, REPORTS[i][0]]), st.id)}</select></label>` : ''}${branchPick(st.branch)}
        <label class="ld-f" data-from>From<input class="pay-input" type="date" name="from" value="${st.from}"></label><label class="ld-f" data-to>To<input class="pay-input" type="date" name="to" value="${st.to}"></label>
        <button class="as-btn">Show</button><button type="button" class="as-btn alt" data-csv disabled>Export CSV</button></form><div data-out aria-live="polite"></div></section>`;
      const f = box.querySelector('form'), out = box.querySelector('[data-out]'), csv = box.querySelector('[data-csv]');
      let last = null, turn = 0;
      const show = async () => {
        const R = REPORTS[st.id], mine = ++turn;
        f.querySelector('[data-from]').hidden = R[2] !== 'range'; f.querySelector('[data-to]').hidden = !R[2];
        csv.disabled = true; out.innerHTML = '<p class="as-empty">Loading</p>';
        try {
          const r = await rpc(R[3] || 'run_report', { p_id: st.id, p_branch: st.branch || null, p_from: R[2] === 'range' ? st.from || null : null, p_to: R[2] ? st.to || null : null });
          if (mine !== turn) return;
          last = r; csv.disabled = !r.rows.length;
          const right = t => t === 'money' || t === 'num';
          out.innerHTML = `<h3 class="dash-card-title">${esc(R[0])}</h3><p class="dash-card-sub" style="margin-bottom:10px">${esc([R[1], R[2] === 'range' ? `${dayOf(r.from)} to ${dayOf(r.to)}.` : R[2] === 'to' ? `Up to ${dayOf(r.to)}.` : ''].filter(Boolean).join(' '))}</p>` + picture(st.id, r) +
            table(r.columns.map(c => [c[0], right(c[1])]), r.rows.map(x => x.map((v, i) => cell(v, r.columns[i][1]))), 'Nothing recorded for this choice.', r.total && r.total.map((v, i) => totalCell(v, r.columns[i][1]))) +
            (r.cut ? '<p class="as-foot">Only the first 1,000 rows are shown. Choose a shorter period or one branch to see the rest.</p>' : '');
        } catch (e) { if (mine === turn) out.innerHTML = `<p class="as-err" role="alert">${esc(e.message)}</p>`; }
      };
      const read = () => ['id', 'branch', 'from', 'to'].forEach(n => { if (f.elements[n]) st[n] = f.elements[n].value; });
      f.onsubmit = e => { e.preventDefault(); read(); show(); };
      f.onchange = e => { if (e.target.tagName === 'SELECT') { read(); show(); } };
      csv.onclick = () => download(st.id, last.columns.map(c => c[0]), [...last.rows, ...(last.total && last.rows.length ? [last.total] : [])].map(x => x.map((v, i) => last.columns[i][1] === 'time' && v ? timeOf(v) : v ?? '')));
      show();
    };
  }

  /* ---------- dashboard ---------- */
  const dash = { branch: '', span: 'days', q: '' };
  async function dashboard(box) {
    const s = await summary(dash.branch), m = s.members, w = s.waiting;
    const pts = s[dash.span === 'days' ? 'days' : 'months'].slice(dash.span === 'half' ? -6 : 0).map(p => ({ ...p, label: dash.span === 'days' ? dayOf(p.at) : monthOf(p.at), short: dash.span === 'days' ? dayOf(p.at).slice(0, 6) : monthOf(p.at).slice(0, 3) }));
    const span = `<div class="ld-seg" role="group" aria-label="Period">${[['days', '7 days'], ['half', '6 months'], ['year', '12 months']].map(([v, l]) => `<button type="button" data-span="${v}" aria-pressed="${v === dash.span}">${l}</button>`).join('')}</div>`;
    const wait = [['Members waiting for the ID check', w.members], ['Accounts to approve', w.accounts], ['Share requests to approve', w.shares], ['Transactions to authorize', w.transactions], ['Loans for the committee', w.loans_committee], ['Loans for the General Manager', w.loans_manager], ['Instant credit requests', w.instant], ['Loans to pay out', w.loans_payout], ['Loans with a part still to pay out', w.loans_parts]].filter(x => x[1] !== undefined);
    box.innerHTML = `${isSuper() ? `<div class="as-tools">${branchPick(dash.branch)}</div>` : ''}` + tiles([
      ['Members', num(m.total), `${num(m.verified)} verified, ${num(m.today)} registered today`],
      ['Savings', etb(S.savings(s)), `${num(S.accounts(s, 'Verified'))} active accounts`],
      ['Share capital', etb(S.shares(s)), `${num(sum(s.shares, 'shares', x => x.status === 'Verified'))} approved shares`],
      ['Loans outstanding', etb(S.owed(s)), `${num(S.loans(s, 'Active'))} active loans`]]) +
      `<div class="ld-two">${card('New members', '', bars(pts, [{ key: 'members', name: 'Members', cls: 'a' }], num), span)}${card('Deposits and withdrawals (ETB)', '', bars(pts, [{ key: 'dep', name: 'Deposits', cls: 'a' }, { key: 'wd', name: 'Withdrawals', cls: 'b' }], money), span)}</div>
      ${two(card('ID check of the members', '', round([{ name: 'Checked', value: m.verified, c: 1 }, { name: 'Waiting for the check', value: m.kyc_waiting, c: 4 }, { name: 'Not finished', value: m.pending, c: 3 }, { name: 'Refused', value: m.rejected, c: 2 }], { unit: 'members', empty: 'No members yet.' })),
        card('How members registered', '', round(Object.keys(CHANNEL).map((c, i) => ({ name: CHANNEL[c], value: m[c], note: `${num(m['today_' + c])} today`, c: i + 1 })), { pie: true, unit: 'members', empty: 'No members yet.' })))}
      ${two(savingsRound(s), loanRound(s))}
      ${two(card('Members per branch', '', split(s.branches.map(b => ({ name: b.name, ok: b.verified, open: b.members - b.verified })), [{ key: 'ok', name: 'ID checked', c: 1 }, { key: 'open', name: 'Not checked yet', c: 4 }], { empty: 'No members yet.' })),
        card('New members, added up', dash.span === 'days' ? 'The last 7 days' : dash.span === 'half' ? 'The last 6 months' : 'The last 12 months', line(pts.map((p, i) => ({ ...p, value: sum(pts.slice(0, i + 1), 'members') })), { name: 'New members', empty: 'Nobody registered in this period.' }), span))}
      <div class="ld-two">${card('Waiting now', '', table([['Work'], ['Waiting', 1]], wait.map(x => [esc(x[0]), num(x[1])]), 'Your access does not include this.'))}
      ${card('Today', dayOf(s.today), table([['Entry'], ['Number', 1], ['Amount (ETB)', 1]], TYPES.map(([t, l]) => [l, num(S.today(s, t, 'n_today')), money(S.today(s, t))]), ''))}</div>` +
      card('Latest registrations', '', table([['Member'], ['Member ID'], ['Phone'], ['Channel'], ['Branch'], ['Registered'], ['Status']], s.recent.map(r => [`<b>${esc(r.name)}</b>`, `<span class="cbs-code-chip">${esc(r.number)}</span>`, esc(r.phone), esc(CHANNEL[r.channel] || r.channel), esc(r.branch), esc(timeOf(r.created_at)), pill(...(KYC[r.status] || [r.status]))]), 'No members registered yet.'), '<button type="button" class="as-btn alt" data-all>All members</button>');
    window.vxBackupNote?.(box);
    box.onclick = e => {
      const b = e.target.closest('[data-span]');
      if (b) { dash.span = b.dataset.span; paintOne('ldDash'); }
      if (e.target.closest('[data-all]')) { window.navTo('regHub'); window.openRegModule('all'); }
    };
    box.onchange = e => { if (e.target.name === 'branch') { dash.branch = e.target.value; paintOne('ldDash'); } };
  }

  /* ---------- overviews ---------- */
  async function finOverview(box) {
    const s = await summary(), fees = s.transactions.filter(t => t.type === 'fee' && t.status === 'Completed');
    box.innerHTML = tiles([['Savings', etb(S.savings(s)), `${num(S.accounts(s))} accounts`], ['Share capital', etb(S.shares(s)), `${etb(sum(s.shares, 'this_month', x => x.status === 'Verified'))} this month`], ['Loans outstanding', etb(S.owed(s)), `${num(S.loans(s, 'Active'))} active loans`], ['Fees collected', etb(sum(fees, 'amount')), 'Since the start']]) +
      two(savingsRound(s), card('Posted money by type', 'All dates, in ETB', rank(TYPES.map(([t, l]) => ({ name: l, value: sum(s.transactions, 'amount', x => x.type === t && x.status === 'Completed') })), { fmt: money, empty: 'No transactions recorded.' }))) +
      card('Savings by category', '', table([['Category'], ['Status'], ['Accounts', 1], ['Balance (ETB)', 1]], s.accounts.map(a => [esc(a.category), esc(a.status), num(a.n), money(a.balance)]), 'No accounts yet.')) + txTable(s);
  }
  function txTable(s) {
    const by = {};
    s.transactions.forEach(t => { const x = by[t.type] = by[t.type] || {}; x[t.status] = [(x[t.status]?.[0] || 0) + t.n, (x[t.status]?.[1] || 0) + Number(t.amount)]; });
    return card('Transactions by type', 'All recorded transactions', table([['Type'], ['Posted', 1], ['Posted (ETB)', 1], ['Waiting', 1], ['Waiting (ETB)', 1], ['Rejected', 1]], TYPES.filter(([t]) => by[t]).map(([t, l]) => [l, num(by[t].Completed?.[0]), money(by[t].Completed?.[1] || 0), num(by[t].Pending?.[0]), money(by[t].Pending?.[1] || 0), num(by[t].Rejected?.[0])]), 'No transactions recorded.'));
  }
  async function payOverview(box) {
    const s = await summary(), ch = {};
    s.transactions.forEach(t => { if (t.status !== 'Completed' || !['deposit', 'withdrawal'].includes(t.type)) return; const c = ch[t.channel] = ch[t.channel] || { deposit: 0, withdrawal: 0 }; c[t.type] += Number(t.amount); });
    box.innerHTML = tiles([['Deposits today', etb(S.today(s, 'deposit')), `${num(S.today(s, 'deposit', 'n_today'))} posted`], ['Withdrawals today', etb(S.today(s, 'withdrawal')), `${num(S.today(s, 'withdrawal', 'n_today'))} paid`], ['Transfers today', etb(S.today(s, 'transfer')), `${num(S.today(s, 'transfer', 'n_today'))} posted`], ['Waiting to authorize', num(s.waiting.transactions), 'Need a second person']]) +
      two(card('Posted transactions', 'How many of each type', round(TYPES.map(([t, l]) => ({ name: l, value: sum(s.transactions, 'n', x => x.type === t && x.status === 'Completed') })), { group: 'types', unit: 'posted', empty: 'No transactions recorded.' })),
        card('Deposits and withdrawals by channel', 'Posted, all dates, in ETB', split(Object.keys(ch).map(c => ({ name: c, ...ch[c] })), [{ key: 'deposit', name: 'Deposits', c: 1 }, { key: 'withdrawal', name: 'Withdrawals', c: 2 }], { fmt: money, empty: 'No transactions recorded.' }))) + txTable(s);
  }
  async function loanOverview(box) {
    const s = await summary(), by = {}, vote = x => x.status === 'Pending' && x.product !== 'Instant Credit';
    s.loans.forEach(l => { const x = by[l.product] = by[l.product] || { n: 0, principal: 0, out: 0 }; x.n += l.n; x.principal += Number(l.principal); if (l.status === 'Active') x.out += Number(l.outstanding); });
    box.innerHTML = tiles([['Active loans', num(S.loans(s, 'Active')), `${etb(S.owed(s))} outstanding`], ['For the committee', num(sum(s.loans, 'n', vote)), etb(sum(s.loans, 'principal', vote))], ['Approved, not paid out', num(S.loans(s, 'Approved')), etb(sum(s.loans, 'principal', x => x.status === 'Approved')) + (sum(s.loans, 'to_come', x => x.status === 'Active') ? `, and ${etb(sum(s.loans, 'to_come', x => x.status === 'Active'))} in later parts` : '')], ['Fully repaid', num(S.loans(s, 'Closed')), `${num(S.loans(s, 'Rejected'))} rejected, ${num(S.loans(s, 'Written off'))} written off`]]) +
      two(loanRound(s), card('Still owed by product', 'Active loans, in ETB', round(Object.keys(by).map(p => ({ name: p, value: by[p].out })), { group: 'products', pie: true, fmt: money, unit: 'ETB', empty: 'No active loans.' }))) +
      card('Repaid and still owed', 'Active loans by product, in ETB', split(Object.keys(by).map(p => { const a = s.loans.filter(l => l.product === p && l.status === 'Active'), owed = sum(a, 'outstanding'); return { name: p, owed, back: Math.max(0, sum(a, 'principal') - sum(a, 'to_come') - owed) }; }), [{ key: 'back', name: 'Repaid', c: 1 }, { key: 'owed', name: 'Still owed', c: 2 }], { fmt: money, empty: 'No active loans.' })) +
      card('Loans by product', '', table([['Product'], ['Applications', 1], ['Requested (ETB)', 1], ['Outstanding (ETB)', 1]], Object.keys(by).sort().map(p => [esc(p), num(by[p].n), money(by[p].principal), money(by[p].out)]), 'No loan applications yet.'));
  }
  async function committee(box) {
    const c = (await summary()).committee;
    box.innerHTML = card('Credit committee', `${c.quorum} approval${c.quorum === 1 ? ' is' : 's are'} needed for each loan`, c.people.length ? `<div class="as-row">${c.people.map(p => pill(p)).join('')}</div>` : '<p class="ld-note">No committee members yet. A Super Admin adds them under Admin, Users.</p>');
  }
  // Loans with a missed payment, and what was done about them.
  async function lateLoans(box, asked) {
    const list = await rpc('late_loans'), works = can('loans.process_branch') || can('loans.extend') || isSuper(), rule = window.vxOrg?.loan_late || {}, steps = rule.steps || [];
    const manager = can('loans.extend');
    const next = l => [...steps].reverse().find(s => l.late.days >= s[0]);
    box.innerHTML = card('Late loans', `Loans with a missed payment. Penalty: ${num(rule.penalty || 0)}% of the unpaid loan and interest for each missed month.`, table([['Loan'], ['Member'], ['Late'], ['To pay now (ETB)', 1], ['Step due'], ['Last done'], ['']], list.map(l => {
      const s = next(l), last = l.steps.at(-1);
      return [`<span class="cbs-code-chip">${esc(l.number)}</span><br>${esc(l.product)}`, `<b>${esc(l.member)}</b><br>${esc(l.phone || '')}`, `${num(l.late.days)} days<br>${num(l.late.months)} payment${l.late.months === 1 ? '' : 's'}`, `${money(l.late.overdue)}${Number(l.penalty) ? `<br><small>Penalty ${money(l.penalty)}</small>` : ''}`,
        s ? pill(s[1], l.steps.some(x => x.step === s[1]) ? 'ok' : 'review') : '', last ? `${esc(last.step)}<br>${esc(timeOf(last.at))}` : 'Nothing yet',
        `<div class="as-row">${works ? `<button type="button" class="as-btn alt sm" data-late="${l.id}">Record step</button>` : ''}${manager && l.extensions < rule.extend_times ? `<button type="button" class="as-btn alt sm" data-extend="${l.id}">Extend</button>` : ''}${(works || can('finance.disburse_loan')) && l.late.days >= (window.vxOrg?.loan_collect?.days || 90) ? `<button type="button" class="as-btn alt sm" data-use="${l.id}">Use savings or shares</button>` : ''}${(works || can('finance.disburse_loan')) && l.collateral && window.vxOrg?.collateral_recovery?.on !== false && l.late.days >= (window.vxOrg?.collateral_recovery?.days || 90) ? `<button type="button" class="as-btn alt sm" data-col="${l.id}">Use collateral</button>` : ''}${asked.has(l.id) ? pill('Write-off asked', 'review') : works || can('finance.disburse_loan') ? `<button type="button" class="as-btn alt sm" data-writeoff="${l.id}">Write off</button>` : ''}</div>`];
    }), 'No loan is late.'));
    box.onclick = e => {
      const u = e.target.closest('[data-use]'); if (u) return window.vxUseSavings(u.dataset.use, () => paintOne('loanPanePerformance'));
      const col = e.target.closest('[data-col]'); if (col) return window.vxUseCollateral(col.dataset.col, () => paintOne('loanPanePerformance'));
      const a = e.target.closest('[data-late]'), b = e.target.closest('[data-extend]'), c = e.target.closest('[data-writeoff]'), l = list.find(x => x.id === (a?.dataset.late || b?.dataset.extend || c?.dataset.writeoff));
      if (!l) return;
      const done = what => { say(what); paintOne('loanPanePerformance'); };
      if (c) return window.vxAskWriteOff(l, () => paintOne('loanPanePerformance'));
      if (a) dialog('Late loan ' + l.number, `${l.steps.length ? `<ul class="lv-steps">${l.steps.map(s => `<li><b>${esc(s.step)}</b> ${esc(timeOf(s.at))}, ${esc(s.by || '')}${s.note ? `<br>${esc(s.note)}` : ''}</li>`).join('')}</ul>` : ''}
        <div class="as-form"><label class="full">What was done<input class="pay-input" name="step" list="lateSteps" required maxlength="60" value="${esc(next(l)?.[1] || '')}"><datalist id="lateSteps">${[...steps.map(s => s[1]), 'Court case'].map(s => `<option value="${esc(s)}">`).join('')}</datalist><small>Choose a step or write your own</small></label><label class="full">Note<textarea class="pay-input" name="note" rows="3" maxlength="300"></textarea></label></div>`, {
        save: 'Save step', onSave: async (_, d) => { await rpc('add_loan_step', { p_loan: l.id, p_step: d.get('step'), p_note: d.get('note') }); done('Step saved'); }
      });
      else dialog('Extend loan ' + l.number, `<div class="as-form"><label>Extra months<input class="pay-input" name="months" type="number" min="1" max="${rule.extend_months}" required><small>Up to ${rule.extend_months} months</small></label><label class="full">Reason<textarea class="pay-input" name="reason" rows="3" minlength="5" maxlength="200" required></textarea></label><label class="as-check full"><input type="checkbox" name="ok" required> <span>The guarantors agree to the extension</span></label></div>`, {
        save: 'Extend loan', onSave: async (_, d) => { await rpc('extend_loan', { p_loan: l.id, p_months: Number(d.get('months')), p_reason: d.get('reason'), p_guarantors: d.get('ok') === 'on' }); done('Loan extended'); }
      });
    };
  }
  async function performance(box) {
    const late = document.createElement('div'), age = document.createElement('div'); await K.aging(age);
    const used = document.createElement('div'); await window.vxCollections(used, () => paintOne('loanPanePerformance'));
    const sold = document.createElement('div'); await window.vxRecoveries(sold, () => paintOne('loanPanePerformance'));
    const offs = document.createElement('div'), asked = await window.vxWriteOffs(offs, () => paintOne('loanPanePerformance'));
    await lateLoans(late, new Set(asked.filter(w => w.status === 'Pending').map(w => w.loan_id)));
    box.innerHTML = card('Loan performance of a member', 'Savings, shares and loan history from the database', `<form class="as-tools"><label class="ld-f grow">Member ID, phone or name<input class="pay-input" name="q" required autocomplete="off"></label><button class="as-btn">Show</button></form><div data-out aria-live="polite"></div>`);
    box.prepend(late, age, used, sold, offs);
    const out = box.querySelector('[data-out]');
    box.querySelector('form').onsubmit = async e => {
      e.preventDefault();
      await window.vertexSyncFinancialData?.();
      const q = e.target.q.value.trim().toLowerCase(), hit = REG_CUSTOMERS.filter(c => [c.id, c.phone, c.name].some(x => String(x || '').toLowerCase().includes(q))), c = hit.find(x => [x.id, x.phone].some(v => String(v).toLowerCase() === q)) || hit[0];
      if (!c) { out.innerHTML = '<p class="as-empty">No member matches that.</p>'; return; }
      try {
        const loans = await rows(K_sb().from('loans').select('loan_number, product_type, principal, paid_out, outstanding_balance, term_months, status, created_at').eq('member_id', c._dbId).order('created_at', { ascending: false }));
        const paid = loans.filter(l => ['Active', 'Closed', 'Written off'].includes(l.status));
        out.innerHTML = `<h3 class="dash-card-title">${esc(c.name)} <span class="cbs-code-chip">${esc(c.id)}</span></h3>${hit.length > 1 ? `<p class="dash-card-sub">${hit.length} members match. Enter the member ID for another one.</p>` : ''}<div style="height:10px"></div>` +
          tiles([['Savings', typeof c.totalBalance === 'number' ? etb(c.totalBalance) : 'Hidden', `${num(c.accounts.length)} accounts`], ['Shares', num(c.shares), 'Approved'], ['Borrowed', etb(sum(paid, 'paid_out')), `${num(paid.length)} loans paid out`], ['Still owed', etb(sum(paid, 'outstanding_balance')), `${etb(sum(paid, 'paid_out') - sum(paid, 'outstanding_balance'))} repaid`]]) +
          table([['Loan'], ['Product'], ['Applied'], ['Term (months)', 1], ['Amount (ETB)', 1], ['Paid out (ETB)', 1], ['Outstanding (ETB)', 1], ['Status']], loans.map(l => [esc(l.loan_number), esc(l.product_type), esc(timeOf(l.created_at)), num(l.term_months), money(l.principal), money(l.paid_out || 0), money(['Active', 'Closed', 'Written off'].includes(l.status) ? l.outstanding_balance : 0), pill(l.status, l.status === 'Active' ? 'ok' : '')]), 'No loans.');
      } catch (x) { out.innerHTML = `<p class="as-err">${esc(x.message)}</p>`; }
    };
  }
  const K_sb = () => window.vertexSupabase;

  /* ---------- lists staff keep ---------- */
  const F = (name, label, more = {}) => ({ name, label, ...more });
  const LISTS = {
    loan_product: ['Loan products', 'product', [F('category', 'Category', { from: 'loan_category' }), F('rate_women', 'Interest per year, women (%)', { num: 1, form: 1, hint: 'Empty: the same as for men' }), F('rate', 'Interest per year, men (%)', { num: 1, need: 1, head: 'Interest (%)', show: d => d.rate == null ? 'Not set' : d.rate_women == null ? num(d.rate) : `Women ${num(d.rate_women)}<br>Men ${num(d.rate)}` }), F('levels', 'Largest loan', { levels: 1 }),
      F('commission', 'Commission (%)', { num: 1, form: 1 }), F('commission_at_payout', 'Take the commission at payout', { of: ['Yes'], form: 1, hint: 'Yes: this % of the loan is taken when it is paid out. None: only shown to staff' }), F('agreed', 'Interest agreed for each loan', { of: ['Yes'], form: 1, hint: 'Yes: the interest above is the lowest allowed' }), F('staff_only', 'Only for staff of the organization', { of: ['Yes'], form: 1 }), F('used_for', 'Used for', { long: 1, form: 1 }), F('documents', 'Documents, one per line', { long: 1, form: 1 })]],
    loan_category: ['Loan categories', 'category', [F('description', 'Description')]],
    collateral_category: ['Collateral categories', 'category', [F('max_ltv', 'Largest loan (% of value)', { num: 1 }), F('max_loan', 'Largest loan (ETB)', { num: 1, money: 1 }), F('documents', 'What is needed, one per line', { long: 1 }), F('details', 'Details to ask for, one per line', { long: 1 }), F('papers', 'Needed papers, one per line', { long: 1 }), F('papers_more', 'Other papers, one per line', { long: 1 })]],
    collateral: ['Collateral', 'collateral', [F('owner', 'Owner', { need: 1 }), F('category', 'Category', { from: 'collateral_category' }), F('estimated', 'Estimated value (ETB)', { num: 1, need: 1, money: 1 }), F('insurance', 'Insurance')], true],
    loan_group: ['Loan groups', 'group', [F('max_members', 'Most members', { num: 1, need: 1 }), F('guarantee', 'Guarantee')], true],
    charge: ['Charges', 'charge', [F('applies', 'Applies to', { of: ['Deposit', 'Withdrawal', 'Transfer', 'Loan', 'Account', 'Membership'] }), F('type', 'Type', { of: ['Fixed amount', 'Percentage'] }), F('amount', 'Amount or %', { num: 1, need: 1, money: 1 }), F('at_payout', 'Taken when a loan is paid out', { of: ['Yes'], hint: 'Only for charges on loans' })]],
    cost_type: ['Kinds of costs', 'kind of cost', [F('description', 'What belongs here'), F('asset', 'Equipment used for years', { of: ['Yes'], hint: 'Yes: it goes to Asset Management and loses value every year. None: it is a cost of that day' })]],
    asset: ['Assets', 'asset', [F('opening', 'Price when bought (ETB)', { num: 1, need: 1, money: 1 }), F('from', 'Loses value from', { date: 1, hint: 'Empty: from today' }), F('depreciation', 'Value lost before that day (ETB)', { num: 1, money: 1 }), F('rate', 'Loss of value a year (%)', { num: 1, need: 1 }), F('method', 'Counted from', { of: ['Declining balance'], none: 'Straight line', hint: 'Straight line: % of the price. Declining balance: % of what is left' })], true]
  };
  // Levels of a loan product: months saved, savings %, shares %, largest loan, longest term. One level that fits is enough.
  const LEVEL = [['Saved for (months)', 0], ['Savings (% of loan)', 0], ['Shares (% of loan)', 0], ['Largest loan (ETB)', 1], ['Longest term (months)', 1]];
  const levelInputs = v => `<fieldset class="full lv-set"><legend>Levels<small>One level that fits is enough. Leave a row empty if it is not used. An empty term means the board sets it.</small></legend>
    ${[0, 1, 2, 3, 4, 5].slice(0, Math.max(4, v.length)).map(i => `<div class="lv-row">${LEVEL.map(([t, min], n) => `<label>${t}<input class="pay-input" type="number" min="${min}" step="any" name="lv:${i}:${n}" value="${v[i]?.[n] ?? ''}"></label>`).join('')}</div>`).join('')}</fieldset>`;
  const readLevels = d => [0, 1, 2, 3, 4, 5].map(i => LEVEL.map((_, n) => d.get(`lv:${i}:${n}`) || '')).filter(l => l.some(x => x !== '')).map((l, i) => {
    if (l[3] === '') throw new Error(`Level ${i + 1}: enter the largest loan`);
    return l.map((x, n) => x === '' ? (n === 4 ? null : 0) : Number(x));
  });
  const register = kind => rows(K_sb().from('register_items').select('id, kind, branch_id, code, name, data, status').eq('kind', kind).order('code'));
  function registerPane(kind, sub, paneId) {
    return async box => {
      const [title, one, all, own] = LISTS[kind], fields = all.filter(f => !f.form), list = (await register(kind)).sort((a, b) => (a.status !== 'Active') - (b.status !== 'Active')), edit = isTop() || (own && kind !== 'asset' && can('loans.process_branch'));
      const show = (f, v) => v == null || v === '' ? (f.levels ? 'Not set' : '') : f.levels ? v.map(l => `<span style="white-space:nowrap">ETB ${num(l[3])}, ${l[4] ? l[4] + ' months' : 'term set by the board'}</span>`).join('<br>') : f.long ? esc(v).replace(/\n/g, '<br>') : f.money ? money(v) : f.num ? num(v) : esc(v);
      box.innerHTML = card(title, sub, table([['Code'], ['Name'], ...fields.map(f => [f.head || f.label, f.num]), ...(own && isSuper() ? [['Branch']] : []), ['Status'], ...(edit ? [['']] : [])], list.map(r => [`<span class="cbs-code-chip">${esc(r.code)}</span>`, `<b>${esc(r.name)}</b>`, ...fields.map(f => f.show ? f.show(r.data) : show(f, r.data[f.name])), ...(own && isSuper() ? [esc(branches.find(b => b.id === r.branch_id)?.name || '')] : []), pill(r.status, r.status === 'Active' ? 'ok' : ''),
        ...(edit ? [`<div class="as-row"><button type="button" class="as-btn alt sm" data-edit="${r.id}">Edit</button><button type="button" class="as-btn alt sm" data-flip="${r.id}">${r.status === 'Active' ? 'Switch off' : 'Switch on'}</button></div>`] : [])]), 'Nothing added yet.'), edit ? `<button type="button" class="as-btn" data-edit="">New ${one}</button>` : '');
      box.onclick = async e => {
        const b = e.target.closest('[data-edit]'), flip = e.target.closest('[data-flip]');
        if (flip) {
          const r = list.find(x => x.id === flip.dataset.flip); flip.disabled = true;
          try { await rpc('save_register_item', { p_id: r.id, p_kind: kind, p_data: { status: r.status === 'Active' ? 'Inactive' : 'Active' } }); say('Saved'); } catch (x) { say(x.message, true); }
          return paintOne(paneId || box.dataset.pane, kind);
        }
        if (!b) return;
        const r = list.find(x => x.id === b.dataset.edit) || { data: {} };
        const from = {};
        try { for (const f of all) if (f.from) from[f.name] = (await register(f.from)).filter(x => x.status === 'Active' || x.name === r.data[f.name]).map(x => [x.name, x.name]); } catch (x) { return say(x.message, true); }
        const input = f => { const v = r.data[f.name] ?? ''; if (f.levels) return levelInputs(v || []); if (f.long) return `<label class="full">${esc(f.label)}<textarea class="pay-input" name="${f.name}" rows="${f.name === 'used_for' ? 2 : 6}" maxlength="1500">${esc(v)}</textarea></label>`; return `<label>${esc(f.label)}${f.of || f.from ? `<select class="pay-input" name="${f.name}">${opts(f.of ? f.of.map(x => [x, x]) : from[f.name], v, f.none || 'None')}</select>` : `<input class="pay-input" name="${f.name}" value="${esc(v)}" ${f.date ? 'type="date"' : f.num ? 'type="number" min="0" step="any"' : 'maxlength="100"'} ${f.need ? 'required' : ''}>`}${f.hint ? `<small>${f.hint}</small>` : ''}</label>`; };
        dialog((r.id ? 'Edit ' : 'New ') + one, `<div class="as-form"><label>Code<input class="pay-input" name="code" required maxlength="30" value="${esc(r.code || '')}"></label><label>Name<input class="pay-input" name="name" required maxlength="100" value="${esc(r.name || '')}"></label>${all.map(input).join('')}${own && isTop() ? `<label>Branch<select class="pay-input" name="branch_id" required>${opts(branches.map(x => [x.id, x.name]), r.branch_id, 'Choose')}</select></label>` : ''}</div>`, {
          save: 'Save', onSave: async (_, d) => {
            const data = Object.fromEntries([...d].filter(([k]) => !k.startsWith('lv:')));
            if (kind === 'loan_product') data.levels = readLevels(d);
            await rpc('save_register_item', { p_id: r.id || null, p_kind: kind, p_data: data }); say('Saved'); paintOne(paneId || box.dataset.pane, kind); }
        });
      };
    };
  }
  async function products(box) {
    const s = await summary();
    const parts = ['loan_product', 'charge'].map(() => document.createElement('div'));
    box.innerHTML = card('Savings accounts by category', 'Categories in use now', table([['Category'], ['Accounts', 1], ['Active', 1], ['Balance (ETB)', 1]], [...new Set(s.accounts.map(a => a.category))].map(c => { const l = s.accounts.filter(a => a.category === c); return [esc(c), num(sum(l, 'n')), num(sum(l, 'n', a => a.status === 'Verified')), s.balances ? money(sum(l, 'balance')) : 'Hidden']; }), 'No accounts yet.')) +
      card('Shares by category', 'Approved shares', table([['Category'], ['Shares', 1], ['Amount (ETB)', 1]], s.shares.filter(x => x.status === 'Verified').map(x => [esc(x.category), num(x.shares), money(x.amount)]), 'No approved shares yet.'));
    for (const [i, kind] of ['loan_product', 'charge'].entries()) {
      box.append(parts[i]);
      await registerPane(kind, kind === 'charge' ? 'Charges marked for loan payout are taken automatically. The others are a list for staff.' : 'The loan form offers the active products', 'settingsTabProducts')(parts[i]);
    }
  }

  /* ---------- savings interest and dividends ---------- */
  const RUN = { savings_interest: 'Savings interest', dividend: 'Dividend' };
  async function postings(box) {
    const shares = document.createElement('div'), top = document.createElement('div');
    box.append(top, shares);
    await reportPane('dividends', ['shareholders'])(shares);
    if (!isSuper() && !can('finance.post_interest')) return;
    const list = await rpc('posting_overview'), period = r => r.kind === 'dividend' ? r.period_name : monthOf(r.period);
    top.innerHTML = card('Interest and dividends', 'One person prepares the list. A Super Admin who did not prepare it approves it, and then the money is paid.', table([['For'], ['Accounts', 1], ['Total (ETB)', 1], ['Prepared by'], ['Status'], ['']], list.map(r => [
      `<b>${RUN[r.kind]}</b><div class="as-sub">${esc(period(r))}${r.rate ? `, ${num(r.rate)}%` : ''}</div>`, num(r.members), money(r.total), `${esc(r.prepared_by || 'Not recorded')}<div class="as-sub">${esc(timeOf(r.prepared_at))}</div>`,
      pill({ Pending: 'Waiting', Completed: 'Paid', Rejected: 'Refused' }[r.status], { Pending: 'wait', Completed: 'ok', Rejected: 'bad' }[r.status]) + (r.skipped ? `<div class="as-sub">${num(r.skipped)} left out</div>` : ''),
      `<button type="button" class="as-btn alt sm" data-run="${r.id}">View</button>`]), 'Nothing prepared yet.'),
      '<div class="as-row"><button type="button" class="as-btn alt" data-new="savings_interest">Savings interest</button><button type="button" class="as-btn alt" data-new="dividend">Dividend</button></div>');
    top.onclick = async e => {
      const b = e.target.closest('[data-new]'), v = e.target.closest('[data-run]');
      if (b) {
        const kind = b.dataset.new, t = todayIso(), [y, m] = t.split('-').map(Number);
        let years = []; if (kind === 'dividend') try { years = await rpc('dividend_years'); } catch (x) { return say(x.message, true); }
        if (kind === 'dividend' && years.every(x => x.done)) return say('The dividends of the last three years are already prepared or paid', true);
        const when = kind === 'dividend' ? years.filter(x => !x.done).map(x => [x.day, x.name + (x.running ? ' (not over yet)' : '')]) : [...Array(12)].map((_, i) => new Date(Date.UTC(y, m - 2 - i, 1)).toISOString().slice(0, 10)).map(d => [d, monthOf(d)]);
        const form = dialog('Prepare ' + RUN[kind].toLowerCase(), `<div class="as-form"><label>${kind === 'dividend' ? 'Financial year' : 'Month'}<select class="pay-input" name="period">${opts(when, when[0][0])}</select></label>${kind === 'dividend' ? '<label>Percent of the share capital<input class="pay-input" name="rate" type="number" min="0.01" max="100" step="0.01" required><small data-room></small></label>' : ''}</div><p class="as-sub">${kind === 'dividend' ? 'For shares approved before the year ends, of members with an approved ID check. The first month of the year is set in Finance, Closing.' : 'Counted from the balance of every day, at the rate set in Admin, Transactions.'} Nothing is paid until the list is approved.</p>`, {
          save: 'Prepare the list', onSave: async (_, f) => { await rpc('prepare_posting', { p_kind: kind, p_period: f.get('period'), p_rate: f.get('rate') || null }); say('The list waits for approval'); paintOne('finPaneDividends'); } });
        // What the profit still allows for the chosen year.
        const pick = form.querySelector('[name=period]'), room = form.querySelector('[data-room]'), tell = () => { const x = years.find(q => q.day === pick.value); if (room) room.textContent = x?.room == null ? '' : `The profit allows up to ${etb(x.room)}.`; };
        pick.onchange = tell; return tell();
      }
      if (!v) return;
      const r = list.find(x => x.id === v.dataset.run); let lines;
      try { lines = await rpc('posting_details', { p_run: r.id }); } catch (x) { return say(x.message, true); }
      const review = r.can_review && !r.own;
      const d = dialog(`${RUN[r.kind]}, ${period(r)}`, table([['Member'], [r.kind === 'dividend' ? 'Share capital' : 'Average balance', 1], ['To pay', 1]], lines.map(l => [`<b>${esc(l[0])}</b><div class="as-sub">${esc(l[1])}</div>`, money(l[2]), money(l[3])]), 'No lines.', ['Total', '', money(r.total)]) +
        (r.members > lines.length ? `<p class="as-foot">The ${lines.length} largest of ${num(r.members)} are shown.</p>` : '') + (r.can_review && r.own ? '<p class="as-sub">You prepared this list, so another Super Admin must approve it.</p>' : '') + (review ? '<button type="button" class="as-btn alt" data-no style="margin-top:12px">Refuse</button>' : ''), review ? {
        save: 'Approve and pay', onSave: async () => { await rpc('review_posting', { p_run: r.id, p_approve: true }); say('Paid into the accounts'); paintOne('finPaneDividends'); } } : {});
      const no = d.querySelector('[data-no]');
      if (no) no.onclick = async () => { if (!await window.vxKit.sure('Refuse this list?', { yes: 'Refuse', red: true, text: `Nothing is paid. The list for ${period(r)} must be prepared again.` })) return; no.disabled = true; try { await rpc('review_posting', { p_run: r.id, p_approve: false }); d.close(); say('The list was refused'); paintOne('finPaneDividends'); } catch (x) { no.disabled = false; say(x.message, true); } };
    };
  }

  /* ---------- auditing ---------- */
  const audit = { tab: 'overview', type: 'deposit', q: '', branch: null, last: null };
  const auditBranch = () => audit.tab.startsWith('ho') ? null : isSuper() ? audit.branch ?? (audit.branch = branches[0]?.id || null) : null;
  const auditTools = more => { const ho = audit.tab.startsWith('ho'); return isSuper() && !ho || more ? `<form class="as-tools">${isSuper() && !ho ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), auditBranch())}</select></label>` : ''}${more}</form>` : ''; };
  const auditWire = (box, id) => {
    const f = box.querySelector('form'); if (!f) return;
    const go = () => { ['branch', 'type', 'q'].forEach(n => { if (f.elements[n]) audit[n] = f.elements[n].value; }); paintOne(id); };
    f.onsubmit = e => { e.preventDefault(); go(); }; f.onchange = e => { if (e.target.tagName === 'SELECT') go(); };
  };
  async function auditOverview(box) {
    const list = await rpc('audit_overview', { p_branch: auditBranch() }), n = k => sum(list, k), open = n('total') - n('exact') - n('discrepant');
    if ($id('auditDiscCount')) { $id('auditDiscCount').textContent = num(n('discrepant')); $id('auditDiscCount').hidden = !n('discrepant'); }
    audit.last = [['Type', 'Completed', 'Matches', 'Different', 'Not checked'], list.map(r => [typeName(r.type), r.total, r.exact, r.discrepant, r.total - r.exact - r.discrepant])];
    box.innerHTML = auditTools('') + tiles([['Completed transactions', num(n('total')), audit.tab.startsWith('ho') ? 'All branches' : 'This branch'], ['Ticket matches', num(n('exact')), 'Checked'], ['Ticket is different', num(n('discrepant')), 'Checked'], ['Not checked yet', num(open), n('total') ? `${Math.round((n('total') - open) / n('total') * 100)}% checked` : 'Nothing to check']]) +
      two(card('Result of the checks', '', round([{ name: 'Matches', value: n('exact'), c: 1 }, { name: 'Different', value: n('discrepant'), c: 2 }, { name: 'Not checked yet', value: open, c: '0' }], { unit: 'entries', empty: 'No completed transactions yet.' })),
        card('Checked by type', '', split(list.map(r => ({ name: typeName(r.type), ok: r.exact, bad: r.discrepant, open: r.total - r.exact - r.discrepant })), [{ key: 'ok', name: 'Matches', c: 1 }, { key: 'bad', name: 'Different', c: 2 }, { key: 'open', name: 'Not checked yet', c: 0 }], { empty: 'No completed transactions yet.' }))) +
      card('Ticket checks by type', '', table(audit.last[0].map((l, i) => [l, i > 0]), audit.last[1].map(r => r.map((v, i) => i ? num(v) : esc(v))), 'No completed transactions yet.'));
    auditWire(box, 'auditPaneOverview');
  }
  async function auditList(box) {
    const state = nice(audit.tab.replace(/^ho/, '').toLowerCase());
    const list = await rpc('audit_list', { p_state: state, p_type: audit.type, p_branch: auditBranch(), p_search: audit.q || null });
    audit.last = [['Reference', 'Time', 'Member', 'Account', 'Amount', 'Entered by', 'Approved by', 'Result', 'Note', 'Checked by'], list.map(r => [r.ref, timeOf(r.at), r.member, r.account, r.amount, r.maker, r.checker, r.result || 'Not checked', r.note, r.auditor])];
    box.innerHTML = auditTools(`<label class="ld-f">Type<select class="pay-input" name="type">${opts(TYPES, audit.type)}</select></label><label class="ld-f grow">Reference, member or account<input class="pay-input" name="q" value="${esc(audit.q)}"></label><button class="as-btn">Search</button>`) +
      card({ Audited: 'Ticket matches', Discrepant: 'Ticket is different', Unaudited: 'Not checked yet' }[state], 'Compare each entry with its paper ticket. The latest 200 are shown.', table([['Reference'], ['Member'], ['Amount (ETB)', 1], ['Balance before', 1], ['Balance after', 1], ['Entered by'], ['Approved by'], [state === 'Unaudited' ? '' : 'Check']], list.map(r => [
        `<span class="cbs-code-chip">${esc(r.ref)}</span><div class="as-sub">${esc(timeOf(r.at))}</div>`, `<b>${esc(r.member)}</b><div class="as-sub">${esc(r.account)}</div>`, (r.money_in ? '+' : '-') + money(r.amount), money(r.before), money(r.after), esc(r.maker || 'Not recorded'), esc(r.checker || ''),
        (r.result ? `<div>${pill(r.result === 'Audited' ? 'Matches' : 'Different', r.result === 'Audited' ? 'ok' : 'bad')}<div class="as-sub">${esc([r.auditor, r.note].filter(Boolean).join(': '))}</div></div>` : '') +
        (r.own ? '<span class="as-sub">Your own entry</span>' : `<div class="as-row">${r.result === 'Audited' ? '' : `<button type="button" class="as-btn sm" data-ok="${r.id}">Matches</button>`}${r.result === 'Discrepant' ? '' : `<button type="button" class="as-btn alt sm" data-bad="${r.id}">Different</button>`}</div>`)]), 'Nothing here.'));
    auditWire(box, 'auditPaneList');
    box.onclick = async e => {
      const y = e.target.closest('[data-ok]'), n = e.target.closest('[data-bad]');
      if (y) { y.disabled = true; try { await rpc('check_transaction', { p_tx: y.dataset.ok, p_result: 'Audited' }); say('Saved: the ticket matches'); } catch (x) { say(x.message, true); } paintOne('auditPaneList'); }
      if (n) dialog('What is different?', '<div class="as-form"><label class="full">Difference between the ticket and the system<textarea class="pay-input" name="note" rows="3" maxlength="300" required></textarea></label></div>', { save: 'Save', onSave: async (_, d) => { await rpc('check_transaction', { p_tx: n.dataset.bad, p_result: 'Discrepant', p_note: d.get('note') }); say('Saved: the ticket is different'); paintOne('auditPaneList'); } });
    };
  }
  window.openAuditTab = (tab, btn) => {
    audit.tab = tab; audit.last = null;
    const over = /overview$/i.test(tab);
    $id('auditPaneOverview').hidden = !over; $id('auditPaneList').hidden = over;
    document.querySelectorAll('#auditSubBar .pay-sub-btn').forEach(b => { b.classList.toggle('active', btn ? b === btn : b.dataset.auditTab === tab); if (b.dataset.auditTab.startsWith('ho')) b.hidden = !isSuper(); });
    paint();
  };
  window.ldAuditExport = () => { if (!audit.last?.[1].length) return say('There is nothing to export', true); download('audit-' + audit.tab, ...audit.last); };

  /* ---------- report groups ---------- */
  const GROUPS = {
    finRep: ['balance_sheet', 'cash_flow', 'liquidity', 'trial', 'movement', 'journal', 'cash_channel', 'income', 'costs', 'profit'], loanRep: ['loan_status', 'loan_product', 'loan_gender', 'loans_active', 'loans_parts', 'loans_closed', 'loans_aging', 'loans_past_term', 'loans_written_off', 'loans_topups', 'loans_waived', 'top_borrowers'],
    hoRep: ['branches', 'tx_day', 'cash_officer'], hoFin: ['balance_sheet', 'cash_flow', 'liquidity', 'trial', 'cash_channel', 'income', 'costs', 'profit'], officeGls: ['movement', 'savings'], nbeRep: ['member_gender', 'savings', 'loan_status', 'loan_gender', 'branches'],
    amlRep: ['large_cash', 'many_cash'], mobileRep: ['member_channel', 'cash_channel'], trxnRep: ['tx_deposit', 'tx_withdrawal', 'tx_transfer', 'tx_loan_disbursement', 'tx_loan_repayment', 'tx_share_purchase', 'tx_share_refund', 'tx_fee', 'tx_loan_interest', 'tx_savings_interest', 'tx_dividend', 'tx_reversal', 'tx_not_posted', 'tx_day', 'tx_member'],
    custRep: ['member_kind', 'member_gender', 'member_month', 'member_channel', 'members_left', 'unchecked_accounts'], acctRep: ['savings', 'top_savers'], shareRep: ['shareholders', 'tx_share_purchase', 'tx_share_refund'], onboardRep: ['member_month', 'member_channel']
  };
  const GROUP_NOTE = {
    nbeRep: ['More reports', 'These general reports help to check the figures above.'],
    amlRep: ['Money laundering checks', 'These lists use the limits of the rules. The cases, and what was checked, are under Auditing, Money Laundering.'],
    loanRep: ['Late payments', 'Loans whose whole term has ended are listed under Loans past their term. Late loans by age shows how many days every loan is late.']
  };
  // Pages of their own between the report groups. Staff targets are for everybody: who sets no targets sees only their own.
  const OWN = { targets: box => K.staffTargets(box), risk: box => K.riskOverview(box), forecast: box => K.forecast(box), mine: box => K.ownReports(box) };
  let repTab = 'daily';
  window.openRepTab = (tab, btn) => {
    // Who has no right to branch reports still has their own daily reports.
    const all = isSuper() || can('branch.reports') || (!window.vxAccess?.group && (me()?.all_roles || [me()?.role]).includes('auditor'));
    repTab = tab === 'targets' || ((GROUPS[tab] || OWN[tab]) && all) ? tab : 'daily';
    document.querySelectorAll('#repSubBar .pay-sub-btn').forEach(b => { b.classList.toggle('active', b.dataset.repTab === repTab); b.hidden = !all && !['daily', 'targets'].includes(b.dataset.repTab); });
    document.querySelectorAll('.rep-pane').forEach(p => { p.hidden = p.id !== (repTab === 'daily' ? 'repPaneDaily' : 'repPaneCatalog'); });
    $id('repPaneCatalog').replaceChildren();
    paint();
  };
  const reports = async box => {
    if (OWN[repTab]) return OWN[repTab](box);
    if (repTab === 'nbeRep') { const all = document.createElement('div'), more = document.createElement('div'); box.append(all, more); await K.nbeFigures(all); box = more; }
    return reportGroup(box);
  };
  const reportGroup = box => reportPane('rep-' + repTab, GROUPS[repTab], { before: GROUP_NOTE[repTab] ? note(...GROUP_NOTE[repTab]) : '' })(box);

  /* ---------- which pane shows what ---------- */
  const say2 = (t, x) => async box => { box.innerHTML = note(t, x); };
  const PANES = {
    ldDash: dashboard,
    settingsTabCoa: reportPane('coa', ['trial', 'movement'], { before: note('Ledger accounts', 'The ledger accounts come from the transactions themselves: one per payment channel, account category, loan product and type of income.') }),
    settingsTabProducts: products,
    settingsTabBatch: box => window.vxBatchJobs(box),
    finPaneOverview: finOverview, finPaneTrial: reportPane('trial', ['trial']), finPaneDailyTrial: reportPane('daily', ['movement'], { today: true }), finPaneJournal: reportPane('journal', ['journal']),
    finPaneCashPos: reportPane('cash', ['cash_channel', 'cash_officer']), finPaneGlReports: reportPane('gl', ['movement', 'savings', 'branches']),
    finPaneDividends: postings,
    finPaneAssets: box => K.equipment(box, registerPane('asset', '', 'finPaneAssets')), finPaneIncome: reportPane('income', ['income']),
    finPaneProfitLoss: async box => { const years = document.createElement('div'), report = document.createElement('div'); box.append(years, report); await K.profit(years); await reportPane('pl', ['profit', 'costs', 'income'])(report); },
    finPaneBank: box => K.bankCheck(box), finPaneEntries: box => K.ledgerEntries(box),
    finPaneBalance: reportPane('balance', ['balance_sheet', 'cash_flow', 'liquidity']),
    finPaneCosts: box => K.costs(box), finPaneBudget: box => K.budget(box), finPaneOpening: box => K.openingBalances(box), finPaneVouchers: box => K.vouchers(box), finPaneFees: box => K.accountFees(box), finPaneBadLoans: box => K.badLoans(box),
    finPaneClosing: box => K.closing(box),
    payPaneOverview: payOverview, payPaneDop: async box => { const tills = document.createElement('div'), report = document.createElement('div'); box.append(tills, report); await K.tills(tills); if (['branch.reports', 'audit.read_only', 'finance.deposit', 'finance.withdrawal'].some(can)) await reportPane('dop', ['cash_officer'], { today: true })(report); },
    payPaneBackdate: box => K.backDate(box),
    payPaneClaims: box => K.claims(box),
    payPaneMass: box => K.massTransfer(box), payPaneStanding: box => K.standingOrders(box), payPaneDeposits: box => K.fixedDeposits(box), payPanePartners: box => K.partners(box),
    loanPaneOverview: loanOverview, ldCommittee: committee, loanPanePerformance: performance,
    loanPaneCollateral: box => window.vxCollateralDesk(box), loanPaneColCat: registerPane('collateral_category', ''), loanPaneColRules: box => window.vxKit.collateralRules(box), loanPaneLoanCat: registerPane('loan_category', ''),
    loanPaneGroups: box => K.loanGroups(box, registerPane('loan_group', 'The name and the size of each group. Open a group above to add its members.', 'loanPaneGroups')), loanPaneProducts: registerPane('loan_product', 'The loan form offers the active products'),
    loanPaneConfig: say2('Loan settings', 'Interest is set per product under Loan Portfolio, Products. The levels of a product set the largest loan, the longest term and the savings and shares needed. A Super Admin chooses in Admin, Transactions whether a loan that does not meet them is refused or shown to the committee. The votes needed for each loan are shown under Credit Committee; members are chosen under Admin, Users. The number of votes is fixed. The penalty, the steps for late loans and the extension are set in Admin, Transactions. Late loans are listed under Loan Performance.'),
    loanPaneRequests: box => window.vxInstantRequests(box), loanPaneSteps: box => window.vxLoanDesk(box), loanPaneChanges: box => window.vxLoanChanges(box), loanPaneCollect: box => window.vxCollectionList(box), loanPaneOverdrafts: box => K.overdrafts(box),
    auditPaneOverview: auditOverview, auditPaneList: auditList, repPaneCatalog: reports, repPaneDaily: box => window.vxDailyReports(box)
  };
  K.costKinds = registerPane('cost_type', 'The choices when a cost is recorded. Approved costs keep their name when the list changes.', 'finPaneCosts');
  const turns = {};
  async function paintOne(id) {
    const el = $id(id);
    if (!el || !me() || !el.getClientRects().length && el.childElementCount) return;
    const mine = turns[id] = (turns[id] || 0) + 1, box = document.createElement('div');
    box.dataset.pane = id;
    if (!el.childElementCount) el.innerHTML = '<p class="as-empty">Loading</p>';
    try { await PANES[id](box); } catch (e) { box.innerHTML = `<section class="dash-card ld-card"><p class="as-err" role="alert" style="margin:0">${esc(e.message)}</p></section>`; }
    if (mine === turns[id]) el.replaceChildren(box);
  }
  // Draws every pane the person can see now.
  function paint() { if (me()) Object.keys(PANES).forEach(id => { const el = $id(id), sec = el?.closest('.cbs-dashboard-view'); if (el && !el.hidden && !el.closest('[hidden]') && sec) paintOne(id); }); }

  window.renderAllFinanceModules = paint;
  window.switchSettingsTab = (tab, btn) => {
    const P = { coa: 'settingsTabCoa', products: 'settingsTabProducts', batch: 'settingsTabBatch' };
    Object.entries(P).forEach(([k, id]) => { $id(id).hidden = k !== tab; });
    btn?.parentNode.querySelectorAll('button').forEach(b => b.classList.toggle('active', b === btn));
    paint();
  };
  const after = (name, fn) => { const old = window[name]; window[name] = function () { const r = old.apply(this, arguments); fn.apply(this, arguments); return r; }; };
  // The Transaction tabs that need a right are shown only to the people who have it, as the database decides.
  const PAY_RIGHTS = { dop: ['branch.reports', 'audit.read_only', 'finance.deposit', 'finance.withdrawal', 'cash.vault', 'branch.approve'], claims: ['branch.reports', 'audit.read_only'] };
  function payTabs() {
    Object.entries(PAY_RIGHTS).forEach(([t, need]) => { const b = document.querySelector(`#paySubNav [data-pay-tab="${t}"]`); if (b) b.hidden = !need.some(can); });
    const on = document.querySelector('#paySubNav .pay-sub-btn.active'); if (on?.hidden) window.openPayTab('overview');
  }
  after('openPayTab', paint);
  after('navTo', t => { if (t === 'paymentView' && me()) payTabs(); });
  after('openLoanTab', tab => { paint(); if (tab === 'create') loanForm(); });
  // Settings, Transaction and Loan pages have no opening step of their own; the others paint from it.
  after('navTo', t => { if (['settingsConfig', 'paymentView', 'loanView'].includes(t)) { paint(); if (t === 'loanView' && !$id('loanPaneCreate').hidden) loanForm(); } });
  // Other people work at the same time: opening a list loads it again.
  after('navTo', t => { if (t === 'regHub' && me()) window.vertexHydrateMembers(); });
  ['openAccountsModule', 'openSharesModule'].forEach(n => after(n, () => { if (me()) window.vertexSyncFinancialData(); }));
  after('view', v => { if (v === 'dashboard') paint(); });

  // What the loan policy says about the chosen product and guarantee.
  function loanInfo(p, g) {
    K.sectorChoice?.(p);
    const box = $id('loanAppInfo'), d = p?.data || {}, lines = t => `<ul>${String(t || '').split('\n').filter(Boolean).map(x => `<li>${esc(x)}</li>`).join('')}</ul>`;
    box.hidden = !p;
    $id('loanAppRateBox').hidden = d.agreed !== 'Yes';
    if (d.agreed === 'Yes') { $id('loanAppRate').min = d.rate; $id('loanAppRate').placeholder = `${d.rate} or more`; }
    if (!p) return;
    const fees = window.vxLoanFees || [];
    box.innerHTML = `<h4>${esc(p.name)}</h4>${d.used_for ? `<p>${esc(d.used_for)}</p>` : ''}
      <p><b>Interest per year:</b> ${d.agreed === 'Yes' ? `by agreement, ${d.rate}% or more` : d.rate_women == null ? `${d.rate}%` : `women ${d.rate_women}%, men ${d.rate}%`}${d.commission ? ` <b>Commission:</b> ${d.commission}%${d.commission_at_payout === 'Yes' ? ' of the loan, taken at payout' : ', not taken automatically'}` : ''}</p>
      ${fees.length ? `<p><b>Taken from the loan at payout:</b> ${fees.map(f => `${esc(f.name)} ${f.data.type === 'Percentage' ? num(f.data.amount) + '%' : 'ETB ' + money(f.data.amount)}`).join(', ')}</p>` : ''}
      ${d.levels?.length ? `<h5>The member needs ${d.levels.length > 1 ? 'one of these levels' : 'this'}</h5>` + table([['Saved for'], ['Savings', 1], ['Shares', 1], ['Largest loan (ETB)', 1], ['Longest term', 1]], d.levels.map(l => [l[0] ? l[0] + ' months' : 'No minimum', l[1] ? l[1] + '% of loan' : 'No minimum', l[2] ? l[2] + '% of loan' : 'No minimum', num(l[3]), l[4] ? l[4] + ' months' : 'Set by the board'])) : ''}
      <div class="lv-docs">${d.documents ? `<div><h5>Documents</h5>${lines(d.documents)}</div>` : ''}${g?.data.documents ? `<div><h5>Guarantee: ${esc(g.name)}</h5>${lines(g.data.documents)}</div>` : ''}</div>`;
  }
  async function loanForm() {
    try {
      const [p, c, g, f] = await Promise.all(['loan_product', 'collateral', 'collateral_category', 'charge'].map(register)), old = [$id('loanAppProd').value, $id('loanAppCol').value];
      $id('loanAppProd').innerHTML = opts(p.filter(x => x.status === 'Active').map(x => [x.name, x.name]), old[0], 'Choose');
      $id('loanAppCol').innerHTML = opts(c.filter(x => x.status === 'Active').map(x => [x.id, `${x.name} (${x.code})`]), old[1], 'None');
      window.vxLoanFees = f.filter(x => x.status === 'Active' && x.data.at_payout === 'Yes');
      const info = () => loanInfo(p.find(x => x.status === 'Active' && x.name === $id('loanAppProd').value), g.find(x => x.name === c.find(y => y.id === $id('loanAppCol').value)?.data.category));
      $id('loanAppProd').onchange = $id('loanAppCol').onchange = info; info();
    } catch (e) { say(e.message, true); }
  }

  /* ---------- accounts and shares: files ---------- */
  const fileOf = (name, list, cols) => { if (!list?.length) return say('There is nothing to export', true); download(name, cols.map(c => c[0]), list.map(r => cols.map(c => r[c[1]]))); };
  window.ldExportAccounts = () => fileOf('accounts', window.ldAccRows, [['Name', 'name'], ['Customer no.', 'custNo'], ['Category', 'cat'], ['Account no.', 'accNo'], ['Type', 'type'], ['Office', 'office'], ['Credits', 'credits'], ['Debits', 'debits'], ['Reserved', 'reserved'], ['Balance', 'balance'], ['Interest', 'interest'], ['Status', 'status'], ['Registered', 'date']]);
  window.ldExportShares = () => fileOf('shares', window.ldShareRows, [['Name', 'name'], ['Customer no.', 'custNo'], ['Branch code', 'branch'], ['Phone', 'phone'], ['Category', 'cat'], ['Account no.', 'accNo'], ['Shares', 'shares'], ['Amount', 'amt'], ['Registered by', 'regBy'], ['Status', 'status'], ['Registered', 'date']]);

  /* ---------- start ---------- */
  let started = false;
  async function start() {
    if (!me() || window.vxAccess?.mode === 'blocked') return;
    badges();
    document.querySelectorAll('[data-ld-branch]').forEach(x => { x.textContent = me().branches?.name || 'All branches'; });
    try { branches = await rows(K_sb().from('branches').select('id, name').eq('is_active', true).order('name')); } catch (_) { }
    const names = branches.filter(b => isSuper() || b.id === me().branch_id).map(b => [b.name, b.name]);
    if ($id('accOffice')) $id('accOffice').innerHTML = '<option value="all">Select</option>' + opts(names);
    if ($id('vxBranch')) $id('vxBranch').innerHTML = opts(names, '', 'Any');
    window.vertexSyncFinancialData?.();
    paint();
    if (started) return;
    started = true;
    setInterval(() => { if (!document.hidden) badges(); }, 60000);
    window.addEventListener('focus', () => window.vxRefreshBadges());
  }
  document.addEventListener('vx:access', start);
  if (window.vxAccess !== undefined) start();
})();
