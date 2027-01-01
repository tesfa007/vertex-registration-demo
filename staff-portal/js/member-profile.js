// The profile of a member on one page: details, accounts, shares, loans, collateral, files and changes.
// The database says what this person may see and change (member_profile); every change is checked again by its own function. Load after tills.js, loan-changes.js and member-edit.js.
(function () {
  'use strict';
  const K = window.vxKit, home = document.querySelector('.canvas-content'); if (!K || !home) return;
  const { esc, rpc, say, when, dialog, pill, opts } = K, sb = () => window.vertexSupabase;
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), etb = v => v == null ? 'Hidden' : 'ETB ' + money(v), num = v => Number(v || 0).toLocaleString('en-US');
  const day = v => v ? new Date(v).toLocaleDateString('en-GB', { timeZone: 'Africa/Addis_Ababa', day: 'numeric', month: 'short', year: 'numeric' }) : '';
  const css = document.createElement('style');
  css.textContent = `.mp-head{display:flex;gap:18px;align-items:center;flex-wrap:wrap}.mp-photo{width:84px;height:84px;border-radius:16px;object-fit:cover;border:1px solid rgba(21,79,75,.15);background:var(--pri);color:#fff;display:grid;place-items:center;font-size:26px;font-weight:700;flex:none}.mp-head h2{margin:0 0 4px;font-size:21px;color:var(--ink);overflow-wrap:anywhere}.mp-head p{margin:0;color:var(--mut);font-size:13px;line-height:1.5}.mp-who{flex:1 1 240px;min-width:0}.mp-head .as-pill{margin:6px 6px 0 0}
    .mp-tabs{display:flex;gap:4px;overflow-x:auto;margin:16px 0;padding:5px;border-radius:12px;background:#EEF4F3;scrollbar-width:thin}.mp-tabs button{all:unset;box-sizing:border-box;cursor:pointer;white-space:nowrap;padding:8px 14px;border-radius:9px;font-size:13px;font-weight:600;color:var(--mut)}.mp-tabs button:hover{color:var(--pri)}.mp-tabs button[aria-selected=true]{background:var(--pri);color:#fff}.mp-tabs button:focus-visible{outline:2px solid var(--acc);outline-offset:1px}
    .mp-set{margin:0 0 18px}.mp-picks{display:grid;grid-template-columns:repeat(auto-fill,minmax(130px,1fr));gap:8px}.mp-pick{all:unset;box-sizing:border-box;cursor:pointer;display:grid;gap:3px;align-content:start;padding:11px 13px;border-radius:12px;border:1px dashed rgba(21,79,75,.35);font-size:13px;line-height:1.35;min-width:0}.mp-pick b{color:var(--ink);overflow-wrap:anywhere}.mp-pick small{color:var(--mut);font-size:12px}.mp-pick.on{border-style:solid;background:#F1FAF6}.mp-pick:hover{border-color:var(--pri);background:#F1FAF6}.mp-pick:focus-visible{outline:2px solid var(--pri);outline-offset:2px}.mp-set h4{margin:0 0 8px;font-size:13px;color:var(--pri)}.mp-files{display:grid;grid-template-columns:repeat(auto-fill,minmax(210px,1fr));gap:12px}.mp-file{border:1px solid rgba(21,79,75,.14);border-radius:12px;padding:12px;min-width:0;font-size:13px}.mp-file b{display:block;overflow-wrap:anywhere}.mp-file small{display:block;color:var(--mut);margin:3px 0 10px}.mp-file img{display:block;width:100%;height:120px;object-fit:contain;background:#F6F9F8;border-radius:8px;margin-bottom:10px}
    .mp-on td{background:#EBF4F3}#accTableBody tr,#shareTableBody tr{cursor:pointer}.mp-link{all:unset;cursor:pointer;font-weight:700;color:inherit}.mp-link:hover{color:var(--pri);text-decoration:underline}.mp-link:focus-visible{outline:2px solid var(--acc);outline-offset:2px}@media(max-width:560px){#memberProfileView{padding:16px 0 60px}.mp-head h2{font-size:18px}.mp-photo{width:60px;height:60px;font-size:20px}.mp-head{gap:12px}.mp-who{flex-basis:180px}#memberProfileView .dash-stats-grid{grid-template-columns:1fr 1fr;gap:10px}#memberProfileView .dash-stat-card{padding:12px;min-width:0}#memberProfileView .dash-stat-card *{overflow-wrap:anywhere}#memberProfileView .dash-stat-val,#memberProfileView .dash-stat-value,#memberProfileView .dash-stat-num{font-size:17px}#mp-pane{padding:14px}}`;
  document.head.appendChild(css);
  const page = document.createElement('section'); page.id = 'memberProfileView'; page.className = 'cbs-dashboard-view'; page.hidden = true; home.appendChild(page);
  // The same green title bar as every other page.
  const arrow = '<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" aria-hidden="true"><polyline points="15 18 9 12 15 6" /></svg>';
  const TOP = `<div class="dash-hero-card" style="padding:22px 26px"><div class="dash-hero-content"><h1 class="dash-title" style="font-size:24px">Member Profile</h1></div><div class="dash-hero-actions"><button type="button" class="btn-dash-back" style="margin-right:8px" data-back>${arrow}<span>Back</span></button><button type="button" class="btn-dash-back" data-home>${arrow}<span>Back to Dashboard</span></button></div></div>`;
  let P = null, url = {}, tab = 'details', mark = null, before = [], turn = 0;

  /* ---------- opening and closing the page ---------- */
  // Any other page that opens closes this one.
  const view = window.view; if (view) window.view = function () { page.hidden = true; return view.apply(this, arguments); };
  const back = () => { page.hidden = true; if (before.some(e => e.isConnected)) before.forEach(e => { e.hidden = false; }); else window.navTo('regHub'); };
  window.vxMemberProfile = async (id, o = {}) => {
    if (!id) return say('This member was not found', true);
    if (page.hidden) before = [...home.children].filter(e => e !== page && !e.hidden && e.offsetParent !== null);
    const modal = document.getElementById('cbsDetailModal'); if (modal) modal.hidden = true;
    if (P?.id !== id) { P = null; page.innerHTML = TOP + '<p class="as-empty">Loading</p>'; }
    tab = o.tab || 'details'; mark = o.account || null;
    before.forEach(e => { e.hidden = true; }); page.hidden = false; page.scrollIntoView({ block: 'start' });
    await load(id);
  };
  async function load(id = P?.id) {
    const mine = ++turn;
    try {
      const [d, extra, standing, joint, deposits, overdrafts, partners] = await Promise.all([rpc('member_profile', { p_member: id }), rpc('member_extras', { p_member: id }).catch(() => null), rpc('standing_list', { p_member: id }).catch(() => null), rpc('joint_page', { p_member: id }).catch(() => null), rpc('deposit_list', { p_member: id }).catch(() => null), rpc('overdraft_list', { p_member: id }).catch(() => null), rpc('partner_page', { p_member: id }).catch(() => null)]); d.deposits = deposits; d.overdrafts = overdrafts; d.partners = partners; d.extra = extra; d.standing = standing; d.joint = joint; const paths = [...new Set([...d.docs, ...d.files, ...(extra?.reps || []), ...(joint?.requests || [])].map(f => f.path))], u = {};
      if (paths.length) ((await sb().storage.from('member-docs').createSignedUrls(paths, 900)).data || []).forEach(x => { if (x?.signedUrl) u[x.path] = x.signedUrl; });
      if (mine !== turn) return; P = d; url = u; draw();
    } catch (e) { if (mine === turn) { page.innerHTML = `${TOP}<p class="as-err" role="alert">${esc(e.message)}</p>`; } }
  }
  // Runs a window of another part, and reads the member again when that window closes.
  async function then(run) { const known = new Set(document.querySelectorAll('dialog')); try { await run(); } catch (e) { return say(e.message, true); } const d = [...document.querySelectorAll('dialog[open]')].find(x => !known.has(x)); if (d) d.addEventListener('close', () => setTimeout(load, 700)); else load(); }

  /* ---------- parts ---------- */
  const facts = list => { const l = list.filter(x => x && x[1] != null && x[1] !== ''); return l.length ? `<div class="as-kv">${l.map(([k, v]) => `<div><span>${esc(k)}</span>${esc(v)}</div>`).join('')}</div>` : '<p class="as-sub">Nothing recorded.</p>'; };
  const set = (t, html) => `<div class="mp-set"><h4>${t}</h4>${html}</div>`;
  const grid = (cols, rows, none) => rows.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${cols.map(c => `<th${/ETB|Number of/.test(c) ? ' class="ld-r"' : ''}>${c}</th>`).join('')}</tr></thead><tbody>${rows.join('')}</tbody></table></div>` : `<p class="as-empty">${none}</p>`;
  const btn = (act, id, text, alt = 1) => `<button type="button" class="as-btn${alt ? ' alt' : ''} sm" data-do="${act}" data-id="${esc(id ?? '')}">${text}</button>`;
  const LIVE = { Verified: ['Open', 'ok'], Pending: ['Waits for approval', 'wait'], New: ['Waits for approval', 'wait'], Closed: ['Closed', ''], Suspended: ['Suspended', 'bad'], Dormant: ['Dormant', 'review'] }, state = s => pill(...(LIVE[s] || [s, 'review']));
  const LOAN = { Active: 'ok', Pending: 'wait', Approved: 'wait', Closed: '', Rejected: 'bad', 'Written off': 'bad' };
  const DOC = { photo: 'Photo', signature: 'Signature', national_id: 'Fayda or national ID', kebele_id: 'Kebele ID', passport: 'Passport', other_id: 'Other ID', licence: 'Licence', tin_certificate: 'TIN certificate', authority_letter: 'Authority letter', contact_id: 'ID of the contact person', bylaws: 'Bylaws' };
  // The kinds of files, in the groups of the page.
  const FILES = [['Loan papers', ['Loan application', 'Employment letter', 'Salary letter', 'Proof of income', 'Contract']], ['Guarantor', ['Guarantor ID, front', 'Guarantor ID, back', 'Guarantor letter']],
    ['Family and property', ['Marriage certificate', 'Court or family paper', 'Property paper', 'Photo of house or business']], ['Other', ['Letter', 'Certificate', 'Tax paper', 'Other']]];
  const pick = (act, id, label, sub, on) => `<button type="button" class="mp-pick${on ? ' on' : ''}" data-do="${act}" data-id="${esc(id)}"><b>${esc(label)}</b><small>${esc(sub)}</small></button>`;
  const latest = t => P.docs.find(d => d.type === t && d.status !== 'rejected');

  const VIEW = {
    details() {
      const p = P, m = p.more, v = p.institution, R = p.rights;
      return `<div class="as-row" style="margin-bottom:14px">${R.edit ? btn('edit', '', 'Change details', 0) : ''}${btn('check', '', p.status === 'verified' && !p.to_check ? 'ID and documents' : 'Check ID')}${R.app ? btn('app', '', 'Mobile app') : ''}</div>`
        + (p.own ? '<p class="ld-note">This is your own membership, so another officer must change it.</p>' : '')
        + (v ? set('Institution', facts([['TIN', v.tin], ['Kind of work', v.sector], ['Workers or members', v.workers], ['Contact person', v.contact_name], ['Position', v.contact_role], ['Email', v.email], ['Second person who signs', [v.signatory_name, v.signatory_role].filter(Boolean).join(', ')], ['Phone', p.phone]]))
          : set('Person', facts([['Full name', p.name], ['Sex', p.gender], ['Date of birth', day(p.born)], ['ID type', p.id_type], ['ID number', p.id_number], ['ID issued', m.issue], ['ID expires', m.expiry], ['Marital status', m.mar], ['Education', m.edu], ['Mother’s full name', m.mother], ['Occupation', p.occupation], ['Workplace', m.work], ['Works for', p.employer], ['Monthly income', m.income && etb(m.income)], ['Income comes from', m.income_src], ['Disability', m.disability]])))
        + set('Address and contact', facts([['Phone', p.phone], ['Email', v ? null : m.email], ['Region or city', p.city], ['Sub-city', p.subcity], ['Woreda', p.woreda], ['Kebele', m.kebele], ['House number', m.house], ['P.O. box', m.pobox]]))
        + (v ? '' : set('Emergency contact', facts([['Name', m.sos], ['Phone', m.sos_phone], ['City or sub-city', m.sos_city]])) + set('Heirs', grid(['Name', 'Relationship', 'Share', 'Phone'], p.heirs.map(h => `<tr><td><b>${esc(h.name)}</b></td><td>${esc(h.rel || '')}</td><td>${h.share ? esc(h.share) + '%' : ''}</td><td>${esc(h.phone || '')}</td></tr>`), 'No heir recorded.')))
        + set('Membership', facts([['Member number', p.number], ['Branch', p.branch], ['Member since', day(p.joined)], ['Registered by', p.by || 'The member, or not recorded'], ['Mobile app', p.app ? 'Has a sign-in' : 'Not connected'], p.left_at && ['Left on', day(p.left_at)]]));
    },
    accounts() {
      const R = P.rights;
      return `<div class="as-row" style="margin-bottom:14px">${R.new_account ? btn('newacc', '', 'New account', 0) : ''}${K.feePart?.(P) || ''}</div>` + grid(['Account', 'Balance (ETB)', 'Interest', 'Status', ''], P.accounts.map(a => { const wait = ['Pending', 'New'].includes(a.status), fixed = P.deposits?.rows.some(d => d.account === a.number && d.status === 'Active'), open = a.status === 'Verified' && !fixed; return `<tr${a.number === mark ? ' class="mp-on"' : ''}><td><b>${esc(a.category)}</b><div class="as-sub">${esc(a.number)}, ${esc(a.type)}, opened ${day(a.opened)}${a.matures ? `, until ${day(a.matures)}` : ''}</div></td><td class="ld-r"><b>${a.balance == null ? 'Hidden' : money(a.balance)}</b>${Number(a.reserved) ? `<div class="as-sub">${money(a.reserved)} reserved</div>` : ''}</td><td>${num(a.rate)}%</td><td>${state(a.status)}</td>
        <td><div class="as-row">${P.balances ? btn('statement', a.id, 'Statement') : ''}${open && R.deposit ? btn('deposit', a.number, 'Deposit') : ''}${open && R.withdraw ? btn('withdraw', a.number, 'Withdraw') : ''}${open && R.transfer ? btn('transfer', a.number, 'Transfer') : ''}${R.account_status && wait ? btn('ok', a.number, 'Approve', 0) : ''}${R.account_status && a.status === 'Verified' ? btn('suspend', a.number, 'Suspend') : ''}${R.account_status && /Suspen/.test(a.status) ? btn('ok', a.number, 'Activate') : ''}${a.status === 'Dormant' && (R.deposit || R.edit || R.account_status) ? btn('wake', a.id, 'Open again', 0) : ''}${R.account_end && !wait && !fixed && a.status !== 'Closed' ? btn('end', a.number, 'Close for good') : ''}</div></td></tr>`; }), 'No accounts yet.') + (K.jointPart?.(P) || '') + (K.extras?.holds(P) || '') + (K.depositPart?.(P) || '') + (K.overdraftPart?.(P) || '') + (K.partnerPart?.(P) || '') + (K.standingPart?.(P) || '');
    },
    reps: () => K.extras?.reps(P) || '',
    shares: () => grid(['Date', 'Number of shares', 'Price (ETB)', 'Together (ETB)', 'Kind', 'Status'], P.shares.map(s => `<tr><td>${day(s.at)}</td><td class="ld-r"><b>${num(s.count)}</b></td><td class="ld-r">${money(s.price)}</td><td class="ld-r">${money(s.total)}</td><td>${esc(s.category)}</td><td>${pill(s.status === 'Verified' ? 'Approved' : s.status, s.status === 'Verified' ? 'ok' : s.status === 'Pending' ? 'wait' : 'bad')}</td></tr>`), 'No shares yet.'),
    loans: () => `<div class="as-row" style="margin-bottom:14px">${P.rights.loan ? btn('newloan', '', 'New loan application', 0) : ''}</div>` + grid(['Loan', 'Amount (ETB)', 'Still owed (ETB)', 'Status', ''], P.loans.map(l => `<tr><td><b>${esc(l.product)}</b><div class="as-sub">${esc(l.number)}, ${day(l.at)}, ${num(l.months)} months</div></td><td class="ld-r">${money(l.amount)}</td><td class="ld-r"><b>${money(l.owed)}</b></td><td>${pill(l.status, LOAN[l.status])}${l.late ? `<div class="as-sub">${num(l.late)} days late</div>` : ''}</td><td>${btn('loan', l.id, 'Open')}</td></tr>`), 'No loans yet.'),
    collateral() {
      const G = { Asked: 'wait', Offered: 'wait', Accepted: 'ok', Refused: 'bad', Withdrawn: '' }, line = g => `<tr><td><b>${esc(g.who || '')}</b><div class="as-sub">${{ collateral: 'Property or paper', member: 'Another member', own: 'Own money' }[g.kind]}</div></td><td>${esc(g.loan)}<div class="as-sub">${esc(g.loan_status)}</div></td><td class="ld-r">${g.amount == null ? '' : money(g.amount)}</td><td>${pill(g.status, G[g.status])}</td><td>${btn('loan', g.loan_id, 'Open loan')}</td></tr>`, cols = ['Guarantee', 'Loan', 'Amount (ETB)', 'Status', ''];
      const loans = waiting(), R = P.rights.collateral;
      return (R ? set('Add collateral', `<div class="mp-picks">${P.kinds.map(k => pick('newcol', k.name, k.name, `${k.papers.length} papers`)).join('')}${loans.length ? pick('loan', loans[0].id, 'Member who guarantees', `Open loan ${loans[0].number}`) : ''}</div>`) : '')
        + set('Property and papers', grid(['Collateral', 'Papers and approval', 'Value (ETB)', 'Used for', ''], P.collateral.map(c => `<tr><td><b>${esc(c.name)}</b><div class="as-sub">${esc([c.code, c.category, c.owner && `owner ${c.owner}`].filter(Boolean).join(', '))}</div>${K.ended(c.data).map(t => pill(t, 'bad')).join('')}</td><td>${K.paperPill(c.check, c.files)}${c.status === 'Active' ? K.checkPill(c.check) : ''}</td><td class="ld-r"><b>${money(c.value)}</b><div class="as-sub">covers ${money(c.cover)}</div></td><td>${c.loans.length ? c.loans.map(esc).join(', ') : c.status === 'Active' ? pill('Free', 'ok') : pill('Off', '')}</td><td><div class="as-row">${btn('papers', c.id, c.check.can_review && c.check.ready ? 'Check and approve' : 'Papers', !(c.check.can_review && c.check.ready))}${R ? btn('editcol', c.id, 'Change') + (loans.length && c.status === 'Active' ? btn('usecol', c.id, 'Use for a loan') : '') + (c.loans.length ? '' : btn('flipcol', c.id, c.status === 'Active' ? 'Switch off' : 'Switch on')) : ''}</div></td></tr>`), 'No collateral recorded.'))
        + set('Guarantees of the loans of this member', grid(cols, P.guarantees.filter(g => g.mine).map(line), 'None.')) + set('This member guarantees for others', grid(['Borrower', ...cols.slice(1)], P.guarantees.filter(g => !g.mine).map(line), 'None.'));
    },
    files() {
      const R = P.rights, pic = (p, label) => url[p] ? (/\.pdf$/.test(p) ? '' : `<img src="${esc(url[p])}" alt="${esc(label)}" loading="lazy">`) : '', open = p => url[p] ? `<a class="as-btn alt sm" href="${esc(url[p])}" target="_blank" rel="noopener">Open</a>` : '<span class="as-sub">Cannot be opened</span>';
      const own = Object.keys(DOC).map(t => [t, latest(t)]).filter(x => x[1] || ['photo', 'signature'].includes(x[0]) && P.kind === 'individual');
      const n = k => P.files.filter(f => f.kind === k).length, count = k => n(k) ? `${n(k)} added` : 'Not added', ids = own.filter(x => x[1] && !['photo', 'signature'].includes(x[0])).length;
      return (R.docs ? set('Add a file', `<div class="mp-picks">${P.kind === 'individual' || latest('photo') ? pick('doc', 'photo', 'Photo', latest('photo') ? 'Added' : 'Missing', latest('photo')) : ''}${pick('doc', 'signature', 'Signature', latest('signature') ? 'Added' : 'Missing', latest('signature'))}${pick('idscan', '', P.kind === 'individual' ? 'ID scan' : 'Papers of the institution', ids ? `${ids} added` : 'Missing', ids)}</div>`)
        + FILES.map(([g, l]) => set(g, `<div class="mp-picks">${l.map(k => pick('addfile', k, k, count(k), n(k))).join('')}</div>`)).join('') : '')
        + set('Photo, signature and ID', `<div class="mp-files">${own.map(([t, d]) => `<div class="mp-file">${d ? pic(d.path, DOC[t]) : ''}<b>${DOC[t]}</b><small>${d ? `${day(d.at)}. ${d.status === 'approved' ? 'Checked' : 'On file'}` : 'Missing'}</small>${d ? open(d.path) : ''}</div>`).join('') || '<p class="as-sub">Nothing on file.</p>'}</div>`)
        + set('Files', P.files.length ? `<div class="mp-files">${P.files.map(f => `<div class="mp-file">${pic(f.path, f.title)}<b>${esc(f.title)}</b><small>${esc(f.kind)}${/\.pdf$/.test(f.path) ? ', PDF' : ''}. ${day(f.at)}${f.by ? `, ${esc(f.by)}` : ''}</small><div class="as-row">${open(f.path)}${R.remove_file ? btn('rmfile', f.id, 'Remove') : ''}</div></div>`).join('')}</div>` : '<p class="as-empty">No files yet. Papers of collateral are kept under Collateral.</p>');
    },
    changes: () => `<div class="as-row" style="margin-bottom:14px">${btn('history', '', 'All transactions')}</div>` + (P.changes ? grid(['When', 'Who', 'What', 'Changed'], P.changes.map(c => `<tr><td>${esc(when(c.at))}</td><td>${esc(c.who)}</td><td>${esc(c.what)}</td><td class="as-sub" style="overflow-wrap:anywhere">${esc(c.fields.map(f => f.replace(/_/g, ' ')).join(', '))}</td></tr>`), 'No changes recorded.') : '<p class="as-sub">Your access does not include the list of changes.</p>')
  };
  const TABS = [['details', 'Details'], ['accounts', 'Accounts', () => P.accounts.length], ['shares', 'Shares'], ['loans', 'Loans', () => P.loans.length], ['collateral', 'Collateral', () => P.collateral.length], ['reps', 'Representatives', () => (P.extra?.reps || []).filter(r => r.status === 'Active').length], ['files', 'Files', () => P.files.length + Object.keys(DOC).filter(latest).length], ['changes', 'History']];

  function draw() {
    const p = P, ph = latest('photo'), sum = (l, f) => l.reduce((s, x) => s + Number(f(x) || 0), 0), open = p.accounts.filter(a => a.status !== 'Closed'), good = p.shares.filter(s => s.status === 'Verified');
    const st = p.left_at ? ['Not a member any more', ''] : p.to_check ? ['ID to check', 'wait'] : ({ verified: ['ID checked', 'ok'], rejected: ['Refused', 'bad'], kyc_waiting: ['ID to check', 'wait'], pending: ['Not finished', 'wait'] })[p.status] || [p.status, 'review'];
    page.innerHTML = `${TOP}
      <section class="dash-card ld-card"><div class="mp-head">${ph && url[ph.path] ? `<img class="mp-photo" src="${esc(url[ph.path])}" alt="Photo of ${esc(p.name)}">` : `<div class="mp-photo" aria-hidden="true">${esc(p.name.split(' ').map(w => w[0]).join('').slice(0, 2).toUpperCase())}</div>`}
        <div class="mp-who"><h2>${esc(p.name)}</h2><p>${esc([p.number, p.phone, p.branch].filter(Boolean).join(', '))}</p>${pill(...st)}${p.kind === 'individual' ? '' : pill(p.kind === 'mini_sacco' ? 'Mini-SACCO' : 'Institution', 'review')}${p.app ? pill('Uses the app', 'ok') : ''}${p.loans.some(l => l.late) ? pill('Loan late', 'bad') : ''}</div></div></section>`
      + K.tiles([['Savings', p.balances ? etb(sum(open, a => a.balance)) : 'Hidden', `${open.length} account${open.length === 1 ? '' : 's'}`], ['Shares', num(sum(good, s => s.count)), etb(sum(good, s => s.total))], ['Still owed on loans', etb(sum(p.loans, l => l.owed)), `${p.loans.filter(l => l.status === 'Active').length} running`], ['Collateral', etb(sum(p.collateral.filter(c => c.status === 'Active'), c => c.value)), `${p.collateral.length} recorded`]])
      + `<div class="mp-tabs" role="tablist" aria-label="Parts of the profile">${TABS.map(([k, l, n]) => `<button type="button" role="tab" id="mp-t-${k}" aria-controls="mp-pane" aria-selected="${k === tab}" tabindex="${k === tab ? 0 : -1}" data-tab="${k}">${l}${n && n() ? ` (${n()})` : ''}</button>`).join('')}</div><section class="dash-card ld-card" id="mp-pane" role="tabpanel" aria-labelledby="mp-t-${tab}">${VIEW[tab]()}</section>`;
  }

  /* ---------- actions ---------- */
  const row = no => CBS_ACCOUNTS_DATA.find(a => a.accNo === no), person = () => REG_CUSTOMERS.find(c => c._dbId === P.id);
  function pay(kind, no) {
    const [box, preview] = { deposit: ['depMem', 'depAcctPreview'], withdraw: ['wdMem', 'wdAcctPreview'], transfer: ['trFrom', 'trSenderPreview'] }[kind];
    window.navTo('paymentView'); window.openPayTab(kind); document.getElementById(box).value = no; window.lookupPayAccount(box, preview);
  }
  const pickFile = accept => new Promise(res => { const i = document.createElement('input'); i.type = 'file'; i.accept = accept; i.onchange = () => res(i.files[0] || null); i.click(); });
  async function document_(type) { const f = await pickFile('image/*'); if (f) { const r = await window.vertexMemberDocs.upload({ _dbId: P.id }, type, f); if (!r.error) { window.vertexHydrateMembers?.(); load(); } } }
  const idScan = () => dialog('Add ID scan', `<div class="as-form"><label>Kind of ID<select class="pay-input" name="t">${opts(P.kind === 'individual' ? [['national_id', 'Fayda or national ID'], ['kebele_id', 'Kebele ID'], ['passport', 'Passport'], ['other_id', 'Other ID']] : [['licence', 'Licence'], ['tin_certificate', 'TIN certificate'], ['authority_letter', 'Authority letter'], ['contact_id', 'ID of the contact person'], ['bylaws', 'Bylaws']])}</select></label><label>Picture<input class="pay-input" name="f" type="file" accept="image/*" required></label></div>`, { save: 'Save', onSave: async (_, d) => { const r = await window.vertexMemberDocs.upload({ _dbId: P.id }, d.get('t'), d.get('f')); if (r.error) throw r.error; load(); } });
  // One or more files of one kind. Without a name of its own, a file is called like its kind.
  const addFile = kind => dialog('Add: ' + kind, `<div class="as-form"><label class="full">Name (optional)<input class="pay-input" name="title" minlength="3" maxlength="70" placeholder="${esc(kind)}"></label><label class="full">Pictures or PDF<input class="pay-input" name="file" type="file" accept="image/*,application/pdf" multiple required><small>Up to 10 files, each up to 5 MB. Only staff who may see this member can open them.</small></label></div>`, {
    save: 'Save', onSave: async (_, d) => {
      const l = d.getAll('file'), name = String(d.get('title') || '').trim() || kind, ready = []; if (l.length > 10) throw new Error('Choose up to 10 files');
      for (const f of l) ready.push(await K.readyFile(f));
      let n = 0; try { for (const r of ready) { await K.sendFile({ member: P.id, ready: r, kind, title: ready.length > 1 ? `${name}, ${n + 1}` : name }); n++; } } catch (e) { if (n) load(); throw new Error(n ? `${n} of ${ready.length} files are saved. ${e.message}` : e.message); }
      say(n === 1 ? 'File saved' : `${n} files saved`); load();
    }
  });
  const waiting = () => P.loans.filter(l => l.status === 'Pending' && l.product !== 'Instant Credit');
  const collateral = (id, type) => { const c = id && P.collateral.find(x => x.id === id); window.vxCollateralForm({ kinds: P.kinds, item: c ? { ...c, member: P.name } : null, person: { id: P.id, name: P.name }, type, loans: c ? [] : waiting(), done: load }); };
  const papers = id => { const c = P.collateral.find(x => x.id === id); K.collateralPapers({ id, name: c.name, code: c.code, member: P.id, value: c.value, papers: c.papers, files: c.files, check: c.check, can: P.rights.collateral, done: load, again: async () => (await rpc('member_profile', { p_member: P.id })).collateral.find(x => x.id === id) }); };
  const useFor = id => { const c = P.collateral.find(x => x.id === id); dialog('Use for a loan', `<p><b>${esc(c.name)}</b>, ${etb(c.value)}. It covers up to ${etb(c.cover)}.</p><div class="as-form"><label class="full">Loan request<select class="pay-input" name="loan" required>${opts(waiting().map(l => [l.id, `${l.number}, ${etb(l.amount)}`]), waiting()[0].id)}</select></label></div>`, { save: 'Use it', onSave: async (_, d) => { await rpc('link_member_collateral', { p_item: id, p_loan: d.get('loan') }); say('It now guarantees this loan'); load(); } }); };
  const flip = async id => { const c = P.collateral.find(x => x.id === id), off = c.status === 'Active'; if (off && !await K.sure('Switch this collateral off?', { yes: 'Switch off', list: [['Collateral', c.name], ['Code', c.code]], text: 'It stays on record, but it cannot be used for a loan.' })) return; await rpc('save_register_item', { p_id: id, p_kind: 'collateral', p_data: { status: off ? 'Inactive' : 'Active' } }); say('Saved'); load(); };
  const TYPE = t => { const s = String(t || '').replace(/_/g, ' '); return s.charAt(0).toUpperCase() + s.slice(1); };
  function statement(id) {
    const a = P.accounts.find(x => x.id === id), to = new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Addis_Ababa' }), from = new Date(Date.parse(to) - 90 * 864e5).toISOString().slice(0, 10); let last = null;
    const w = dialog(`Statement of ${a.number}`, `<div class="as-tools"><label class="ld-f">From<input class="pay-input" type="date" name="from" value="${from}"></label><label class="ld-f">To<input class="pay-input" type="date" name="to" value="${to}"></label><button type="button" class="as-btn" data-show>Show</button><button type="button" class="as-btn alt" data-csv disabled>Export</button></div><div data-out aria-live="polite" style="margin-top:12px"></div>`); w.classList.add('ms-dialog');
    const q = s => w.querySelector(s), show = async () => {
      const out = q('[data-out]'); out.innerHTML = '<p class="as-empty">Loading</p>';
      try {
        const s = last = await rpc('account_statement', { p_account: id, p_from: q('[name=from]').value || null, p_to: q('[name=to]').value || null }); q('[data-csv]').disabled = !s.rows.length;
        out.innerHTML = facts([['Account', `${s.number}, ${s.category}`], ['Member', s.member], ['Balance at the start', etb(s.start)], ['Money in', etb(s.in)], ['Money out', etb(s.out)], ['Balance at the end', etb(s.end)]]) + '<div style="margin-top:14px">' + grid(['Date', 'What', 'In (ETB)', 'Out (ETB)', 'Balance (ETB)'], s.rows.map(r => `<tr><td>${esc(when(r.at))}<div class="as-sub">${esc(r.ref)}</div></td><td>${esc(TYPE(r.type))}<div class="as-sub">${esc([r.text, r.channel].filter(Boolean).join('. '))}</div></td><td class="ld-r">${r.in == null ? '' : money(r.in)}</td><td class="ld-r">${r.out == null ? '' : money(r.out)}</td><td class="ld-r"><b>${money(r.balance)}</b></td></tr>`), 'No money moved in this period.') + '</div>' + (s.count > s.rows.length ? `<p class="as-sub">Only the latest ${num(s.rows.length)} of ${num(s.count)} are shown.</p>` : '');
      } catch (e) { out.innerHTML = `<p class="as-err" role="alert">${esc(e.message)}</p>`; }
    };
    q('[data-show]').onclick = show; q('[data-csv]').onclick = () => K.download(`statement-${last.number}`, ['Date', 'Reference', 'What', 'Text', 'Channel', 'In', 'Out', 'Balance'], last.rows.map(r => [when(r.at), r.ref, TYPE(r.type), r.text, r.channel, r.in, r.out, r.balance])); show();
  }
  const acc = async (no, status, msg, bad) => { const a = row(no); if (!a) return say('Reload the page and try again', true); await window.vxAccountActions.set(a, status, msg, bad); load(); };
  const DO = {
    edit: () => then(() => (P.kind === 'individual' ? window.vxMemberEdit : window.vxMemberCheck)(P.id)), check: () => then(() => window.vxMemberCheck(P.id)), app: () => then(() => window.vxAppAccess(P.id)), history: () => window.vxMemberHistory(P.id),
    statement, deposit: n => pay('deposit', n), withdraw: n => pay('withdraw', n), transfer: n => pay('transfer', n), ok: n => acc(n, 'Verified', `Account ${n} is active`), suspend: n => acc(n, 'Suspended', `Account ${n} suspended`, true), end: n => acc(n, 'Closed', `Account ${n} closed`, true),
    newacc: () => { const c = person(); if (!c) return say('Reload the page and try again', true); window.vxAccountActions.create(c); const m = document.getElementById('vxModal'), o = new MutationObserver(() => { if (m.hidden) { o.disconnect(); setTimeout(load, 900); } }); o.observe(m, { attributes: true, attributeFilter: ['hidden'] }); },
    wake: id => { const a = P.accounts.find(x => x.id === id); K.askWakeup({ id, member: P.name, account: a.number, category: a.category }, load); },
    loan: id => K.loanDetail(id), newloan: () => { window.navTo('loanView'); window.openLoanTab('create'); }, newcol: k => collateral(null, k), editcol: id => collateral(id), papers, usecol: useFor, flipcol: flip,
    addfile: addFile, doc: t => document_(t), idscan: idScan, rmfile: id => K.removeFile(id, P.files.find(x => x.id === id).title, load)
  };
  page.addEventListener('click', e => {
    if (e.target.closest('[data-back]')) return back();
    if (e.target.closest('[data-home]')) { page.hidden = true; return window.navTo('dashboard'); }
    const t = e.target.closest('[data-tab]'), b = e.target.closest('[data-do]');
    if (t) { tab = t.dataset.tab; mark = null; draw(); page.querySelector(`[data-tab="${tab}"]`).focus({ preventScroll: true }); }
    if (b) Promise.resolve().then(() => (DO[b.dataset.do] || K.extras.DO[b.dataset.do])(b.dataset.id, P, load, url)).catch(x => say(x.message, true));
  });
  page.addEventListener('keydown', e => { const i = TABS.findIndex(t => t[0] === tab), n = { ArrowRight: i + 1, ArrowLeft: i - 1, Home: 0, End: TABS.length - 1 }[e.key]; if (e.target.closest('[data-tab]') && n != null) { e.preventDefault(); page.querySelector(`[data-tab="${TABS[(n + TABS.length) % TABS.length][0]}"]`).click(); } });

  /* ---------- where it opens ---------- */
  // Pressing an account, a share or a member in the lists opens the person. The menus in the last column keep working.
  window.vxAccountDetail = a => window.vxMemberProfile(a.memberId, { tab: 'accounts', account: a.accNo });
  window.vxShareDetail = s => window.vxMemberProfile(s.memberId, { tab: 'shares' });
  document.addEventListener('click', e => {
    const tr = e.target.closest('#accTableBody tr, #shareTableBody tr'); if (!tr || e.target.closest('button, a, input, select, label')) return;
    if (tr.closest('#accTableBody')) { const a = row(tr.cells[3]?.textContent.trim()); if (a) window.vxAccountDetail(a); }
    else { const no = tr.querySelector('.cbs-code-chip')?.textContent.trim(), s = CBS_SHARES_DATA.find(x => x.custNo === no); if (s) window.vxShareDetail(s); }
  });
  const table = window.renderAccountsTable;
  if (table) window.renderAccountsTable = function () {
    const r = table.apply(this, arguments);
    document.querySelectorAll('#accTableBody tr').forEach(tr => { const b = tr.cells[0]?.querySelector('b') || tr.cells[0], no = tr.cells[3]?.textContent.trim(); if (!b || !row(no) || tr.querySelector('.mp-link')) return; const t = b.textContent.trim(), x = document.createElement('button'); x.type = 'button'; x.className = 'mp-link'; x.textContent = t; x.title = 'Open the profile'; x.onclick = () => window.vxAccountDetail(row(no)); b.replaceChildren(x); });
    return r;
  };
})();
