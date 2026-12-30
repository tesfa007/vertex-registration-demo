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
  // Where the member registered. The app always saves 'phone', also when a Fayda number was typed.
  const FROM = { phone: 'Mobile app', fayda: 'Branch, Fayda ID', manual: 'Branch, documents' };
  const yesNo = [['yes', 'Present'], ['no', 'Missing']];
  const panel = document.createElement('div');
  panel.id = 'vxFilters';
  panel.innerHTML = `<div class="vx-grid">
    ${input('vxName', 'Full name')}${input('vxId', 'Customer ID')}${input('vxPhone', 'Phone')}${input('vxFan', 'Fayda FAN')}${input('vxFin', 'Fayda FIN')}${input('vxAcc', 'Account number')}
    ${select('vxStatus', 'KYC status', [['pending', 'Pending'], ['kyc_waiting', 'KYC waiting'], ['verified', 'Verified'], ['rejected', 'Rejected'], ['inactive', 'Inactive']])}
    ${select('vxChannel', 'Registered through', Object.entries(FROM))}
    ${select('vxBranch', 'Branch', [])}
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
    if (f.vxStatus && (f.vxStatus === 'inactive' ? !c.leftAt : c.leftAt || c.status !== f.vxStatus)) return false;
    if (f.vxChannel && c.channel !== f.vxChannel) return false;
    if (f.vxBranch && c.branch !== f.vxBranch) return false;
    if (f.vxPhoto && c.hasPhoto !== (f.vxPhoto === 'yes')) return false;
    if (f.vxSig && c.hasSig !== (f.vxSig === 'yes')) return false;
    const d = isoDay(c.createdAt || c.joinDate);
    return !(f.vxFrom && d < f.vxFrom) && !(f.vxTo && d > f.vxTo);
  }

  /* ---------- customer table ---------- */
  const IN_MODULE = {
    pending: c => !c.leftAt && (c.status === 'pending' || c.toCheck), verified: c => c.status === 'verified' && !c.toCheck && !c.leftAt, kyc_waiting: c => c.status === 'kyc_waiting' && !c.leftAt,
    empty_photo: c => !c.hasPhoto && !c.leftAt, no_sig: c => !c.hasSig && !c.leftAt, ready: c => c.status === 'verified' && !c.leftAt && !accountsByMember().has(c._dbId),
    app: c => c.channel === 'phone'
  };
  REG_META.ready = ['Ready for Account', 'Verified customers who do not have a savings account yet'];
  REG_META.app = ['From the Mobile App', ''];
  // What kind of members the app brings.
  function appLine() {
    const l = REG_CUSTOMERS.filter(IN_MODULE.app), n = f => l.filter(f).length.toLocaleString();
    return l.length ? `${n(() => true)} registered in the app: ${n(c => ['pending', 'kyc_waiting'].includes(c.status) || c.toCheck)} waiting for the ID check, ${n(c => c.status === 'verified' && !c.toCheck)} verified, ${n(c => c.status === 'rejected')} rejected. ${n(c => c.fan)} gave a Fayda number, ${n(c => !accountsByMember().has(c._dbId))} have no account yet.` : 'Nobody has registered in the mobile app yet.';
  }
  // Members that already have an account; built once per table refresh.
  let memberIds = null;
  const accountsByMember = () => memberIds || (memberIds = new Set(CBS_ACCOUNTS_DATA.map(a => a.memberId)));
  let visible = [];
  // The same roles as member_doc_start in the database.
  const mayAdd = () => window.vxKit?.isSuper() || ['members.create_branch', 'members.update_branch', 'kyc.verify_branch'].some(p => window.vxKit?.can(p));
  const pill = (ok, yes, no) => `<span class="dash-status-pill ${ok ? 'ok' : 'review'}">${ok ? yes : no}</span>`;
  const button = (act, c, text) => `<button type="button" class="btn-table-action" data-vx="${act}" data-id="${esc(c.id)}">${text}</button>`;

  window.renderRegCustomerTable = function () {
    const mod = currentRegModule;
    memberIds = null;
    panel.hidden = mod !== 'query';
    if (mod === 'app' && el('regHubPanelSub')) el('regHubPanelSub').textContent = appLine();
    const hasQuery = mod !== 'query' || FILTERS.some(id => val(id)) || Boolean(val('regQueryInput'));
    const tblWrap = pane ? pane.querySelector('.dash-table-responsive') : null;
    if (tblWrap) tblWrap.hidden = !hasQuery;
    visible = REG_CUSTOMERS.filter(c => (!IN_MODULE[mod] || IN_MODULE[mod](c)) && (mod === 'query' ? matches(c) : !val('regQueryInput') || norm([c.name, c.id, c.phone, c.fan].join(' ')).includes(norm(val('regQueryInput')))));
    const cut = visible.length > 300;
    el('regHubTbody').innerHTML = (visible.slice(0, 300).map(c => {
      const next = c.leftAt ? button('history', c, 'History') : !c.hasPhoto && mayAdd() ? button('photo', c, 'Add Photo') : !c.hasSig && mayAdd() ? button('sign', c, 'Capture Sign')
        : c.status !== 'verified' || c.toCheck ? button('verify', c, 'Check ID') : !accountsOf(c).length ? button('account', c, 'Create Account') : '';
      return `<tr><td><b>${esc(c.name)}</b>${c.kind === 'institution' ? '<div class="vx-sub">Institution</div>' : c.kind === 'mini_sacco' ? '<div class="vx-sub">Mini-SACCO</div>' : c.employer ? `<div class="vx-sub">${esc(c.employer)}</div>` : ''}<div class="vx-sub">${esc(FROM[c.channel] || c.channel)}${c.usesApp && c.channel !== 'phone' ? ', uses the app' : ''}</div></td><td><span class="cbs-code-chip">${esc(c.id)}</span></td>
        <td><b>${esc(c.phone)}</b><div class="vx-sub">${esc(c.fan)}</div></td>
        <td>${c.kind && c.kind !== 'individual' ? 'Not needed' : pill(c.hasPhoto, 'Uploaded', 'Missing')}</td><td>${pill(c.hasSig, 'Signed', 'Missing')}</td><td>${pill(c.status === 'verified' && !c.toCheck && !c.leftAt, esc(c.kyc), esc(c.kyc))}</td>
        <td class="vx-row-actions">${next}${button('inspect', c, 'Inspect')}</td></tr>`;
    }).join('') || `<tr><td colspan="7" class="vx-empty">${REG_CUSTOMERS.length ? 'No matching customers found.' : 'No members registered yet.'}</td></tr>`)
      + (cut ? `<tr><td colspan="7" class="vx-empty">Showing the first 300 of ${visible.length.toLocaleString()}. Search to narrow the list.</td></tr>` : '');
    el('vxCount').textContent = `${visible.length} result(s)`;
    updateCounts();
  };

  function updateCounts() {
    document.querySelectorAll('.reg-hub-tile[data-reg-mod]').forEach(t => {
      const m = t.dataset.regMod, badge = t.querySelector('.reg-tile-count');
      if (m === 'all' || IN_MODULE[m]) badge.textContent = REG_CUSTOMERS.filter(IN_MODULE[m] || (() => true)).length.toLocaleString();
    });
  }

  const ready = document.createElement('button');
  ready.type = 'button';
  ready.className = 'reg-hub-tile';
  ready.dataset.regMod = 'ready';
  ready.innerHTML = '<div class="reg-tile-top"><span class="reg-tile-count"></span></div><div class="reg-tile-title">Ready for Account</div><div class="reg-tile-sub">Verified, no account yet</div>';
  ready.onclick = () => openRegModule('ready', ready);
  if (el('regHubGrid')) el('regHubGrid').appendChild(ready);

  const fromApp = document.createElement('button');
  fromApp.type = 'button';
  fromApp.className = 'reg-hub-tile';
  fromApp.dataset.regMod = 'app';
  fromApp.innerHTML = '<div class="reg-tile-top"><span class="reg-tile-count"></span></div><div class="reg-tile-title">From the Mobile App</div><div class="reg-tile-sub">Registered on their phone</div>';
  fromApp.onclick = () => openRegModule('app', fromApp);
  if (el('regHubGrid')) el('regHubGrid').appendChild(fromApp);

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
    if (name === 'photo') pickImage(async (url, file) => { const r = await window.vertexMemberDocs.upload(c, 'photo', file); if (r.error) return; c.photo = url; c.hasPhoto = true; refresh(); });
    else if (name === 'sign') pickImage(async (url, file) => { const r = await window.vertexMemberDocs.upload(c, 'signature', file); if (r.error) return; c.signature = url; c.hasSig = true; refresh(); });
    else if (name === 'verify') window.vxMemberCheck(c._dbId);
    else if (name === 'account') openAccountForm(c);
    else if (name === 'history') window.vxMemberHistory(c._dbId);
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
    openDetailModal('CUSTOMER', c.name, [['Customer ID', c.id], ['Phone', c.phone], ['FAN', c.fan || 'Not recorded'], ['Status', c.kyc],
      ['Registered', c.joinDate], ['Registered through', FROM[c.channel] || c.channel], ['Mobile app', c.usesApp ? 'Has a sign-in' : 'Not connected'], ['Accounts', accountsOf(c).map(a => a.accNo).join(', ') || 'None yet']],
      (c._dbId && window.vxMemberEdit && (window.vxKit.isSuper() || window.vxKit.can('members.update_branch')) ? `<button type="button" class="btn s" style="padding:8px 14px;font-size:12.5px" onclick="document.getElementById('cbsDetailModal').hidden=true;${c.kind && c.kind !== 'individual' ? 'vxMemberCheck' : 'vxMemberEdit'}('${esc(c._dbId)}')">Change details</button> ` : '')
      + (c._dbId && window.vxAppAccess && window.vxKit.can('members.app_access') ? `<button type="button" class="btn p" style="padding:8px 14px;font-size:12.5px" onclick="document.getElementById('cbsDetailModal').hidden=true;vxAppAccess('${esc(c._dbId)}')">Mobile app</button>` : ''), c.id);
  }

  /* ---------- account creation ---------- */
  const modal = document.createElement('div');
  modal.id = 'vxModal';
  modal.hidden = true;
  modal.innerHTML = `<form><h3>Create savings account</h3>
    <label id="vxSearchWrap">Search customer (ID, Phone, or Name)<input id="vxCustSearch" type="text" placeholder="Member ID, phone or name" autocomplete="off"></label>
    <p id="vxWho" style="margin:6px 0 0;font-size:12px;font-weight:700;color:#154F4B"></p>
    <label>Account category<select id="vxCat"><option>Compulsory Saving</option><option>Voluntary Saving</option><option>Regular Saving</option><option>Kids Saving</option><option>Time Deposit</option></select></label>
    <label>Account type<select id="vxAccType"><option>Personal</option><option>Group</option><option>Company</option></select></label>
    <label>Planned opening deposit (ETB, optional)<input id="vxDep" type="number" min="0" step="0.01"></label><div style="font-size:11px;color:#667;margin:-4px 0 6px">Money is posted through Deposit once the account is approved.</div>
    <div class="vx-actions"><button type="button" class="btn s" id="vxCancel">Cancel</button><button type="submit" class="btn p" id="vxCreateBtn">Create account</button></div></form>`;
  document.body.appendChild(modal);
  let target = null;

  // An institution has company accounts and no Kids Saving; a person has the others.
  function choose(c) {
    target = c;
    const firm = Boolean(c?.kind && c.kind !== 'individual'), type = el('vxAccType'), cat = el('vxCat');
    [...type.options].forEach(o => { o.hidden = o.disabled = c ? (o.text === 'Company') !== firm : false; });
    [...cat.options].forEach(o => { o.hidden = o.disabled = firm && o.text === 'Kids Saving'; });
    if (type.selectedOptions[0]?.disabled) type.value = firm ? 'Company' : 'Personal';
    if (cat.selectedOptions[0]?.disabled) cat.value = 'Regular Saving';
  }
  function openAccountForm(c) {
    modal.querySelector('form').reset();
    choose(c || null);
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
        choose(match);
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
    if (!ops?.available() || !target._dbId) return toast('Sign in first. Nothing was saved.', true);
    const r = await ops.createAccount(target._dbId, val('vxCat'), val('vxAccType') || 'Personal');
    if (r.error) return toast('Could not create account: ' + r.error, true);
    const accNo = r.data.account_number;
    await ops.refresh();
    modal.hidden = true;
    toast(`Account ${accNo} created for ${target.name}, pending approval. Deposits can be made once it is approved.`);
    refresh();
    renderAccountsTable();
  };

  // Change account status in the database first (when the row is a real account), then update the screen.
  async function setAccStatus(a, status, okMsg, bad) {
    const [title, yes, text] = { Verified: waits(a) ? ['Approve this account?', 'Yes, approve', 'The member can use the account at once.'] : ['Activate this account?', 'Yes, activate', 'Money can move on this account again.'],
      Suspended: ['Suspend this account?', 'Suspend', 'No money can move on it until it is activated again.'], Closed: ['Close this account?', 'Close account', 'A closed account cannot be used any more.'] }[status];
    if (!await window.vxKit.sure(title, { yes, text, red: !!bad, list: [['Member', a.name], ['Account', a.accNo], ['Category', a.cat], ['Balance (ETB)', String(a.balance ?? '')]] })) return;
    const r = await window.vertexFinanceOps.setAccountStatus(a._dbId, status);
    if (r.error) return toast(r.error, true);
    window.vxKit.finished({ Verified: 'Account is active', Suspended: 'Account suspended', Closed: 'Account closed' }[status], okMsg, { no: !!bad }); await window.vertexFinanceOps.refresh();
  }

  const waits = a => a.status === 'Pending' || a.status === 'New';
  const approve = a => setAccStatus(a, 'Verified', `Account ${a.accNo} (${a.name}) is now Verified & Active`);
  const baseAccounts = window.renderAccountsTable;
  window.renderAccountsTable = function () {
    baseAccounts();
    document.querySelectorAll('#accTableBody tr').forEach(tr => {
      const accCell = tr.cells[3];
      const actCell = tr.cells[12];
      if (!accCell || !actCell) return;
      const a = CBS_ACCOUNTS_DATA.find(x => x.accNo === accCell.textContent.trim());
      if (!a) return;
      actCell.innerHTML = `${waits(a) ? `<button type="button" class="as-btn sm" data-acc-ok="${a.accNo}">Approve</button> ` : ''}<button type="button" class="btn-table-action" data-acc-menu="${a.accNo}" title="Actions" style="padding:4px 10px;font-weight:800;font-size:15px">⋮</button>`;
    });
  };

  let accMenuEl = null, endsAsk = null;
  const endsForGood = () => endsAsk ||= window.vxKit.rpc('ends_for_good').catch(() => { endsAsk = null; return false; });
  function closeAccMenu() {
    if (accMenuEl) { accMenuEl.remove(); accMenuEl = null; }
  }
  document.addEventListener('click', e => {
    if (accMenuEl && !e.target.closest('#vxAccMenu') && !e.target.closest('[data-acc-menu]')) closeAccMenu();
  });

  if (el('accTableBody')) {
    el('accTableBody').addEventListener('click', e => {
      const ok = e.target.closest('[data-acc-ok]'), waiting = ok && CBS_ACCOUNTS_DATA.find(x => x.accNo === ok.dataset.accOk);
      if (waiting) return approve(waiting);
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

      const menu = accMenuEl, item = (label, fn) => {
        const b = document.createElement('button');
        b.type = 'button';
        b.className = 'pay-sub-btn';
        b.style.cssText = 'text-align:left;width:100%;padding:7px 10px;font-size:12px';
        b.textContent = label;
        b.onclick = () => { closeAccMenu(); fn(); };
        accMenuEl.appendChild(b);
      };

      item('👁 Open Details', () => openDetailModal('ACCOUNT', a.name, [['Account no.', a.accNo], ['Category', a.cat], ['Balance (ETB)', a.balance], ['Status', a.status]], '', a.custNo));
      if (waits(a)) {
        item('✓ Approve', () => approve(a));
        item('✕ Close Account', () => setAccStatus(a, 'Closed', `Account ${a.accNo} closed`, true));
      } else if (a.status === 'Verified') {
        item('⏸ Suspend', () => setAccStatus(a, 'Suspended', `Account ${a.accNo} suspended`, true));
      } else if (/Suspend/i.test(a.status)) {
        item('✓ Activate', () => setAccStatus(a, 'Verified', `Account ${a.accNo} (${a.name}) is now Verified & Active`));
      }
      // Only the General Manager, or a group with that right. The database checks it again.
      if (!waits(a) && a.status !== 'Closed') endsForGood().then(yes => { if (yes && accMenuEl === menu) item('✕ Close for good', () => setAccStatus(a, 'Closed', `Account ${a.accNo} closed`, true)); });
      document.body.appendChild(accMenuEl);
    });
  }

  /* ---------- new registration -> pending customer ---------- */
  window.vxPhoneTaken = phone => !!find(phone);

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
    opButton(0, async () => {
      const c = lookup('opPhoneId'), phone = val('opNewPhone').replace(/[\s-]/g, '');
      if (!c) return;
      if (!/^(\+251|0)?[79]\d{8}$/.test(phone)) return toast('Enter a valid Ethiopian phone number', true);
      if (find(phone) && find(phone) !== c) return toast('That number belongs to another customer', true);
      const { data, error } = await window.vertexSupabase.from('members').update({ phone }).eq('id', c._dbId).select('id, kyc_status');
      if (error || !data?.length) return toast('Phone not changed: ' + (error?.message || 'you are not allowed to update this member'), true);
      c.phone = phone;
      accountsOf(c).forEach(a => a.phone = phone);
      const recheck = c.status === 'verified' && data[0].kyc_status !== 'verified';
      await window.vertexHydrateMembers();
      toast(`Phone updated for ${c.name}.${recheck ? ' Another officer must check the member again before money can move.' : ''}`); refresh();
    });
    opButton(1, async () => {
      const c = lookup('opStatusId');
      if (!c) return;
      const next = ops[1].querySelector('select').value;
      const list = accountsOf(c).filter(a => next === 'Suspended' ? a.status === 'Verified' : /Suspen/i.test(a.status));
      if (!list.length) return toast(`${c.name} has no ${next === 'Suspended' ? 'active' : 'suspended'} account`, true);
      const failed = [];
      for (const a of list) { const r = await window.vertexFinanceOps.setAccountStatus(a._dbId, next); if (r.error) failed.push(`${a.accNo}: ${r.error}`); }
      await window.vertexFinanceOps.refresh();
      toast(failed.length ? 'Not changed: ' + failed.join('; ') : `${list.length} account(s) of ${c.name} ${next === 'Suspended' ? 'suspended' : 'active again'}`, failed.length > 0);
    });
  }

  window.handleImportPhones = function () {
    const all = val('importPhonesText').split(/[\r\n,;]+/).map(s => s.replace(/[\s-]/g, '')).filter(Boolean);
    const good = [...new Map(all.filter(p => /^(\+251|0)?[79]\d{8}$/.test(p)).map(p => [phoneKey(p), p])).values()];
    const fresh = good.filter(p => !find(p));
    const out = el('importPhonesResult');
    out.hidden = false;
    out.textContent = `${fresh.length} new number(s). No invitation is sent and nothing is saved. ${good.length - fresh.length} already registered. ${all.length - good.length} invalid or repeated.`;
  };

  /* ---------- search controls ---------- */
  panel.addEventListener('input', refresh);
  window.handleRegQuery = refresh;
  el('vxClear').onclick = () => { [...FILTERS, 'regQueryInput'].forEach(id => el(id).value = ''); refresh(); };
  el('vxExport').onclick = () => {
    const cell = v => { const s = String(v ?? ''); return `"${(/^[=+\-@]/.test(s) ? "'" + s : s).replace(/"/g, '""')}"`; };
    const rows = [['Customer ID', 'Name', 'Phone', 'FAN', 'Status', 'Branch', 'Registered', 'Registered through', 'Uses the mobile app'], ...visible.map(c => [c.id, c.name, c.phone, c.fan, c.kyc, c.branch, c.joinDate, FROM[c.channel] || c.channel, c.usesApp ? 'Yes' : 'No'])];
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
      <input id="vxShareSearch" type="text" placeholder="Member ID, phone, account number or name" autocomplete="off" style="display:block;width:100%;margin-top:4px;padding:8px 10px;border:1px solid #CDD8D7;border-radius:9px">
    </label>
    <p id="vxShareWho" style="margin:6px 0 0;font-size:12px;font-weight:700;color:#154F4B">Type above to find member with active account...</p>
    <label style="display:block;font-size:11.5px;font-weight:700;color:#5F7A77;margin-top:10px">Share Category
      <select id="vxShareCat" style="display:block;width:100%;margin-top:4px;padding:8px 10px;border:1px solid #CDD8D7;border-radius:9px">
        <option>MEMBERS SHARE</option><option>MEMBERSHIP SHARE_NEW</option><option>REGULAR SHARE</option>
      </select>
    </label>
    <label style="display:block;font-size:11.5px;font-weight:700;color:#5F7A77;margin-top:10px">Number of Shares <span id="vxShareHint"></span>
      <input id="vxShareCount" type="number" min="1" value="10" required style="display:block;width:100%;margin-top:4px;padding:8px 10px;border:1px solid #CDD8D7;border-radius:9px">
    </label>
    <div class="vx-actions" style="margin-top:14px">
      <button type="button" class="btn s" id="vxShareCancel">Cancel</button>
      <button type="submit" class="btn p">Confirm Share Purchase</button>
    </div>
  </form>`;
  document.body.appendChild(shareModal);
  shareModal.hidden = true;
  let shareTargetAcc = null;

  // The smallest number depends on the kind of member.
  function shareMinimum(memberId) {
    const o = window.vxOrg || {}, r = o.institution_rules, min = memberId ? window.vxMinShares?.(memberId) || 10 : o.min_shares || 10;
    el('vxShareHint').textContent = `(ETB ${Number(o.share_price || 500).toLocaleString('en-US')} each, at least ${min}${memberId || !r ? '' : `, institutions ${r.institution}`})`;
    el('vxShareCount').value = min;
  }
  function openBuyShareModal() {
    shareTargetAcc = null;
    shareModal.querySelector('form').reset();
    // The price and the minimum come from Admin, Transactions.
    shareMinimum(null);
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
        if (shareTargetAcc?.memberId !== match.memberId) shareMinimum(match.memberId);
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
    const amt = (count * (Number(window.vxOrg?.share_price) || 500)).toLocaleString('en-US');
    const ops = window.vertexFinanceOps;
    if (!ops?.available()) return toast('Sign in first. Nothing was saved.', true);
    const r = await ops.registerShares(a._dbId, val('vxShareCat'), count);
    if (r.error) return toast('Could not register shares: ' + r.error, true);
    await ops.refresh();
    shareModal.hidden = true;
    toast(`Requested ${count} share(s) (ETB ${amt}) for ${a.name}. Pending approval`);
    if (typeof renderSharesTable === 'function') renderSharesTable();
  };

  async function reviewShareUi(s, decision) {
    const yes = decision === 'approve';
    if (!await window.vxKit.sure(yes ? 'Approve these shares?' : 'Refuse these shares?', { yes: yes ? 'Yes, approve' : 'Refuse', red: !yes, text: yes ? 'The amount is taken from the account at once.' : 'No money is taken.', list: [['Member', s.name], ['Account', s.accNo], ['Shares', String(s.shares)], ['Amount (ETB)', String(s.amt)]] })) return;
    const r = await window.vertexFinanceOps.reviewShare(s._dbId, decision);
    if (r.error) return toast(r.error, true);
    await window.vertexFinanceOps.refresh();
    window.vxKit.finished(yes ? 'Shares approved' : 'Shares refused', yes ? `${s.name} has ${s.shares} more shares, paid from account ${s.accNo}.` : `The request of ${s.name} was refused.`, { no: !yes });
    if (typeof renderSharesTable === 'function') renderSharesTable();
    if (typeof renderAccountsTable === 'function') window.renderAccountsTable();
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
      const id = btn.dataset.share;
      const s = (typeof CBS_SHARES_DATA !== 'undefined') ? CBS_SHARES_DATA.find(x => x._dbId === id) : null;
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
      if (s.status === 'Pending') {
        sItem('✓ Verify Share', () => reviewShareUi(s, 'approve'));
        sItem('✕ Reject Share', () => reviewShareUi(s, 'reject'));
      }
      document.body.appendChild(accMenuEl);
    });
  }

  refresh();
})();

