// Member Management > Member Performance: savings, shares and loans of the members, from the current data. Load after saving-check.js.
(function () {
  'use strict';
  const K = window.vxKit, grid = document.getElementById('regHubGrid'), hub = document.getElementById('regHubWorkspace');
  if (!K || !K.tiles || !grid || !hub) return;
  const { esc, say, rpc, download, isSuper, opts, me } = K;
  const num = n => Number(n || 0).toLocaleString('en-US'), etb = n => 'ETB ' + Number(n || 0).toLocaleString('en-US', { maximumFractionDigits: 2 });
  const day = v => v ? new Date(v).toLocaleDateString('en-GB', { timeZone: 'Africa/Addis_Ababa', day: '2-digit', month: 'short', year: 'numeric' }) : '';
  const month = (v, o) => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', ...o });
  const share = (a, b) => Number(b) ? Math.round(Number(a) / Number(b) * 100) + '%' : 'None';
  const STATE = { good: ['On track', 'ok'], saving: ['Saving behind', 'wait'], loan: ['Loan late', 'bad'], empty: ['Nothing saved', 'review'] };
  const WHY = { id: 'ID not checked', late: 'no limit, loan late', months: 'saver for too short' };
  const SORT = { savings: 'Savings', points: 'Credit score', month: 'Saved this month', year: 'Saved in 12 months', share_amount: 'Share capital', owed: 'Loan still owed', behind: 'Saving behind', overdue: 'Loan late' };
  const state = { branch: '', q: '', show: '', sort: 'savings', kind: '' };
  const KIND = { individual: 'Persons', institution: 'Institutions', mini_sacco: 'Mini-SACCOs' };
  let data = null, branches = null, turn = 0;

  const tile = document.createElement('button');
  tile.type = 'button'; tile.className = 'reg-hub-tile'; tile.dataset.regMod = 'performance';
  tile.innerHTML = '<div class="reg-tile-top"><span class="reg-tile-count">View</span></div><div class="reg-tile-title">Member Performance</div><div class="reg-tile-sub">Savings, shares and loans</div>';
  tile.onclick = () => window.openRegModule('performance', tile);
  grid.appendChild(tile);
  const pane = document.createElement('div');
  pane.id = 'regHubPerformancePane'; pane.hidden = true;
  hub.appendChild(pane);
  const open = window.openRegModule;
  window.openRegModule = function (mod) {
    open.apply(this, arguments);
    pane.hidden = mod !== 'performance';
    if (mod === 'performance') { document.getElementById('regHubTablePane').hidden = true; load(); }
  };

  async function load() {
    if (!me()) return;
    const mine = ++turn;
    if (!data) pane.innerHTML = '<p class="as-empty">Loading</p>';
    try {
      if (isSuper() && !branches) branches = await K.rows(window.vertexSupabase.from('branches').select('id, name').eq('is_active', true).order('name'));
      const [d, c] = await Promise.all([rpc('member_performance', { p_branch: state.branch || null }), rpc('member_credit', { p_branch: state.branch || null }).catch(() => null)]);
      d.rows.forEach(r => { const x = c?.[r.id]; r.points = x ? x.points : -1; r.credit = x; });
      if (mine === turn) { data = d; draw(); }
    } catch (e) { if (mine === turn) { data = null; pane.innerHTML = `<p class="as-err" role="alert">${esc(e.message)}</p>`; } }
  }
  function seen() {
    const q = state.q.trim().toLowerCase();
    return data.rows.filter(r => (!state.show || r.state === state.show) && (!state.kind || r.kind === state.kind) && (!q || [r.full_name, r.member_number, r.phone].some(v => String(v || '').toLowerCase().includes(q)))).sort((a, b) => Number(b[state.sort]) - Number(a[state.sort]) || a.full_name.localeCompare(b.full_name));
  }
  const rowsHtml = () => seen().map(r => `<tr><td><b>${esc(r.full_name)}</b><br><span class="cbs-code-chip">${esc(r.member_number || '')}</span></td>${isSuper() ? `<td>${esc(r.branch)}</td>` : ''}
      <td class="ld-r"><b>${num(r.savings)}</b></td><td class="ld-r">${r.credit ? `<b>${Math.round(r.points / 10)}</b> of 100<br><small>${esc(r.credit.level)}, ${WHY[r.credit.reason] || 'up to ' + etb(r.credit.credit_limit)}${r.credit.instant ? `<br>Instant ${r.credit.instant.reason ? 'closed' : etb(r.credit.instant.limit)}, step ${r.credit.instant.step} of ${r.credit.instant.steps}` : ''}</small>` : 'None'}</td><td class="ld-r">${num(r.month)}<br><small>${num(r.year)} in 12 months</small></td><td class="ld-r">${num(r.share_amount)}<br><small>${num(r.shares)} shares</small></td><td class="ld-r">${num(r.owed)}</td>
      <td>${K.pill(...STATE[r.state])}${Number(r.overdue) ? `<br><small>${etb(r.overdue)} late, ${num(r.late_days)} days</small>` : ''}${Number(r.behind) ? `<br><small>${etb(r.behind)} saving missing</small>` : ''}</td><td>${day(r.last) || 'None in 12 months'}</td></tr>`).join('')
    || '<tr><td colspan="9" class="as-empty">No member matches that.</td></tr>';
  function draw() {
    const t = data.totals;
    pane.innerHTML = `<div class="dash-card-header"><div><h3 class="dash-card-title">Member performance</h3><p class="dash-card-sub">Members with an open account, from the data of ${day(data.today + 'T12:00:00+03:00')}.</p></div></div>
      ${K.tiles([['Savings', etb(t.savings), `${etb(t.average)} per member on average`], ['Saved this month', etb(t.saved_month), `${num(t.saved_members)} of ${num(t.members)} members (${share(t.saved_members, t.members)})`],
        ['Monthly saving on time', share(t.on_time, t.planned), `${num(t.on_time)} of ${num(t.planned)} members, ${etb(t.behind)} missing`], ['Share capital', etb(t.share_amount), `${num(t.shares)} approved shares`],
        ['Loans still owed', etb(t.owed), `${num(t.borrowers)} borrower${t.borrowers === 1 ? '' : 's'}`], ['Loans late', etb(t.overdue), t.borrowers ? `${num(t.late)} of ${num(t.borrowers)} borrowers` : 'No active loan']])}
      ${K.card('Savings at the end of each month', 'The last 12 months. The current month is until now.', K.bars(data.months.map(m => ({ label: month(m.at, { month: 'long', year: 'numeric' }), short: month(m.at, { month: 'short' }), savings: Math.max(0, Number(m.savings)) })), [{ key: 'savings', name: 'Savings', cls: 'a' }], etb))}
      <div class="as-tools"><label class="ld-f">Show<select class="pay-input" name="show">${opts(Object.entries(STATE).map(([k, v]) => [k, v[0]]), state.show, 'All members')}</select></label>
      <label class="ld-f">Members<select class="pay-input" name="kind">${opts(Object.entries(KIND), state.kind, 'All')}</select></label>
      <label class="ld-f">Highest first<select class="pay-input" name="sort">${opts(Object.entries(SORT), state.sort)}</select></label>
      ${isSuper() ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), state.branch, 'All branches')}</select></label>` : ''}
      <label class="ld-f grow">Search<input class="pay-input" name="q" placeholder="Name, member ID or phone" autocomplete="off" value="${esc(state.q)}"></label><button type="button" class="as-btn alt" data-csv>Export CSV</button></div>
      <div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Member</th>${isSuper() ? '<th>Branch</th>' : ''}<th class="ld-r">Savings (ETB)</th><th class="ld-r">Credit score</th><th class="ld-r">Saved this month</th><th class="ld-r">Share capital</th><th class="ld-r">Loan still owed</th><th>Status</th><th>Last deposit</th></tr></thead><tbody data-members>${rowsHtml()}</tbody></table></div>
      ${data.cut ? '<p class="as-foot">Only the 1,000 members with the highest savings are in the list. The figures above count everybody.</p>' : ''}`;
    const table = () => { pane.querySelector('[data-members]').innerHTML = rowsHtml(); };
    ['show', 'sort', 'kind'].forEach(k => { pane.querySelector(`[name=${k}]`).onchange = e => { state[k] = e.target.value; table(); }; });
    pane.querySelector('[name=q]').oninput = e => { state.q = e.target.value; table(); };
    const b = pane.querySelector('[name=branch]'); if (b) b.onchange = () => { state.branch = b.value; load(); };
    pane.querySelector('[data-csv]').onclick = () => {
      const l = seen(); if (!l.length) return say('There is nothing to export', true);
      download('member-performance', ['Member', 'Member ID', 'Branch', 'Savings', 'Saved this month', 'Saved in 12 months', 'Shares', 'Share capital', 'Loan still owed', 'Loan late', 'Days late', 'Saving behind', 'Credit points (of 1,000)', 'Level', 'Borrowing limit', 'Instant credit limit', 'Instant credit step', 'Status', 'Last deposit'],
        l.map(r => [r.full_name, r.member_number, r.branch, r.savings, r.month, r.year, r.shares, r.share_amount, r.owed, r.overdue, r.late_days, r.behind, r.credit?.points ?? '', r.credit?.level ?? '', r.credit?.credit_limit ?? '', r.credit?.instant?.limit ?? '', r.credit?.instant?.step ?? '', STATE[r.state][0], day(r.last)]));
    };
  }
})();
