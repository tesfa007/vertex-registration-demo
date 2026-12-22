/* Vertex staff portal add-on. Load AFTER branch-portal.js and the last inline <script>. */
(function () {
  'use strict';
  const el = id => document.getElementById(id);
  const val = id => (el(id)?.value || '').trim();
  const norm = s => String(s || '').toLowerCase().replace(/[\s-]/g, '');
  const phoneKey = s => String(s || '').replace(/\D/g, '').slice(-9);
  const today = () => new Date().toLocaleDateString('en-US', { month: 'short', day: '2-digit', year: 'numeric' });
  const isoDay = s => { const d = new Date(s); return isNaN(d) ? '' : `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
  const find = key => REG_CUSTOMERS.find(c => norm(c.id) === norm(key) || (phoneKey(key).length === 9 && phoneKey(c.phone) === phoneKey(key)));
  const accountsOf = c => CBS_ACCOUNTS_DATA.filter(a => norm(a.custNo) === norm(c.id));
  CBS_ACCOUNTS_DATA.forEach(a => a.custNo = a.custNo.replace('VTX-', 'VTX'));

  // Seed rich account statuses so every tab (New, Pending, Verified, Suspension, Inactive, Dormant, Closed) has live data
  if (typeof CBS_ACCOUNTS_DATA !== 'undefined' && CBS_ACCOUNTS_DATA.length < 8) {
    CBS_ACCOUNTS_DATA.push(
      { name: 'Tigist Hailemariam', custNo: 'VTX0018017', cat: 'Compulsory Saving', accNo: '1004501205', type: 'Personal', office: 'Bole Main', credits: '18,000', debits: '2,000', reserved: '0', balance: '16,000', interest: '8.5%', status: 'New', phone: '0955667788' },
      { name: 'Yohannes Assefa', custNo: 'VTX0018016', cat: 'Voluntary Saving', accNo: '1004501206', type: 'Personal', office: 'Kirkos', credits: '35,000', debits: '12,000', reserved: '5,000', balance: '23,000', interest: '7.5%', status: 'Suspended', phone: '0966778899' },
      { name: 'Bereket Tadesse', custNo: 'VTX0018015', cat: 'Regular Saving', accNo: '1004501207', type: 'Personal', office: 'Piassa', credits: '42,000', debits: '8,000', reserved: '10,000', balance: '34,000', interest: '8.5%', status: 'Credit Suspension', phone: '0977889900' },
      { name: 'Frehiwot Bekele', custNo: 'VTX0018014', cat: 'Compulsory Saving', accNo: '1004501208', type: 'Personal', office: 'Bole Main', credits: '19,500', debits: '4,500', reserved: '0', balance: '15,000', interest: '8.5%', status: 'Debit Suspension', phone: '0988990011' },
      { name: 'GirmaTesfaye', custNo: 'VTX0018013', cat: 'Voluntary Saving', accNo: '1004501209', type: 'Personal', office: 'Kirkos', credits: '9,000', debits: '1,000', reserved: '0', balance: '8,000', interest: '7.5%', status: 'Under Suspension', phone: '0910112233' },
      { name: 'Hanna Solomon', custNo: 'VTX0018012', cat: 'Regular Saving', accNo: '1004501210', type: 'Personal', office: 'Piassa', credits: '5,000', debits: '4,800', reserved: '0', balance: '200', interest: '8.5%', status: 'Inactive', phone: '0911223399' },
      { name: 'Kaleb Mulugeta', custNo: 'VTX0018011', cat: 'Compulsory Saving', accNo: '1004501211', type: 'Personal', office: 'Bole Main', credits: '3,200', debits: '0', reserved: '0', balance: '3,200', interest: '8.5%', status: 'Dormant', phone: '0922334499' },
      { name: 'Rahel Alemu', custNo: 'VTX0018010', cat: 'Voluntary Saving', accNo: '1004501212', type: 'Personal', office: 'Kirkos', credits: '22,000', debits: '22,000', reserved: '0', balance: '0', interest: '0%', status: 'Closed', phone: '0933445599' }
    );
  }

  // Seed rich Share records for every tab (Upgrade, Downgrade, History, NewDividend, DivHistory, ChangeOps, Import)
  if (typeof CBS_SHARES_DATA !== 'undefined' && CBS_SHARES_DATA.length < 10) {
    CBS_SHARES_DATA.push(
      { name: 'Selamawit Girma Kebede', custNo: 'VTX0018020', branch: '121212', phone: '0922334455', cat: 'UPGRADE (+10 SHARES)', accNo: '54245134451', bal: '10,000', div: '1,200', shares: '10', amt: '10,000', regBy: 'Selam-VTX', status: 'Upgrade' },
      { name: 'Dawit Yohannes Mengistu', custNo: 'VTX0018019', branch: '21', phone: '0933445566', cat: 'UPGRADE (+5 SHARES)', accNo: '54245134452', bal: '5,000', div: '600', shares: '5', amt: '5,000', regBy: 'Addis-VTX', status: 'Upgrade' },
      { name: 'Meron Tadesse Wolde', custNo: 'VTX0018018', branch: '121212', phone: '0944556677', cat: 'DOWNGRADE (-3 SHARES)', accNo: '54245134453', bal: '7,000', div: '840', shares: '3', amt: '3,000', regBy: 'Addis-VTX', status: 'Downgrade' },
      { name: 'Yohannes Assefa', custNo: 'VTX0018016', branch: '21', phone: '0966778899', cat: 'SHARE PURCHASE', accNo: '54245134454', bal: '15,000', div: '1,800', shares: '15', amt: '15,000', regBy: 'Selam-VTX', status: 'History' },
      { name: 'Tigist Hailemariam', custNo: 'VTX0018017', branch: '121212', phone: '0955667788', cat: 'ANNUAL DIVIDEND 12%', accNo: '54245134455', bal: '20,000', div: '2,400', shares: '20', amt: '2,400', regBy: 'System-CBS', status: 'NewDividend' },
      { name: 'Bereket Tadesse', custNo: 'VTX0018015', branch: '121212', phone: '0977889900', cat: 'FY2025 DIVIDEND PAID', accNo: '54245134456', bal: '12,000', div: '1,440', shares: '12', amt: '1,440', regBy: 'System-CBS', status: 'DivHistory' },
      { name: 'Frehiwot Bekele', custNo: 'VTX0018014', branch: '21', phone: '0988990011', cat: 'BENEFICIARY UPDATE', accNo: '54245134457', bal: '8,000', div: '960', shares: '8', amt: '8,000', regBy: 'Selam-VTX', status: 'ChangeOps' },
      { name: 'Kaleb Mulugeta', custNo: 'VTX0018011', branch: '121212', phone: '0922334499', cat: 'BULK CSV IMPORT', accNo: '54245134458', bal: '6,000', div: '720', shares: '6', amt: '6,000', regBy: 'Import-Batch', status: 'Import' }
    );
  }

  /* ---------- messages ---------- */
  function toast(msg, bad) {
    let t = el('vxToast');
    if (!t) { t = document.createElement('div'); t.id = 'vxToast'; t.setAttribute('role', 'status'); document.body.appendChild(t); }
    t.textContent = msg;
    t.className = 'show' + (bad ? ' bad' : '');
    clearTimeout(toast.timer);
    toast.timer = setTimeout(() => t.className = '', 3200);
  }
  window.showToast = toast;
  window.showModuleNotice = m => toast(m);

  /* ---------- advanced search ---------- */
  const input = (id, label, type = 'text') => `<label>${label}<input id="${id}" type="${type}" autocomplete="off"></label>`;
  const select = (id, label, opts) => `<label>${label}<select id="${id}"><option value="">Any</option>${opts.map(([v, t]) => `<option value="${v}">${t}</option>`).join('')}</select></label>`;
  const FILTERS = ['vxName', 'vxId', 'vxPhone', 'vxFan', 'vxFin', 'vxAcc', 'vxStatus', 'vxChannel', 'vxBranch', 'vxPhoto', 'vxSig', 'vxFrom', 'vxTo'];
  const yesNo = [['yes', 'Present'], ['no', 'Missing']];
  const panel = document.createElement('div');
  panel.id = 'vxFilters';
  panel.innerHTML = `<div class="vx-grid">
    ${input('vxName', 'Full name')}${input('vxId', 'Customer ID')}${input('vxPhone', 'Phone')}${input('vxFan', 'Fayda FAN')}${input('vxFin', 'Fayda FIN')}${input('vxAcc', 'Account number')}
    ${select('vxStatus', 'KYC status', [['pending', 'Pending'], ['kyc_waiting', 'KYC waiting'], ['verified', 'Verified']])}
    ${select('vxChannel', 'Channel', [['fayda', 'Fayda'], ['manual', 'Manual']])}
    ${select('vxBranch', 'Branch', [...new Set(REG_CUSTOMERS.map(c => c.branch))].map(b => [b, b]))}
    ${select('vxPhoto', 'Photo', yesNo)}${select('vxSig', 'Signature', yesNo)}
    ${input('vxFrom', 'Registered from', 'date')}${input('vxTo', 'Registered to', 'date')}
  </div><div class="vx-actions"><span id="vxCount"></span>
    <button type="button" class="btn s" id="vxClear">Clear</button><button type="button" class="btn p" id="vxExport">Export CSV</button></div>`;
  const pane = el('regHubTablePane');
  if (pane) pane.insertBefore(panel, pane.querySelector('.dash-table-responsive'));

  function matches(c) {
    const f = Object.fromEntries(FILTERS.map(id => [id, val(id)]));
    const has = (data, q) => !q || norm(data).includes(norm(q));
    const quick = val('regQueryInput');
    const accs = accountsOf(c).map(a => a.accNo).join(' ');
    if (quick && !has([c.name, c.id, c.phone, c.fan, c.fin, accs].join(' '), quick)) return false;
    if (!has(c.name, f.vxName) || !has(c.id, f.vxId) || !has(c.phone, f.vxPhone) || !has(c.fan, f.vxFan) || !has(c.fin, f.vxFin) || !has(accs, f.vxAcc)) return false;
    if (f.vxStatus && c.status !== f.vxStatus) return false;
    if (f.vxChannel && (/manual/i.test(`${c.idType} ${c.fan}`) ? 'manual' : 'fayda') !== f.vxChannel) return false;
    if (f.vxBranch && c.branch !== f.vxBranch) return false;
    if (f.vxPhoto && c.hasPhoto !== (f.vxPhoto === 'yes')) return false;
    if (f.vxSig && c.hasSig !== (f.vxSig === 'yes')) return false;
    const d = isoDay(c.joinDate);
    return !(f.vxFrom && d < f.vxFrom) && !(f.vxTo && d > f.vxTo);
  }

  /* ---------- customer table ---------- */
  const IN_MODULE = {
    pending: c => c.status === 'pending', verified: c => c.status === 'verified', kyc_waiting: c => c.status === 'kyc_waiting',
    empty_photo: c => !c.hasPhoto, no_sig: c => !c.hasSig, ready: c => c.status === 'verified' && !accountsOf(c).length
  };
  REG_META.ready = ['Ready for Account', 'Verified customers who do not have a savings account yet'];
  let visible = [];
  const pill = (ok, yes, no) => `<span class="dash-status-pill ${ok ? 'ok' : 'review'}">${ok ? yes : no}</span>`;
  const button = (act, c, text) => `<button type="button" class="btn-table-action" data-vx="${act}" data-id="${esc(c.id)}">${text}</button>`;

  window.renderRegCustomerTable = function () {
    const mod = currentRegModule;
    panel.hidden = mod !== 'query';
    const hasQuery = mod !== 'query' || FILTERS.some(id => val(id)) || Boolean(val('regQueryInput'));
    const tblWrap = pane ? pane.querySelector('.dash-table-responsive') : null;
    if (tblWrap) tblWrap.hidden = !hasQuery;
    visible = REG_CUSTOMERS.filter(c => (!IN_MODULE[mod] || IN_MODULE[mod](c)) && (mod === 'query' ? matches(c) : !val('regQueryInput') || norm([c.name, c.id, c.phone, c.fan].join(' ')).includes(norm(val('regQueryInput')))));
    el('regHubTbody').innerHTML = visible.map(c => {
      const next = !c.hasPhoto ? button('photo', c, 'Add Photo') : !c.hasSig ? button('sign', c, 'Capture Sign')
        : c.status !== 'verified' ? button('verify', c, 'Verify KYC') : !accountsOf(c).length ? button('account', c, 'Create Account') : '';
      return `<tr><td><b>${esc(c.name)}</b></td><td><span class="cbs-code-chip">${esc(c.id)}</span></td>
        <td><b>${esc(c.phone)}</b><div class="vx-sub">${esc(c.fan)}</div></td>
        <td>${pill(c.hasPhoto, 'Uploaded', 'Missing')}</td><td>${pill(c.hasSig, 'Signed', 'Missing')}</td><td>${pill(c.status === 'verified', esc(c.kyc), esc(c.kyc))}</td>
        <td class="vx-row-actions">${next}${button('inspect', c, 'Inspect')}</td></tr>`;
    }).join('') || '<tr><td colspan="7" class="vx-empty">No matching customers found.</td></tr>';
    el('vxCount').textContent = `${visible.length} result(s)`;
    updateCounts();
  };

  function updateCounts() {
    document.querySelectorAll('.reg-hub-tile[data-reg-mod]').forEach(t => {
      const m = t.dataset.regMod, badge = t.querySelector('.reg-tile-count');
      if (m === 'all' || IN_MODULE[m]) badge.textContent = REG_CUSTOMERS.filter(IN_MODULE[m] || (() => true)).length;
    });
  }

  const ready = document.createElement('button');
  ready.type = 'button';
  ready.className = 'reg-hub-tile';
  ready.dataset.regMod = 'ready';
  ready.innerHTML = '<div class="reg-tile-top"><span class="reg-tile-count"></span></div><div class="reg-tile-title">Ready for Account</div><div class="reg-tile-sub">Verified, no account yet</div>';
  ready.onclick = () => openRegModule('ready', ready);
  if (el('regHubGrid')) el('regHubGrid').appendChild(ready);

  /* ---------- row actions ---------- */
  function pickImage(done) {
    const f = document.createElement('input');
    f.type = 'file';
    f.accept = 'image/*';
    f.onchange = () => { if (f.files[0]) done(URL.createObjectURL(f.files[0]), f.files[0]); };
    f.click();
  }
  const refresh = () => renderRegCustomerTable();

  function act(name, c) {
    if (name === 'photo') pickImage(async (url, file) => { c.photo = url; c.hasPhoto = true; toast(`Photo added for ${c.name}`); refresh(); if (window.vertexMemberDocs) { const r = await window.vertexMemberDocs.upload(c, 'photo', file); if (r.error) { c.hasPhoto = false; c.photo = ''; refresh(); } } });
    else if (name === 'sign') pickImage(async (url, file) => { c.signature = url; c.hasSig = true; toast(`Signature added for ${c.name}`); refresh(); if (window.vertexMemberDocs) { const r = await window.vertexMemberDocs.upload(c, 'signature', file); if (r.error) { c.hasSig = false; c.signature = ''; refresh(); } } });
    else if (name === 'verify') {
      if (!confirm(`Confirm that you checked the ID documents of ${c.name}?`)) return;
      const done = () => { c.status = 'verified'; c.kyc = 'Verified'; toast(`${c.name} is verified and ready for account creation`); refresh(); };
      // Saved members count as verified only after the database accepts it.
      if (window.vertexMemberDocs && c._dbId) window.vertexMemberDocs.verify(c).then(r => { if (!r.error) done(); });
      else done();
    } else if (name === 'account') openAccountForm(c);
    else inspect(c);
  }
  if (el('regHubTbody')) {
    el('regHubTbody').addEventListener('click', e => {
      const b = e.target.closest('[data-vx]');
      if (b) act(b.dataset.vx, find(b.dataset.id));
    });
  }
  window.quickFixCustomer = id => { const c = find(id); if (c) act('inspect', c); };

  function inspect(c) {
    openDetailModal('CUSTOMER', c.name, [['Customer ID', c.id], ['Phone', c.phone], ['FAN', c.fan], ['Status', c.frozen || c.kyc],
      ['Registered', c.joinDate], ['Accounts', accountsOf(c).map(a => a.accNo).join(', ') || 'None yet']], '', c.id);
  }

  /* ---------- account creation ---------- */
  const modal = document.createElement('div');
  modal.id = 'vxModal';
  modal.hidden = true;
  modal.innerHTML = `<form><h3>Create savings account</h3>
    <label id="vxSearchWrap">Search customer (ID, Phone, or Name)<input id="vxCustSearch" type="text" placeholder="e.g. VTX0018021 or 0911..." autocomplete="off"></label>
    <p id="vxWho" style="margin:6px 0 0;font-size:12px;font-weight:700;color:#154F4B"></p>
    <label>Account category<select id="vxCat"><option>Compulsory Saving</option><option>Voluntary Saving</option><option>Regular Saving</option><option>Kids Saving</option><option>Time Deposit</option></select></label>
    <label>Account type<select id="vxAccType"><option>Personal</option><option>Group</option><option>Company</option></select></label>
    <label>Planned opening deposit (ETB, optional)<input id="vxDep" type="number" min="0" step="0.01"></label><div style="font-size:11px;color:#667;margin:-4px 0 6px">Money is posted through Deposit once the account is approved.</div>
    <div class="vx-actions"><button type="button" class="btn s" id="vxCancel">Cancel</button><button type="submit" class="btn p" id="vxCreateBtn">Create account</button></div></form>`;
  document.body.appendChild(modal);
  let target = null;

  function openAccountForm(c) {
    target = c || null;
    modal.querySelector('form').reset();
    const searchWrap = el('vxSearchWrap');
    const searchInp = el('vxCustSearch');
    if (c) {
      if (searchWrap) searchWrap.hidden = true;
      el('vxWho').textContent = `${c.name} · ${c.id} · ${c.phone}`;
    } else {
      if (searchWrap) searchWrap.hidden = false;
      if (searchInp) searchInp.value = '';
      el('vxWho').textContent = 'Type Customer ID, Phone, or Name above to find member...';
    }
    modal.hidden = false;
  }
  if (el('vxCustSearch')) {
    el('vxCustSearch').addEventListener('input', () => {
      const q = norm(val('vxCustSearch'));
      if (!q) { target = null; el('vxWho').textContent = 'Type Customer ID, Phone, or Name above to find member...'; return; }
      const match = REG_CUSTOMERS.find(c => norm(c.id).includes(q) || norm(c.phone).includes(q) || norm(c.name).includes(q));
      if (match) {
        target = match;
        el('vxWho').textContent = `✓ Found: ${match.name} · ${match.id} · ${match.phone} (${match.kyc})`;
      } else {
        target = null;
        el('vxWho').textContent = 'No matching customer found';
      }
    });
  }
  el('vxCancel').onclick = () => modal.hidden = true;
  modal.querySelector('form').onsubmit = async e => {
    e.preventDefault();
    if (!target) return toast('Please search and select a valid customer first', true);
    const ops = window.vertexFinanceOps;
    const live = ops && ops.available();
    let accNo, dbId;
    if (live) {
      if (!target._dbId) return toast('This is a demo record that is not in the database. Register a real customer first.', true);
      const r = await ops.createAccount(target._dbId, val('vxCat'), val('vxAccType') || 'Personal');
      if (r.error) return toast('Could not create account: ' + r.error, true);
      accNo = r.data.account_number; dbId = r.data.id;
    } else {
      accNo = String(1 + Math.max(1004501200, ...CBS_ACCOUNTS_DATA.map(a => Number(a.accNo))));
    }
    CBS_ACCOUNTS_DATA.unshift({ _dbId: dbId, name: target.name, custNo: target.id, cat: val('vxCat'), accNo, type: val('vxAccType') || 'Personal', office: target.branch,
      credits: '0', debits: '0', reserved: '0', balance: '0', interest: '8.5%', status: 'Pending', phone: target.phone, date: isoDay(new Date()) });
    modal.hidden = true;
    toast(`Account ${accNo} created for ${target.name}, pending approval. Deposits can be made once it is approved.`);
    refresh();
    renderAccountsTable();
  };

  // Change account status in the database first (when the row is a real account), then update the screen.
  async function setAccStatus(a, status, okMsg, bad) {
    if (a._dbId && window.vertexFinanceOps && window.vertexFinanceOps.available()) {
      const r = await window.vertexFinanceOps.setAccountStatus(a._dbId, status);
      if (r.error) return toast(r.error, true);
    }
    a.status = status; toast(okMsg, bad); window.renderAccountsTable();
  }

  const baseAccounts = window.renderAccountsTable;
  window.renderAccountsTable = function () {
    baseAccounts();
    document.querySelectorAll('#accTableBody tr').forEach(tr => {
      const accCell = tr.cells[3];
      const actCell = tr.cells[12];
      if (!accCell || !actCell) return;
      const a = CBS_ACCOUNTS_DATA.find(x => x.accNo === accCell.textContent.trim());
      if (!a) return;
      actCell.innerHTML = `<button type="button" class="btn-table-action" data-acc-menu="${a.accNo}" title="Actions" style="padding:4px 10px;font-weight:800;font-size:15px">⋮</button>`;
    });
  };

  let accMenuEl = null;
  function closeAccMenu() {
    if (accMenuEl) { accMenuEl.remove(); accMenuEl = null; }
  }
  document.addEventListener('click', e => {
    if (accMenuEl && !e.target.closest('#vxAccMenu') && !e.target.closest('[data-acc-menu]')) closeAccMenu();
  });

  if (el('accTableBody')) {
    el('accTableBody').addEventListener('click', e => {
      const menuBtn = e.target.closest('[data-acc-menu]');
      if (!menuBtn) return;
      e.stopPropagation();
      closeAccMenu();
      const a = CBS_ACCOUNTS_DATA.find(x => x.accNo === menuBtn.dataset.accMenu);
      if (!a) return;

      accMenuEl = document.createElement('div');
      accMenuEl.id = 'vxAccMenu';
      accMenuEl.style.cssText = 'position:fixed;z-index:10002;min-width:155px;background:#fff;border:1px solid rgba(21,79,75,0.16);border-radius:12px;box-shadow:0 10px 28px rgba(10,38,36,0.18);padding:6px;display:flex;flex-direction:column;gap:2px';
      const rect = menuBtn.getBoundingClientRect();
      accMenuEl.style.top = (rect.bottom + 4) + 'px';
      accMenuEl.style.left = Math.max(8, rect.right - 155) + 'px';

      const item = (label, fn) => {
        const b = document.createElement('button');
        b.type = 'button';
        b.className = 'pay-sub-btn';
        b.style.cssText = 'text-align:left;width:100%;padding:7px 10px;font-size:12px';
        b.textContent = label;
        b.onclick = () => { closeAccMenu(); fn(); };
        accMenuEl.appendChild(b);
      };

      item('👁 Open Details', () => openDetailModal('ACCOUNT', a.name, [['Account no.', a.accNo], ['Category', a.cat], ['Balance (ETB)', a.balance], ['Status', a.status]], '', a.custNo));
      if (a.status === 'Pending') {
        item('✓ Approve', () => setAccStatus(a, 'Verified', `Account ${a.accNo} (${a.name}) is now Verified & Active`));
        item('🗑 Delete Account', async () => { if (a._dbId && window.vertexFinanceOps?.available()) { const r = await window.vertexFinanceOps.setAccountStatus(a._dbId, 'Closed'); if (r.error) return toast(r.error, true); } const idx = CBS_ACCOUNTS_DATA.indexOf(a); if (idx > -1) CBS_ACCOUNTS_DATA.splice(idx, 1); toast(`Account ${a.accNo} closed and removed`, true); window.renderAccountsTable(); });
      } else if (a.status === 'Verified') {
        item('⏸ Suspend', () => setAccStatus(a, 'Suspended', `Account ${a.accNo} suspended`, true));
      } else if (/Suspend/i.test(a.status)) {
        item('✓ Activate', () => setAccStatus(a, 'Verified', `Account ${a.accNo} (${a.name}) is now Verified & Active`));
      } else if (a.status === 'Closed') {
        item('🗑 Delete Account', () => { const idx = CBS_ACCOUNTS_DATA.indexOf(a); if (idx > -1) CBS_ACCOUNTS_DATA.splice(idx, 1); toast(`Closed account ${a.accNo} deleted`, true); window.renderAccountsTable(); });
      }
      document.body.appendChild(accMenuEl);
    });
  }

  /* ---------- new registration -> pending customer ---------- */
  window.submitApplication = async function (d) {
    if (find(d.phone)) toast('Note: another customer already uses this phone number', true);
    const next = 1 + Math.max(...REG_CUSTOMERS.map(c => Number((String(c.id).match(/\d+$/) || [0])[0])));
    const id = 'VTX' + String(next).padStart(7, '0');
    const photo = el('photo')?.files[0];
    const fayda = d.channel === 'Fayda';
    REG_CUSTOMERS.unshift({
      id, memberNumber: id, name: [d.fn, d.fa, d.gf].filter(Boolean).join(' '), phone: d.phone,
      fan: fayda ? (d.fan || 'Fayda FIN') : 'Manual ' + (d.idtype || ''), fin: d.fin || '',
      idType: fayda ? 'Fayda NID' : `Manual (${d.idtype})`, hasPhoto: !!photo, photo: photo ? URL.createObjectURL(photo) : '',
      hasSig: false, status: 'pending', kyc: 'Pending', joinDate: today(), branch: 'Bole Main',
      address: [d.subcity, d.woreda, d.region].filter(Boolean).join(', '), occupation: d.prof || '',
      accounts: [], bal: 0, totalBalance: 0, loanLimit: 0, activeLoan: 0
    });
    toast(`${id} saved as a pending customer`);
    refresh();
    return true;
  };

  document.addEventListener('click', e => {
    const b = e.target.closest('#rev .success-actions .btn.p');
    if (!b) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    resetAllData();
    navTo('pick');
  }, true);

  /* ---------- customer operations ---------- */
  const opsPane = el('regHubOpsPane');
  if (opsPane) {
    const ops = opsPane.querySelectorAll('.reg-op-card');
    const opButton = (i, fn) => { const b = ops[i]?.querySelector('button'); if (b) { b.removeAttribute('onclick'); b.onclick = fn; } };
    const lookup = id => { const c = find(val(id)); if (!c) toast('Customer not found. Check the ID or phone.', true); return c; };
    opButton(0, () => {
      const c = lookup('opPhoneId'), phone = val('opNewPhone').replace(/[\s-]/g, '');
      if (!c) return;
      if (!/^(\+251|0)?[79]\d{8}$/.test(phone)) return toast('Enter a valid Ethiopian phone number', true);
      if (find(phone) && find(phone) !== c) return toast('That number belongs to another customer', true);
      c.phone = phone;
      accountsOf(c).forEach(a => a.phone = phone);
      toast(`Phone updated for ${c.name}`); refresh();
    });
    opButton(1, () => {
      const c = lookup('opStatusId');
      if (!c) return;
      const choice = ops[1].querySelector('select').value;
      c.frozen = /Hold/.test(choice) ? 'Compliance hold' : '';
      toast(`${c.name}: ${choice}`);
    });
    opButton(2, () => { const c = lookup('opPinId'); if (c) toast(`Demo only: no SMS is sent. PIN reset noted for ${c.name}`); });
  }

  window.handleImportPhones = function () {
    const all = val('importPhonesText').split(/[\r\n,;]+/).map(s => s.replace(/[\s-]/g, '')).filter(Boolean);
    const good = [...new Map(all.filter(p => /^(\+251|0)?[79]\d{8}$/.test(p)).map(p => [phoneKey(p), p])).values()];
    const fresh = good.filter(p => !find(p));
    const out = el('importPhonesResult');
    out.hidden = false;
    out.textContent = `${fresh.length} new number(s) ready to invite. ${good.length - fresh.length} already registered. ${all.length - good.length} invalid or repeated.`;
  };

  /* ---------- search controls ---------- */
  panel.addEventListener('input', refresh);
  window.handleRegQuery = refresh;
  el('vxClear').onclick = () => { [...FILTERS, 'regQueryInput'].forEach(id => el(id).value = ''); refresh(); };
  el('vxExport').onclick = () => {
    const cell = v => { const s = String(v ?? ''); return `"${(/^[=+\-@]/.test(s) ? "'" + s : s).replace(/"/g, '""')}"`; };
    const rows = [['Customer ID', 'Name', 'Phone', 'FAN', 'Status', 'Branch', 'Registered'], ...visible.map(c => [c.id, c.name, c.phone, c.fan, c.kyc, c.branch, c.joinDate])];
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob(['\uFEFF' + rows.map(r => r.map(cell).join(',')).join('\r\n')], { type: 'text/csv' }));
    a.download = 'customers.csv';
    a.click();
  };
  document.addEventListener('keydown', e => { if (e.key === 'Escape') { modal.hidden = true; shareModal.hidden = true; } });

  /* ---------- + New Account (from Accounts Header) ---------- */
  const accHeaderBtns = document.querySelectorAll('#mod-accounts .btn-dash-primary');
  accHeaderBtns.forEach(btn => {
    if (/New Account/i.test(btn.textContent)) {
      btn.onclick = () => openAccountForm(null);
    }
  });

  /* ---------- + Buy Shares / + New Share Modal (with Customer Search) ---------- */
  const shareModal = document.createElement('div');
  shareModal.id = 'vxShareModal';
  shareModal.hidden = true;
  shareModal.style.cssText = 'position:fixed;inset:0;z-index:10000;display:flex;align-items:center;justify-content:center;padding:16px;background:rgba(10,43,41,.5)';
  shareModal.innerHTML = `<form style="width:100%;max-width:450px;padding:22px;border-radius:18px;background:#fff">
    <h3 style="margin:0 0 4px">Buy / Allocate Member Shares</h3>
    <p style="font-size:12px;color:#5F7A77;margin:0 0 12px">Search a registered member by ID, Phone, Account No., or Name</p>
    <label style="display:block;font-size:11.5px;font-weight:700;color:#5F7A77">Search Member (ID, Phone, Account, or Name)
      <input id="vxShareSearch" type="text" placeholder="e.g. VTX0018021, 0911..., 100450..., or Name" autocomplete="off" style="display:block;width:100%;margin-top:4px;padding:8px 10px;border:1px solid #CDD8D7;border-radius:9px">
    </label>
    <p id="vxShareWho" style="margin:6px 0 0;font-size:12px;font-weight:700;color:#154F4B">Type above to find member with active account...</p>
    <label style="display:block;font-size:11.5px;font-weight:700;color:#5F7A77;margin-top:10px">Share Category
      <select id="vxShareCat" style="display:block;width:100%;margin-top:4px;padding:8px 10px;border:1px solid #CDD8D7;border-radius:9px">
        <option>MEMBERS SHARE</option><option>MEMBERSHIP SHARE_NEW</option><option>REGULAR SHARE</option>
      </select>
    </label>
    <label style="display:block;font-size:11.5px;font-weight:700;color:#5F7A77;margin-top:10px">Number of Shares (ETB 1,000 / share)
      <input id="vxShareCount" type="number" min="1" value="5" required style="display:block;width:100%;margin-top:4px;padding:8px 10px;border:1px solid #CDD8D7;border-radius:9px">
    </label>
    <div class="vx-actions" style="margin-top:14px">
      <button type="button" class="btn s" id="vxShareCancel">Cancel</button>
      <button type="submit" class="btn p">Confirm Share Purchase</button>
    </div>
  </form>`;
  document.body.appendChild(shareModal);
  shareModal.hidden = true;
  let shareTargetAcc = null;

  function openBuyShareModal() {
    shareTargetAcc = null;
    shareModal.querySelector('form').reset();
    if (el('vxShareSearch')) el('vxShareSearch').value = '';
    if (el('vxShareWho')) el('vxShareWho').textContent = 'Type above to find member with active account...';
    shareModal.hidden = false;
  }

  if (el('vxShareSearch')) {
    el('vxShareSearch').addEventListener('input', () => {
      const q = norm(val('vxShareSearch'));
      if (!q) { shareTargetAcc = null; el('vxShareWho').textContent = 'Type above to find member with active account...'; return; }
      const match = CBS_ACCOUNTS_DATA.find(a => norm(a.custNo).includes(q) || norm(a.phone).includes(q) || norm(a.accNo).includes(q) || norm(a.name).includes(q));
      if (match) {
        shareTargetAcc = match;
        el('vxShareWho').textContent = `✓ Found: ${match.name} · ${match.custNo} · Acc ${match.accNo} (${match.status})`;
      } else {
        shareTargetAcc = null;
        el('vxShareWho').textContent = 'No matching member with account found';
      }
    });
  }

  el('vxShareCancel').onclick = () => shareModal.hidden = true;
  shareModal.querySelector('form').onsubmit = async e => {
    e.preventDefault();
    if (!shareTargetAcc) return toast('Please search and find a valid member first', true);
    const a = shareTargetAcc;
    const count = Math.max(1, parseInt(val('vxShareCount'), 10) || 1);
    const amt = (count * 1000).toLocaleString('en-US');
    const ops = window.vertexFinanceOps;
    let dbId;
    if (ops && ops.available()) {
      if (!a._dbId) return toast('This is a demo account that is not in the database.', true);
      const r = await ops.registerShares(a._dbId, val('vxShareCat'), count);
      if (r.error) return toast('Could not register shares: ' + r.error, true);
      dbId = r.data.id;
    }
    if (typeof CBS_SHARES_DATA !== 'undefined') {
      CBS_SHARES_DATA.unshift({
        _dbId: dbId, name: a.name, custNo: a.custNo, branch: '121212', phone: a.phone,
        cat: val('vxShareCat'), accNo: a.accNo, bal: amt, div: '0',
        shares: String(count), amt: amt, regBy: (window.vertexAuthProfile && window.vertexAuthProfile.full_name) || 'Staff', status: 'Pending'
      });
    }
    shareModal.hidden = true;
    toast(`Purchased ${count} share(s) (ETB ${amt}) for ${a.name}. Pending approval`);
    if (typeof renderSharesTable === 'function') renderSharesTable();
  };

  async function reviewShareUi(s, decision) {
    if (s._dbId && window.vertexFinanceOps && window.vertexFinanceOps.available()) {
      const r = await window.vertexFinanceOps.reviewShare(s._dbId, decision);
      if (r.error) return toast(r.error, true);
      if (window.vertexFinanceOps.refresh) await window.vertexFinanceOps.refresh();
    }
    if (decision === 'approve') { s.status = 'Verified'; toast(`Share ${s.accNo} (${s.name}) verified and paid from the account`); }
    else { const idx = CBS_SHARES_DATA.indexOf(s); if (idx > -1) CBS_SHARES_DATA.splice(idx, 1); toast(`Share request for ${s.name} rejected`, true); }
    if (typeof renderSharesTable === 'function') renderSharesTable();
    if (typeof renderAccountsTable === 'function') window.renderAccountsTable();
  }

  if (typeof CBS_SHARES_DATA !== 'undefined' && CBS_SHARES_DATA.length < 8) {
    CBS_SHARES_DATA.push(
      { name: 'Abebe Bikila Desta', custNo: 'VTX0018021', branch: '121212', phone: '0911223344', cat: 'MEMBERS SHARE', accNo: '1004501201', bal: '10,000', div: '1,200', shares: '10', amt: '10,000', regBy: 'Selam-VTX', status: 'Upgrade' },
      { name: 'Selamawit Girma Kebede', custNo: 'VTX0018020', branch: '121212', phone: '0922334455', cat: 'MEMBERSHIP SHARE_NEW', accNo: '1004501202', bal: '15,000', div: '1,800', shares: '15', amt: '15,000', regBy: 'Selam-VTX', status: 'Upgrade' },
      { name: 'Dawit Yohannes Mengistu', custNo: 'VTX0018019', branch: '21', phone: '0933445566', cat: 'REGULAR SHARE', accNo: '1004501203', bal: '4,000', div: '480', shares: '4', amt: '4,000', regBy: 'Addis-VTX', status: 'Downgrade' },
      { name: 'Meron Tadesse Wolde', custNo: 'VTX0018018', branch: '21', phone: '0944556677', cat: 'MEMBERS SHARE', accNo: '1004501204', bal: '8,000', div: '960', shares: '8', amt: '8,000', regBy: 'Addis-VTX', status: 'History' },
      { name: 'Tigist Hailemariam', custNo: 'VTX0018017', branch: '121212', phone: '0955667788', cat: 'MEMBERS SHARE', accNo: '1004501205', bal: '12,000', div: '1,440', shares: '12', amt: '12,000', regBy: 'Selam-VTX', status: 'NewDividend' },
      { name: 'Yohannes Assefa', custNo: 'VTX0018016', branch: '121212', phone: '0966778899', cat: 'REGULAR SHARE', accNo: '1004501206', bal: '20,000', div: '2,400', shares: '20', amt: '20,000', regBy: 'Addis-VTX', status: 'DivHistory' },
      { name: 'Bereket Tadesse', custNo: 'VTX0018015', branch: '21', phone: '0977889900', cat: 'MEMBERSHIP SHARE_NEW', accNo: '1004501207', bal: '6,000', div: '720', shares: '6', amt: '6,000', regBy: 'Selam-VTX', status: 'ChangeOps' },
      { name: 'Frehiwot Bekele', custNo: 'VTX0018014', branch: '121212', phone: '0988990011', cat: 'MEMBERS SHARE', accNo: '1004501208', bal: '9,000', div: '1,080', shares: '9', amt: '9,000', regBy: 'Batch-Import', status: 'Import' }
    );
  }

  document.querySelectorAll('#mod-shares .btn-dash-primary').forEach(btn => {
    if (/Buy Shares|\+ New/i.test(btn.textContent)) btn.onclick = openBuyShareModal;
  });

  if (el('shareTableBody')) {
    el('shareTableBody').addEventListener('click', e => {
      const btn = e.target.closest('button');
      if (!btn) return;
      e.stopPropagation();
      closeAccMenu();
      const tr = btn.closest('tr');
      const accNo = tr?.cells[5]?.textContent.trim();
      const s = (typeof CBS_SHARES_DATA !== 'undefined') ? CBS_SHARES_DATA.find(x => x.accNo === accNo) : null;
      if (!s) return;

      accMenuEl = document.createElement('div');
      accMenuEl.id = 'vxAccMenu';
      accMenuEl.style.cssText = 'position:fixed;z-index:10002;min-width:168px;background:#fff;border:1px solid rgba(21,79,75,0.16);border-radius:12px;box-shadow:0 10px 28px rgba(10,38,36,0.18);padding:6px;display:flex;flex-direction:column;gap:2px';
      const rect = btn.getBoundingClientRect();
      accMenuEl.style.top = (rect.bottom + 4) + 'px';
      accMenuEl.style.left = Math.max(8, rect.right - 168) + 'px';

      const sItem = (label, fn) => {
        const b = document.createElement('button');
        b.type = 'button';
        b.className = 'pay-sub-btn';
        b.style.cssText = 'text-align:left;width:100%;padding:7px 10px;font-size:12px';
        b.textContent = label;
        b.onclick = () => { closeAccMenu(); fn(); };
        accMenuEl.appendChild(b);
      };

      sItem('👁 Open Details', () => openDetailModal('SHARE', s.name, [['Customer No.', s.custNo], ['Account No.', s.accNo], ['Category', s.cat], ['Shares', s.shares], ['Amount (ETB)', s.amt], ['Status', s.status]], '', s.custNo));
      if (s.status === 'Verified') {
        sItem('↑ Upgrade', () => { s.status = 'Upgrade'; toast(`Share upgrade requested for ${s.name}`); if (typeof renderSharesTable === 'function') renderSharesTable(); });
        sItem('↓ Downgrade', () => { s.status = 'Downgrade'; toast(`Share downgrade requested for ${s.name}`); if (typeof renderSharesTable === 'function') renderSharesTable(); });
      } else if (s.status === 'Pending') {
        sItem('✓ Verify Share', () => reviewShareUi(s, 'approve'));
        sItem(s._dbId ? '✕ Reject Share' : '🗑 Delete Share', () => reviewShareUi(s, 'reject'));
      } else if (s.status === 'Upgrade' || s.status === 'Downgrade') {
        sItem('✓ Approve Request', () => { s.status = 'Verified'; toast(`${s.status} request approved for ${s.name}`); if (typeof renderSharesTable === 'function') renderSharesTable(); });
        sItem('✕ Reject Request', () => { const idx = CBS_SHARES_DATA.indexOf(s); if (idx > -1) CBS_SHARES_DATA.splice(idx, 1); toast(`Request rejected for ${s.name}`, true); if (typeof renderSharesTable === 'function') renderSharesTable(); });
      } else if (s.status === 'NewDividend' || s.status === 'DivHistory') {
        sItem('✓ Approve & Disburse', () => { s.status = 'DivHistory'; toast(`Dividend disbursed for ${s.name}`); if (typeof renderSharesTable === 'function') renderSharesTable(); });
        sItem('✕ Reject Declaration', () => { const idx = CBS_SHARES_DATA.indexOf(s); if (idx > -1) CBS_SHARES_DATA.splice(idx, 1); toast(`Dividend declaration rejected`, true); if (typeof renderSharesTable === 'function') renderSharesTable(); });
      }
      document.body.appendChild(accMenuEl);
    });
  }

  refresh();
})();

