// Admin section: organization, users, user groups, business calendar, messages, audit log and device access.
// Every action calls a database function; the database decides what is allowed, not this file.
(function () {
  'use strict';
  const root = document.getElementById('adminSuite');
  if (!root) return;

  /* ---------- helpers ---------- */
  const sb = () => window.vertexSupabase;
  const me = () => window.vertexAuthProfile;
  const access = () => window.vxAccess || { mode: 'normal', permissions: [], decisions: [] };
  // isTop: only the Super Admin (settings, staff, rights). isSuper: also a System Admin, who works in all branches.
  const isTop = () => me()?.role === 'super_admin', isSystem = () => !isTop() && !!access().system_admin && access().mode === 'normal';
  const isSuper = () => isTop() || isSystem();
  const can = p => isSuper() || access().permissions.includes(p);
  const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const say = (m, bad) => { if (typeof window.showToast === 'function') window.showToast(m, !!bad); };
  const when = d => d ? new Date(d).toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short' }) : 'Never';
  const etb = n => 'ETB ' + Number(n).toLocaleString();
  const pill = (t, k) => `<span class="as-pill ${k || ''}">${esc(t)}</span>`;
  const opts = (list, sel, first) => (first ? `<option value="">${esc(first)}</option>` : '') +
    list.map(([v, l]) => `<option value="${esc(v)}" ${String(v) === String(sel ?? '') ? 'selected' : ''}>${esc(l)}</option>`).join('');
  const nice = r => String(r || '').replace(/_/g, ' ').replace(/^./, c => c.toUpperCase());

  function unwrap(res) {
    if (!res.error) return res;
    const missing = ['PGRST202', 'PGRST205', '42P01', '42883'].includes(res.error.code);
    throw new Error(missing ? 'The database update for this feature has not been applied yet.' : res.error.message);
  }
  const rpc = async (name, args) => unwrap(await sb().rpc(name, args)).data;
  const rows = async q => unwrap(await q).data || [];
  async function staffFn(action, payload) {
    const res = await sb().functions.invoke('manage-staff-account', { body: { action, ...payload } });
    let msg = res.data?.error;
    if (!msg && res.error) {
      try { msg = (await res.error.context.json()).error; } catch (_) { }
      msg = msg || res.error.message;
    }
    if (msg === 'Unknown action') msg = 'The server function manage-staff-account must be redeployed before this works.';
    if (msg) throw new Error(msg);
    if (res.data?.warning) say(res.data.warning, true);
    return res.data;
  }

  // A dialog with a form. onSave may throw; its message is shown inside the dialog.
  function dialog(title, html, { save, onSave, onOpen, locked } = {}) {
    const d = document.createElement('dialog');
    d.className = 'as-dialog';
    d.innerHTML = `<form><header><h2>${esc(title)}</h2>${locked ? '' : '<button type="button" class="x" aria-label="Close">&times;</button>'}</header>
      <div class="body"><p class="as-err" role="alert" hidden></p>${html}</div>
      ${save ? `<footer>${locked ? '' : '<button type="button" class="as-btn alt" data-x>Cancel</button>'}<button class="as-btn">${esc(save)}</button></footer>` : ''}</form>`;
    document.body.appendChild(d);
    const form = d.querySelector('form'), err = d.querySelector('.as-err');
    const close = () => { d.close(); };
    d.addEventListener('close', () => d.remove());
    d.addEventListener('cancel', e => { if (locked) e.preventDefault(); });
    d.querySelectorAll('.x, [data-x]').forEach(b => { b.onclick = close; });
    form.onsubmit = async e => {
      e.preventDefault();
      if (!onSave) return;
      const btn = d.querySelector('footer .as-btn:not(.alt)');
      btn.disabled = true; err.hidden = true;
      try { await onSave(form, new FormData(form)); close(); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'nearest' }); }
      finally { btn.disabled = false; }
    };
    if (onOpen) onOpen(form, close);
    d.showModal();
    return d;
  }

  function download(name, head, data) {
    // A leading = + - @ would run as a formula in Excel.
    const cell = v => { let s = String(v ?? ''); if (/^[=+\-@\t]/.test(s)) s = "'" + s; return '"' + s.replace(/"/g, '""') + '"'; };
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob(['\ufeff' + [head, ...data].map(r => r.map(cell).join(',')).join('\r\n')], { type: 'text/csv' }));
    a.download = name + '-' + new Date().toISOString().slice(0, 10) + '.csv';
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  }

  // Searchable, sortable, paged table. cols: [label, value(row), html(row)?]; filters: [label, value(row)]
  function table(el, data, cols, { name, filters = [], actions, onAction, empty }) {
    const st = { q: '', f: filters.map(() => ''), sort: -1, dir: 1, page: 0, size: 20 };
    el.innerHTML = `<div class="as-tools"><input class="pay-input grow" type="search" placeholder="Search" aria-label="Search">
      ${filters.map(([l, v], i) => `<select class="pay-input" data-f="${i}" aria-label="${esc(l)}">${opts([...new Set(data.map(v))].filter(Boolean).sort().map(x => [x, x]), '', 'All: ' + l)}</select>`).join('')}
      <button type="button" class="as-btn alt" data-csv>Export CSV</button></div>
      <div class="as-table-wrap"><table class="dash-table"><thead><tr>${cols.map((c, i) => `<th><button type="button" data-s="${i}">${esc(c[0])} <span></span></button></th>`).join('')}${actions ? '<th>Actions</th>' : ''}</tr></thead><tbody></tbody></table></div>
      <div class="as-foot"><span data-count></span><span class="as-row"><button type="button" class="as-btn alt sm" data-p="-1">Previous</button><span data-page></span><button type="button" class="as-btn alt sm" data-p="1">Next</button></span></div>`;
    let shown = [];
    const draw = () => {
      shown = data.filter(r => (!st.q || cols.some(c => String(c[1](r) ?? '').toLowerCase().includes(st.q))) && filters.every((f, i) => !st.f[i] || f[1](r) === st.f[i]));
      if (st.sort >= 0) { const v = cols[st.sort][1]; shown = [...shown].sort((a, b) => st.dir * String(v(a) ?? '').localeCompare(String(v(b) ?? ''), undefined, { numeric: true })); }
      const pages = Math.max(1, Math.ceil(shown.length / st.size));
      st.page = Math.min(st.page, pages - 1);
      const slice = shown.slice(st.page * st.size, (st.page + 1) * st.size);
      el.querySelector('tbody').innerHTML = slice.map((r, i) => `<tr data-i="${st.page * st.size + i}">${cols.map(c => `<td>${c[2] ? c[2](r) : esc(c[1](r))}</td>`).join('')}${actions ? `<td><div class="as-row" style="flex-wrap:nowrap">${actions(r).map(([k, l, cls]) => `<button type="button" class="as-btn sm ${cls || 'alt'}" data-a="${k}">${esc(l)}</button>`).join('')}</div></td>` : ''}</tr>`).join('')
        || `<tr><td colspan="${cols.length + 1}" class="as-empty">${esc(data.length ? 'Nothing matches your search.' : empty)}</td></tr>`;
      el.querySelectorAll('[data-s] span').forEach((s, i) => { s.textContent = i === st.sort ? (st.dir > 0 ? '▲' : '▼') : ''; });
      el.querySelector('[data-count]').textContent = shown.length + ' of ' + data.length;
      el.querySelector('[data-page]').textContent = `Page ${st.page + 1} of ${pages}`;
      el.querySelector('[data-p="-1"]').disabled = st.page === 0;
      el.querySelector('[data-p="1"]').disabled = st.page >= pages - 1;
    };
    el.querySelector('[type=search]').oninput = e => { st.q = e.target.value.trim().toLowerCase(); st.page = 0; draw(); };
    el.querySelectorAll('[data-f]').forEach(s => { s.onchange = () => { st.f[s.dataset.f] = s.value; st.page = 0; draw(); }; });
    el.onclick = e => {
      const b = e.target.closest('button'); if (!b) return;
      if (b.dataset.s !== undefined) { const i = +b.dataset.s; st.dir = st.sort === i ? -st.dir : 1; st.sort = i; draw(); }
      else if (b.dataset.p) { st.page += +b.dataset.p; draw(); }
      else if (b.dataset.csv !== undefined) download(name, cols.map(c => c[0]), shown.map(r => cols.map(c => c[1](r))));
      else if (b.dataset.a) onAction(b.dataset.a, shown[+b.closest('tr').dataset.i], b);
    };
    draw();
  }

  const loadBranches = () => rows(sb().from('branches').select('id, name, code, is_active').order('name'));
  const head = (title, sub, btn = '') => `<div class="as-head"><div><h1>${esc(title)}</h1><p>${esc(sub)}</p></div><div class="as-row">${btn}</div></div>`;
  const act = async (fn, done) => { try { await fn(); if (done) say(done); return true; } catch (x) { say(x.message, true); return false; } };

  const tabs = (list, cur) => `<div class="as-tabs" role="tablist">${list.map(([k, l]) => `<button type="button" role="tab" aria-selected="${k === cur}" data-tab="${k}">${esc(l)}</button>`).join('')}</div>`;

  /* ---------- users ---------- */
  const ROLES = [['staff_officer', 'Staff Officer'], ['customer_service_officer', 'Customer Service'], ['finance_officer', 'Finance Officer'],
    ['loan_officer', 'Loan Officer'], ['branch_manager', 'Branch Manager'], ['branch_admin', 'Branch Admin'], ['auditor', 'Auditor']];
  const roleName = r => (ROLES.find(x => x[0] === r) || [0, nice(r)])[1];

  async function usersTab(el) {
    const [profiles, extra, settings, groups, limits, committee, branches, devices, policy, org, system] = await Promise.all([
      rows(sb().from('profiles').select('id, role, branch_id, staff_code, full_name, phone, account_status, created_at').neq('role', 'customer').order('created_at', { ascending: false })),
      rows(sb().from('employee_roles').select('user_id, role')),
      rows(sb().from('staff_settings').select('user_id, login, group_id, member_id, must_change_password, email_confirmed_at')),
      rows(sb().from('user_groups').select('id, name, status').order('name')),
      rows(sb().from('employee_limits').select('user_id, tx_approval_limit, loan_approval_limit')),
      rows(sb().from('committee_members').select('user_id, is_active')),
      loadBranches(),
      rows(sb().from('staff_devices').select('user_id, last_seen')),
      rows(sb().from('org_settings').select('staff_email_check')),
      rpc('org_profile'),
      rows(sb().from('system_admins').select('user_id, works_from, works_to, last_day'))
    ]);
    const by = (list, id) => list.find(x => x.user_id === id) || {};
    const users = profiles.map(p => {
      const s = by(settings, p.id), seen = devices.filter(d => d.user_id === p.id).map(d => d.last_seen).sort().pop();
      return { ...p, system: system.find(x => x.user_id === p.id), gm: branches.filter(b => org.general_managers?.[b.id] === p.id).map(b => b.id), gmOther: org.general_manager === p.id, roles: [...new Set([p.role, ...extra.filter(x => x.user_id === p.id).map(x => x.role)])], login: s.login || '', group_id: s.group_id, member_id: s.member_id,
        group: groups.find(g => g.id === s.group_id)?.name || '', branch: branches.find(b => b.id === p.branch_id)?.name || 'Head office',
        unconfirmed: !!policy[0]?.staff_email_check && p.role !== 'super_admin' && (s.login || '').includes('@') && !s.email_confirmed_at,
        limits: by(limits, p.id), committee: !!by(committee, p.id).is_active, seen };
    });
    const gmText = u => [...u.gm.map(id => branches.find(b => b.id === id).name), ...(u.gmOther ? ['other branches'] : [])].join(', ');
    const ctx = { gmOf: id => users.find(u => u.gm.includes(id)), groups: groups.filter(g => g.status === 'Active'), branches: branches.filter(b => b.is_active) };
    el.innerHTML = head(`Users (${users.length})`, 'Staff who can sign in to this portal.', '<button type="button" class="as-btn" data-new>Register user</button>') + '<div data-forgot></div><div class="as-card" data-t></div>';
    window.vxKit.passwordRequests?.(el.querySelector('[data-forgot]'), users, passwordDialog);
    el.querySelector('[data-new]').onclick = () => userDialog(null, ctx);
    table(el.querySelector('[data-t]'), users, [
      ['Name', u => u.full_name, u => `<b>${esc(u.full_name)}</b><div class="as-sub">${esc([u.staff_code, u.phone].filter(Boolean).join(', '))}</div>`],
      ['Username', u => u.login || '—'], ['Branch', u => u.branch], ['Role', u => [...(u.system ? [`System Admin (${u.system.works_from.slice(0, 5)} to ${u.system.works_to.slice(0, 5)}${u.system.last_day ? ', until ' + u.system.last_day : ''})`] : []), ...(gmText(u) ? [`General Manager (${gmText(u)})`] : []), ...u.roles.map(roleName)].join(', ')], ['Group', u => u.group || '—'],
      ['Last active', u => u.seen || '', u => esc(when(u.seen))],
      ['Status', u => nice(u.account_status), u => pill(nice(u.account_status), u.account_status === 'active' ? 'ok' : 'bad') + (u.unconfirmed ? '<div class="as-sub">Email not confirmed yet</div>' : '')]
    ], {
      name: 'users', filters: [['branches', u => u.branch], ['roles', u => u.system ? 'System Admin' : gmText(u) ? 'General Manager' : roleName(u.role)], ['statuses', u => nice(u.account_status)]], empty: 'No users yet.',
      actions: u => u.role === 'super_admin' ? [['log', 'Activity']] : [['edit', 'Edit'], ['pw', 'Password'], ['log', 'Activity'], ['lock', u.account_status === 'active' ? 'Lock' : 'Unlock', u.account_status === 'active' ? 'danger' : 'alt']],
      onAction: async (a, u) => {
        if (a === 'edit') return userDialog(u, ctx);
        if (a === 'pw') return passwordDialog(u);
        if (a === 'log') { auditStart = { actor: u.id, name: u.full_name }; return open('audit'); }
        const lock = u.account_status === 'active';
        if (lock && !confirm(`Lock ${u.full_name}? They will be signed out and cannot sign in.${gmText(u) ? ` This person is the General Manager of ${gmText(u)}, so loans there will wait until you choose another person.` : ''}`)) return;
        if (await act(() => staffFn('update_staff', { user_id: u.id, account_status: lock ? 'suspended' : 'active' }), lock ? 'User locked' : 'User unlocked')) open('users');
      }
    });
  }

  function userDialog(u, ctx) {
    let member = null;
    dialog(u ? 'Edit ' + u.full_name : 'Register new user', `<div class="as-form">
      <label class="as-check full"><input type="checkbox" name="linked" ${u?.member_id ? 'checked' : ''}> <span>Link to an existing member (KYC)<small>Takes the name and phone from the member record, and stops this person approving their own transactions.</small></span></label>
      <div class="full" data-link hidden><label>Member number or phone<div class="as-row" style="flex-wrap:nowrap;margin-top:4px"><input class="pay-input" name="memberq" placeholder="VTX0018100"><button type="button" class="as-btn alt" data-find>Find</button></div></label><div data-member style="margin-top:8px"></div></div>
      ${u ? '' : `<label>Full name<input class="pay-input" name="full_name" required></label>
      <label>Phone<input class="pay-input" name="phone" type="tel" placeholder="0911223344"></label>
      <label>Username<input class="pay-input" name="username" required pattern="[A-Za-z0-9._\\-]{3,30}" title="3 to 30 letters, numbers, dots or dashes" autocomplete="off"><small>Saved as the staff ID.</small></label>
      <label>Email (optional)<input class="pay-input" name="email" type="email" autocomplete="off"><small>If you add one, they sign in with the email.</small></label>
      <label>Password<input class="pay-input" name="password" type="password" minlength="10" required autocomplete="new-password"><small>At least 10 characters. They must change it at first sign-in.</small></label>
      <label>Confirm password<input class="pay-input" name="password2" type="password" minlength="10" required autocomplete="new-password"></label>`}
      <label>Branch<select class="pay-input" name="branch_id" required>${opts(ctx.branches.map(b => [b.id, `${b.name} (${b.code})`]), u?.branch_id, 'Select branch')}</select></label>
      <label>User group<select class="pay-input" name="group_id">${opts(ctx.groups.map(g => [g.id, g.name]), u?.group_id, 'No group: use role permissions')}</select></label>
      <fieldset class="full"><legend>Roles</legend><div class="as-checks">${ROLES.map(([v, l]) => `<label class="as-check"><input type="checkbox" name="roles" value="${v}" ${u?.roles.includes(v) ? 'checked' : ''}> ${l}</label>`).join('')}<label class="as-check"><input type="checkbox" name="gm"> General Manager of the branch</label><label class="as-check"><input type="checkbox" name="system" ${u?.system ? 'checked' : ''}> System Admin</label></div>
      <p class="as-sub" style="margin:6px 0 0">General Manager is an extra task on top of the other roles: this person approves the loans of the branch chosen above, after the credit committee. Each branch has one. <span data-gm-now></span></p>
      <p class="as-sub" style="margin:6px 0 0">System Admin is also an extra task: this person works in all modules and branches, but cannot open settings, staff or rights. Nobody can switch off the second person for them, and the approval limits below count.</p>
      <div data-system-hours hidden><div class="as-form" style="margin-top:10px"><label>System Admin works from<input class="pay-input" name="sys_from" type="time" value="${esc((u?.system?.works_from || '08:00').slice(0, 5))}"><small>Ethiopian time (EAT), 24-hour. Outside these hours the sign-in is closed.</small></label>
      <label>To<input class="pay-input" name="sys_to" type="time" value="${esc((u?.system?.works_to || '17:00').slice(0, 5))}"></label>
      <label>Last day (optional)<input class="pay-input" name="sys_last" type="date" value="${esc(u?.system?.last_day || '')}"><small>After this day the access ends by itself.</small></label>
      <p class="as-sub full" style="margin:0">The sign-in cannot be shared: it opens on one device only, and you approve that device in Device access.</p></div></div></fieldset>
      <label>Transaction approval limit (ETB)<input class="pay-input" name="tx" type="number" min="0" step="0.01" value="${Number(u?.limits.tx_approval_limit) || ''}"><small>Blank uses the group limit, or 50,000.</small></label>
      <label>Loan approval limit (ETB)<input class="pay-input" name="loan" type="number" min="0" step="0.01" value="${Number(u?.limits.loan_approval_limit) || ''}"></label>
      <label class="as-check full"><input type="checkbox" name="committee" ${u?.committee ? 'checked' : ''}> Loan approval committee member</label></div>`, {
      save: u ? 'Save changes' : 'Create user',
      onOpen: form => {
        // The tick belongs to the branch that is chosen in this form.
        const branchGm = () => { const g = ctx.gmOf(form.branch_id.value), other = u?.gmOther ? ' This person also approves for all branches without their own (Admin, Transactions).' : ''; form.gm.checked = !!u && g?.id === u.id; form.querySelector('[data-gm-now]').textContent = (g && g.id !== u?.id ? `Now: ${g.full_name}.` : '') + other; };
        form.branch_id.onchange = branchGm; branchGm();
        const hours = () => { form.querySelector('[data-system-hours]').hidden = !form.system.checked; }; form.system.onchange = hours; hours();
        const box = form.querySelector('[data-link]'), out = form.querySelector('[data-member]');
        const show = m => {
          member = m;
          out.innerHTML = m ? `<div class="as-kv"><div><span>Name</span>${esc(m.full_name)}</div><div><span>Member number</span>${esc(m.member_number)}</div><div><span>Phone</span>${esc(m.phone)}</div><div><span>KYC</span>${esc(nice(m.kyc_status))}</div></div>` : '<p class="as-sub">No member matches that number or phone.</p>';
          if (m && !u) { form.full_name.value = m.full_name; form.phone.value = m.phone; }
        };
        const find = async (col, v) => (await rows(sb().from('members').select('id, full_name, member_number, phone, kyc_status').eq(col, v).limit(1)))[0];
        const toggle = () => { box.hidden = !form.linked.checked; };
        form.linked.onchange = toggle; toggle();
        if (u?.member_id) act(async () => show(await find('id', u.member_id)));
        form.querySelector('[data-find]').onclick = () => act(async () => { const q = form.memberq.value.trim(); if (q) show(await find('member_number', q.toUpperCase()) || await find('phone', q)); });
      },
      onSave: async (form, f) => {
        const roles = f.getAll('roles'), linked = form.linked.checked, gm = form.gm.checked, system = form.system.checked;
        // The task alone is enough: the person then has the smallest staff role with it.
        if ((gm || system) && !roles.length) roles.push('staff_officer');
        if (!roles.length) throw new Error('Choose at least one role');
        if (linked && !member) throw new Error('Find the member first, or untick the link');
        if (u && gm && u.account_status !== 'active') throw new Error('Unlock this person before making them the General Manager');
        if (u && system && !u.system && u.account_status !== 'active') throw new Error('Unlock this person before making them a System Admin');
        if (system && (!f.get('sys_from') || !f.get('sys_to') || f.get('sys_from') === f.get('sys_to'))) throw new Error('Enter the working hours of the System Admin, from and to');
        if (system && !u?.system && !await window.vxKit.sure('Make this person a System Admin?', { yes: 'Yes, make System Admin', list: [['Name', u ? u.full_name : f.get('full_name')], ['Working hours', `${f.get('sys_from')} to ${f.get('sys_to')}`], ...(f.get('sys_last') ? [['Last day', f.get('sys_last')]] : [])], text: 'They will see all members, accounts and reports of every branch, and can enter and approve work there.' })) throw new Error('Nothing was saved. Untick System Admin, or confirm the change');
        const saveSystem = async id => { if (system || u?.system) await rpc('save_system_admin', { p_user: id, p_on: system, p_from: f.get('sys_from') || null, p_to: f.get('sys_to') || null, p_last_day: f.get('sys_last') || null }); };
        const place = f.get('branch_id'), had = ctx.gmOf(place);
        if (gm && had && had.id !== u?.id && !await window.vxKit.sure('Change the General Manager?', { yes: 'Yes, change', list: [['Branch', ctx.branches.find(b => b.id === place)?.name], ['Now', had.full_name], ['New', u ? u.full_name : f.get('full_name')]], text: 'A branch has one General Manager. Its loans then go to the new person.' })) throw new Error('Nothing was saved. Untick General Manager, or confirm the change');
        const saveGm = async id => { if (gm !== (!!had && had.id === u?.id)) { await rpc('save_branch_general_manager', { p_branch: place, p_user: gm ? id : null }); applyOrg(await rpc('org_profile')); } };
        const common = { roles, branch_id: f.get('branch_id'), committee_member: form.committee.checked, tx_approval_limit: Number(f.get('tx') || 0), loan_approval_limit: Number(f.get('loan') || 0) };
        const settings = (id, login, must) => rpc('admin_save_staff_settings', { p_user_id: id, p_login: login, p_group_id: f.get('group_id') || null, p_member_id: linked ? member.id : null, p_must_change: must });
        if (u) {
          await staffFn('update_staff', { user_id: u.id, ...common });
          await settings(u.id, null, null);
          await saveGm(u.id); await saveSystem(u.id);
          say('User updated');
        } else {
          if (f.get('password') !== f.get('password2')) throw new Error('The two passwords are different');
          const username = f.get('username').trim().toLowerCase(), email = f.get('email').trim().toLowerCase();
          const res = await staffFn('create_staff', { ...common, method: 'password', password: f.get('password'), email: email || username + '@staff.vertex.local', full_name: f.get('full_name').trim(), phone: f.get('phone').trim(), staff_code: username });
          try { await settings(res.user_id, email || username, true); await saveGm(res.user_id); await saveSystem(res.user_id); say(`User created. They sign in with ${email || username}`); }
          catch (x) { alert(`The user was created, but the group, link, first-password rule, General Manager or System Admin was not saved: ${x.message}\nOpen Edit on the user to try again.`); }
        }
        open('users');
      }
    });
  }

  function passwordDialog(u) {
    dialog('Set password for ' + u.full_name, `<div class="as-form"><label>New password<input class="pay-input" name="a" type="password" minlength="10" required autocomplete="new-password"></label>
      <label>Confirm password<input class="pay-input" name="b" type="password" minlength="10" required autocomplete="new-password"></label><p class="as-sub full">Give it to them in person. They must choose their own at the next sign-in.</p></div>`, {
      save: 'Set password', onSave: async (_, f) => {
        if (f.get('a') !== f.get('b')) throw new Error('The two passwords are different');
        await staffFn('set_password', { user_id: u.id, password: f.get('a') });
        await rpc('admin_save_staff_settings', { p_user_id: u.id, p_login: null, p_group_id: u.group_id || null, p_member_id: u.member_id || null, p_must_change: true });
        await window.vxKit.passwordSet?.(u.id);
        say('Password set');
      }
    });
  }

  /* ---------- user groups ---------- */
  const loadGroups = () => rows(sb().from('user_groups').select('*').order('name'));
  async function groupsTab(el) {
    const [groups, perms, members] = await Promise.all([loadGroups(), rows(sb().from('user_group_permissions').select('group_id, permission')), rows(sb().from('staff_settings').select('group_id'))]);
    el.innerHTML = head('User groups', 'A group sets exactly what its users can do. It replaces the permissions of their role.', '<button type="button" class="as-btn" data-new>Create group</button>') +
      (groups.length ? `<div class="as-groups">${groups.map(g => {
        const n = members.filter(m => m.group_id === g.id).length, p = perms.filter(x => x.group_id === g.id).length;
        return `<div class="as-group" data-id="${g.id}"><div class="as-row" style="justify-content:space-between"><h3>${esc(g.name)}</h3>${pill(g.status, g.status === 'Active' ? 'ok' : 'bad')}</div>
        <div class="as-sub">Code ${esc(g.code)}. ${n} user${n === 1 ? '' : 's'}, ${p} permission${p === 1 ? '' : 's'}.</div>${g.description ? `<div style="font-size:13px">${esc(g.description)}</div>` : ''}
        <div class="as-row">${g.allowed_from ? pill(`${g.allowed_from.slice(0, 5)} to ${g.allowed_to.slice(0, 5)}`) : ''}${g.multiple_devices ? '' : pill('One device')}${g.multiple_users ? '' : pill('One user')}${g.tx_approval_limit ? pill('Approves up to ' + etb(g.tx_approval_limit)) : ''}</div>
        <div class="as-row"><button type="button" class="as-btn sm" data-a="perm">Permissions</button><button type="button" class="as-btn alt sm" data-a="edit">Edit</button><button type="button" class="as-btn sm ${g.status === 'Active' ? 'danger' : 'alt'}" data-a="status">${g.status === 'Active' ? 'Switch off' : 'Switch on'}</button></div></div>`;
      }).join('')}</div>` : '<div class="as-card as-empty">No groups yet. Create one to control exactly what a team can do.</div>');
    el.querySelector('[data-new]').onclick = () => groupDialog(null, el);
    el.onclick = async e => {
      const b = e.target.closest('[data-a]'); if (!b) return;
      const g = groups.find(x => x.id === b.closest('[data-id]').dataset.id);
      if (b.dataset.a === 'edit') groupDialog(g, el);
      else if (b.dataset.a === 'perm') act(() => permissionPage(el, g));
      else {
        const off = g.status === 'Active';
        if (off && !confirm(`Switch off ${g.name}? All its users lose access until it is switched on again.`)) return;
        if (await act(() => rpc('admin_set_group_status', { p_id: g.id, p_status: off ? 'Inactive' : 'Active' }), off ? 'Group switched off' : 'Group switched on')) open('groups');
      }
    };
  }

  function groupDialog(g, el) {
    const box = (n, on, l, s) => `<label class="as-check full"><input type="checkbox" name="${n}" ${on ? 'checked' : ''}> <span>${l}<small>${s}</small></span></label>`;
    dialog(g ? 'Edit ' + g.name : 'New user group', `<div class="as-form">
      <label>Group name<input class="pay-input" name="name" required maxlength="60" value="${esc(g?.name)}"></label>
      <label>Group code<input class="pay-input" name="code" required maxlength="20" value="${esc(g?.code)}"></label>
      <label class="full">Description<textarea class="pay-input" name="description" rows="2" maxlength="300">${esc(g?.description)}</textarea></label>
      <label>Transaction approval limit (ETB)<input class="pay-input" name="tx_approval_limit" type="number" min="1" step="0.01" value="${esc(g?.tx_approval_limit)}"><small>A personal limit on the user wins over this.</small></label>
      <label>Loan approval limit (ETB)<input class="pay-input" name="loan_approval_limit" type="number" min="1" step="0.01" value="${esc(g?.loan_approval_limit)}"></label>
      <label>Can work from<input class="pay-input" name="allowed_from" type="time" value="${esc(g?.allowed_from?.slice(0, 5))}"><small>Ethiopian time (EAT), 24-hour. Blank means any time.</small></label>
      <label>Can work until<input class="pay-input" name="allowed_to" type="time" value="${esc(g?.allowed_to?.slice(0, 5))}"></label>
      <p class="full as-sub" data-hours style="margin:0" role="status"></p>
      <label>Sign out after (minutes idle)<input class="pay-input" name="idle_minutes" type="number" min="1" max="480" value="${esc(g?.idle_minutes)}"><small>Counts only when Organization allows a group its own time.</small></label>
      ${box('multiple_devices', g ? g.multiple_devices : true, 'Allow several devices', 'Off: each user works on one approved device only.')}
      ${box('multiple_users', g ? g.multiple_users : true, 'Allow several users', 'Off: only one person can be in this group.')}</div>`, {
      save: g ? 'Save changes' : 'Create and set permissions',
      onOpen: d => {
        const f = d.querySelector('[name=allowed_from]'), t = d.querySelector('[name=allowed_to]');
        const tell = () => { d.querySelector('[data-hours]').textContent = !f.value && !t.value ? 'This group can work at any time.' : !f.value || !t.value ? 'Fill in both times, or leave both blank.' : `This group can work from ${clock(f.value)} to ${clock(t.value)}. Outside these hours its users cannot open the system.`; };
        f.oninput = t.oninput = tell; tell();
      },
      onSave: async (form, f) => {
        const data = Object.fromEntries(f);
        data.multiple_devices = form.multiple_devices.checked; data.multiple_users = form.multiple_users.checked;
        if (!data.allowed_from !== !data.allowed_to) throw new Error('Fill in both working hours, or leave both blank');
        const id = await rpc('admin_save_group', { p_id: g?.id || null, p_data: data });
        say('Group saved');
        if (g) return open('groups');
        const fresh = (await loadGroups()).find(x => x.id === id);
        await permissionPage(el, fresh);
      }
    });
  }

  async function permissionPage(el, g) {
    const [catalog, have] = await Promise.all([rows(sb().from('permission_catalog').select('*').order('sort')), rows(sb().from('user_group_permissions').select('permission').eq('group_id', g.id))]);
    const on = new Set(have.map(x => x.permission)), modules = [...new Set(catalog.map(c => c.module))];
    el.onclick = null;
    el.innerHTML = head(g.name, 'Permissions of this group', '<button type="button" class="as-btn alt" data-back>Back to groups</button><button type="button" class="as-btn" data-save>Save permissions</button>') +
      `<div class="as-card"><div class="as-kv"><div><span>Code</span>${esc(g.code)}</div><div><span>Status</span>${esc(g.status)}</div><div><span>Several devices</span>${g.multiple_devices ? 'Yes' : 'No'}</div><div><span>Several users</span>${g.multiple_users ? 'Yes' : 'No'}</div><div><span>Working hours</span>${g.allowed_from ? esc(g.allowed_from.slice(0, 5) + ' to ' + g.allowed_to.slice(0, 5)) : 'Any time'}</div><div><span>Transaction limit</span>${g.tx_approval_limit ? etb(g.tx_approval_limit) : 'Default'}</div></div></div>
      <div class="as-card">${modules.map(m => `<details class="as-acc" ${m === modules[0] ? 'open' : ''}><summary>${esc(m)} <em></em></summary><div><label class="as-check" style="color:var(--mut)"><input type="checkbox" data-all> Select all</label>${catalog.filter(c => c.module === m).map(c => `<label class="as-check"><input type="checkbox" value="${esc(c.permission)}" ${on.has(c.permission) ? 'checked' : ''}> ${esc(c.label)}</label>`).join('')}</div></details>`).join('')}</div>`;
    const count = () => el.querySelectorAll('.as-acc').forEach(d => {
      const all = [...d.querySelectorAll('input[value]')], n = all.filter(x => x.checked).length;
      d.querySelector('em').textContent = `${n} of ${all.length}`; d.querySelector('[data-all]').checked = n === all.length;
    });
    el.querySelectorAll('.as-acc').forEach(d => { d.onchange = e => { if (e.target.dataset.all !== undefined) d.querySelectorAll('input[value]').forEach(x => { x.checked = e.target.checked; }); count(); }; });
    count();
    el.querySelector('[data-back]').onclick = () => open('groups');
    el.querySelector('[data-save]').onclick = () => act(() => rpc('admin_set_group_permissions', { p_id: g.id, p_permissions: [...el.querySelectorAll('.as-acc input[value]:checked')].map(x => x.value) }), 'Permissions saved. They apply immediately.');
  }

  /* ---------- organization ---------- */
  const IMAGES = [['logo', 'Logo', 'Shown at the top of the menu'], ['slip_logo', 'Receipt logo', 'Printed on receipts and certificates'], ['stamp', 'Digital stamp', 'Printed on certificates, not on receipts']];
  const lum = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16) / 255).map(c => c <= .03928 ? c / 12.92 : ((c + .055) / 1.055) ** 2.4).reduce((n, c, i) => n + c * [.2126, .7152, .0722][i], 0);

  // Makes the picture small enough to load with every sign-in.
  async function shrink(file) {
    if (!/^image\/(png|jpeg|webp)$/.test(file.type)) throw new Error('Use a PNG or JPG picture');
    if (file.size > 10 * 1024 * 1024) throw new Error('The picture is larger than 10 MB');
    let img;
    try { img = await createImageBitmap(file); } catch (_) { throw new Error('This picture cannot be opened'); }
    const k = Math.min(1, 480 / Math.max(img.width, img.height)), c = document.createElement('canvas');
    c.width = Math.max(1, Math.round(img.width * k)); c.height = Math.max(1, Math.round(img.height * k));
    const x = c.getContext('2d'); x.drawImage(img, 0, 0, c.width, c.height);
    const png = c.toDataURL('image/png');
    if (png.length <= 250000) return png;
    x.globalCompositeOperation = 'destination-over'; x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height);
    return c.toDataURL('image/jpeg', .85);
  }

  async function orgTab(el) {
    const [o, last] = await Promise.all([rpc('org_profile'), rpc('org_numbers')]);
    applyOrg(o);
    const inp = (n, l, a = '', hint = '') => `<label>${l}<input class="pay-input" name="${n}" value="${esc(n === 'phones' ? o.phones.join(', ') : o[n])}" ${a}>${hint && `<small>${hint}</small>`}</label>`;
    const flag = (n, l, hint) => `<label class="as-check"><input type="checkbox" name="${n}" ${o[n] ? 'checked' : ''}> <span>${l}<small>${hint}</small></span></label>`;
    const card = (title, body, btn = 'Save') => `<form class="as-card" data-org><h2>${title}</h2><p class="as-err" role="alert" hidden></p>${body}<button class="as-btn" style="margin-top:12px">${btn}</button></form>`;
    const color = (n, l, d) => `<label>${l}<input type="color" class="as-color" name="${n}" value="${esc(o[n] || d)}"></label>`;
    const number = (k, l) => `<form class="as-num" data-num="${k}"><label>${l}<input class="pay-input" name="last" type="number" min="${last[k]}" step="1" required value="${last[k]}"></label><button class="as-btn alt">Save</button></form>`;
    el.innerHTML = head('Organization', 'Details, look and rules of the whole organization.') +
      `<div class="as-card"><h2>Pictures</h2><div class="as-pics">${IMAGES.map(([k, l, h]) => `<div class="as-pic"><div class="box">${o.images[k] ? `<img src="${esc(o.images[k])}" alt="${l}">` : '<span class="as-sub">Not added</span>'}</div><b>${l}</b><small>${h}</small><div class="as-row"><label class="as-btn alt sm">Choose picture<input type="file" accept="image/png,image/jpeg,image/webp" data-pic="${k}" class="as-hide"></label>${o.images[k] ? `<button type="button" class="as-btn danger sm" data-del="${k}">Remove</button>` : ''}</div></div>`).join('')}</div></div>` +
      card('Details', `<div class="as-form four">${inp('name', 'Organization name <span aria-hidden="true" style="color:var(--err)">*</span>', 'required maxlength="100"')}${inp('short_name', 'Short name', 'maxlength="40"')}${inp('code', 'Code', 'maxlength="20"')}${inp('slogan', 'Slogan', 'maxlength="150"')}${inp('tin', 'TIN number', 'inputmode="numeric" maxlength="10"')}${inp('tin_date', 'TIN registration date', 'type="date"')}${inp('vat', 'VAT number', 'inputmode="numeric" maxlength="15"')}${inp('vat_date', 'VAT registration date', 'type="date"')}</div>`) +
      card('Address and contacts', `<div class="as-form four">${inp('region', 'Region')}${inp('city', 'City')}${inp('subtown', 'Sub-city')}${inp('kebele', 'Kebele')}${inp('pobox', 'PO box')}${inp('phones', 'Phone numbers', 'placeholder="0111223344, 0911223344"', 'Put a comma between numbers')}${inp('email', 'Email', 'type="email"')}${inp('fax', 'Fax')}</div>`) +
      card('Colours and branches', `<div class="as-form four">${color('primary_color', 'Main colour', '#154F4B')}${color('secondary_color', 'Second colour', '#00C864')}${inp('max_branches', 'Most active branches allowed', 'type="number" min="1" placeholder="No limit"')}</div>`, 'Save') .replace('</form>', ' <button type="button" class="as-btn alt" data-colors>Use the original colours</button></form>') +
      `<div class="as-card"><h2>Numbering</h2><p class="as-sub" style="margin-bottom:12px">The next record gets the number after the last one. Numbers can only be raised, never lowered.</p><div class="as-form four">${number('member', 'Last customer number')}${number('account', 'Last account number')}${number('loan', 'Last loan file number')}</div></div>` +
      card('Rules', `<div class="as-rules">${flag('member_branch_prefix', 'Start customer numbers with the branch code', 'New customers only. Example: BOL01-0018100.')}${flag('loan_sequential', 'Number loan files one after the other', 'New loans get LF-0000001, LF-0000002 and so on.')}${flag('reference_required', 'Reference number is required', 'Deposits and withdrawals are refused without one.')}${flag('ho_verifies_members', 'Head Office approves customers', 'Only a Super Admin can verify a customer.')}${flag('ho_verifies_accounts', 'Head Office approves accounts', 'Only a Super Admin can activate a new account.')}</div>`, 'Save rules') +
      card('Share certificate', `<div class="as-form">${inp('cert_title', 'Certificate title', 'placeholder="Share Certificate" maxlength="150"')}${inp('cert_manager', 'General manager')}${inp('cert_chairman', 'Chairperson')}<label class="full">Legal wording<textarea class="pay-input" name="cert_text" rows="3" maxlength="1000">${esc(o.cert_text)}</textarea></label></div>`).replace('</form>', ' <button type="button" class="as-btn alt" data-cert>Print a certificate</button></form>');

    window.vxKit.idleRules?.(el, o);
    el.querySelectorAll('[data-org]').forEach(form => {
      form.onsubmit = async e => {
        e.preventDefault();
        const err = form.querySelector('.as-err'), btn = form.querySelector('.as-btn:not(.alt)'), d = Object.fromEntries(new FormData(form));
        form.querySelectorAll('[type=checkbox]').forEach(x => { d[x.name] = x.checked; });
        btn.disabled = true; err.hidden = true;
        try {
          if ('phones' in d) d.phones = d.phones.split(/[,;/]/).map(x => x.replace(/[\s()-]/g, '')).filter(Boolean);
          if (d.primary_color) {
            if (1.05 / (lum(d.primary_color) + .05) < 4.5) throw new Error('The main colour is too light. White text on it would be hard to read. Choose a darker one.');
            // Unchanged original colours stay "not set".
            if (!o.primary_color && !o.secondary_color && d.primary_color.toUpperCase() === '#154F4B' && d.secondary_color.toUpperCase() === '#00C864') { d.primary_color = ''; d.secondary_color = ''; }
          }
          await rpc('save_org_settings', { p_data: d });
          Object.assign(o, await rpc('org_profile')); applyOrg(o); say('Saved');
        } catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'nearest' }); }
        btn.disabled = false;
      };
    });
    el.querySelectorAll('[data-num]').forEach(form => {
      form.onsubmit = async e => {
        e.preventDefault(); const n = Number(form.last.value);
        if (n === last[form.dataset.num]) return say('The number is already ' + n);
        if (!confirm(`The next number will be ${n + 1}. You cannot go back to a lower number later. Continue?`)) return;
        if (await act(() => rpc('set_last_number', { p_kind: form.dataset.num, p_last: n }), 'Number changed')) { last[form.dataset.num] = n; form.last.min = n; }
      };
    });
    el.querySelectorAll('[data-pic]').forEach(f => { f.onchange = async () => { if (f.files[0] && await act(async () => rpc('save_org_image', { p_kind: f.dataset.pic, p_data: await shrink(f.files[0]) }), 'Picture saved')) open('org'); f.value = ''; }; });
    el.onclick = async e => {
      const b = e.target.closest('button'); if (!b) return;
      if (b.dataset.del) { if (confirm('Remove this picture?') && await act(() => rpc('save_org_image', { p_kind: b.dataset.del, p_data: null }), 'Picture removed')) open('org'); }
      else if (b.dataset.colors !== undefined) { if (await act(() => rpc('save_org_settings', { p_data: { primary_color: '', secondary_color: '' } }), 'Original colours are back')) open('org'); }
      else if (b.dataset.cert !== undefined) certificate(o);
    };
  }

  function certificate(o) {
    dialog('Print a share certificate', `<div class="as-row" style="flex-wrap:nowrap;align-items:flex-end;margin-bottom:12px"><label style="flex:1;font-size:12.5px;font-weight:600">Customer number<input class="pay-input" name="member" placeholder="VTX0018100" style="margin-top:4px"></label><button type="button" class="as-btn alt" data-find>Show</button><button type="button" class="as-btn" data-print disabled>Print</button></div><p class="as-sub">Only shares that are already approved are counted. Save the certificate settings first if you changed them.</p><iframe title="Certificate preview" sandbox="allow-same-origin allow-modals" class="as-cert" hidden></iframe>`, {
      onOpen: form => {
        const frame = form.querySelector('iframe'), print = form.querySelector('[data-print]'), err = form.querySelector('.as-err');
        const show = async () => {
          print.disabled = true; frame.hidden = true; err.hidden = true;
          try {
            const no = form.member.value.trim().toUpperCase(), m = no && (await rows(sb().from('members').select('id, full_name, member_number').eq('member_number', no).limit(1)))[0];
            if (!m) throw new Error('No customer has that number');
            const list = await rows(sb().from('shares').select('shares_count, total_amount').eq('member_id', m.id).eq('status', 'Verified'));
            const n = list.reduce((a, x) => a + x.shares_count, 0), total = list.reduce((a, x) => a + Number(x.total_amount), 0);
            if (!n) throw new Error('This customer has no approved shares yet');
            const color = o.primary_color || '#154F4B', logo = o.images.slip_logo || o.images.logo;
            const sign = (who, role) => `<div class="s"><i></i><b>${esc(who || '')}</b><span>${role}</span></div>`;
            frame.srcdoc = `<!DOCTYPE html><meta charset="utf-8"><title>${esc(m.member_number)}</title><style>@page{size:A4 landscape;margin:10mm}*{box-sizing:border-box}body{margin:0;font-family:Georgia,"Noto Serif Ethiopic",serif;color:#1d2b2a;text-align:center;-webkit-print-color-adjust:exact;print-color-adjust:exact}main{border:6px double ${color};padding:32px 48px;min-height:180mm;display:flex;flex-direction:column;align-items:center;gap:12px}img{max-height:84px;max-width:220px}h1{color:${color};margin:4px 0;font-size:36px}h2{margin:0;font-size:20px}p{margin:0;font-size:17px;line-height:1.6;max-width:760px}.n{font-size:28px;font-weight:700;border-bottom:1px solid #999;padding:0 40px 4px}.f{display:flex;width:100%;justify-content:space-between;align-items:flex-end;margin-top:auto}.s{width:230px;font-size:14px}.s i{display:block;border-top:1px solid #333;margin:44px 0 6px}.s b,.s span{display:block}small{color:#555}</style><main>${logo ? `<img src="${esc(logo)}" alt="">` : ''}<h2>${esc(o.name)}</h2><h1>${esc(o.cert_title || 'Share Certificate')}</h1><p>This certifies that</p><div class="n">${esc(m.full_name)}</div><p>customer number <b>${esc(m.member_number)}</b>, owns <b>${n.toLocaleString()}</b> share${n === 1 ? '' : 's'} with a total value of <b>${esc(etb(total))}</b>.</p>${o.cert_text ? `<p style="font-size:14px;white-space:pre-line">${esc(o.cert_text)}</p>` : ''}<div class="f">${sign(o.cert_manager, 'General Manager')}<div>${o.images.stamp ? `<img src="${esc(o.images.stamp)}" alt="">` : ''}<br><small>${esc(new Date().toLocaleDateString('en-GB', { dateStyle: 'long' }))}</small></div>${sign(o.cert_chairman, 'Chairperson')}</div></main>`;
            frame.onload = () => { print.disabled = false; }; frame.hidden = false;
          } catch (x) { err.textContent = x.message; err.hidden = false; }
        };
        form.querySelector('[data-find]').onclick = show; form.onsubmit = e => { e.preventDefault(); show(); };
        print.onclick = () => frame.contentWindow.print();
      }
    });
  }

  // Shows the saved name, pictures, colours and rules on the rest of the portal.
  function applyOrg(o) {
    window.vxOrg = o;
    const css = document.documentElement.style, mix = (c, n, w) => `color-mix(in srgb, ${c} ${n}%, ${w})`, p = o.primary_color, s = o.secondary_color;
    const set = (k, v) => v ? css.setProperty(k, v) : css.removeProperty(k);
    document.documentElement.classList.toggle('org-theme', !!p);
    set('--pri', p); set('--pri-dark', p && mix(p, 50, 'black')); set('--pri-hover', p && mix(p, 82, 'black')); set('--pri-light', p && mix(p, 9, 'white'));
    set('--acc', s); set('--acc-hover', s && mix(s, 88, 'black')); set('--mint', s && mix(s, 70, 'white'));
    const pic = (img, src) => { if (!img) return; img.dataset.first ??= img.getAttribute('src'); img.src = src || img.dataset.first; img.classList.toggle('org-pic', !!src); img.alt = o.name; };
    pic(document.querySelector('.cbs-nav-brand img'), o.images.logo);
    const slip = document.getElementById('cbsReceiptPrintArea');
    if (slip) {
      const img = slip.querySelector('img'), box = img.nextElementSibling, stamp = document.getElementById('recTeller').parentNode.nextElementSibling;
      pic(img, o.images.slip_logo || o.images.logo); img.classList.remove('org-pic');
      box.children[0].textContent = o.name;
      box.children[1].textContent = ['Payment request, not a receipt', me()?.branches?.name].filter(Boolean).join(', ');
      box.querySelector('[data-more]')?.remove();
      const more = [[o.city, o.subtown].filter(Boolean).join(', '), o.phones.join(', '), o.tin && 'TIN ' + o.tin].filter(Boolean).join(' | ');
      if (more) { const d = document.createElement('div'); d.dataset.more = ''; d.style.cssText = 'font-size:11px;color:var(--mut)'; d.textContent = more; box.append(d); }
      stamp.id = 'recStamp';
    }
    ['depCh', 'wdCh'].forEach(id => { const x = document.getElementById(id), old = x?.value; if (!x) return; x.innerHTML = opts(CHANNELS.filter(c => o.channels.includes(c[0])), old); });
    ['depRef', 'wdRef'].forEach(id => { const x = document.getElementById(id); if (x) { x.required = o.reference_required; x.previousElementSibling.textContent = 'Reference number' + (o.reference_required ? ' *' : ''); } });
  }
  const plainReceipt = window.showPayReceipt;
  if (plainReceipt) window.showPayReceipt = function (r) {
    // A finished payment gets the real receipt. The small window only says that a payment still waits.
    if (r.status === 'Completed') return window.vxShowReceipt(r.ref);
    plainReceipt.apply(this, arguments);
    const put = (id, v) => { const x = document.getElementById(id); if (x) x.textContent = v; }, money = n => 'ETB ' + Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    const known = (r.prevBal || r.newBal) && !isNaN(r.prevBal) && !isNaN(r.newBal);
    put('recPrevBal', known ? money(r.prevBal) : 'Not shown'); put('recNewBal', known ? money(r.newBal) : 'Not shown'); put('recTrxnAmt', money(r.amt));
    if (me()) put('recTeller', me().full_name);
    document.querySelectorAll('[data-extra]').forEach(x => x.remove());
    [['Description', r.note], ['Reference number', r.gref]].forEach(([k, v]) => { if (!v) return; const d = document.createElement('div'); d.className = 'receipt-kv'; d.dataset.extra = ''; d.innerHTML = `<span style="color:var(--mut)">${k}</span><b style="text-align:right;overflow-wrap:anywhere">${esc(v)}</b>`; document.getElementById('recTrxnChannel').parentNode.after(d); });
    const stamp = document.getElementById('recStamp');
    if (stamp) stamp.textContent = 'The receipt comes after approval';
  };

  /* ---------- transaction settings ---------- */
  const CHANNELS = [['Cash', 'Branch Cash Desk'], ['Telebirr SuperApp', 'Telebirr'], ['CBE Birr', 'CBE Birr'], ['AwashBirr', 'Awash Birr'], ['Dashen Amole', 'Dashen Amole'], ['Chapa Gateway', 'Chapa'], ['Bank Transfer', 'Bank transfer']];
  async function txTab(el) {
    const o = await rpc('org_profile'), R = o.tx_rules;
    applyOrg(o);
    const kinds = [['deposit', 'Deposits'], ['withdrawal', 'Withdrawals'], ['transfer', 'Transfers']], fields = [['min_amount', 'Smallest amount'], ['max_amount', 'Largest amount'], ['daily_limit', 'Daily limit per account']];
    const flag = (n, l, hint) => `<label class="as-check"><input type="checkbox" name="${n}" ${o[n] ? 'checked' : ''}> <span>${l}<small>${hint}</small></span></label>`;
    el.innerHTML = head('Transactions', 'Limits and rules for deposits, withdrawals and transfers. They apply to everyone, including Super Admins.') + `<form><p class="as-err" role="alert" hidden></p>
      <section class="as-card"><h2>Limits (ETB)</h2><p class="as-sub" style="margin-bottom:12px">Leave a box empty for no limit. The daily limit starts again at midnight.</p>${kinds.map(([k, l]) => `<div class="as-limit" data-kind="${k}"><label class="as-check"><input type="checkbox" data-f="enabled" ${R[k].enabled ? 'checked' : ''}> <span>${l}<small>Allowed</small></span></label>${fields.map(([f, t]) => `<label>${t}<input class="pay-input" type="number" min="0.01" step="0.01" placeholder="No limit" data-f="${f}" value="${esc(R[k][f])}"></label>`).join('')}</div>`).join('')}</section>
      <section class="as-card"><h2>Second person</h2><div class="as-form"><label>Deposits above this amount need a second person<input class="pay-input" name="deposit_approval_above" type="number" min="0" step="0.01" placeholder="Never" value="${esc(o.deposit_approval_above)}"><small>Such a deposit waits under Authorize. The balance changes after another person approves it. Withdrawals always need a second person.</small></label></div></section>
      <section class="as-card"><h2>Payment channels</h2><div class="as-checks">${CHANNELS.map(([v, l]) => `<label class="as-check"><input type="checkbox" name="channels" value="${v}" ${o.channels.includes(v) ? 'checked' : ''}> ${l}</label>`).join('')}</div></section>
      <section class="as-card"><h2>Descriptions and balances</h2><div class="as-rules">${flag('narration_customer', 'Add the customer name to descriptions', 'For new transactions. Example: Monthly saving - Abebe Kebede.')}${flag('hide_balances', 'Hide account balances', 'Only people with the permission "See account balances while balances are hidden" can see them. Set it in User groups. Without a group: Branch Manager, Branch Admin, Finance Officer and Auditor.')}</div></section>
      <button class="as-btn">Save transaction settings</button></form>`;
    const form = el.querySelector('form'), err = form.querySelector('.as-err'), btn = form.querySelector('.as-btn');
    form.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      const rules = {};
      form.querySelectorAll('[data-kind]').forEach(r => { const d = rules[r.dataset.kind] = {}; r.querySelectorAll('[data-f]').forEach(i => { d[i.dataset.f] = i.type === 'checkbox' ? i.checked : i.value; }); });
      const f = new FormData(form);
      try {
        await rpc('save_transaction_settings', { p_data: { rules, channels: f.getAll('channels'), deposit_approval_above: f.get('deposit_approval_above'), narration_customer: form.narration_customer.checked, hide_balances: form.hide_balances.checked } });
        applyOrg(await rpc('org_profile')); window.vertexSyncFinancialData?.(); say('Transaction settings saved');
      } catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
    window.vxSuperRights?.(el);
    window.vxKit.backDays?.(el, o);
    moneyRules(el, o);
    appAccounts(el, o);
    creditRules(el, o);
    appTerms(el, o);
    institutionRules(el, o);
    await committeeRules(el);
    await window.vxGeneralManager?.(el, o);
    lateRules(el, o);
    window.vxKit.autoPayRules?.(el, o);
    window.vxKit.standingRules?.(el, o);
    window.vxKit.redateRules?.(el, o);
    window.vxKit.depositRules?.(el, o);
    window.vxKit.overdraftRules?.(el, o);
    window.vxKit.partnerRules?.(el, o);
    window.vxKit.forecastRules?.(el, o);
    window.vxKit.sectorRules?.(el, o);
    window.vxKit.groupRules?.(el, o);
    window.vxKit.openingRules?.(el, o);
    window.vxKit.riskRules?.(el, o);
    window.vxKit.costRules?.(el, o);
    window.vxKit.budgetRules?.(el, o);
    window.vxKit.equipmentRules?.(el, o);
    window.vxKit.tillRules?.(el, o);
    window.vxKit.loanChangeRules?.(el, o);
    window.vxKit.dormantRules?.(el, o);
    window.vxKit.provisionRules?.(el, o);
    window.vxKit.exitRules?.(el, o);
    const saving = document.createElement('div'); el.appendChild(saving);
    shareRules(el, o);
    await savingRules(saving);
  }

  // Selling, giving and paying back shares.
  function shareRules(el, o) {
    const r = o.share_rules, box = document.createElement('form');
    const n = (name, label, more, hint) => `<label>${label}<input class="pay-input" name="${name}" type="number" min="0" required value="${esc(Number(r[name]))}" ${more}><small>${hint}</small></label>`;
    const c = (name, label, hint) => `<label class="as-check"><input type="checkbox" name="${name}" ${r[name] ? 'checked' : ''}> <span>${label}<small>${hint}</small></span></label>`;
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Share transfers and refunds</h2><div class="as-rules">${c('transfer', 'Members can sell or give shares to another member', 'The branch enters the request and the branch manager approves it.')}${c('refund', 'Vertex pays shares back', 'At the price the member paid. The money goes into the savings account.')}${c('loan_block', 'Not while the member has an open loan', 'Shares stay until the loan is repaid or refused.')}</div>
      <div class="as-form" style="margin-top:14px">${n('transfer_fee', 'Fee per transfer (ETB)', 'step="0.01"', 'Paid by the member who gives up the shares. 0 means no fee.')}${n('refund_wait', 'Waiting time before a refund (days)', 'max="730"', 'Counted from the request.')}${n('refund_fee', 'Kept back from a refund (%)', 'max="99" step="0.01"', 'Goes to fee income. 0 means the member gets everything.')}</div></section>
      <button class="as-btn">Save share rules</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      const f = new FormData(box), on = k => box.elements[k].checked;
      try {
        await rpc('save_share_rules', { p: { transfer: on('transfer'), refund: on('refund'), loan_block: on('loan_block'), transfer_fee: f.get('transfer_fee'), refund_wait: f.get('refund_wait'), refund_fee: f.get('refund_fee') } });
        applyOrg(await rpc('org_profile')); say('Share rules saved');
      } catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  }

  // Share price, interest and time deposits: numbers that management decides.
  function moneyRules(el, o) {
    const box = document.createElement('form'), n = (name, label, val, more, hint = '') => `<label>${label}<input class="pay-input" name="${name}" type="number" required value="${esc(val)}" ${more}>${hint ? `<small>${hint}</small>` : ''}</label>`;
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p>
      <section class="as-card"><h2>Shares and time deposits</h2><div class="as-form">${n('share_price', 'Price of one share (ETB)', Number(o.share_price), 'min="0.01" step="0.01"', 'For new requests. Shares already bought keep their price.')}${n('min_shares', 'Smallest number of shares per person', o.min_shares, 'min="1" step="1"')}${n('time_deposit_months', 'Time deposits are locked for (months)', o.time_deposit_months, 'min="0" max="120" step="1"', 'Counted from the approval of the account. 0 means no lock. Accounts already open do not change.')}</div></section>
      <section class="as-card"><h2>Interest and loan rules</h2><div class="as-rules"><label class="as-check"><input type="checkbox" name="loan_interest" ${o.loan_interest ? 'checked' : ''}> <span>Charge interest on loans<small>Counted per day on what is still owed, at the rate of the loan, starting today. A repayment pays the interest first.</small></span></label>
        <label class="as-check"><input type="checkbox" name="loan_policy_strict" ${o.loan_policy_strict ? 'checked' : ''}> <span>Refuse loans that do not meet the loan policy<small>Off: the application is saved and the committee sees which conditions are missing. The largest loan and longest term always hold.</small></span></label></div>
        <p class="as-sub" style="margin:14px 0 8px">Savings interest per year (%). It is paid from Finance, Interest and Dividends.</p><div class="as-form">${Object.keys(o.savings_rates).sort().map(k => n('rate:' + k, k, o.savings_rates[k], 'min="0" max="30" step="0.01"')).join('')}</div></section>
      <button class="as-btn">Save shares and interest</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      const f = new FormData(box), rates = Object.fromEntries(Object.keys(o.savings_rates).map(k => [k, f.get('rate:' + k)]));
      try {
        await rpc('save_money_rules', { p: { share_price: f.get('share_price'), min_shares: f.get('min_shares'), time_deposit_months: f.get('time_deposit_months'), loan_interest: box.elements.loan_interest.checked, loan_policy_strict: box.elements.loan_policy_strict.checked, savings_rates: rates } });
        applyOrg(await rpc('org_profile')); say('Shares and interest saved');
      } catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  }

  // Monthly saving: smallest amount, first month and the accounts that count.
  async function savingRules(el) {
    const r = await rpc('saving_rules'), box = document.createElement('form');
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Monthly saving</h2><div class="as-form">
      <label>Smallest monthly saving (ETB)<input class="pay-input" name="minimum" type="number" min="0" step="0.01" required value="${esc(Number(r.minimum))}"><small>A change counts from this month. A member can have another amount.</small></label>
      <label>First month that counts<input class="pay-input" name="from" type="month" required value="${esc(r.from.slice(0, 7))}"><small>Earlier months are never counted as missed.</small></label>
      <label>Extra days after the month<input class="pay-input" name="grace" type="number" min="0" max="28" required value="${esc(r.grace)}"><small>0 means a month is missed on the first day of the next one.</small></label></div>
      <p class="as-sub" style="margin:14px 0 8px">Deposits into these accounts count.</p><div class="as-checks">${['Compulsory Saving', 'Regular Saving', 'Voluntary Saving', 'Kids Saving'].map(c => `<label class="as-check"><input type="checkbox" name="cat" value="${c}" ${r.categories.includes(c) ? 'checked' : ''}> ${c}</label>`).join('')}</div></section>
      <button class="as-btn">Save monthly saving rules</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      const f = new FormData(box);
      try { await rpc('save_saving_rules', { p: { minimum: f.get('minimum'), from: f.get('from'), grace: f.get('grace'), categories: f.getAll('cat') } }); say('Monthly saving rules saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  }

  // How many equal votes decide a loan.
  async function committeeRules(el) {
    const [p] = await rows(sb().from('approval_policies').select('required_quorum').eq('policy_key', 'default_high_value'));
    const n = (await rows(sb().from('committee_members').select('user_id').eq('is_active', true))).length, box = document.createElement('form');
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Credit committee</h2><div class="as-form"><label>Votes needed for a decision<input class="pay-input" name="votes" type="number" min="2" max="15" step="1" required value="${esc(p?.required_quorum ?? 2)}"><small>This many equal votes approve or reject a loan. The committee has ${n} member${n === 1 ? '' : 's'} now. The person who entered the loan cannot vote on it.</small></label></div></section>
      <button class="as-btn">Save committee votes</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      const v = Number(box.elements.votes.value);
      try { await rpc('save_committee_votes', { p_votes: v }); say(v > n ? `Saved. The committee has only ${n} member${n === 1 ? '' : 's'}, so add members under Users` : 'Committee votes saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  }

  // What the app does without waiting for the staff.
  const autoFields = o => { const c = o.instant_credit, n = (k, l, h, step) => `<label>${l}<input class="pay-input" name="ic_${k}" type="number" min="0" step="${step}" required value="${esc(c[k])}"><small>${h}</small></label>`; return `
      <label class="as-check full" style="margin-bottom:14px"><input type="checkbox" name="auto" ${o.app_auto ? 'checked' : ''}> <span>Serve members without waiting for the branch<small>The first payment opens the membership, the shares and the savings account. Credit, transfers and withdrawals open after the ID check of the branch. After it, members send money to each other and open savings accounts by themselves. Turn it off before real customers use the app.</small></span></label>
      <label class="as-check full" style="margin-bottom:10px"><input type="checkbox" name="ic_on" ${c.on ? 'checked' : ''}> <span>Instant credit<small>Members ask for it in the app. The branch approves first, then a Super Admin, and the money is paid right after. The credit committee is not needed. The credit score puts a member on a step, and the step gives the limit, less the loans. A loan repaid on time lifts one step, a late one lowers one.</small></span></label>
      <div class="as-form" style="margin-bottom:14px">${n('smallest', 'Smallest amount (ETB)', 'In hundreds.', '100')}${n('rise', 'Steps a good payer can rise', 'Above the step of the score.', '1')}${n('start', 'Highest step without a repaid loan', 'The next step opens after a loan of half the limit is repaid on time.', '1')}${n('days', 'Days a loan must run to count', '0 counts it at once. Use 7 or more for real customers.', '1')}${n('rate', 'Interest a year (%)', 'For new instant credit.', '0.01')}</div>
      <p class="as-sub" style="margin:0 0 8px">Steps of the limit. The score goes from 0 to 1,000 points. Leave both fields empty to remove a step.</p>
      <div class="as-form" style="margin-bottom:14px">${Array.from({ length: Math.min(10, c.steps.length + 1) }, (_, i) => c.steps[i] || ['', '']).map(([p, l], i) => `<label>Step ${i + 1}, from points<input class="pay-input" name="ic_p" type="number" min="0" max="1000" step="1" value="${esc(p)}"></label><label>Step ${i + 1}, limit (ETB)<input class="pay-input" name="ic_l" type="number" min="0" step="100" value="${esc(l)}"></label>`).join('')}</div>`; };

  // The accounts of Vertex that members pay into, as the app shows them.
  function appAccounts(el, o) {
    const box = document.createElement('form'), banks = Object.entries(window.vxBanks || {}), has = c => (o.payment_accounts || []).find(a => a.provider === c) || {};
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Accounts for payments from the app</h2><p class="as-sub" style="margin-bottom:12px">The app shows these phone and account numbers of Vertex. When payments inside the app are off, members pay into them and send the reference, and a bank or wallet without a number is hidden.</p>
      ${'direct_pay' in o ? `<label class="as-check full" style="margin-bottom:14px"><input type="checkbox" name="direct" ${o.direct_pay ? 'checked' : ''}> <span>Take payments inside the app<small>First payments of new members, deposits, shares and loan payments. For every bank and wallet below. The app shows the number too. No bank confirms these payments. Deposits, shares and loan payments are booked at once. Turn it off before real customers use the app.</small></span></label>` : ''}
      ${'registration_fee' in o ? `<div class="as-form" style="margin-bottom:14px"><label>Service fee (ETB)<input class="pay-input" name="regfee" type="number" min="0" step="0.01" required value="${esc(o.registration_fee)}"><small>Paid once with the first payment in the app. 0 means no fee.</small></label></div>` : ''}
      ${o.instant_credit ? autoFields(o) : ''}
      ${banks.map(([c, l]) => `<div class="as-form" style="margin-bottom:10px"><label>${esc(l)}, number<input class="pay-input" name="n:${c}" inputmode="numeric" autocomplete="off" pattern="[0-9 ]{5,30}" title="5 to 20 digits" value="${esc(has(c).number || '')}"></label><label>Name on the account<input class="pay-input" name="h:${c}" autocomplete="off" maxlength="80" value="${esc(has(c).name || '')}"></label></div>`).join('')}</section>
      <button class="as-btn">Save payment accounts</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      const f = new FormData(box), list = banks.map(([c]) => ({ provider: c, number: f.get('n:' + c).trim(), name: f.get('h:' + c).trim() })).filter(a => a.number);
      try { await rpc('save_payment_accounts', { p: list }); if ('direct_pay' in o) await rpc('save_direct_pay', { p_on: f.has('direct') }); if ('registration_fee' in o) await rpc('save_registration_fee', { p_fee: Number(f.get('regfee')) });
        if (o.instant_credit) await rpc('save_app_auto', { p_on: f.has('auto'), p_credit: { on: f.has('ic_on'), smallest: f.get('ic_smallest'), rise: f.get('ic_rise'), start: f.get('ic_start'), days: f.get('ic_days'), rate: f.get('ic_rate'), steps: f.getAll('ic_p').map((p, i) => [p, f.getAll('ic_l')[i]]).filter(x => x[0] !== '' || x[1] !== '') } }); applyOrg(await rpc('org_profile')); say(list.length ? 'Payment accounts saved' : 'Saved. Members cannot send payments from the app now'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  }

  // Credit score of the members: what counts, the levels and the borrowing limit.
  function creditRules(el, o) {
    const r = o.credit_rules, box = document.createElement('form'); if (!r) return;
    const n = (name, label, hint, more = 'min="0" step="1"') => `<label>${label}<input class="pay-input" name="${name}" type="number" ${name === 'max_limit' ? '' : 'required'} ${more} value="${esc(r[name] ?? '')}"><small>${hint}</small></label>`, part = 'min="0" max="100" step="0.01"', times = 'min="0" max="20" step="0.01"';
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Credit score of the members</h2><p class="as-sub">The score comes from the savings, shares and loans of the member. It shows a borrowing limit and advises the loan committee. It does not approve or refuse a loan.</p>
      <div class="as-checks"><label class="as-check"><input type="checkbox" name="on" ${r.on ? 'checked' : ''}> Use the credit score</label></div>
      <p class="as-sub" style="margin:14px 0 8px">What counts, in percent. The six parts are 100 together. Now: <b data-sum></b></p><div class="as-form">${n('start', 'First deposit', 'All of it after the first deposit.', part)}${n('shares', 'Shares', 'All of it with the smallest number of shares.', part)}${n('time', 'Time as a saver', 'Grows with every month since the first deposit.', part)}
      ${n('regular', 'Saving every month', 'Months with a deposit in the last 12 months.', part)}${n('balance', 'Savings balance', 'Grows with the balance.', part)}${n('repay', 'Paying loans', 'Half without a loan, nothing while a loan is late.', part)}${n('full_months', 'Months as a saver for all points', 'Months', 'min="1" max="600"')}${n('full_balance', 'Savings for all points (ETB)', 'ETB', 'min="1" step="0.01"')}</div>
      <p class="as-sub" style="margin:14px 0 8px">Levels, from 0 to 1,000 points, and how many times the savings a member can borrow.</p><div class="as-form">${n('silver_from', 'Silver from', 'Points', 'min="1" max="999"')}${n('gold_from', 'Gold from', 'Points', 'min="2" max="1000"')}${n('bronze_times', 'Bronze: times the savings', '', times)}${n('silver_times', 'Silver: times the savings', '', times)}${n('gold_times', 'Gold: times the savings', '', times)}
      ${n('min_months', 'Months of saving before a limit', 'Months', 'min="0" max="600"')}${n('max_limit', 'Highest limit (ETB)', 'Empty means no highest limit.', 'min="0" step="0.01"')}
      <label class="full">Other benefits shown in the app, one on each line<textarea class="pay-input" name="benefits" rows="4" maxlength="600">${esc((r.benefits || []).join('\n'))}</textarea></label></div></section><button class="as-btn">Save credit score</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn'), KEYS = ['start', 'shares', 'time', 'regular', 'balance', 'repay'];
    const add = () => { const t = KEYS.reduce((a, k) => a + (Number(box.elements[k].value) || 0), 0); box.querySelector('[data-sum]').textContent = +t.toFixed(2); }; add(); box.oninput = add;
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      const f = new FormData(box), p = Object.fromEntries(f); p.on = f.has('on'); p.benefits = f.get('benefits').split('\n');
      try { await rpc('save_credit_rules', { p }); applyOrg(await rpc('org_profile')); say('Credit score saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  }

  // What a new member reads and signs in the app.
  function appTerms(el, o) {
    const t = o.app_terms || {}, box = document.createElement('form'), area = (n, l) => `<label class="full">${l}<textarea class="pay-input" name="${n}" rows="7" maxlength="20000">${esc(t[n] || '')}</textarea></label>`;
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Texts a new member signs in the app</h2><div class="as-form">${area('rules', 'Membership rules')}${area('privacy', 'Privacy policy')}</div></section>
      <button class="as-btn">Save texts</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      const f = new FormData(box);
      try { await rpc('save_app_terms', { p: { rules: f.get('rules'), privacy: f.get('privacy') } }); applyOrg(await rpc('org_profile')); say('Texts saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  }

  // Institutions and mini-SACCOs: smallest number of shares and the documents they bring.
  function institutionRules(el, o) {
    const r = o.institution_rules, box = document.createElement('form');
    if (!r) return;
    const n = (name, label) => `<label>${label}<input class="pay-input" name="${name}" type="number" min="1" max="99999" step="1" required value="${esc(r[name])}"></label>`;
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Institutions and mini-SACCOs</h2><div class="as-form">${n('institution', 'Smallest number of shares for an institution')}${n('mini_sacco', 'Smallest number of shares for a mini-SACCO')}</div>
      <p class="as-sub" style="margin:14px 0 8px">Documents needed before an institution is verified. The signature is always needed.</p><div class="as-checks">${[['licence', 'Licence or certificate'], ['tin_certificate', 'TIN certificate'], ['authority_letter', 'Authority letter'], ['contact_id', 'ID of the contact person'], ['bylaws', 'Bylaws']].map(([k, l]) => `<label class="as-check"><input type="checkbox" name="doc" value="${k}" ${r.docs.includes(k) ? 'checked' : ''}> ${l}</label>`).join('')}</div></section>
      <button class="as-btn">Save rules for institutions</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      const f = new FormData(box);
      try { await rpc('save_institution_rules', { p: { institution: f.get('institution'), mini_sacco: f.get('mini_sacco'), docs: f.getAll('doc') } }); applyOrg(await rpc('org_profile')); say('Rules for institutions saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  }

  // Late loan payments: penalty, steps and extension.
  function lateRules(el, o) {
    const r = o.loan_late, box = document.createElement('form'), all = [...r.steps, ...Array(10)].slice(0, Math.min(10, r.steps.length + 2));
    const n = (name, label, val, more, hint) => `<label>${label}<input class="pay-input" name="${name}" type="number" required value="${esc(val)}" ${more}><small>${hint}</small></label>`;
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Late loan payments</h2><div class="as-form">${n('penalty', 'Penalty per missed month (%)', r.penalty, 'min="0" max="100" step="0.01"', 'Of the unpaid loan and interest. 0 means no penalty.')}${n('extend_months', 'Longest extension (months)', r.extend_months, 'min="1" max="60"', 'Approved by the branch manager, or a group with this permission.')}${n('extend_times', 'Extensions per loan', r.extend_times, 'min="0" max="10"', '0 means no extension.')}${n('c_days', 'Use savings and shares after (days late)', o.loan_collect?.days ?? 90, 'min="1" max="9999"', 'Of the borrower, or savings of a member who guarantees. 90 in the loan policy.')}${n('c_notice', 'Notice to the member (days)', o.loan_collect?.notice ?? 14, 'min="0" max="365"', 'Nothing is taken before this time is over.')}<label>Shares for a late loan<select class="pay-input" name="c_shares">${[['min', 'Yes, but the member keeps the smallest number of shares'], ['all', 'Yes, all shares'], ['no', 'No, only savings']].map(([v, t]) => `<option value="${v}" ${v === (o.loan_collect?.shares === false ? 'no' : o.loan_collect?.keep_min === false ? 'all' : 'min') ? 'selected' : ''}>${t}</option>`).join('')}</select><small>Only shares of the borrower, and only for what the savings do not cover.</small></label><label>Collateral for a late loan<select class="pay-input" name="r_on"><option value="yes">Yes</option><option value="no" ${o.collateral_recovery?.on === false ? 'selected' : ''}>No</option></select><small>The system sells nothing. It keeps the record of a sale that staff makes outside.</small></label>${n('r_days', 'Use collateral after (days late)', o.collateral_recovery?.days ?? 90, 'min="1" max="9999"', 'Savings and shares of the borrower come first.')}${n('r_notice', 'Notice before collateral is used (days)', o.collateral_recovery?.notice ?? 30, 'min="0" max="365"', 'The member can still pay in this time.')}${n('r_low', 'Lowest price (% of the value)', o.collateral_recovery?.lowest ?? 80, 'min="0" max="100" step="0.01"', 'The General Manager can change it for one sale.')}</div>
      <p class="as-sub" style="margin:14px 0 8px">Steps for a late loan. Clear a row to remove it.</p>${all.map((s, i) => `<div class="late-row"><label>Days late<input class="pay-input" type="number" min="0" max="9999" name="d${i}" value="${s?.[0] ?? ''}"></label><label>Step<input class="pay-input" maxlength="60" name="s${i}" value="${esc(s?.[1] ?? '')}"></label></div>`).join('')}</section>
      <button class="as-btn">Save late payment rules</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      const f = new FormData(box), steps = all.map((_, i) => [f.get('d' + i), f.get('s' + i).trim()]).filter(s => s[0] !== '' || s[1]);
      try {
        await rpc('save_loan_late', { p: { penalty: f.get('penalty'), extend_months: f.get('extend_months'), extend_times: f.get('extend_times'), steps } });
        await rpc('save_loan_collect', { p: { days: f.get('c_days'), notice: f.get('c_notice'), shares: f.get('c_shares') !== 'no', keep_min: f.get('c_shares') !== 'all' } });
        await rpc('save_recovery_rules', { p: { on: f.get('r_on') === 'yes', days: f.get('r_days'), notice: f.get('r_notice'), lowest: f.get('r_low') } });
        applyOrg(await rpc('org_profile')); say('Late payment rules saved');
      } catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  }

  /* ---------- branches ---------- */
  let branchTab = 'list', branchEdit = null;
  const OFFICE = ['Head Office', 'Branch', 'Sub-branch'], KIND = ['Urban', 'Rural', 'Mobile'];
  const SERVICES = ['Deposit', 'Withdrawal', 'Loan Application', 'Account Opening', 'Foreign Exchange', 'Bill Payment', 'Money Transfer', 'Card Services'];
  const same = list => list.map(x => [x, x]);

  async function branchesTab(el) {
    const [branches, people] = await Promise.all([rows(sb().from('branches').select('*').order('name')), rows(sb().from('profiles').select('id, full_name, branch_id, role, account_status').neq('role', 'customer').order('full_name'))]);
    const editing = branchTab === 'form' && branchEdit ? branches.find(b => b.id === branchEdit) : null;
    el.innerHTML = head('Branches', 'Offices of the organization. Staff, members and calendar rules belong to a branch.') +
      tabs([['list', `Branches (${branches.length})`], ['form', editing ? 'Edit branch' : 'New branch'], ['import', 'Import branches']], branchTab) + '<div data-b></div>';
    el.querySelector('.as-tabs').onclick = e => { const b = e.target.closest('[data-tab]'); if (b) { branchTab = b.dataset.tab; branchEdit = null; open('branches'); } };
    const box = el.querySelector('[data-b]');
    if (branchTab === 'form') return branchForm(box, editing, branches, people);
    if (branchTab === 'import') return branchImport(box, branches);
    box.className = 'as-card';
    const name = id => branches.find(b => b.id === id)?.name || '—', person = id => people.find(p => p.id === id)?.full_name || '—';
    const staff = id => people.filter(p => p.branch_id === id && p.role !== 'super_admin' && p.account_status === 'active').length;
    table(box, branches, [
      ['Name', b => b.name, b => `<b>${esc(b.name)}</b><div class="as-sub">${esc(b.code)}</div>`], ['Office type', b => b.office_type], ['Under', b => name(b.parent_id)],
      ['City', b => [b.city, b.region].filter(Boolean).join(', ')], ['Phone', b => b.phones[0] || b.mobile || '—'], ['Manager', b => person(b.manager_id)], ['Staff', b => staff(b.id)],
      ['Status', b => b.is_active ? 'Active' : 'Inactive', b => pill(b.is_active ? 'Active' : 'Inactive', b.is_active ? 'ok' : 'bad')]
    ], {
      name: 'branches', filters: [['regions', b => b.region], ['office types', b => b.office_type]], empty: 'No branches yet.',
      actions: b => [['view', 'Details'], ['edit', 'Edit'], ['status', b.is_active ? 'Switch off' : 'Switch on', b.is_active ? 'danger' : 'alt']],
      onAction: async (a, b) => {
        if (a === 'edit') { branchTab = 'form'; branchEdit = b.id; return open('branches'); }
        if (a === 'view') return branchDetails(b, name(b.parent_id), person(b.manager_id), staff(b.id));
        if (b.is_active && !confirm(`Switch off ${b.name}? It can no longer be chosen for new staff or members.`)) return;
        if (await act(() => rpc('set_branch_status', { p_id: b.id, p_active: !b.is_active }), b.is_active ? 'Branch switched off' : 'Branch switched on')) open('branches');
      }
    });
  }

  function branchDetails(b, parent, manager, staff) {
    const kv = list => `<div class="as-kv">${list.map(([k, v]) => `<div><span>${k}</span>${esc(v || '—')}</div>`).join('')}</div>`, h = t => `<h3 style="font-size:14px;margin:18px 0 8px">${t}</h3>`;
    dialog(`${b.name} (${b.code})`, kv([['Office type', b.office_type], ['Branch type', b.branch_type], ['Under', parent], ['Manager', manager], ['Active staff', String(staff)], ['Status', b.is_active ? 'Active' : 'Inactive'], ['Started operating', b.operation_start], ['Established', b.established_on]]) +
      h('Contact and location') + kv([['Region and city', [b.region, b.city].filter(Boolean).join(', ')], ['Address', b.address], ['House number', b.house_no], ['PO box', b.pobox], ['Postal code', b.postal_code], ['Phones', b.phones.join(', ')], ['Mobile', b.mobile], ['Email', b.email]]) +
      (b.latitude !== null ? `<p><a class="as-link" target="_blank" rel="noopener" href="https://www.google.com/maps?q=${Number(b.latitude)},${Number(b.longitude)}">Open in Google Maps</a></p>` : '<p class="as-sub">No place on the map yet. The app shows this branch only by its area. Add the place under Edit.</p>') +
      h('Opening hours') + kv([['Weekdays', b.hours_weekdays], ['Saturday', b.hours_saturday], ['Sunday', b.hours_sunday]]) +
      h('Services') + `<div class="as-row">${[...b.services, b.has_atm && 'ATM', b.has_parking && 'Parking', b.wheelchair && 'Wheelchair access'].filter(Boolean).map(x => pill(x)).join('') || '<span class="as-sub">None listed</span>'}</div>`);
  }

  function branchForm(box, b, branches, people) {
    const v = b || { office_type: '', phones: [], services: [] };
    const inp = (n, l, o = {}) => `<label>${l}${o.req ? ' <span aria-hidden="true" style="color:var(--err)">*</span>' : ''}<input class="pay-input" name="${n}" type="${o.type || 'text'}" ${o.req ? 'required' : ''} ${o.attr || ''} placeholder="${esc(o.ph || '')}" value="${esc(v[n])}"></label>`;
    const sel = (n, l, list, req) => `<label>${l}${req ? ' <span aria-hidden="true" style="color:var(--err)">*</span>' : ''}<select class="pay-input" name="${n}" ${req ? 'required' : ''}>${opts(list, v[n], 'Select')}</select></label>`;
    const phone = (x = '') => `<div class="as-row" style="flex-wrap:nowrap;margin-bottom:6px"><input class="pay-input" name="phone" type="tel" aria-label="Phone number" placeholder="0111223344" value="${esc(x)}"><button type="button" class="as-btn alt sm" data-rm aria-label="Remove phone">Remove</button></div>`;
    const check = (n, l, on, val) => `<label class="as-check"><input type="checkbox" name="${n}" ${val ? `value="${esc(val)}"` : ''} ${on ? 'checked' : ''}> ${l}</label>`;
    box.innerHTML = `<form class="as-branch"><p class="as-err" role="alert" hidden></p>
      <section class="as-card"><h2>${b ? 'Edit ' + esc(b.name) : 'Register new branch'}</h2><div class="as-form four">${inp('name', 'Name', { req: 1, attr: 'maxlength="80"', ph: 'Bole Main' })}${inp('code', 'Branch code', { req: 1, attr: 'maxlength="20" pattern="[A-Za-z0-9_\\-]+" title="Letters, numbers, dashes and underscores"', ph: 'BOL-01' })}${sel('office_type', 'Office type', same(OFFICE), 1)}${sel('parent_id', 'Under (parent)', branches.filter(x => x.id !== b?.id && (x.is_active || x.id === v.parent_id)).map(x => [x.id, `${x.name} (${x.code})`]))}
      ${inp('region', 'Region', { req: 1, ph: 'Addis Ababa' })}${inp('city', 'City', { req: 1, ph: 'Addis Ababa' })}${inp('address', 'Address')}${inp('house_no', 'House number')}${inp('pobox', 'PO box')}${inp('postal_code', 'Postal code', { ph: '1000' })}${inp('operation_start', 'Started operating', { type: 'date' })}${inp('established_on', 'Established', { type: 'date' })}</div></section>
      <section class="as-card"><h2>Contact and manager</h2><div class="as-form four"><div class="as-f">Phone numbers<div data-phones style="margin-top:4px">${(v.phones.length ? v.phones : ['']).map(phone).join('')}</div><button type="button" class="as-btn alt sm" data-add>Add phone</button></div>${inp('mobile', 'Mobile', { type: 'tel', ph: '0911223344' })}${inp('email', 'Email', { type: 'email', ph: 'bole@example.com' })}${sel('manager_id', 'Manager', people.filter(p => p.account_status === 'active' || p.id === v.manager_id).map(p => [p.id, p.full_name]))}${sel('branch_type', 'Branch type', same(KIND))}</div></section>
      <section class="as-card"><h2>Place on the map</h2><div class="as-form four">${inp('latitude', 'Latitude', { type: 'number', attr: 'step="any" min="-90" max="90"', ph: '8.9950' })}${inp('longitude', 'Longitude', { type: 'number', attr: 'step="any" min="-180" max="180"', ph: '38.7890' })}${inp('altitude', 'Altitude (metres)', { type: 'number', attr: 'step="any"' })}<label>Or paste a Google Maps link<input class="pay-input" data-maplink placeholder="https://www.google.com/maps/..." autocomplete="off"></label></div><div class="as-row"><button type="button" class="as-btn alt sm" data-here>Use the place where I am now</button><span class="as-sub" data-mapsay role="status">Members see the branch at this place on the map of the app.</span></div></section>
      <section class="as-card"><h2>Opening hours</h2><div class="as-form four">${inp('hours_weekdays', 'Weekdays', { ph: '8:00 AM - 5:00 PM' })}${inp('hours_saturday', 'Saturday', { ph: '9:00 AM - 1:00 PM' })}${inp('hours_sunday', 'Sunday', { ph: 'Closed' })}</div></section>
      <section class="as-card"><h2>Services and facilities</h2><div class="as-checks">${SERVICES.map(x => check('services', x, v.services.includes(x), x)).join('')}</div><div class="as-checks" style="border-top:1px solid rgba(21,79,75,.1);margin-top:8px;padding-top:8px">${check('has_atm', 'ATM available', v.has_atm)}${check('has_parking', 'Parking available', v.has_parking)}${check('wheelchair', 'Wheelchair accessible', v.wheelchair)}</div></section>
      <div class="as-row"><button class="as-btn" data-save>${b ? 'Save changes' : 'Create branch'}</button>${b ? '<button type="button" class="as-btn alt" data-cancel>Cancel</button>' : ''}</div></form>`;
    const form = box.querySelector('form'), list = form.querySelector('[data-phones]'), err = form.querySelector('.as-err');
    const putPlace = (la, ln) => { form.elements.latitude.value = Number(la).toFixed(6); form.elements.longitude.value = Number(ln).toFixed(6); form.querySelector('[data-mapsay]').textContent = 'Place filled in. Press the save button to keep it.'; };
    form.querySelector('[data-maplink]').oninput = e => {
      const t = decodeURIComponent(e.target.value.replace(/%(?![0-9a-f]{2})/gi, '%25')), m = t.match(/!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)/) || t.match(/[?&/](?:q|query|ll|destination)=(-?\d+\.\d+),\s*(-?\d+\.\d+)/) || t.match(/@(-?\d+\.\d+),(-?\d+\.\d+)/) || t.match(/^\s*(-?\d+\.\d+)\s*,\s*(-?\d+\.\d+)\s*$/);
      if (m && Math.abs(m[1]) <= 90 && Math.abs(m[2]) <= 180) putPlace(m[1], m[2]); else form.querySelector('[data-mapsay]').textContent = t.trim() ? 'This link has no place in it. Open the place in Google Maps and copy the long link from the address bar.' : '';
    };
    form.onclick = e => {
      const x = e.target.closest('button'); if (!x) return;
      if (x.dataset.here !== undefined) {
        const tell = form.querySelector('[data-mapsay]'); if (!navigator.geolocation) { tell.textContent = 'This browser cannot give the place.'; return; }
        tell.textContent = 'Finding the place'; navigator.geolocation.getCurrentPosition(p => putPlace(p.coords.latitude, p.coords.longitude), () => { tell.textContent = 'The place could not be found. Allow the location in the browser, or paste a link.'; }, { timeout: 10000, enableHighAccuracy: true });
      } else if (x.dataset.add !== undefined) { list.insertAdjacentHTML('beforeend', phone()); list.lastElementChild.querySelector('input').focus(); }
      else if (x.dataset.rm !== undefined) { if (list.children.length > 1) x.parentNode.remove(); else x.parentNode.querySelector('input').value = ''; }
      else if (x.dataset.cancel !== undefined) { branchTab = 'list'; branchEdit = null; open('branches'); }
    };
    form.onsubmit = async e => {
      e.preventDefault();
      const f = new FormData(form), data = Object.fromEntries(f), btn = form.querySelector('[data-save]');
      delete data.phone;
      const clean = x => x.replace(/[\s()-]/g, '');
      data.phones = f.getAll('phone').map(clean).filter(Boolean); data.mobile = clean(data.mobile); data.services = f.getAll('services');
      ['has_atm', 'has_parking', 'wheelchair'].forEach(k => { data[k] = form[k].checked; });
      btn.disabled = true; err.hidden = true;
      try { await rpc('save_branch', { p_id: b?.id || null, p_data: data }); say(b ? 'Branch updated' : 'Branch created'); branchTab = 'list'; branchEdit = null; open('branches'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); btn.disabled = false; }
    };
  }

  // Excel columns: [heading, field, required, example]
  const SHEET = [['Name', 'name', 1, 'Adama Branch'], ['Code', 'code', 1, 'ADM-01'], ['Office type', 'office_type', 1, 'Branch'], ['Parent code', 'parent_code', 0, ''], ['Region', 'region', 1, 'Oromia'], ['City', 'city', 1, 'Adama'],
    ['Address', 'address', 0, ''], ['House number', 'house_no', 0, ''], ['PO box', 'pobox', 0, ''], ['Postal code', 'postal_code', 0, ''], ['Phones', 'phones', 0, '0221112233, 0911223344'], ['Mobile', 'mobile', 0, '0911223344'], ['Email', 'email', 0, ''],
    ['Branch type', 'branch_type', 0, 'Urban'], ['Started operating', 'operation_start', 0, '2026-01-15'], ['Established', 'established_on', 0, ''], ['Latitude', 'latitude', 0, ''], ['Longitude', 'longitude', 0, ''], ['Altitude', 'altitude', 0, ''],
    ['Weekday hours', 'hours_weekdays', 0, '8:00 AM - 5:00 PM'], ['Saturday hours', 'hours_saturday', 0, '9:00 AM - 1:00 PM'], ['Sunday hours', 'hours_sunday', 0, 'Closed'], ['Services', 'services', 0, 'Deposit, Withdrawal'], ['ATM', 'has_atm', 0, 'No'], ['Parking', 'has_parking', 0, 'Yes'], ['Wheelchair', 'wheelchair', 0, 'No']];

  function readBranchRows(sheet, branches) {
    const norm = s => s.toLowerCase().replace(/[^a-z]/g, ''), heads = (sheet[0]?.cells || []).map(norm);
    const at = SHEET.map(c => heads.indexOf(norm(c[0]))), missing = SHEET.filter((c, i) => c[2] && at[i] < 0).map(c => c[0]);
    if (missing.length) throw new Error('These columns are missing: ' + missing.join(', ') + '. Download the template and use its headings.');
    if (sheet.length < 2) throw new Error('The file has headings but no branches');
    if (sheet.length > 501) throw new Error('Import up to 500 branches at a time');
    const used = new Set(branches.map(b => b.code.toUpperCase())), all = new Set([...used, ...sheet.slice(1).map(r => (r.cells[at[1]] || '').toUpperCase())]);
    const pick = (list, x) => list.find(o => norm(o) === norm(x));
    // Excel drops the first 0 of a phone number that is stored as a number.
    const tel = x => { const t = x.replace(/[\s()-]/g, ''); return /^[1-9]\d{8}$/.test(t) ? '0' + t : /^251\d{9}$/.test(t) ? '+' + t : t; };
    return sheet.slice(1).map(r => {
      const d = { row: r.row }, bad = [];
      SHEET.forEach((c, i) => {
        const x = at[i] < 0 ? '' : r.cells[at[i]] || '', k = c[1];
        if (c[2] && !x) return bad.push(c[0] + ' is empty');
        if (k === 'phones') d[k] = x.split(/[,;/]/).map(tel).filter(Boolean);
        else if (k === 'mobile') d[k] = tel(x);
        else if (k === 'services') d[k] = x.split(/[,;]/).map(y => y.trim()).filter(Boolean).map(y => { const s = pick(SERVICES, y); if (!s) bad.push(`Unknown service "${y}"`); return s || y; });
        else if (['has_atm', 'has_parking', 'wheelchair'].includes(k)) { if (x && !/^(yes|no|true|false|1|0)$/i.test(x)) bad.push(`${c[0]} must be Yes or No`); d[k] = /^(yes|true|1)$/i.test(x); }
        else if (k === 'office_type' || k === 'branch_type') { const list = k === 'office_type' ? OFFICE : KIND; d[k] = x ? pick(list, x) || x : ''; if (x && !pick(list, x)) bad.push(`${c[0]} must be ${list.join(', ')}`); }
        else if (k === 'operation_start' || k === 'established_on') {
          // Excel stores real dates as the number of days since 30 Dec 1899.
          d[k] = /^\d{4,5}(\.\d+)?$/.test(x) ? plus('1899-12-30', Math.floor(+x)) : x;
          if (d[k] && (!/^\d{4}-\d{2}-\d{2}$/.test(d[k]) || isNaN(D(d[k])) || iso(D(d[k])) !== d[k])) bad.push(`${c[0]} must look like 2026-01-15`);
        } else if (['latitude', 'longitude', 'altitude'].includes(k)) { d[k] = x; if (x && isNaN(Number(x))) bad.push(`${c[0]} must be a number`); }
        else d[k] = x;
      });
      const code = (d.code || '').toUpperCase();
      if (code) { if (used.has(code)) bad.push(`Code ${code} is already used`); used.add(code); }
      if (d.parent_code && !all.has(d.parent_code.toUpperCase())) bad.push(`Parent code ${d.parent_code} does not exist`);
      return { ...d, bad };
    });
  }

  function branchImport(box, branches) {
    let ready = [];
    box.innerHTML = `<div class="as-card"><h2>Import branches from Excel</h2><p class="as-sub" style="margin-bottom:12px">Fill in the template, one branch per row, then upload it here. You see every row before anything is saved.</p>
      <ul class="as-sub" style="margin:0 0 14px;padding-left:18px"><li>Keep the headings of the template.</li><li>Name, Code, Office type, Region and City are required.</li><li>Use "Parent code" to place a branch under another one. Replace or delete the example row.</li></ul>
      <div class="as-row"><button type="button" class="as-btn alt" data-tpl>Download template</button><input type="file" accept=".xlsx" class="pay-input" style="width:auto" aria-label="Excel file"><button type="button" class="as-btn alt" data-clear>Clear</button><button type="button" class="as-btn" data-import disabled>Import branches</button></div>
      <p class="as-err" role="alert" style="margin-top:12px" hidden></p></div><div class="as-card" data-prev hidden></div>`;
    const file = box.querySelector('input'), go = box.querySelector('[data-import]'), err = box.querySelector('.as-err'), prev = box.querySelector('[data-prev]');
    const fail = m => { err.textContent = m; err.hidden = !m; };
    const reset = () => { ready = []; go.disabled = true; go.textContent = 'Import branches'; prev.hidden = true; fail(''); };
    box.querySelector('[data-clear]').onclick = () => { file.value = ''; reset(); };
    box.querySelector('[data-tpl]').onclick = () => {
      const a = document.createElement('a');
      a.href = URL.createObjectURL(window.vxXlsx.write([SHEET.map(c => c[0]), SHEET.map(c => c[3])], 'Branches')); a.download = 'branches-template.xlsx'; a.click();
      setTimeout(() => URL.revokeObjectURL(a.href), 1000);
    };
    file.onchange = async () => {
      reset(); const f = file.files[0]; if (!f) return;
      try {
        if (f.size > 2 * 1024 * 1024) throw new Error('The file is larger than 2 MB');
        const list = readBranchRows(await window.vxXlsx.read(f), branches), bad = list.filter(r => r.bad.length).length;
        prev.hidden = false;
        prev.innerHTML = `<h2>${list.length} row${list.length === 1 ? '' : 's'} found${bad ? `, ${bad} with problems` : ', all ready'}</h2><div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Row</th><th>Name</th><th>Code</th><th>Office type</th><th>Under</th><th>City</th><th>Check</th></tr></thead><tbody>${list.map(r => `<tr><td>${r.row}</td><td><b>${esc(r.name)}</b></td><td>${esc(r.code)}</td><td>${esc(r.office_type)}</td><td>${esc(r.parent_code || '—')}</td><td>${esc(r.city)}</td><td>${r.bad.length ? `<span style="color:#A3281B">${esc(r.bad.join('. '))}</span>` : pill('Ready', 'ok')}</td></tr>`).join('')}</tbody></table></div>`;
        if (bad) return fail('Fix the rows with problems in Excel, then choose the file again. Nothing has been saved.');
        ready = list.map(({ bad: _, ...r }) => r); go.disabled = false; go.textContent = `Import ${ready.length} branch${ready.length === 1 ? '' : 'es'}`;
      } catch (x) { fail(x.message); }
    };
    go.onclick = async () => {
      go.disabled = true; fail('');
      try { const n = await rpc('import_branches', { p_rows: ready }); say(`${n} branch${n === 1 ? '' : 'es'} imported`); branchTab = 'list'; open('branches'); }
      catch (x) { fail(x.message + '. Nothing has been saved.'); go.disabled = false; }
    };
  }

  /* ---------- business calendar ---------- */
  // Dates are plain YYYY-MM-DD strings handled in UTC, so no time zone can shift a day.
  const D = s => new Date(s + 'T00:00:00Z'), iso = d => d.toISOString().slice(0, 10);
  const plus = (s, n) => { const d = D(s); d.setUTCDate(d.getUTCDate() + n); return iso(d); };
  const gap = (a, b) => Math.round((D(b) - D(a)) / 864e5);
  const today = () => window.vxAccess?.today || new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Addis_Ababa' }).format(new Date());
  function occurs(r, d) {
    if (d < r.start_date || (r.repeat_until && r.pattern !== 'once' && d > r.repeat_until)) return false;
    const len = gap(r.start_date, r.end_date);
    if (r.pattern === 'once') return d <= r.end_date;
    if (r.pattern === 'weekly') return gap(r.start_date, d) % 7 <= len;
    const n = +d.slice(0, 4) - +r.start_date.slice(0, 4);
    for (let i = Math.max(n - 1, 0); i <= n; i++) {
      const y = +r.start_date.slice(0, 4) + i; let s = y + r.start_date.slice(4);
      if (s.endsWith('-02-29') && new Date(Date.UTC(y, 1, 29)).getUTCMonth() !== 1) s = y + '-02-28';
      if (d >= s && d <= plus(s, len)) return true;
    }
    return false;
  }
  const evClass = r => r.status === 'Pending' ? 'wait' : r.status === 'Inactive' ? 'off' : (r.operating_state !== 'open' && r.access_mode !== 'normal') ? 'bad' : '';
  const ACCESS = [['normal', 'Normal access', 'Shown on the calendar only'], ['suspend', 'Suspend access', 'Staff cannot work; Super Admin still can'], ['reports_only', 'Reports only', 'Staff can look but not change'], ['custom', 'Custom access', 'Choose what stays allowed']];

  async function calendarTab(el) {
    let [rules, branches, catalog, decisions] = await Promise.all([rows(sb().from('calendar_rules').select('*').order('start_date')), loadBranches(), rows(sb().from('permission_catalog').select('*').order('sort')), rows(sb().from('calendar_decisions').select('*'))]);
    let month = today().slice(0, 7), workDate = today(), branch = me().branch_id || branches[0]?.id;
    const editable = can('calendar.manage'), verifier = can('calendar.verify');
    el.innerHTML = head('Business calendar', 'Plan holidays and closures, and control who can work on those days.', editable ? '<button type="button" class="as-btn" data-new>Add calendar rule</button>' : '') +
      `<div class="as-card"><div class="as-head" style="margin:0"><h2>Branch opening</h2><div class="as-tools" style="margin:0">${isTop() ? `<select class="pay-input" data-branch aria-label="Branch">${opts(branches.map(b => [b.id, b.name]), branch)}</select>` : ''}<input type="date" class="pay-input" data-date aria-label="Working date" value="${workDate}"></div></div><div data-decide></div></div>
      <div class="as-cal"><div class="as-card"><div class="as-head"><div class="as-row"><button type="button" class="as-btn alt sm" data-m="-1" aria-label="Previous month">‹</button><h2 data-title style="margin:0;min-width:140px;text-align:center"></h2><button type="button" class="as-btn alt sm" data-m="1" aria-label="Next month">›</button><button type="button" class="as-btn alt sm" data-m="0">Today</button></div>
      <div class="as-row">${pill('Active', 'ok')}${pill('Waiting', 'wait')}${pill('Restricts access', 'bad')}</div></div><div class="as-month" data-month></div></div><div class="as-card" data-edit></div></div>`;
    const $ = s => el.querySelector(s);
    const drawMonth = () => {
      const first = month + '-01', start = plus(first, -D(first).getUTCDay());
      $('[data-title]').textContent = D(first).toLocaleDateString('en-GB', { month: 'long', year: 'numeric', timeZone: 'UTC' });
      let h = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].map(x => `<div class="as-dow">${x}</div>`).join('');
      for (let i = 0; i < 42; i++) {
        const d = plus(start, i);
        if (i === 35 && d.slice(0, 7) !== month) break;
        h += `<div class="as-cell ${d.slice(0, 7) === month ? '' : 'out'} ${d === today() ? 'today' : ''}"><button type="button" class="as-day" data-d="${d}" aria-label="${d}">${+d.slice(8)}</button>${rules.filter(r => occurs(r, d)).map(r => `<button type="button" class="as-ev ${evClass(r)}" data-r="${r.id}" title="${esc(r.name)} (${r.status})">${esc(r.name)}</button>`).join('')}</div>`;
      }
      $('[data-month]').innerHTML = h;
    };
    const drawDecide = () => {
      const list = rules.filter(r => r.status !== 'Inactive' && occurs(r, workDate) && (!r.branch_ids || r.branch_ids.includes(branch)));
      $('[data-decide]').innerHTML = list.map(r => {
        const d = decisions.find(x => x.rule_id === r.id && x.branch_id === branch && x.work_date === workDate);
        const ask = r.status === 'Active' && r.operating_state === 'manager_decision';
        const text = r.status === 'Pending' ? 'Not active yet: another person must verify it.' : r.operating_state === 'open' ? 'The branch stays open.' : ask ? (d ? `Decision: ${d.decision === 'open' ? 'open' : 'stay closed'}.` : 'Waiting for the branch manager. Closed until they decide.') : 'The branch is closed.';
        return `<div class="as-decide"><div><b>${esc(r.name)}</b><div class="as-sub">${text}</div></div>${ask && can('calendar.decide') && workDate >= today() ? `<div class="as-row"><button type="button" class="as-btn sm" data-open="open" data-r="${r.id}">Open branch</button><button type="button" class="as-btn alt sm" data-open="closed" data-r="${r.id}">Keep closed</button></div>` : ''}</div>`;
      }).join('') || '<p class="as-sub">Normal working day. No rule applies.</p>';
    };
    const edit = (r, date) => {
      const box = $('[data-edit]');
      if (!r && !date) { box.innerHTML = `<h2>Calendar rules</h2>${rules.map(x => `<div class="as-decide"><button type="button" class="as-ev ${evClass(x)}" style="width:auto" data-r="${x.id}">${esc(x.name)}</button><span class="as-sub">${x.pattern === 'once' ? x.start_date : x.pattern === 'weekly' ? 'Every week' : 'Every year'}</span></div>`).join('') || `<p class="as-sub">No rules yet.${editable ? ' Click a day to add one.' : ''}</p>`}`; return; }
      const v = r || { pattern: 'once', start_date: date, end_date: date, event_type: 'Public holiday', operating_state: 'closed', access_mode: 'normal', allowed_permissions: [], branch_ids: isTop() ? null : [branch] };
      const lock = editable && (isTop() || !r || (r.branch_ids?.length === 1 && r.branch_ids[0] === branch)) ? '' : 'disabled';
      box.innerHTML = `<form><div class="as-head"><div><h2 style="margin:0">${esc(r ? r.name : 'New rule')}</h2><p class="as-sub">${r ? `${pill(r.status, r.status === 'Active' ? 'ok' : r.status === 'Pending' ? 'wait' : '')}` : 'It has no effect until it is verified.'}</p></div><button type="button" class="as-btn alt sm" data-close>Close</button></div>
        <p class="as-err" role="alert" hidden></p><fieldset ${lock} style="border:0;padding:0;margin:0"><div class="as-form">
        <label class="full">Rule name<input class="pay-input" name="name" required maxlength="80" value="${esc(v.name)}" placeholder="Meskel holiday"></label>
        <label class="full">Repeats<select class="pay-input" name="pattern">${opts([['once', 'One time'], ['weekly', 'Every week'], ['yearly', 'Every year, same date']], v.pattern)}</select></label>
        <label>First day<input class="pay-input" type="date" name="start_date" required value="${v.start_date}"></label><label>Last day<input class="pay-input" type="date" name="end_date" required value="${v.end_date}"></label>
        <label class="full" data-until>Stop repeating after<input class="pay-input" type="date" name="repeat_until" value="${v.repeat_until || ''}"><small>Blank means it never stops.</small></label>
        <label class="full">Event type<select class="pay-input" name="event_type">${opts(['Public holiday', 'Weekly closure', 'Maintenance', 'Staff event', 'Other'].map(x => [x, x]), v.event_type)}</select></label>
        <label class="full">Note for staff<textarea class="pay-input" name="note" rows="2">${esc(v.note)}</textarea></label>
        <fieldset class="full"><legend>Branches</legend>${isTop() ? `<label class="as-check"><input type="checkbox" name="all" ${v.branch_ids ? '' : 'checked'}> All branches</label><div data-bl>${branches.map(b => `<label class="as-check"><input type="checkbox" name="branch" value="${b.id}" ${v.branch_ids?.includes(b.id) ? 'checked' : ''}> ${esc(b.name)}</label>`).join('')}</div>` : `<span class="as-sub">${v.branch_ids ? 'Your branch' : 'All branches'}</span>`}</fieldset>
        <label class="full">On these days<select class="pay-input" name="operating_state">${opts([['closed', 'Branches are closed'], ['manager_decision', 'Closed unless the branch manager opens'], ['open', 'Branches stay open']], v.operating_state)}</select></label>
        <fieldset class="full" data-access><legend>System access while closed</legend>${ACCESS.map(([k, l, s]) => `<label class="as-check"><input type="radio" name="access_mode" value="${k}" ${v.access_mode === k ? 'checked' : ''}> <span>${l}<small>${s}</small></span></label>`).join('')}
        <div data-custom style="border-top:1px solid var(--line);margin-top:6px;padding-top:6px">${catalog.map(c => `<label class="as-check"><input type="checkbox" name="allowed" value="${esc(c.permission)}" ${v.allowed_permissions.includes(c.permission) ? 'checked' : ''}> ${esc(c.label)}</label>`).join('')}</div></fieldset></div></fieldset>
        <div class="as-row" style="margin-top:14px">${lock ? '' : `<button class="as-btn">${r ? 'Save' : 'Create rule'}</button>`}${r && verifier && r.status !== 'Active' ? '<button type="button" class="as-btn alt" data-st="Active">Verify and activate</button>' : ''}${r && verifier && r.status === 'Active' ? '<button type="button" class="as-btn danger" data-st="Inactive">Switch off</button>' : ''}</div>${r?.status === 'Active' && !lock ? '<p class="as-sub">Saving a change makes the rule wait for verification again.</p>' : ''}</form>`;
      const form = box.querySelector('form'), err = box.querySelector('.as-err');
      const sync = () => {
        form.querySelector('[data-until]').hidden = form.pattern.value === 'once';
        form.querySelector('[data-access]').hidden = form.operating_state.value === 'open';
        form.querySelector('[data-custom]').hidden = form.access_mode.value !== 'custom';
        const bl = form.querySelector('[data-bl]'); if (bl) bl.hidden = form.all.checked;
        if (form.end_date.value < form.start_date.value) form.end_date.value = form.start_date.value;
      };
      form.onchange = sync; sync();
      box.querySelector('[data-close]').onclick = () => edit();
      const run = async fn => { err.hidden = true; try { await fn(); await reload(); } catch (x) { err.textContent = x.message; err.hidden = false; } };
      form.onsubmit = e => {
        e.preventDefault(); const f = new FormData(form);
        run(async () => {
          const id = await rpc('save_calendar_rule', { p_id: r?.id || null, p_data: { name: f.get('name'), pattern: f.get('pattern'), start_date: f.get('start_date'), end_date: f.get('end_date'), repeat_until: f.get('pattern') === 'once' ? '' : f.get('repeat_until'), event_type: f.get('event_type'), note: f.get('note'), branch_ids: isTop() ? (form.all.checked ? null : f.getAll('branch')) : [branch], operating_state: f.get('operating_state'), access_mode: f.get('operating_state') === 'open' ? 'normal' : f.get('access_mode'), allowed_permissions: f.getAll('allowed') } });
          say('Rule saved. It waits for verification.'); selected = id;
        });
      };
      box.querySelectorAll('[data-st]').forEach(b => { b.onclick = () => {
        if (b.dataset.st === 'Active' && r.operating_state !== 'open' && r.access_mode !== 'normal' && occurs(r, today()) && !confirm('This rule applies today and will restrict staff immediately. Continue?')) return;
        run(async () => { await rpc('set_calendar_rule_status', { p_id: r.id, p_status: b.dataset.st }); say(b.dataset.st === 'Active' ? 'Rule is active' : 'Rule switched off'); selected = r.id; });
      }; });
    };
    let selected = null;
    const reload = async () => {
      [rules, decisions] = await Promise.all([rows(sb().from('calendar_rules').select('*').order('start_date')), rows(sb().from('calendar_decisions').select('*'))]);
      drawMonth(); drawDecide(); edit(rules.find(r => r.id === selected));
    };
    el.onclick = e => {
      const b = e.target.closest('button'); if (!b) return;
      if (b.dataset.new !== undefined) edit(null, today());
      else if (b.dataset.m !== undefined) { if (b.dataset.m === '0') month = today().slice(0, 7); else { const d = D(month + '-01'); d.setUTCMonth(d.getUTCMonth() + +b.dataset.m); month = iso(d).slice(0, 7); } drawMonth(); }
      else if (b.dataset.open) act(async () => { await rpc('decide_branch_opening', { p_rule_id: b.dataset.r, p_branch_id: branch, p_date: workDate, p_decision: b.dataset.open }); await reload(); }, 'Decision saved');
      else if (b.dataset.r) edit(rules.find(r => r.id === b.dataset.r));
      else if (b.dataset.d) { workDate = b.dataset.d; $('[data-date]').value = workDate; drawDecide(); if (editable) edit(null, workDate); }
    };
    $('[data-date]').onchange = e => { if (e.target.value) { workDate = e.target.value; drawDecide(); } };
    if ($('[data-branch]')) $('[data-branch]').onchange = e => { branch = e.target.value; drawDecide(); };
    drawMonth(); drawDecide(); edit();
  }

  /* ---------- audit log ---------- */
  let auditTab = 'trail', auditStart = null;
  const ENTITIES = ['Member', 'KYC document', 'Account', 'Share request', 'Transaction', 'Loan', 'Loan vote', 'Branch', 'User', 'User role', 'User limits', 'Committee membership', 'Committee rule', 'User settings', 'User group', 'Group permission', 'Calendar rule', 'Branch opening decision', 'Device', 'Organization setting', 'Transaction rule', 'Security setting', 'Staff notice', 'Message template', 'Customer SMS', 'Automatic SMS', 'SMS provider'];
  async function auditTabView(el) {
    const start = auditStart; auditStart = null;
    if (start) auditTab = 'trail';
    if (!can('audit.read_only')) auditTab = 'mine';
    const full = can('audit.read_only'), logins = auditTab === 'logins';
    const branches = await loadBranches();
    const st = { page: 0, size: 25, total: 0, rows: [] };
    el.innerHTML = head('Audit log', 'Recorded by the database. Nobody can edit or delete it.') + tabs([...(full ? [['trail', 'Audit trail'], ['logins', 'Sign-ins']] : []), ['mine', 'My activity']], auditTab) +
      `<div class="as-card"><form class="as-tools">${logins || auditTab === 'mine' ? '' : '<input class="pay-input grow" type="search" name="q" placeholder="Search person, action or reference" aria-label="Search">'}
      ${auditTab !== 'mine' && isSuper() ? `<select class="pay-input" name="branch" aria-label="Branch">${opts(branches.map(b => [b.id, b.name]), '', 'All branches')}</select>` : ''}
      ${logins ? `<select class="pay-input" name="event" aria-label="Event">${opts(['Signed in', 'Signed out', 'Blocked'].map(x => [x, x]), '', 'All events')}</select>` : `<select class="pay-input" name="entity" aria-label="Record type">${opts(ENTITIES.map(x => [x, x]), '', 'All records')}</select>`}
      ${auditTab === 'trail' ? `<select class="pay-input" name="role" aria-label="Role">${opts([['super_admin', 'Super Admin'], ...ROLES], '', 'All roles')}</select>` : ''}
      <label class="as-f">From<input class="pay-input" type="date" name="from"></label><label class="as-f">To<input class="pay-input" type="date" name="to"></label><button class="as-btn">Filter</button><button type="button" class="as-btn alt" data-csv>Export CSV</button></form>
      ${start ? `<p class="as-row">${pill('Only ' + start.name)}<button type="button" class="as-btn alt sm" data-clear>Show everyone</button></p>` : ''}
      <div class="as-table-wrap"><table class="dash-table"><thead><tr>${(logins ? ['Date', 'User', 'Event', 'Device', 'Address and place', ''] : ['Date', 'User', 'Role', 'Action', 'Reference', '']).map(h => `<th>${h}</th>`).join('')}</tr></thead><tbody></tbody></table></div>
      <div class="as-foot"><span data-count></span><span class="as-row"><button type="button" class="as-btn alt sm" data-p="-1">Previous</button><button type="button" class="as-btn alt sm" data-p="1">Next</button></span></div></div>`;
    const form = el.querySelector('form');
    const query = (from, to) => {
      const f = new FormData(form), v = n => f.get(n) || '';
      let q = sb().from(logins ? 'login_events' : 'audit_logs').select('*', { count: 'exact' });
      if (auditTab === 'mine') q = q.eq('actor_id', me().id);
      if (start) q = q.eq('actor_id', start.actor);
      if (v('q').trim()) q = q.ilike('search', '%' + v('q').trim().toLowerCase().replace(/[\\%_]/g, '\\$&') + '%');
      if (v('branch')) q = q.eq('branch_id', v('branch'));
      if (v('entity')) q = q.eq('entity', v('entity'));
      if (v('event')) q = q.eq('event', v('event'));
      if (v('role')) q = q.eq('actor_role', v('role'));
      if (v('from')) q = q.gte('at', v('from') + 'T00:00:00+03:00');
      if (v('to')) q = q.lt('at', plus(v('to'), 1) + 'T00:00:00+03:00');
      return q.order('id', { ascending: false }).range(from, to);
    };
    const load = async () => {
      const r = unwrap(await query(st.page * st.size, (st.page + 1) * st.size - 1));
      st.rows = r.data; st.total = r.count || 0;
      el.querySelector('tbody').innerHTML = st.rows.map((x, i) => logins
        ? `<tr><td>${esc(when(x.at))}</td><td><b>${esc(x.user_name)}</b></td><td>${pill(x.event, { 'Signed in': 'ok', Blocked: 'bad' }[x.event])}${x.detail ? `<div class="as-sub">${esc(x.detail)}</div>` : ''}</td><td>${esc(x.label)}<div class="as-sub">${esc(x.device_hint)}</div></td><td>${x.ip || x.place ? `${esc(x.ip || '')}<div class="as-sub">${esc(placeName(x.place))}</div>` : '<span class="as-sub">Not recorded</span>'}</td><td><button type="button" class="as-btn alt sm" data-login="${x.id}">Details</button></td></tr>`
        : `<tr><td>${esc(when(x.at))}</td><td><b>${esc(x.actor_name)}</b></td><td>${esc(x.actor_role ? roleName(x.actor_role) : '')}</td><td>${esc(x.action)}</td><td>${esc(x.reference)}</td><td><button type="button" class="as-btn alt sm" data-i="${i}">Details</button></td></tr>`).join('') || '<tr><td colspan="6" class="as-empty">No records match.</td></tr>';
      el.querySelector('[data-count]').textContent = st.total ? `${st.page * st.size + 1} to ${st.page * st.size + st.rows.length} of ${st.total}` : '0 records';
      el.querySelector('[data-p="-1"]').disabled = !st.page; el.querySelector('[data-p="1"]').disabled = (st.page + 1) * st.size >= st.total;
    };
    form.onsubmit = e => { e.preventDefault(); st.page = 0; act(load); };
    el.onclick = e => {
      const b = e.target.closest('button'); if (!b) return;
      if (b.dataset.tab) { auditTab = b.dataset.tab; open('audit'); }
      else if (b.dataset.p) { st.page += +b.dataset.p; act(load); }
      else if (b.dataset.clear !== undefined) open('audit');
      else if (b.dataset.login) act(() => signInDetails(b.dataset.login));
      else if (b.dataset.i !== undefined) auditDetails(st.rows[+b.dataset.i], branches);
      else if (b.dataset.csv !== undefined) act(async () => {
        const all = await rows(query(0, 999));
        if (logins) download('sign-ins', ['Date', 'User', 'Event', 'Device', 'Device code', 'Internet address', 'Place', 'Browser', 'Detail'], all.map(x => [x.at, x.user_name, x.event, x.label, x.device_hint, x.ip, placeName(x.place), x.agent, x.detail]));
        else download('audit-log', ['Date', 'User', 'Role', 'Action', 'Reference', 'Changes'], all.map(x => [x.at, x.actor_name, x.actor_role, x.action, x.reference, JSON.stringify(x.changes)]));
        if (st.total > 1000) say('Exported the latest 1,000 records. Use the dates to export the rest.');
      });
    };
    await load();
  }
  // "Addis Ababa, ET" is shown as "Addis Ababa, Ethiopia".
  function placeName(p) {
    return String(p || '').replace(/(^|, )([A-Z]{2})$/, (all, before, code) => { try { return before + new Intl.DisplayNames(['en'], { type: 'region' }).of(code); } catch (_) { return all; } });
  }
  const browserOf = ua => { const m = String(ua || '').match(/(Edg|OPR|Firefox|Chrome|Version)\/(\d+)/g)?.at(-1)?.split('/'); return m ? `${{ Edg: 'Edge', OPR: 'Opera', Version: 'Safari' }[m[0]] || m[0]} ${m[1]}` : ''; };
  function lasted(a, b) { const m = Math.round((new Date(b) - new Date(a)) / 6e4); return m < 1 ? 'Less than a minute' : m < 60 ? `${m} minute${m === 1 ? '' : 's'}` : `${Math.floor(m / 60)} h ${m % 60} min`; }
  async function signInDetails(id) {
    const d = await rpc('sign_in_detail', { p_id: Number(id) }), e = d.event, p = d.person || {}, kv = l => `<div class="as-kv">${l.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${v || 'Not recorded'}</div>`).join('')}</div>`;
    const end = e.event === 'Blocked' || !d.started ? null : d.ended ? ['Signed out', esc(when(d.ended))] : d.replaced ? ['Signed out', 'Not recorded. Signed in again later on this device'] : ['Signed out', 'Not yet, or the browser was closed'];
    const h = t => `<h3 style="font-size:14px;margin:18px 0 8px">${t}</h3>`;
    const w = dialog(`${e.event}: ${e.user_name || ''}`, `${d.new_device || d.new_ip ? `<p>${d.new_device ? pill('First time on this device', 'wait') : ''} ${d.new_ip ? pill('New internet address', 'wait') : ''}</p>` : ''}
      ${kv([['User', esc(e.user_name)], ['Role', esc(p.role ? roleName(p.role) : '')], ['Branch', esc(p.branch || 'Head office')], ['Signed in', esc(d.started ? when(d.started) : '')], end, d.started && d.ended && ['Time in the system', lasted(d.started, d.ended)], d.last_action && ['Last action', esc(when(d.last_action))], e.detail && ['Note', esc(e.detail)]])}
      ${h('Device and place')}${kv([['Device', esc(e.label)], ['Browser version', esc(browserOf(d.agent))], ['Device code', esc(e.device_hint)], ['Internet address', esc(d.ip)], ['Place', esc(placeName(d.place))]])}
      <p class="as-sub" style="margin-top:8px">The place is worked out from the internet address. It is approximate, and can be another city or, with a VPN, another country.</p>
      ${e.event === 'Blocked' ? '' : h(`What was done (${d.count})`) + (d.actions.length ? `<div class="as-table-wrap" style="max-height:260px;overflow:auto"><table class="dash-table"><thead><tr><th>Time</th><th>Action</th><th>Reference</th></tr></thead><tbody>${d.actions.map(a => `<tr><td>${esc(when(a.at))}</td><td>${esc(a.action)}</td><td>${esc(a.reference)}</td></tr>`).join('')}</tbody></table></div>${d.count > d.actions.length ? '<p class="as-sub">The latest 200 are shown. The Audit trail has all of them.</p>' : ''}` : '<p class="as-sub">Nothing was changed in this session. Opening and reading pages is not recorded.</p>')}
      ${d.recent.length ? h('Other sign-ins of this person') + `<div class="as-table-wrap"><table class="dash-table"><tbody>${d.recent.map(r => `<tr><td>${esc(when(r.at))}</td><td>${pill(r.event, { 'Signed in': 'ok', Blocked: 'bad' }[r.event])}</td><td>${esc(r.label)}<div class="as-sub">${esc([r.ip, placeName(r.place)].filter(Boolean).join(', '))}</div></td><td><button type="button" class="as-btn alt sm" data-login="${r.id}">Open</button></td></tr>`).join('')}</tbody></table></div>` : ''}`);
    w.addEventListener('click', ev => { const b = ev.target.closest('[data-login]'); if (b) { w.close(); act(() => signInDetails(b.dataset.login)); } });
  }
  function auditDetails(x, branches) {
    const show = v => v === null || v === undefined ? '—' : typeof v === 'object' ? JSON.stringify(v) : String(v);
    const ch = Object.entries(x.changes || {});
    dialog(x.action, `<div class="as-kv"><div><span>Done by</span>${esc(x.actor_name)}</div><div><span>Role</span>${esc(x.actor_role ? roleName(x.actor_role) : 'Server')}</div><div><span>Date</span>${esc(when(x.at))}</div><div><span>Branch</span>${esc(branches.find(b => b.id === x.branch_id)?.name || 'Head office')}</div><div><span>Record</span>${esc(x.entity)} ${esc(x.reference)}</div><div><span>Audit number</span>${x.id}</div></div>
      <h3 style="font-size:14px;margin:18px 0 8px">Changes</h3>${ch.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Field</th><th>Before</th><th>After</th></tr></thead><tbody>${ch.map(([k, v]) => `<tr><td>${esc(nice(k))}</td><td style="overflow-wrap:anywhere">${esc(show(v.from))}</td><td style="overflow-wrap:anywhere"><b>${esc(show(v.to))}</b></td></tr>`).join('')}</tbody></table></div>` : '<p class="as-sub">No field values were recorded. Passwords are never stored here.</p>'}`);
  }

  /* ---------- devices ---------- */
  async function devicesTab(el) {
    const [devices, people, policy] = await Promise.all([rows(sb().from('staff_devices').select('id, user_id, device_hint, label, status, first_seen, last_seen').order('last_seen', { ascending: false })), rows(sb().from('profiles').select('id, full_name, role').neq('role', 'customer')), rows(sb().from('org_settings').select('device_approval, staff_email_check'))]);
    const required = !!policy[0]?.device_approval;
    const list = devices.map(d => ({ ...d, person: people.find(p => p.id === d.user_id) || {} }));
    el.innerHTML = head('Device access', 'Each browser a staff member uses appears here after they sign in.') + `<div class="as-card"><label class="as-check"><input type="checkbox" data-policy ${required ? 'checked' : ''}> <span>New devices need approval<small style="display:block;font-weight:400;color:var(--mut)">On: staff on a new device cannot see or change anything until you approve it. Devices already approved keep working. Super Admins are never locked out.</small></span></label>${required ? '' : '<p class="as-sub">While this is off, clearing the browser data gets around a block. Turn it on for blocks to hold.</p>'}</div><div class="as-card"><label class="as-check"><input type="checkbox" data-mailcheck ${policy[0]?.staff_email_check ? 'checked' : ''}> <span>New staff must confirm their email<small style="display:block;font-weight:400;color:var(--mut)">On: at the first sign-in we email a code, and the person cannot see or change anything until they enter it. Staff who already signed in before carry on. Super Admins, and staff registered without an email, are not asked.</small></span></label><p class="as-sub">Test the email first. If it does not arrive, new staff cannot get in.</p><button type="button" class="as-btn alt" data-mailtest>Send me a test email</button></div><div class="as-card" data-t></div>`;
    el.querySelector('[data-mailtest]').onclick = async e => { const b = e.target; b.disabled = true; await act(sendCode, 'Sent. Check your inbox and spam folder'); b.disabled = false; };
    el.querySelector('[data-mailcheck]').onchange = async e => {
      const on = e.target.checked;
      if (on && !confirm('Did the test email arrive in your inbox, with a code in it? If not, new staff cannot sign in.')) { e.target.checked = false; return; }
      await act(() => rpc('admin_set_email_policy', { p_required: on }), 'Setting saved'); open('devices');
    };
    el.querySelector('[data-policy]').onchange = async e => { await act(() => rpc('admin_set_device_policy', { p_required: e.target.checked }), 'Setting saved'); open('devices'); };
    table(el.querySelector('[data-t]'), list, [['User', d => d.person.full_name, d => `<b>${esc(d.person.full_name)}</b><div class="as-sub">${esc(roleName(d.person.role))}</div>`], ['Device', d => d.label], ['Device code', d => d.device_hint + (d.device_hint === access().device ? ' (this one)' : '')], ['First used', d => d.first_seen, d => esc(when(d.first_seen))], ['Last used', d => d.last_seen, d => esc(when(d.last_seen))], ['Status', d => d.status, d => pill(d.status, { Approved: 'ok', Pending: 'wait', Blocked: 'bad' }[d.status])]], {
      name: 'devices', filters: [['statuses', d => d.status]], empty: 'No devices yet. They appear when staff sign in.',
      actions: d => d.person.role === 'super_admin' ? [] : [...(d.status !== 'Approved' ? [['Approved', 'Approve']] : []), ...(d.status !== 'Blocked' ? [['Blocked', 'Block', 'danger']] : [])],
      onAction: async (a, d) => { if (!await window.vxKit.sure(a === 'Approved' ? 'Approve this device?' : 'Block this device?', { yes: a === 'Approved' ? 'Yes, approve' : 'Block', red: a !== 'Approved', list: [['User', d.person.full_name], ['Device', d.label], ['Device code', d.device_hint]], text: a === 'Approved' ? 'This person can work from this device.' : 'This person cannot work from this device any more.' })) return;
        if (await act(() => rpc('admin_set_device_status', { p_id: d.id, p_status: a }), a === 'Approved' ? 'Device approved' : 'Device blocked')) open('devices'); }
    });
  }

  /* ---------- shell ---------- */
  const TABS = [
    ['org', 'Organization', () => isTop(), orgTab], ['users', 'Users', () => isTop(), usersTab], ['groups', 'User groups', () => isTop(), groupsTab],
    ['departments', 'Departments', () => isTop(), el => window.vxDepartments(el)],
    ['branches', 'Branches', () => isTop(), branchesTab], ['tx', 'Transactions', () => isTop(), txTab],
    ['calendar', 'Calendar', () => can('calendar.manage') || can('calendar.verify') || can('calendar.decide'), calendarTab],
    ['messages', 'Messages', () => can('messages.send'), el => window.vxMessagesPage(el)], ['audit', 'Audit log', () => true, auditTabView], ['devices', 'Device access', () => isTop(), devicesTab],
    ['backup', 'Backup', () => isTop(), el => window.vxBackupPage(el)]
  ];
  let current = null, turn = 0;
  async function open(id) {
    const list = TABS.filter(t => t[2]());
    const t = list.find(x => x[0] === (id || current)) || list[0];
    current = t[0];
    const mine = ++turn;
    root.innerHTML = `<nav class="as-nav" aria-label="Admin">${list.map(x => `<button type="button" data-go="${x[0]}" ${x === t ? 'aria-current="page"' : ''}>${x[1]}</button>`).join('')}</nav><div class="as-main"><div class="as-card as-empty">Loading</div></div>`;
    root.querySelector('.as-nav').onclick = e => { const b = e.target.closest('[data-go]'); if (b) open(b.dataset.go); };
    const page = document.createElement('div');
    page.className = 'as-main';
    try { await t[3](page); }
    catch (x) { page.innerHTML = `<div class="as-card"><p class="as-err" style="margin:0">${esc(x.message)}</p></div>`; }
    // Ignore a slow page if the user has already moved on.
    if (mine === turn) root.querySelector('.as-main').replaceWith(page);
  }
  window.renderAdminStaff = () => {
    if (me()) open(); else root.innerHTML = '<div class="as-card as-empty">Sign in to use the Admin section.</div>';
  };

  window.vxKit = { applyOrg, esc, say, rpc, rows, dialog, download, opts, pill, nice, when, etb, isSuper, isTop, isSystem, can, me, head, tabs, table, act, unwrap, loadBranches, loadGroups, roleName, openAdmin: id => open(id) };

  /* ---------- access gate ---------- */
  const MAIL_ERRORS = {
    email_address_not_authorized: 'The email could not be sent, because the email service is not set up yet. Tell your administrator.',
    over_email_send_rate_limit: 'An email was sent just now. Wait a minute, then try again.', over_request_rate_limit: 'Too many tries. Wait a few minutes.',
    otp_expired: 'This code is not correct, or it has expired. Send a new one.'
  };
  const mailed = r => { if (r.error) throw new Error(MAIL_ERRORS[r.error.code] || r.error.message); };
  const myEmail = async () => (await sb().auth.getSession()).data.session?.user.email;
  async function sendCode() {
    mailed(await sb().auth.signInWithOtp({ email: await myEmail(), options: { shouldCreateUser: false, emailRedirectTo: location.origin + location.pathname } }));
  }

  // First sign-in of a new staff member. The database confirms the address when a session starts from the code.
  async function emailGate() {
    const email = await myEmail();
    document.querySelector('.as-gate')?.remove();
    const g = document.createElement('div');
    g.className = 'as-gate';
    g.innerHTML = `<form role="dialog" aria-modal="true" aria-labelledby="asGateT"><h1 id="asGateT">Confirm your email</h1><p>This is your first sign-in. We send a code to <b>${esc(email)}</b> to check that it is yours.</p>
      <div data-code hidden><label>Code from the email<input class="pay-input" name="code" inputmode="numeric" autocomplete="one-time-code" maxlength="12"></label><p class="as-sub">Nothing there? Look in your spam folder.</p></div><p class="as-err" role="alert"></p>
      <div class="as-row"><button type="submit" class="as-btn">Send the code</button><button type="button" class="as-btn alt" data-again hidden>Send a new code</button><button type="button" class="as-btn alt" data-out>Sign out</button></div></form>`;
    document.body.appendChild(g);
    const f = g.firstElementChild, err = g.querySelector('.as-err'), main = g.querySelector('[type=submit]'), again = g.querySelector('[data-again]'), box = g.querySelector('[data-code]');
    const run = async fn => { err.textContent = ''; main.disabled = again.disabled = true; try { await fn(); } catch (x) { err.textContent = x.message; } main.disabled = again.disabled = false; };
    const send = () => run(async () => { await sendCode(); box.hidden = again.hidden = false; main.textContent = 'Confirm'; f.code.value = ''; f.code.focus(); say('Code sent'); });
    again.onclick = send;
    g.querySelector('[data-out]').onclick = () => window.signOut();
    f.onsubmit = e => {
      e.preventDefault();
      if (box.hidden) return send();
      run(async () => {
        const token = f.code.value.replace(/\s/g, '');
        if (!token) throw new Error('Enter the code from the email');
        mailed(await sb().auth.verifyOtp({ email, token, type: 'email' }));
        location.reload();
      });
    };
    main.focus();
  }

  // 00:00 is midnight and 12:00 is noon: said in words, because the two are easy to mix up.
  const clock = t => { const [h, m] = t.split(':').map(Number); return !m && !h ? 'midnight' : !m && h === 12 ? '12 noon' : `${h % 12 || 12}:${String(m).padStart(2, '0')} ${h < 12 ? 'AM' : 'PM'}`; };
  const timeNow = () => new Date().toLocaleTimeString('en-GB', { timeZone: 'Africa/Addis_Ababa', hour: '2-digit', minute: '2-digit' });
  function hoursText(reason) {
    const h = /only from (\d\d:\d\d) to (\d\d:\d\d)/.exec(reason);
    return h ? `<p>Your working hours are <b>${clock(h[1])} to ${clock(h[2])}</b>, Ethiopian time (EAT). It is now ${clock(timeNow())}.</p><p class="as-sub">Come back at ${clock(h[1])}, or ask a Super Admin to change your hours.</p>` : `<p>${esc(reason)}.</p>`;
  }

  function gate(a) {
    document.querySelector('.as-gate')?.remove(); document.querySelector('.as-limited')?.remove();
    if (a.mode === 'custom' || a.mode === 'reports_only') { const n = document.createElement('div'); n.className = 'as-limited'; n.textContent = a.reason; document.body.appendChild(n); }
    if (a.mode !== 'blocked') return;
    if (a.email_check) return emailGate();
    const g = document.createElement('div');
    g.className = 'as-gate';
    g.innerHTML = `<div role="alertdialog" aria-labelledby="asGateT"><h1 id="asGateT">You cannot work right now</h1>${hoursText(a.reason)}${/device/i.test(a.reason) ? `<p class="as-sub">Give this device code to your administrator: <b>${esc(a.device || 'none')}</b></p>` : ''}
      <div class="as-row">${a.decisions.map(d => `<button type="button" class="as-btn" data-rule="${d.rule_id}">Open my branch today (${esc(d.name)})</button>`).join('')}<button type="button" class="as-btn alt" data-retry>Try again</button><button type="button" class="as-btn alt" data-out>Sign out</button></div></div>`;
    document.body.appendChild(g);
    g.querySelector('[data-retry]').onclick = () => location.reload();
    g.querySelector('[data-out]').onclick = () => window.signOut();
    g.querySelectorAll('[data-rule]').forEach(b => { b.onclick = async () => { if (await act(() => rpc('decide_branch_opening', { p_rule_id: b.dataset.rule, p_branch_id: a.branch_id, p_date: a.today, p_decision: 'open' }))) location.reload(); }; });
    g.querySelector('button').focus();
  }

  function applyMenu(a) {
    const show = (id, on) => { const x = document.getElementById(id); if (x) x.hidden = !on; };
    show('cbsNavAdmin', true);
    if (isSystem()) { ['cbsNavPayment', 'cbsNavFinance', 'cbsNavLoan', 'cbsNavAudit', 'cbsNavReports'].forEach(x => show(x, true)); return show('cbsNavSettingsConfig', false); }
    if (isSuper() || (!a.group && a.mode === 'normal')) return;
    const any = (...p) => p.some(can);
    show('cbsNavSettingsConfig', false);
    // Who approves or records costs needs Finance too. Without the right to branch reports only Running Costs opens there, and Bad Loans for who prepares or decides it.
    const reports = any('branch.reports', 'audit.read_only');
    const costs = any('branch.approve', 'finance.costs', 'finance.provision'), fees = any('branch.approve', 'finance.post_interest'), first = costs ? 'costs' : 'fees';
    show('cbsNavFinance', reports || costs || fees);
    document.querySelectorAll('#finSubBar [data-fin-tab]').forEach(b => { b.hidden = !reports && !(costs && ['costs', 'budget'].includes(b.dataset.finTab)) && !(b.dataset.finTab === 'fees' && fees) && !(b.dataset.finTab === 'badLoans' && can('finance.provision')) && !(b.dataset.finTab === 'assets' && can('finance.costs')); if (!reports) b.classList.toggle('active', b.dataset.finTab === first); });
    if (!reports) Object.values(FIN_PANES).forEach(id => { document.getElementById(id).hidden = id !== FIN_PANES[first]; });
    show('cbsNavPayment', any('finance.deposit', 'finance.withdrawal', 'finance.transfer', 'finance.fee', 'finance.disburse_loan', 'branch.approve'));
    show('cbsNavLoan', any('loans.process_branch', 'loans.extend', 'finance.disburse_loan', 'collateral.approve', 'collateral.rules') || !!me().committee_members?.is_active);
    show('cbsNavAudit', any('audit.read_only', 'aml.check'));
    show('cbsNavReports', true);
  }

  function firstPassword() {
    dialog('Choose your own password', `<div class="as-form"><p class="full" style="margin:0">Your administrator set your current password. Choose a new one that only you know.</p><label>New password<input class="pay-input" name="a" type="password" minlength="10" required autocomplete="new-password"></label><label>Confirm password<input class="pay-input" name="b" type="password" minlength="10" required autocomplete="new-password"></label></div>`, {
      save: 'Save password', locked: true, onSave: async (_, f) => {
        if (f.get('a') !== f.get('b')) throw new Error('The two passwords are different');
        const { error } = await sb().auth.updateUser({ password: f.get('a') });
        if (error) throw new Error(error.message);
        await rpc('password_changed'); await window.vxKit.otherSignInsOut?.(); say('Password changed');
      }
    });
  }

  function onAccess() {
    if (!me()) return;
    const a = access();
    // The sidebar shipped with a sample officer's name; show who is really signed in.
    const nameEl = document.getElementById('cbsNavOfficerName');
    if (nameEl) { nameEl.textContent = me().full_name; if (nameEl.nextElementSibling) nameEl.nextElementSibling.textContent = [isSystem() ? 'System Admin' : roleName(me().role), me().branches?.name].filter(Boolean).join(', '); }
    gate(a); applyMenu(a);
    if (a.mode === 'blocked') return;
    rpc('org_profile').then(applyOrg).catch(() => { });
    if (a.must_change_password) firstPassword();
    // The database closes a System Admin at the end of the working hours. The screen follows.
    clearTimeout(onAccess.end); clearTimeout(onAccess.soon);
    if (isSystem() && a.seconds_left) {
      if (a.seconds_left > 300) onAccess.soon = setTimeout(() => say('Your working hours end in 5 minutes. Finish what you are doing'), (a.seconds_left - 300) * 1000);
      onAccess.end = setTimeout(() => location.reload(), a.seconds_left * 1000 + 1500);
    }
  }
  window.vxApplyMenu = () => { if (me() && window.vxAccess) applyMenu(access()); };
  document.addEventListener('vx:access', onAccess);
  if (window.vxAccess !== undefined) onAccess();
})();
