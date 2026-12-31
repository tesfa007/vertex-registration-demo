// Global Search with filters: what, status, branch, dates, amount and order. Members, accounts, shares and loans are already on the
// page; transactions are asked from the database with the same filters. Load after live-data.js and details.js.
(function () {
  'use strict';
  const K = window.vxKit, view = document.getElementById('searchView'); if (!K || !view) return;
  const { esc, opts, pill, nice, say, when, rows, download } = K, $id = id => document.getElementById(id);
  const css = document.createElement('style');
  css.textContent = `.gs-main{display:grid;grid-template-columns:190px minmax(0,1fr) auto auto;gap:8px}.gs-more{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px;margin-top:14px;padding-top:14px;border-top:1px solid rgba(21,79,75,.12)}.gs-more[hidden]{display:none}.gs-more label{font-size:12px;font-weight:600;color:var(--mut)}.gs-more .pay-input{width:100%;margin-top:4px}
    .gs-quick{display:flex;flex-wrap:wrap;gap:6px;margin-top:12px;align-items:center}.gs-quick button{all:unset;cursor:pointer;font-size:12.5px;font-weight:600;padding:6px 12px;border-radius:999px;border:1px solid rgba(21,79,75,.22);color:var(--ink)}.gs-quick button[aria-pressed=true]{background:var(--pri);border-color:var(--pri);color:#fff}.gs-quick button:focus-visible{outline:2px solid var(--pri);outline-offset:2px}
    .gs-n{display:inline-block;min-width:18px;margin-left:6px;padding:0 5px;border-radius:9px;background:var(--pri);color:#fff;font-size:11px;text-align:center}.gs-n[hidden]{display:none}#globalSearchTbody td:nth-child(3){min-width:120px}#globalSearchTbody .as-pill{white-space:normal}#globalSearchTbody td:first-child{white-space:nowrap}@media(max-width:700px){.gs-main{grid-template-columns:1fr 1fr}.gs-main #globalSearchInput{grid-column:1/-1;grid-row:1}}`;
  document.head.appendChild(css);
  const etb = v => typeof v === 'number' && !isNaN(v) ? 'ETB ' + v.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }) : v || '';
  const TZ = { timeZone: 'Africa/Addis_Ababa' }, dayOf = v => v ? new Date(v).toLocaleDateString('en-CA', TZ) : '';
  const nice2 = v => v ? new Date(v).toLocaleDateString('en-GB', { ...TZ, day: '2-digit', month: 'short', year: 'numeric' }) : '';
  const TYPES = { deposit: 'Deposits', withdrawal: 'Withdrawals', transfer: 'Transfers', share_purchase: 'Share purchases', share_refund: 'Shares paid back or sold', loan_disbursement: 'Loan payouts', loan_repayment: 'Loan repayments', fee: 'Fees', loan_interest: 'Loan interest', savings_interest: 'Savings interest', dividend: 'Dividends', reversal: 'Reversals' };
  const KINDS = [['all', 'Everything'], ['members', 'Members'], ['accounts', 'Accounts'], ['shares', 'Shares'], ['requests', 'Loan requests'], ['loans', 'Loans'], ['transactions', 'Transactions']];
  const STATUS = {
    members: ['Verified', 'Pending', 'Rejected', 'Inactive'], accounts: ['Verified', 'Pending', 'Suspended', 'Inactive', 'Dormant', 'Closed'], shares: ['Verified', 'Pending', 'Rejected'],
    requests: ['Pending', 'Approved', 'Rejected'], loans: ['Active', 'Closed', 'Written off'], transactions: ['Completed', 'Pending', 'Rejected']
  };
  const CHANNELS = ['Cash', 'Telebirr SuperApp', 'CBE Birr', 'AwashBirr', 'Dashen Amole', 'Chapa Gateway', 'Bank Transfer', 'Internal'];
  const ORDER = [['new', 'Newest first'], ['old', 'Oldest first'], ['big', 'Largest amount first'], ['small', 'Smallest amount first'], ['name', 'Name, A to Z']];

  const box = $id('globalSearchInput').closest('.dash-card'), field = (label, name, html) => `<label data-g="${name}">${label}${html}</label>`;
  box.innerHTML = `<form><div class="gs-main"><select class="pay-input" id="globalSearchScope" aria-label="What to search">${opts(KINDS)}</select>
      <input class="pay-input" id="globalSearchInput" type="search" autocomplete="off" aria-label="Search" placeholder="Name, member ID, phone, Fayda number, account, loan or reference">
      <button type="button" class="as-btn alt" data-more aria-expanded="false">Filters<span class="gs-n" hidden></span></button><button class="as-btn">Search</button></div>
    <div class="gs-quick" role="group" aria-label="Period">${[['', 'Any date'], ['0', 'Today'], ['6', 'Last 7 days'], ['29', 'Last 30 days'], ['m', 'This month'], ['y', 'This year']].map(([v, l]) => `<button type="button" data-days="${v}" aria-pressed="${!v}">${l}</button>`).join('')}</div>
    <div class="gs-more" hidden>
      ${field('Status', 'status', '<select class="pay-input" name="status"></select>')}${field('Branch', 'branch', '<select class="pay-input" name="branch"></select>')}
      ${field('Type', 'type', `<select class="pay-input" name="type">${opts(Object.entries(TYPES), '', 'All types')}</select>`)}${field('Paid through', 'channel', `<select class="pay-input" name="channel">${opts(CHANNELS.map(c => [c, c]), '', 'All')}</select>`)}${field('Product', 'product', '<select class="pay-input" name="product"></select>')}
      ${field('From', 'from', '<input class="pay-input" type="date" name="from">')}${field('To', 'to', '<input class="pay-input" type="date" name="to">')}
      ${field('Smallest amount (ETB)', 'min', '<input class="pay-input" type="number" name="min" min="0" step="0.01" inputmode="decimal">')}${field('Largest amount (ETB)', 'max', '<input class="pay-input" type="number" name="max" min="0" step="0.01" inputmode="decimal">')}
      ${field('Order', 'order', `<select class="pay-input" name="order">${opts(ORDER, 'new')}</select>`)}
      <div style="align-self:end"><button type="button" class="as-btn alt" data-reset>Clear all</button></div></div></form>`;
  const form = box.querySelector('form'), f = form.elements, scope = $id('globalSearchScope'), input = $id('globalSearchInput'), body = $id('globalSearchTbody'), count = $id('globalSearchCount'), more = box.querySelector('.gs-more'), moreBtn = box.querySelector('[data-more]');
  const head = count.closest('.dash-card-header'); head.insertAdjacentHTML('beforeend', '<button type="button" class="as-btn alt" data-csv disabled>Export CSV</button>');
  const csv = head.querySelector('[data-csv]'), table = body.closest('table'); table.querySelector('thead').innerHTML = '<tr><th>Type</th><th>Reference</th><th>Name</th><th>Details</th><th class="ld-r">Amount (ETB)</th><th>Date</th><th>Status</th><th></th></tr>';
  const COLS = 8, empty = t => { body.innerHTML = `<tr><td colspan="${COLS}" class="as-empty">${esc(t)}</td></tr>`; };

  // The choices follow what is searched and what exists.
  function choices() {
    const w = scope.value, keep = (n, list, all) => { const v = f[n].value; f[n].innerHTML = opts(list.map(x => [x, x]), list.includes(v) ? v : '', all); };
    keep('status', w === 'all' ? [...new Set(Object.values(STATUS).flat())] : STATUS[w], 'All');
    keep('branch', [...new Set([...REG_CUSTOMERS.map(c => c.branch), ...CBS_ACCOUNTS_DATA.map(a => a.office)])].filter(Boolean).sort(), 'All branches');
    keep('product', [...new Set(LOAN_FILES.map(l => l.product))].filter(Boolean).sort(), 'All products');
    const show = (n, on) => { box.querySelector(`[data-g=${n}]`).hidden = !on; if (!on) f[n].value = ''; };
    show('type', w === 'transactions'); show('channel', w === 'transactions'); show('product', ['loans', 'requests'].includes(w));
    show('min', w !== 'members'); show('max', w !== 'members');
  }
  const FILTERS = ['status', 'branch', 'type', 'channel', 'product', 'from', 'to', 'min', 'max'];
  const set = () => FILTERS.filter(n => f[n].value);

  let turn = 0, found = [], timer;
  async function run() {
    const mine = ++turn, q = input.value.trim().toLowerCase(), w = scope.value, on = set(), v = n => f[n].value;
    const badge = moreBtn.querySelector('.gs-n'); badge.hidden = !on.length; badge.textContent = on.length;
    csv.disabled = true; found = [];
    if (q.length < 2 && !on.length && w === 'all') { count.textContent = 'Type at least two letters or numbers, or choose a filter'; return empty('Results appear here.'); }
    if (q.length === 1) { count.textContent = 'Type at least two letters or numbers'; return empty('Results appear here.'); }
    if (v('from') && v('to') && v('from') > v('to')) { count.textContent = ''; return empty('The first day is after the last day.'); }
    const min = v('min') === '' ? null : Number(v('min')), max = v('max') === '' ? null : Number(v('max'));
    const text = (...l) => !q || l.some(x => String(x || '').toLowerCase().includes(q)), want = k => w === 'all' || w === k;
    // One check for every kind of record. A record without the asked value, like the amount of a member, does not match.
    const fits = r => (!v('status') || (r.states || [r.status]).some(s => s === v('status') || v('status') === 'Suspended' && /suspen/i.test(s))) && (!v('branch') || r.branch === v('branch')) && (!v('product') || r.product === v('product'))
      && (!v('from') || dayOf(r.at) >= v('from')) && (!v('to') || r.at && dayOf(r.at) <= v('to')) && (min === null || typeof r.amount === 'number' && r.amount >= min) && (max === null || typeof r.amount === 'number' && r.amount <= max);
    let out = [], cut = false; const member = new Map(REG_CUSTOMERS.map(c => [c._dbId, c]));
    if (!['type', 'channel'].some(n => v(n))) {
      if (want('members')) REG_CUSTOMERS.filter(c => text(c.name, c.id, c.phone, c.fan, c.fin, c.employer)).forEach(c => out.push({ kind: 'Member', ref: c.id, name: c.name, info: [c.phone, c.branch].filter(Boolean).join(', '), at: c.createdAt, status: c.kyc, states: [{ verified: 'Verified', pending: 'Pending', kyc_waiting: 'Pending', rejected: 'Rejected' }[c.status], c.leftAt && 'Inactive'], good: c.status === 'verified', branch: c.branch, open: () => window.quickFixCustomer(c.id) }));
      if (want('accounts')) CBS_ACCOUNTS_DATA.filter(a => text(a.accNo, a.name, a.custNo, a.phone)).forEach(a => out.push({ kind: 'Account', ref: a.accNo, name: a.name, info: [a.cat, a.office].filter(Boolean).join(', '), amount: a.money, at: a.at, status: a.status, branch: a.office, open: () => window.vxAccountDetail(a) }));
      if (want('shares')) CBS_SHARES_DATA.filter(s => text(s.name, s.custNo, s.accNo, s.phone)).forEach(s => out.push({ kind: 'Shares', ref: s.custNo, name: s.name, info: `${s.shares} share${Number(s.count) === 1 ? '' : 's'}, ${s.cat}`, amount: s.total, at: s.at, status: s.status, branch: s.office, open: () => window.vxShareDetail(s) }));
      LOAN_FILES.forEach(l => {
        const ask = ['Requested', 'Pending', 'Approved', 'Rejected'].includes(l.status);
        if (!(w === 'all' || (ask ? w === 'requests' : w === 'loans')) || !text(l.id, l.customer, l.purpose)) return;
        out.push({ kind: ask ? 'Loan request' : 'Loan', ref: l.id, name: l.customer, info: `${l.product}, ${l.term} month${l.term === 1 ? '' : 's'}${l.status === 'Active' ? `, ${etb(l._outstanding)} still owed` : ''}`, amount: l.reqAmt, at: l.at, status: ask && l.status !== 'Rejected' ? l.stage : l.status, states: [l.status === 'Requested' ? 'Pending' : l.status], product: l.product, branch: l.branch, open: () => K.loanDetail(l._dbId) });
      });
      out = out.filter(fits);
    }
    if (want('transactions') && !v('product')) {
      count.textContent = 'Searching';
      try {
        const T = () => {
          let t = window.vertexSupabase.from('transactions').select('tx_ref, tx_type, amount, status, payment_gateway, gateway_ref, narration, created_at, member_id, branches!inner(name)').limit(200);
          if (v('status')) t = t.eq('status', v('status')); if (v('type')) t = t.eq('tx_type', v('type')); if (v('channel')) t = t.eq('payment_gateway', v('channel')); if (v('branch')) t = t.eq('branches.name', v('branch'));
          if (v('from')) t = t.gte('created_at', v('from') + 'T00:00:00+03:00'); if (v('to')) t = t.lte('created_at', v('to') + 'T23:59:59.999+03:00');
          if (min !== null) t = t.gte('amount', min); if (max !== null) t = t.lte('amount', max);
          const o = v('order'); return o === 'big' || o === 'small' ? t.order('amount', { ascending: o === 'small' }) : t.order('created_at', { ascending: o === 'old' });
        };
        // Commas, brackets and signs with a meaning in a search pattern are left out.
        const s = q.replace(/[%_\\,()*."']/g, ''), ids = q ? REG_CUSTOMERS.filter(c => text(c.name, c.id, c.phone)).slice(0, 60).map(c => c._dbId) : [], none = v('status') && !STATUS.transactions.includes(v('status'));
        const l = none ? [] : await Promise.all(!q ? [rows(T())] : [...(s ? [rows(T().or(`tx_ref.ilike.%${s}%,gateway_ref.ilike.%${s}%,narration.ilike.%${s}%`))] : []), ...(ids.length ? [rows(T().in('member_id', ids))] : [])]);
        if (mine !== turn) return;
        cut = l.some(x => x.length === 200);
        [...new Map(l.flat().map(t => [t.tx_ref, t])).values()].forEach(t => { const c = member.get(t.member_id); out.push({ kind: 'Transaction', ref: t.tx_ref, name: c ? `${c.name} (${c.id})` : '', info: [nice(t.tx_type), t.payment_gateway || 'Internal', t.narration].filter(Boolean).join(', '), amount: Number(t.amount), at: t.created_at, status: t.status, branch: t.branches?.name, open: () => K.txDetail(t.tx_ref) }); });
      } catch (e) { if (mine === turn) say(e.message, true); }
    }
    if (mine !== turn) return;
    const o = v('order') || 'new', a = r => typeof r.amount === 'number' ? r.amount : null, low = o === 'small' ? Infinity : -Infinity;
    out.sort(o === 'name' ? (x, y) => x.name.localeCompare(y.name) : o === 'big' ? (x, y) => (a(y) ?? low) - (a(x) ?? low) : o === 'small' ? (x, y) => (a(x) ?? low) - (a(y) ?? low) : (x, y) => (o === 'old' ? 1 : -1) * String(x.at || '').localeCompare(String(y.at || '')));
    found = out; csv.disabled = !out.length;
    const by = {}; out.forEach(r => { by[r.kind] = (by[r.kind] || 0) + 1; });
    count.textContent = `${out.length.toLocaleString()} result${out.length === 1 ? '' : 's'}${Object.keys(by).length > 1 ? ` (${Object.entries(by).map(([k, n]) => `${n} ${k.toLowerCase()}${n === 1 || k === 'Shares' ? '' : 's'}`).join(', ')})` : ''}${out.length > 100 ? ', the first 100 are shown' : ''}${cut ? '. Only 200 transactions are read, use the filters to see others' : ''}`;
    if (!out.length) return empty('Nothing matches. Try fewer filters or another word.');
    body.innerHTML = out.slice(0, 100).map((r, i) => `<tr><td>${esc(r.kind)}</td><td><span class="cbs-code-chip">${esc(r.ref)}</span></td><td><b>${esc(r.name)}</b></td><td>${esc(r.info)}</td><td class="ld-r">${typeof r.amount === 'number' ? etb(r.amount).slice(4) : esc(r.amount || '')}</td><td style="white-space:nowrap">${esc(nice2(r.at))}</td><td>${pill(r.status, r.good || /^(Verified|Active|Completed|Closed)$/.test(r.status) ? 'ok' : /Reject|Refus|Written/.test(r.status) ? 'bad' : 'wait')}</td><td class="ld-r"><button type="button" class="btn-table-action" data-hit="${i}">View</button></td></tr>`).join('');
  }
  window.runGlobalCbsSearch = () => { clearTimeout(timer); choices(); return run(); };
  const soon = () => { clearTimeout(timer); timer = setTimeout(run, 300); };
  const press = v => box.querySelectorAll('[data-days]').forEach(b => b.setAttribute('aria-pressed', b.dataset.days === v));
  form.onsubmit = e => { e.preventDefault(); window.runGlobalCbsSearch(); };
  input.oninput = soon;
  form.addEventListener('change', e => { if (e.target === input) return; if (['from', 'to'].includes(e.target.name)) press(f.from.value || f.to.value ? '-' : ''); window.runGlobalCbsSearch(); });
  box.onclick = e => {
    const b = e.target.closest('button'); if (!b) return;
    if ('more' in b.dataset) { more.hidden = !more.hidden; b.setAttribute('aria-expanded', !more.hidden); choices(); }
    if ('days' in b.dataset) {
      const d = b.dataset.days, today = dayOf(Date.now()); press(d);
      f.to.value = d ? today : ''; f.from.value = !d ? '' : d === 'm' ? today.slice(0, 8) + '01' : d === 'y' ? today.slice(0, 5) + '01-01' : dayOf(Date.now() - d * 864e5);
      window.runGlobalCbsSearch();
    }
    if ('reset' in b.dataset) { input.value = ''; scope.value = 'all'; f.order.value = 'new'; FILTERS.forEach(n => { f[n].value = ''; }); press(''); window.runGlobalCbsSearch(); input.focus(); }
  };
  body.onclick = e => { const b = e.target.closest('[data-hit]'); if (b) found[b.dataset.hit].open(); };
  csv.onclick = () => download('search', ['Type', 'Reference', 'Name', 'Details', 'Amount', 'Date', 'Status', 'Branch'], found.map(r => [r.kind, r.ref, r.name, r.info, r.amount ?? '', r.at ? when(r.at) : '', r.status, r.branch || '']));
  choices(); count.textContent = 'Type at least two letters or numbers, or choose a filter'; empty('Results appear here.');
})();
