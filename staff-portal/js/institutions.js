// Registration > Institutions: companies and mini-SACCOs as members, their documents, their workers and their shares. Load after member-checks.js.
(function () {
  'use strict';
  const K = window.vxKit, grid = document.getElementById('regHubGrid'), hub = document.getElementById('regHubWorkspace');
  if (!K || !grid || !hub) return;
  const { esc, say, rpc, rows, dialog, pill, opts, can, isSuper, me, download } = K;
  const sb = () => window.vertexSupabase, num = n => Number(n || 0).toLocaleString('en-US'), etb = n => n == null ? 'Hidden' : 'ETB ' + num(n);
  const KIND = { institution: 'Institution', mini_sacco: 'Mini-SACCO' };
  const PAPERS = ['Trade licence', 'Registration certificate', 'Cooperative certificate', 'NGO certificate', 'Other'];
  const DOCS = { licence: 'Licence or certificate', tin_certificate: 'TIN certificate', authority_letter: 'Authority letter', contact_id: 'ID of the contact person', bylaws: 'Bylaws', signature: 'Signature' };
  const STATUS = { verified: ['Verified', 'ok'], pending: ['Waiting for the check', 'wait'], kyc_waiting: ['Waiting for the check', 'wait'], rejected: ['Rejected', 'bad'] };
  const rules = () => window.vxOrg?.institution_rules || { institution: 20, mini_sacco: 20, docs: ['licence'] };
  const mayAdd = () => isSuper() || can('members.create_branch'), mayEdit = () => isSuper() || can('members.update_branch');
  const state = { q: '', kind: '' };
  let list = null, turn = 0;
  window.vxInstitutionDocs = DOCS;
  // The smallest number of shares for a member, from Admin, Transactions.
  window.vxMinShares = id => { const kind = window.vxMember?.(id)?.kind; return KIND[kind] ? Number(rules()[kind]) : Number(window.vxOrg?.min_shares) || 10; };

  /* ---------- page ---------- */
  const tile = document.createElement('button');
  tile.type = 'button'; tile.className = 'reg-hub-tile'; tile.dataset.regMod = 'institutions';
  tile.innerHTML = '<div class="reg-tile-top"><span class="reg-tile-count">View</span></div><div class="reg-tile-title">Institutions</div><div class="reg-tile-sub">Companies, mini-SACCOs and their workers</div>';
  tile.onclick = () => window.openRegModule('institutions', tile);
  grid.appendChild(tile);
  const pane = document.createElement('div');
  pane.id = 'regHubInstitutionsPane'; pane.hidden = true;
  hub.appendChild(pane);
  const open = window.openRegModule;
  window.openRegModule = function (mod) {
    open.apply(this, arguments);
    pane.hidden = mod !== 'institutions';
    if (mod === 'institutions') { document.getElementById('regHubTablePane').hidden = true; load(); }
  };
  async function load() {
    if (!me()) return;
    const mine = ++turn;
    if (!list) pane.innerHTML = '<p class="as-empty">Loading</p>';
    try { const d = await rpc('institution_list', { p_branch: null }); if (mine === turn) { list = d; draw(); } }
    catch (e) { if (mine === turn) { list = null; pane.innerHTML = `<p class="as-err" role="alert">${esc(e.message)}</p>`; } }
  }
  const seen = () => { const q = state.q.trim().toLowerCase(); return list.filter(r => (!state.kind || r.kind === state.kind) && (!q || [r.name, r.number, r.phone, r.tin, r.contact].some(v => String(v || '').toLowerCase().includes(q)))); };
  const rowsHtml = () => seen().map(r => `<tr><td><b>${esc(r.name)}</b><br><span class="cbs-code-chip">${esc(r.number)}</span> <small>${KIND[r.kind]}</small></td>${isSuper() ? `<td>${esc(r.branch)}</td>` : ''}
      <td>${esc(r.contact)}<br><small>${esc(r.contact_phone)}</small></td><td class="ld-r">${num(r.workers)}${r.workers_total ? `<br><small>of ${num(r.workers_total)}</small>` : ''}</td><td class="ld-r">${etb(r.savings)}</td>
      <td class="ld-r"><b>${num(r.shares)}</b><br><small>${r.waiting ? `${num(r.waiting)} waiting` : r.shares < r.min ? `at least ${num(r.min)}` : ''}</small></td><td>${pill(...STATUS[r.status])}</td>
      <td><div class="as-row"><button type="button" class="as-btn alt" data-check="${r.id}">${r.status === 'verified' ? 'Open' : 'Check'}</button><button type="button" class="as-btn alt" data-workers="${r.id}">Workers</button></div></td></tr>`).join('')
    || `<tr><td colspan="8" class="as-empty">${list.length ? 'No institution matches that.' : 'No institution is registered yet.'}</td></tr>`;
  function draw() {
    const r = rules();
    pane.innerHTML = `<div class="dash-card-header"><div><h3 class="dash-card-title">Institutions and mini-SACCOs</h3><p class="dash-card-sub">An institution buys at least ${num(r.institution)} shares, a mini-SACCO ${num(r.mini_sacco)}, a person ${num(window.vxOrg?.min_shares || 10)}.</p></div>
        ${mayAdd() ? '<button type="button" class="as-btn" data-new>Register an institution</button>' : ''}</div>
      <div class="as-tools"><label class="ld-f">Show<select class="pay-input" name="kind">${opts(Object.entries(KIND), state.kind, 'All')}</select></label>
        <label class="ld-f grow">Search<input class="pay-input" name="q" placeholder="Name, member ID, TIN or contact person" autocomplete="off" value="${esc(state.q)}"></label><button type="button" class="as-btn alt" data-csv>Export CSV</button></div>
      <div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Name</th>${isSuper() ? '<th>Branch</th>' : ''}<th>Contact person</th><th class="ld-r">Workers here</th><th class="ld-r">Savings</th><th class="ld-r">Shares</th><th>Status</th><th></th></tr></thead><tbody>${rowsHtml()}</tbody></table></div>`;
    const table = () => { pane.querySelector('tbody').innerHTML = rowsHtml(); };
    pane.querySelector('[name=kind]').onchange = e => { state.kind = e.target.value; table(); };
    pane.querySelector('[name=q]').oninput = e => { state.q = e.target.value; table(); };
    const add = pane.querySelector('[data-new]'); if (add) add.onclick = () => form();
    pane.querySelector('tbody').onclick = e => {
      const c = e.target.closest('[data-check]'), w = e.target.closest('[data-workers]');
      if (c) window.vxMemberCheck(c.dataset.check);
      if (w) workers(list.find(r => r.id === w.dataset.workers));
    };
    pane.querySelector('[data-csv]').onclick = () => {
      const l = seen(); if (!l.length) return say('There is nothing to export', true);
      download('institutions', ['Name', 'Member ID', 'Kind', 'Branch', 'TIN', 'Sector', 'Phone', 'Contact person', 'Position', 'Contact phone', 'Workers here', 'All workers', 'Savings', 'Shares', 'Status'],
        l.map(r => [r.name, r.number, KIND[r.kind], r.branch, r.tin, r.sector, r.phone, r.contact, r.contact_role, r.contact_phone, r.workers, r.workers_total, r.savings, r.shares, STATUS[r.status][0]]));
    };
  }
  const refresh = () => { window.vertexHydrateMembers?.(); window.vxRefreshBadges?.(); if (!pane.hidden) load(); names(); };

  /* ---------- register or change ---------- */
  async function form(s) {
    const v = s?.institution || {}, a = s?.application || {}, val = (k, x) => esc(x ?? v[k] ?? '');
    let branches = [];
    if (!s && isSuper()) { try { branches = await rows(sb().from('branches').select('id, name').eq('is_active', true).order('name')); } catch (x) { return say(x.message, true); } }
    const inp = (k, label, more = '', x, hint = '') => `<label>${label}<input class="pay-input" name="${k}" maxlength="120" value="${val(k, x)}" ${more}>${hint && `<small>${hint}</small>`}</label>`;
    dialog(s ? 'Change details' : 'Register an institution', `<div class="as-form">
        ${s ? '' : `<label>Kind<select class="pay-input" name="kind">${opts([['institution', 'Company or institution'], ['mini_sacco', 'Mini-SACCO']], 'institution')}</select></label>`}
        ${branches.length ? `<label>Branch<select class="pay-input" name="branch_id" required>${opts(branches.map(b => [b.id, b.name]), '', 'Choose')}</select></label>` : ''}
        ${inp('name', 'Registered name', 'required', s?.name ?? '')}${inp('sector', 'Kind of work', 'placeholder="Trade, school, health"')}
        <label>Licence or certificate<select class="pay-input" name="id_type" required>${opts(PAPERS.map(p => [p, p]), s?.id_type || '', 'Choose')}</select></label>${inp('id_number', 'Its number', 'required', s?.id_number ?? '')}
        ${inp('licence_expiry', 'It ends on', 'type="date"', undefined, 'Leave empty if it does not end.')}${inp('tin', 'TIN', 'required inputmode="numeric"', undefined, '10 digits')}
        ${inp('phone', 'Office phone', 'required type="tel"', s?.phone ?? '')}${inp('email', 'Email', 'type="email"')}
        ${inp('city', 'City', 'required', s?.city ?? '')}${inp('subcity', 'Sub-city', 'required', s?.subcity ?? '')}${inp('woreda', 'Woreda', '', s?.woreda ?? '')}${inp('workers', 'Number of workers or members', 'type="number" min="0" step="1"')}
        <fieldset class="full"><legend>Contact person</legend><div class="as-form">${inp('contact_name', 'Full name', 'required')}${inp('contact_role', 'Position', 'required placeholder="General manager"')}${inp('contact_phone', 'Mobile', 'required type="tel"')}${inp('contact_id', 'ID number')}</div></fieldset>
        <fieldset class="full"><legend>Second person who signs, if there is one</legend><div class="as-form">${inp('signatory_name', 'Full name')}${inp('signatory_role', 'Position')}</div></fieldset>
        ${inp('purchased', 'Shares they want', 'type="number" step="1"', a.purchased ?? '')}${inp('monthly', 'Monthly saving (ETB)', 'type="number" min="0" step="0.01"', a.monthly ?? '')}
      </div>${s?.status === 'verified' ? '<p class="as-sub" style="margin-top:12px">After a change another person must check this institution again.</p>' : ''}`,
    {
      save: s ? 'Save details' : 'Register',
      onOpen: f => {
        const p = f.elements.purchased, set = () => { p.min = rules()[s?.kind || f.elements.kind.value]; if (!s) p.value = p.min; };
        set(); if (f.elements.kind) f.elements.kind.onchange = set;
      },
      onSave: async (f, d) => {
        const r = await rpc('save_institution', { p_id: s?.id || null, p: Object.fromEntries(d) });
        say(s ? 'Details saved' : `${d.get('name').trim()} is registered as ${r.member_number}. Add the documents next.`);
        refresh(); window.vxMemberCheck(r.id);
      }
    });
  }

  /* ---------- the check by a second person ---------- */
  window.vxInstitutionCheck = async s => {
    const url = {}, paths = Object.values(s.docs), v = s.institution, need = [...new Set([...s.needs, 'signature', ...Object.keys(s.docs)])];
    if (paths.length) (((await sb().storage.from('member-docs').createSignedUrls(paths, 600)).data) || []).forEach(x => { if (x?.signedUrl) url[x.path] = x.signedUrl; });
    const verified = s.status === 'verified', ready = !verified && s.can_verify && !s.blocked && !s.missing.length;
    const kv = pairs => `<div class="as-kv">${pairs.filter(p => p[1]).map(([l, x]) => `<div><span>${l}</span>${esc(x)}</div>`).join('')}</div>`;
    const doc = k => { const u = url[s.docs[k]]; return `<div><span>${DOCS[k] || k}</span>${!s.docs[k] ? pill('Missing', 'wait') : u ? `<a href="${esc(u)}" target="_blank" rel="noopener"><img src="${esc(u)}" alt="${DOCS[k] || k}" style="display:block;max-width:100%;max-height:130px;border-radius:8px;border:1px solid rgba(21,79,75,.2)"></a>` : 'On file, but the picture could not be opened'}
      ${s.can_edit && DOCS[k] ? `<button type="button" class="as-btn alt" data-doc="${k}" style="display:block;margin-top:6px">${s.docs[k] ? 'Replace' : 'Add picture'}</button>` : ''}</div>`; };
    const signer = [v.signatory_name, v.signatory_role].filter(Boolean).join(', ');
    const notes = [s.missing.length && !verified ? `Still missing: ${s.missing.join(', ')}.` : '', !verified && s.blocked ? s.blocked + '.' : '', s.changed_by ? `Details were last changed by ${s.changed_by}.` : '', verified && s.can_edit ? 'After a new picture or a change, another person must check again.' : ''].filter(Boolean);
    dialog(s.name, `<div class="as-row" style="margin-bottom:10px">${pill(...STATUS[s.status])}${pill(KIND[s.kind], 'review')}</div>
      ${kv([['Member number', s.number], [s.id_type, s.id_number], ['Licence ends', v.licence_expiry], ['TIN', v.tin], ['Kind of work', v.sector], ['Office phone', s.phone], ['Email', v.email], ['Address', [s.subcity, s.woreda && 'Woreda ' + s.woreda, s.city].filter(Boolean).join(', ')],
        ['Contact person', `${v.contact_name}, ${v.contact_role}`], ['Contact mobile', v.contact_phone], ['Contact ID number', v.contact_id], ['Second person who signs', signer], ['Shares they want', s.application?.purchased], ['Monthly saving', s.application?.monthly && 'ETB ' + num(s.application.monthly)], ['Registered by', s.registered_by || 'Not recorded']])}
      <div class="as-kv" style="margin-top:12px">${need.map(doc).join('')}</div>
      ${s.matches.length ? `<div class="as-notice" data-matches style="margin-top:12px"><b>Possible duplicate</b>${s.matches.map(m => `<div class="as-sub">Same ${esc(m.same.join(', '))}: ${esc(m.name || 'member')} ${esc(m.number || '')}, ${esc(m.branch)}</div>`).join('')}</div>` : ''}
      ${notes.map(n => `<p class="as-sub" data-note>${esc(n)}</p>`).join('')}
      <div class="as-row" style="margin-top:12px">${s.can_edit ? '<button type="button" class="as-btn alt" data-edit>Change details</button>' : ''}<button type="button" class="as-btn alt" data-people>Workers</button></div>
      ${ready ? '<label class="as-check" style="margin-top:10px"><input type="checkbox" name="seen" required> <span>I compared the details, the documents and the signature with the originals.</span></label>' : ''}`,
    {
      save: ready ? 'Verify institution' : undefined,
      onSave: async () => {
        if (!(await rows(sb().from('members').update({ kyc_status: 'verified' }).eq('id', s.id).select('id'))).length) throw new Error('You are not allowed to update this member');
        say(`${s.name} is verified and ready for account creation`); refresh();
      },
      onOpen: (f, close) => {
        const err = f.querySelector('.as-err'), edit = f.querySelector('[data-edit]');
        if (edit) edit.onclick = () => { close(); form(s); };
        f.querySelector('[data-people]').onclick = () => { close(); workers(s); };
        f.querySelectorAll('[data-doc]').forEach(b => {
          b.onclick = () => {
            const i = document.createElement('input');
            i.type = 'file'; i.accept = 'image/jpeg,image/png,image/webp';
            i.onchange = async () => {
              if (!i.files[0]) return;
              b.disabled = true;
              const r = await window.vertexMemberDocs.upload({ _dbId: s.id }, b.dataset.doc, i.files[0]);
              if (r.error) { err.textContent = r.error.message; err.hidden = false; b.disabled = false; } else { close(); refresh(); window.vxMemberCheck(s.id); }
            };
            i.click();
          };
        });
      }
    });
  };

  /* ---------- workers ---------- */
  async function workers(s) {
    let l;
    try { l = await rpc('institution_workers', { p_member: s.id }); } catch (x) { return say(x.message, true); }
    const edit = mayEdit(), shut = s.status === 'rejected';
    dialog(`${s.kind === 'mini_sacco' ? 'Members and workers' : 'Workers'} of ${s.name}`, `
      ${l.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Name</th><th>Status</th><th class="ld-r">Savings</th><th class="ld-r">Shares</th><th></th></tr></thead><tbody>${l.map(w => `<tr><td><b>${esc(w.name || 'Member of another branch')}</b><br><small>${esc([w.number, w.job, !w.mine && w.branch].filter(Boolean).join(', '))}</small></td>
        <td>${pill(...STATUS[w.status])}</td><td class="ld-r">${w.mine ? etb(w.savings) : ''}</td><td class="ld-r">${w.mine ? num(w.shares) : ''}</td><td>${edit && w.mine ? `<button type="button" class="as-btn alt" data-off="${esc(w.number)}">Remove</button>` : ''}</td></tr>`).join('')}</tbody></table></div>` : '<p class="as-empty">Nobody is on this list yet.</p>'}
      ${shut ? '' : `<div class="as-form" style="margin-top:14px">${edit ? '<label>Already a member: member number<input class="pay-input" name="number" autocomplete="off"></label><div class="as-row" style="align-self:end"><button type="button" class="as-btn alt" data-on>Add to the list</button></div>' : ''}
        ${mayAdd() ? '<div class="full as-row"><button type="button" class="as-btn" data-new>Register a new worker</button></div>' : ''}</div>`}`,
    {
      onOpen: (f, close) => {
        const err = f.querySelector('.as-err'), on = f.querySelector('[data-on]'), add = f.querySelector('[data-new]');
        const link = async (b, number, yes) => {
          b.disabled = true; err.hidden = true;
          try { const r = await rpc('link_worker', { p_institution: s.id, p_number: number, p_on: yes }); say(yes ? `${r.name} is on the list` : `${r.name} was removed from the list`); close(); refresh(); workers(s); }
          catch (x) { err.textContent = x.message; err.hidden = false; b.disabled = false; }
        };
        if (on) on.onclick = () => link(on, f.elements.number.value, true);
        f.querySelectorAll('[data-off]').forEach(b => { b.onclick = () => link(b, b.dataset.off, false); });
        if (add) add.onclick = async () => { close(); await names(); pick.value = s.id; window.navTo('pick'); };
      }
    });
  }

  /* ---------- employer in the registration of a person ---------- */
  const work = document.getElementById('work')?.closest('.f'), box = document.createElement('div'), pick = document.createElement('select');
  box.className = 'f'; box.style.setProperty('--s', 12);
  box.innerHTML = '<label for="vxEmployer"><b>Works at a member institution or belongs to a mini-SACCO</b></label>';
  pick.id = 'vxEmployer'; box.appendChild(pick);
  if (work) work.after(box);
  async function names() {
    if (!me()) return;
    try {
      const l = await rpc('institution_names'), now = pick.value;
      pick.innerHTML = opts(l.map(x => [x.id, `${x.name} (${x.number})`]), now, 'No');
      box.hidden = !l.length;
    } catch { box.hidden = true; }
  }
  const go = window.navTo;
  window.navTo = function (id) { const r = go.apply(this, arguments); if (id === 'pick') names(); return r; };
  // The first page of a registration also leads to the form for institutions.
  const cont = document.getElementById('goForm');
  if (cont) {
    const b = document.createElement('button');
    b.type = 'button'; b.className = 'btn s'; b.id = 'vxNewInstitution'; b.style.cssText = 'width:100%;margin-top:10px'; b.textContent = 'Register a company or mini-SACCO';
    b.onclick = () => { window.navTo('regHub'); window.openRegModule('institutions'); form(); };
    cont.after(b);
  }
})();
