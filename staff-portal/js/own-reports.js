// Reports > My Reports: a person chooses a list, the columns, conditions and groups, sees the result, and keeps it under a name.
// The database only accepts columns it knows (report_builder, run_custom, save_custom, drop_custom). Load after forecast.js and live-data.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !K.card || !K.resultTable) return;
  const { esc, rpc, say, dialog, opts } = K, st = { id: '', name: '', shared: false, def: null, branch: '', from: '', to: '', last: null };
  const TEST = { text: [['is', 'is'], ['not', 'is not'], ['has', 'contains']], money: [['least', 'at least'], ['most', 'at most'], ['is', 'exactly']], date: [['least', 'from'], ['most', 'until'], ['is', 'on']] }, kind = t => t === 'num' ? 'money' : t === 'month' ? 'date' : t;
  const empty = s => ({ source: s.id, columns: s.fields.slice(0, 4).map(f => f[0]), filters: [], groups: [], sort: '', desc: false });
  const css = document.createElement('style'); css.textContent = '.or-cols{display:flex;flex-wrap:wrap;gap:8px}.or-cols label{display:inline-flex;align-items:center;gap:7px;min-height:38px;padding:0 13px;border:1px solid rgba(21,79,75,.25);border-radius:99px;background:#fff;font-size:13px;font-weight:600;cursor:pointer}.or-cols label:has(:checked){border-color:var(--pri);background:#eef4f3}.or-cols input{accent-color:var(--pri)}.or-part{border:0;padding:0;margin:16px 0 0}.or-part legend{font-weight:700;font-size:13px;margin-bottom:8px;padding:0}.or-f{display:flex;flex-wrap:wrap;gap:8px;margin-bottom:8px}.or-f>*{flex:1 1 150px;min-width:0}.or-f>button{flex:0 0 auto}'; document.head.appendChild(css);

  K.ownReports = async box => {
    const branches = K.isSuper() ? await K.loadBranches().catch(() => []) : [], D = await rpc('report_builder'), src = id => D.sources.find(s => s.id === id);
    if (!st.def || !src(st.def.source)) Object.assign(st, { id: '', name: '', shared: false, def: empty(D.sources[0]), last: null });
    const again = () => window.renderAllFinanceModules(), S = () => src(st.def.source), field = k => S().fields.find(f => f[0] === k);
    box.innerHTML = K.card('My reports', 'Reports that you or your colleagues built. Open one to see it again with the figures of today.', D.rows.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Name</th><th>List</th><th>Made by</th><th></th></tr></thead><tbody>${D.rows.map(r => `<tr><td><b>${esc(r.name)}</b>${r.shared ? '<div class="as-sub">Shared</div>' : ''}</td><td>${esc(src(r.def.source)?.label || '')}</td><td>${r.mine ? 'You' : esc(r.by || '')}</td><td><div class="as-row"><button type="button" class="as-btn sm" data-or="open" data-id="${esc(r.id)}">Open</button>${r.can ? `<button type="button" class="as-btn alt sm" data-or="drop" data-id="${esc(r.id)}">Remove</button>` : ''}</div></td></tr>`).join('')}</tbody></table></div>` : '<p class="as-empty">No report yet. Build the first one below.</p>')
      + '<div data-build></div><div data-out aria-live="polite"></div>';
    const build = box.querySelector('[data-build]'), out = box.querySelector('[data-out]');
    const draw = () => {
      const d = st.def, s = S(), grouped = d.groups.length > 0, names = s.fields.filter(f => f[2] !== 'money').map(f => [f[0], f[1]]), line = (x, i) => { const f = field(x[0]) || s.fields[0], t = kind(f[2]); return `<div class="or-f" data-line="${i}"><select class="pay-input" data-k="0" aria-label="Column">${opts(s.fields.map(q => [q[0], q[1]]), f[0])}</select><select class="pay-input" data-k="1" aria-label="How to compare">${opts(TEST[t], x[1])}</select><input class="pay-input" data-k="2" aria-label="Value" ${t === 'text' ? 'maxlength="100"' : t === 'date' ? 'type="date"' : 'type="number" step="any"'} value="${esc(x[2] || '')}"><button type="button" class="as-btn alt sm" data-or="less" data-n="${i}">Remove</button></div>`; };
      const sorts = grouped ? [...d.groups.map(k => [k, field(k)[1]]), ['count', 'How many'], ...d.columns.filter(k => field(k)?.[2] === 'money').map(k => [k, field(k)[1]])] : d.columns.map(k => [k, field(k)[1]]);
      build.innerHTML = K.card(st.id ? st.name : 'Build a report', st.id ? 'Change it here. Saving keeps the changes.' : 'Choose what you want to see, then press Show.', `<form><div class="as-tools"><label class="ld-f">List<select class="pay-input" name="source">${opts(D.sources.map(x => [x.id, x.label]), d.source)}</select></label>${branches?.length ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), st.branch, 'All branches')}</select></label>` : ''}<label class="ld-f">${esc(s.date)} from<input class="pay-input" type="date" name="from" value="${st.from}"></label><label class="ld-f">Until<input class="pay-input" type="date" name="to" value="${st.to}"></label></div>
        <fieldset class="or-part"><legend>Columns</legend><div class="or-cols">${s.fields.map(f => `<label><input type="checkbox" name="col" value="${f[0]}" ${d.columns.includes(f[0]) ? 'checked' : ''}>${esc(f[1])}</label>`).join('')}</div>${grouped ? '<p class="as-sub" style="margin-top:8px">With groups, the report shows the groups, how many there are, and the sum of every chosen column with ETB.</p>' : ''}</fieldset>
        <fieldset class="or-part"><legend>Only where</legend>${d.filters.map(line).join('')}<button type="button" class="as-btn alt sm" data-or="more">Add a condition</button></fieldset>
        <fieldset class="or-part"><legend>Groups and order</legend><div class="as-tools"><label class="ld-f">One line for each<select class="pay-input" name="g1">${opts(names, d.groups[0] || '', 'No groups')}</select></label>${grouped ? `<label class="ld-f">And for each<select class="pay-input" name="g2">${opts(names.filter(x => x[0] !== d.groups[0]), d.groups[1] || '', 'Nothing more')}</select></label>` : ''}<label class="ld-f">Order by<select class="pay-input" name="sort">${opts(sorts, d.sort, 'First column')}</select></label><label class="ld-f">Direction<select class="pay-input" name="desc">${opts([['', 'Smallest or A first'], ['1', 'Largest or Z first']], d.desc ? '1' : '')}</select></label></div></fieldset>
        <div class="as-row" style="margin-top:16px"><button class="as-btn">Show</button><button type="button" class="as-btn alt" data-or="save">${st.id ? 'Save' : 'Save as my report'}</button>${st.id ? '<button type="button" class="as-btn alt" data-or="new">New report</button>' : ''}</div></form>`);
      build.querySelector('form').onsubmit = e => { e.preventDefault(); show(); };
    };
    const show = async () => {
      out.innerHTML = '<p class="as-empty">Loading</p>';
      try {
        const r = await rpc('run_custom', { p_def: st.def, p_branch: st.branch || null, p_from: st.from || null, p_to: st.to || null }); st.last = r;
        out.innerHTML = K.card(st.name || S().label, `${Number(r.count).toLocaleString('en-US')} line${r.count === 1 ? '' : 's'}`, K.resultTable(r, 'Nothing found for this choice.'), r.rows.length ? '<div class="as-row"><button type="button" class="as-btn alt sm" data-or="print">Print</button><button type="button" class="as-btn alt sm" data-or="csv">Export CSV</button></div>' : '');
      } catch (e) { st.last = null; out.innerHTML = `<p class="as-err" role="alert">${esc(e.message)}</p>`; }
    };
    const clean = () => { const d = st.def, ok = k => !!field(k); d.columns = d.columns.filter(ok); d.groups = [...new Set(d.groups.filter(ok))]; d.filters = d.filters.filter(x => ok(x[0])); };
    build.onchange = e => {
      const t = e.target, d = st.def, l = t.closest('[data-line]');
      if (l) { const x = d.filters[l.dataset.line], k = Number(t.dataset.k); x[k] = t.value; if (k === 0) { x[1] = TEST[kind(field(t.value)[2])][0][0]; x[2] = ''; draw(); } return; }
      if (['branch', 'from', 'to'].includes(t.name)) { st[t.name] = t.value; return; }
      if (t.name === 'source') { st.def = empty(src(t.value)); out.replaceChildren(); st.last = null; return draw(); }
      if (t.name === 'col') { d.columns = S().fields.map(f => f[0]).filter(k => build.querySelector(`[name=col][value="${k}"]`).checked); const keep = t.value; draw(); return build.querySelector(`[name=col][value="${keep}"]`).focus(); }
      if (t.name === 'g1') { d.groups = t.value ? [t.value, ...d.groups.slice(1).filter(x => x !== t.value)] : []; d.sort = ''; draw(); }
      if (t.name === 'g2') { d.groups = [d.groups[0], ...(t.value ? [t.value] : [])]; d.sort = ''; draw(); }
      if (t.name === 'sort') d.sort = t.value; if (t.name === 'desc') d.desc = !!t.value;
    };
    const plain = (v, t) => v == null ? '' : t === 'money' ? Number(v).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }) : t === 'month' ? String(v).slice(0, 7) : String(v);
    box.onclick = async e => {
      const b = e.target.closest('[data-or]'); if (!b) return; const k = b.dataset.or, d = st.def, row = D.rows.find(r => r.id === b.dataset.id), title = st.name || S().label, L = st.last;
      if (k === 'more') { if (d.filters.length >= 8) return say('Up to 8 conditions', true); const f = S().fields[0]; d.filters.push([f[0], TEST[kind(f[2])][0][0], '']); draw(); }
      if (k === 'less') { d.filters.splice(Number(b.dataset.n), 1); draw(); }
      if (k === 'new') { Object.assign(st, { id: '', name: '', shared: false, def: empty(S()), last: null }); out.replaceChildren(); draw(); }
      if (k === 'open') { Object.assign(st, { id: row.can ? row.id : '', name: row.name, shared: row.shared, def: JSON.parse(JSON.stringify(row.def)) }); clean(); draw(); await show(); out.scrollIntoView({ block: 'start', behavior: 'smooth' }); }
      if (k === 'drop') dialog('Remove this report?', `<p>${esc(row.name)}. The figures themselves stay. Only the report is removed.</p>`, { save: 'Remove', onSave: async () => { await rpc('drop_custom', { p_id: row.id }); if (st.id === row.id) Object.assign(st, { id: '', name: '', def: null }); say('Report removed'); again(); } });
      if (k === 'csv') K.download(title.toLowerCase().replace(/[^a-z0-9]+/g, '-'), L.columns.map(c => c[0]), [...L.rows, ...(L.total ? [L.total] : [])].map(r => r.map(v => v ?? '')));
      if (k === 'print') K.printSheet(title, `${Number(L.count).toLocaleString('en-US')} lines. Printed on ${new Date().toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' })}.`, { parts: [{ title: S().label, cols: L.columns.map(c => c[0]), rows: [...L.rows, ...(L.total ? [L.total] : [])].map(r => r.map((v, i) => plain(v, L.columns[i][1]))) }] });
      if (k === 'save') dialog(st.id ? 'Save the report' : 'Save as my report', `<div class="as-form"><label class="full">Name<input class="pay-input" name="name" minlength="3" maxlength="80" required value="${esc(st.name)}"></label></div><label class="as-check" style="margin-top:12px"><input type="checkbox" name="shared" ${st.shared ? 'checked' : ''}> <span>Share it<small>${K.isSuper() ? 'Everybody who can see reports can open it.' : 'Everybody in your branch who can see reports can open it.'} Each person sees only the figures of their own branch.</small></span></label>`, { save: 'Save', onSave: async (_, f) => { st.id = await rpc('save_custom', { p: { id: st.id, name: f.get('name'), def: d, shared: f.get('shared') === 'on' } }); st.name = f.get('name').trim(); st.shared = f.get('shared') === 'on'; say('Report saved'); again(); } });
    };
    clean(); draw(); if (st.last) show();
  };
})();
