// Member Management > Monthly Savings: who is behind with the monthly saving. Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit, grid = document.getElementById('regHubGrid'), hub = document.getElementById('regHubWorkspace');
  if (!K || !K.tiles || !grid || !hub) return;
  const { esc, say, rpc, dialog, download, isSuper, opts, me } = K;
  const num = n => Number(n || 0).toLocaleString('en-US'), etb = n => 'ETB ' + Number(n || 0).toLocaleString('en-US', { maximumFractionDigits: 2 });
  const day = v => v ? new Date(v).toLocaleDateString('en-GB', { timeZone: 'Africa/Addis_Ababa', day: '2-digit', month: 'short', year: 'numeric' }) : '';
  const month = v => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', month: 'long', year: 'numeric' });
  const thisMonth = () => new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Addis_Ababa' }).slice(0, 7);
  const state = { all: false, branch: '', q: '' };
  let data = null, branches = null, turn = 0;

  const tile = document.createElement('button');
  tile.type = 'button'; tile.className = 'reg-hub-tile'; tile.dataset.regMod = 'saving';
  tile.innerHTML = '<div class="reg-tile-top"><span class="reg-tile-count">Check</span></div><div class="reg-tile-title">Monthly Savings</div><div class="reg-tile-sub">Who is behind</div>';
  tile.onclick = () => window.openRegModule('saving', tile);
  grid.appendChild(tile);
  const pane = document.createElement('div');
  pane.id = 'regHubSavingPane'; pane.hidden = true;
  hub.appendChild(pane);

  const open = window.openRegModule;
  window.openRegModule = function (mod) {
    open.apply(this, arguments);
    pane.hidden = mod !== 'saving';
    if (mod === 'saving') { document.getElementById('regHubTablePane').hidden = true; load(); }
  };

  async function load() {
    if (!me()) return;
    const mine = ++turn;
    if (!data) pane.innerHTML = '<p class="as-empty">Loading</p>';
    try {
      if (isSuper() && !branches) branches = await K.rows(window.vertexSupabase.from('branches').select('id, name').eq('is_active', true).order('name'));
      const d = await rpc('saving_list', { p_branch: state.branch || null, p_all: state.all });
      if (mine === turn) { data = d; draw(); }
    } catch (e) { if (mine === turn) { data = null; pane.innerHTML = `<p class="as-err" role="alert">${esc(e.message)}</p>`; } }
  }

  const seen = () => { const q = state.q.trim().toLowerCase(); return data.rows.filter(r => !q || [r.name, r.number, r.phone].some(v => String(v || '').toLowerCase().includes(q))); };
  function rowsHtml() {
    return seen().map(r => `<tr><td><b>${esc(r.name)}</b><br><span class="cbs-code-chip">${esc(r.number || '')}</span><br>${esc(r.phone || '')}</td>${isSuper() ? `<td>${esc(r.branch)}</td>` : ''}
      <td class="ld-r">${num(r.monthly)}</td><td class="ld-r">${num(r.paid)}<br><small>of ${num(r.due)}</small></td>
      <td class="ld-r">${Number(r.behind) ? `<b>${num(r.behind)}</b>` : '0'}</td><td>${Number(r.behind) ? K.pill(r.months ? `${num(r.months)} month${r.months === 1 ? '' : 's'} behind` : 'Behind', 'wait') : Number(r.monthly) ? K.pill('Up to date', 'ok') : 'No monthly saving'}</td>
      <td>${day(r.last) || 'None yet'}</td>${data.can_edit ? `<td><button type="button" class="as-btn alt sm" data-plan="${r.id}">Change amount</button></td>` : ''}</tr>`).join('')
      || `<tr><td colspan="8" class="as-empty">${state.q ? 'No member matches that.' : state.all ? 'No member has an open account in the counted categories.' : 'Nobody is behind.'}</td></tr>`;
  }
  function draw() {
    const g = Number(data.rules.grace);
    pane.innerHTML = `<div class="dash-card-header"><div><h3 class="dash-card-title">Monthly savings</h3><p class="dash-card-sub">Counted from ${month(data.rules.from)}, for ${esc(data.rules.categories.join(' and '))}. A month counts ${g ? `${g} day${g === 1 ? '' : 's'} after it` : 'once it'} has ended. Paying ahead covers later months.</p></div></div>
      ${K.tiles([['Members who save monthly', num(data.members), 'With an open account'], ['Up to date', num(data.members - data.behind), 'Nothing missing'], ['Behind', num(data.behind), 'At least one month not fully paid'], ['Still to pay', etb(data.amount), `${etb(data.expected)} expected each month`]])}
      <div class="as-tools"><label class="ld-f">Show<select class="pay-input" name="all">${opts([['', 'Members behind'], ['1', 'All members']], state.all ? '1' : '')}</select></label>
      ${isSuper() ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), state.branch, 'All branches')}</select></label>` : ''}
      <label class="ld-f grow">Search<input class="pay-input" name="q" placeholder="Name, member ID or phone" autocomplete="off" value="${esc(state.q)}"></label><button type="button" class="as-btn alt" data-csv>Export CSV</button></div>
      <div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Member</th>${isSuper() ? '<th>Branch</th>' : ''}<th class="ld-r">Per month (ETB)</th><th class="ld-r">Paid in</th><th class="ld-r">Still to pay</th><th>Status</th><th>Last paid</th>${data.can_edit ? '<th></th>' : ''}</tr></thead><tbody>${rowsHtml()}</tbody></table></div>
      ${data.cut ? '<p class="as-foot">Only the first 1,000 members are shown. Choose one branch to see the rest.</p>' : ''}`;
    pane.querySelector('[name=all]').onchange = e => { state.all = !!e.target.value; load(); };
    const b = pane.querySelector('[name=branch]'); if (b) b.onchange = () => { state.branch = b.value; load(); };
    pane.querySelector('[name=q]').oninput = e => { state.q = e.target.value; pane.querySelector('tbody').innerHTML = rowsHtml(); };
    pane.querySelector('[data-csv]').onclick = () => {
      const l = seen(); if (!l.length) return say('There is nothing to export', true);
      download('monthly-savings', ['Member', 'Member ID', 'Phone', 'Branch', 'Per month', 'Due so far', 'Paid in', 'Still to pay', 'Months behind', 'Last paid'], l.map(r => [r.name, r.number, r.phone, r.branch, r.monthly, r.due, r.paid, r.behind, r.months, day(r.last)]));
    };
  }
  pane.addEventListener('click', e => {
    const b = e.target.closest('[data-plan]'), r = b && data.rows.find(x => x.id === b.dataset.plan);
    if (!r) return;
    dialog('Monthly saving of ' + r.name, `<div class="as-form"><label>Amount per month (ETB)<input class="pay-input" name="amount" type="number" min="0" step="0.01" required value="${esc(r.monthly)}"><small>0 means the member does not have to save monthly</small></label>
      <label>From month<input class="pay-input" name="from" type="month" min="${thisMonth()}" value="${thisMonth()}" required><small>Earlier months keep the old amount</small></label>
      <label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="200" required></textarea></label></div>`, {
      save: 'Save amount',
      onSave: async (_, f) => {
        if (!/^\d{4}-\d{2}$/.test(f.get('from'))) throw new Error('Write the month as year-month, for example ' + thisMonth());
        await rpc('set_monthly_saving', { p_member: r.id, p_amount: f.get('amount'), p_from: f.get('from') + '-01', p_note: f.get('note') });
        say('Monthly saving saved'); load();
      }
    });
  });
})();
