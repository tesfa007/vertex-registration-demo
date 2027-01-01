// Reports > Staff Targets: what each person should reach in a month, next to what was done. The branch manager or the General Manager sets them.
// The database counts the results and checks who may set a target (target_page, save_targets). Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !K.card) return;
  const { esc, rpc, say, dialog, opts } = K, st = { branch: '', month: '' };
  const whole = v => Math.round(Number(v || 0)).toLocaleString('en-US'), name = m => new Date(m + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', month: 'long', year: 'numeric' });
  // key, heading, short text for the form, how a value is written
  const KINDS = [['members', 'New members', 'New members', whole], ['savings', 'Deposits (ETB)', 'Deposits taken (ETB)', whole], ['loans', 'Loans paid out (ETB)', 'Loans paid out (ETB)', whole], ['collected', 'Loan payments (ETB)', 'Loan payments of their borrowers (ETB)', whole], ['late', 'Late loans', 'Late loans, at most (% of what is owed)', v => Number(v).toLocaleString('en-US') + '%']];
  const css = document.createElement('style');
  css.textContent = '.tg-cell{min-width:118px}.tg-cell b{white-space:nowrap}.tg-bar{height:6px;border-radius:3px;background:#E4ECEB;margin-top:6px;overflow:hidden}.tg-bar i{display:block;height:100%;border-radius:3px;background:var(--pri)}.tg-bar.over i{background:#B45309}';
  document.head.appendChild(css);
  const got = (r, k) => r.done[k] ?? (k === 'late' ? null : 0), good = (k, v, t) => k === 'late' ? v == null || v <= t : v >= t;
  function cell(r, [k, , , fmt]) {
    const v = got(r, k), t = r.target[k]; if (t == null) return `<td class="tg-cell"><b>${v == null ? '' : fmt(v)}</b></td>`;
    const part = k === 'late' ? null : Number(t) ? Math.round(v * 100 / t) : 100, ok = good(k, v, t);
    return `<td class="tg-cell"><b>${v == null ? 'None' : fmt(v)}</b><div class="as-sub">${k === 'late' ? `at most ${fmt(t)}. ${ok ? 'Kept' : 'Too high'}` : `of ${fmt(t)}. ${ok ? 'Reached' : part + '%'}`}</div><div class="tg-bar${k === 'late' && !ok ? ' over' : ''}" aria-hidden="true"><i style="width:${k === 'late' ? Number(t) ? Math.min(100, (v || 0) * 100 / t) : v ? 100 : 0 : Math.min(100, part)}%"></i></div></td>`;
  }
  function edit(D, r, again) {
    const has = Object.keys(r.before).length, d = dialog(`Targets for ${r.name}, ${name(D.month)}`, `<div class="as-form">${KINDS.map(([k, , label]) => `<label>${label}<input class="pay-input" name="${k}" type="number" min="0" step="${k === 'members' ? 1 : k === 'late' ? .1 : .01}" ${k === 'late' ? 'max="100"' : ''} value="${esc(r.target[k] ?? '')}">${r.before[k] != null ? `<small>Month before: ${esc(Number(r.before[k]).toLocaleString('en-US'))}</small>` : ''}</label>`).join('')}</div>${has ? '<div class="as-row" style="margin-top:12px"><button type="button" class="as-btn alt sm" data-copy>Use the targets of the month before</button></div>' : ''}<p class="as-sub" style="margin-top:12px">Empty means no target. The person gets a message.</p>`, {
      save: 'Save targets', onSave: async (_, f) => { await rpc('save_targets', { p_user: r.id, p_branch: D.branch, p_month: D.month, p: Object.fromEntries(f) }); say(`Targets for ${r.name} saved`); again(); }
    });
    d.querySelector('[data-copy]')?.addEventListener('click', () => KINDS.forEach(([k]) => { if (r.before[k] != null) d.querySelector(`[name=${k}]`).value = r.before[k]; }));
  }
  K.staffTargets = async box => {
    const branches = K.isSuper() ? await K.loadBranches().catch(() => []) : [], D = await rpc('target_page', { p_branch: st.branch || null, p_month: st.month || null }), again = () => window.renderAllFinanceModules();
    st.branch = st.branch || (branches?.length ? D.branch : ''); st.month = D.month;
    const [y, m] = D.today.split('-').map(Number), months = Array.from({ length: 13 }, (_, i) => new Date(Date.UTC(y, m - i, 1)).toISOString().slice(0, 10)), now = D.month.slice(0, 7), may = D.set && now >= D.today.slice(0, 7);
    const tot = k => D.rows.reduce((s, r) => s + Number(got(r, k) || 0), 0), aim = k => D.rows.reduce((s, r) => s + Number(r.target[k] || 0), 0), tile = ([k, label]) => [label, whole(tot(k)), aim(k) ? `Target ${whole(aim(k))}, ${Math.round(tot(k) * 100 / aim(k))}% reached` : 'No target'];
    const head = ['Name', ...KINDS.flatMap(x => [x[1], `${x[2]}, target`])], list = () => D.rows.map(r => [r.name, ...KINDS.flatMap(([k]) => [got(r, k) ?? '', r.target[k] ?? ''])]);
    box.innerHTML = K.tiles(KINDS.slice(0, 4).map(tile))
      + K.card(D.all ? 'Targets of the staff' : 'My targets', `${D.branch_name}, ${name(D.month)}. ${D.all ? 'Loans and loan payments count for the officer who looks after the loan.' : 'Your manager sets them.'}`, `<div class="as-tools">${branches?.length ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), D.branch)}</select></label>` : ''}<label class="ld-f">Month<select class="pay-input" name="month">${opts(months.map(x => [x, name(x)]), D.month)}</select></label>${D.all ? '<button type="button" class="as-btn alt" data-print>Print</button><button type="button" class="as-btn alt" data-csv>Export CSV</button>' : ''}</div>`
        + (D.rows.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Name</th>${KINDS.map(x => `<th>${x[1]}</th>`).join('')}${may ? '<th></th>' : ''}</tr></thead><tbody>${D.rows.map((r, i) => `<tr><td><b>${esc(r.name)}</b><div class="as-sub">${esc((r.role || '').replace(/_/g, ' '))}</div></td>${KINDS.map(k => cell(r, k)).join('')}${may ? `<td>${r.own ? '<span class="as-sub">Another manager sets yours</span>' : `<button type="button" class="as-btn alt sm" data-set="${i}">${Object.keys(r.target).length ? 'Change' : 'Set targets'}</button>`}</td>` : ''}</tr>`).join('')}</tbody></table></div>` : '<p class="as-empty">No staff in this branch.</p>'));
    box.onchange = e => { if (e.target.name in st) { st[e.target.name] = e.target.value; again(); } };
    box.onclick = e => {
      const b = e.target.closest('button'); if (!b) return;
      if (b.dataset.set) edit(D, D.rows[b.dataset.set], again); else if ('csv' in b.dataset) K.download(`targets-${now}`, head, list());
      else if ('print' in b.dataset) K.printSheet('Staff targets', `${D.branch_name}, ${name(D.month)}. Done, and the target after it.`, ['Name', ...KINDS.map(x => x[1])], D.rows.map(r => [r.name, ...KINDS.map(([k, , , f]) => `${got(r, k) == null ? '' : f(got(r, k))}${r.target[k] == null ? '' : ` / ${f(r.target[k])}`}`)]));
    };
  };
})();
