// Reports > National Bank: all figures of one period on one page, and the sector of each loan.
// The database counts them (nbe_report, loan_sector_list, set_loan_sector, save_loan_sectors). Load after live-data.js and collection-list.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !K.card) return;
  const { esc, rpc, say, dialog, opts } = K;
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), day = v => v ? new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' }) : '';
  const today = () => new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Addis_Ababa' });
  const PARTS = [
    ['nbe_people', 'Members, savings and borrowers', 'Members and savings are those of now. Loans are those of the last day.'],
    ['nbe_sector', 'Loans by sector', 'What the money is used for.'],
    ['nbe_product', 'Loans by product', ''], ['nbe_gender', 'Loans by borrower', 'Women, men and institutions.'],
    ['nbe_disability', 'Loans to members with a disability', 'As the member said at registration.'],
    ['nbe_late', 'Money set aside for losses', 'Every open loan by how late it is. The groups and percents are set in Admin, Transactions.'],
    ['nbe_largest', 'Largest borrowers', 'The 10 members who owe the most.']];
  const st = { from: '', to: '', branch: '' }; let turn = 0;
  const show = (v, t) => v == null || v === '' ? '' : t === 'money' ? money(v) : typeof v === 'number' ? v.toLocaleString('en-US') : v;
  const right = t => t === 'money' || t === 'num' ? ' class="ld-r"' : '';
  const table = r => r.rows.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${r.columns.map(c => `<th${right(c[1])}>${esc(c[0])}</th>`).join('')}</tr></thead><tbody>${r.rows.map(x => `<tr>${x.map((v, i) => `<td${right(r.columns[i][1])}>${esc(show(v, r.columns[i][1]))}</td>`).join('')}</tr>`).join('')}</tbody>${r.total ? `<tfoot><tr>${r.total.map((v, i) => `<td${right(r.columns[i][1])}><b>${esc(show(v, r.columns[i][1]))}</b></td>`).join('')}</tr></tfoot>` : ''}</table></div>` : '<p class="as-empty">Nothing recorded for this choice.</p>';

  K.nbeFigures = async box => {
    if (!st.to) {
      // From the first day of this quarter. In its first month the quarter before is included, because its forms are due then.
      st.to = today(); const [y, m] = st.to.split('-').map(Number), q = m - 1 - (m - 1) % 3; st.from = new Date(Date.UTC(y, (m - 1) % 3 ? q : q - 3, 1)).toISOString().slice(0, 10);
    }
    const branches = K.isSuper() ? await K.loadBranches().catch(() => []) : []; let got = [];
    box.innerHTML = `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">Figures for the National Bank</h3><p class="dash-card-sub">All figures of one period on one page. Copy them into the official forms.</p></div></div><form class="as-tools">${branches?.length ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), st.branch, 'All branches')}</select></label>` : ''}
      <label class="ld-f">From<input class="pay-input" type="date" name="from" value="${st.from}" required></label><label class="ld-f">To<input class="pay-input" type="date" name="to" value="${st.to}" max="${today()}" required></label><button class="as-btn">Show</button><button type="button" class="as-btn alt" data-print disabled>Print</button><button type="button" class="as-btn alt" data-csv disabled>Export CSV</button></form><p class="ld-note" data-miss hidden></p></section><div data-out aria-live="polite"></div>`;
    const f = box.querySelector('form'), out = box.querySelector('[data-out]'), tools = box.querySelectorAll('[data-print],[data-csv]');
    const load = async () => {
      const mine = ++turn; tools.forEach(b => { b.disabled = true; }); out.innerHTML = '<p class="as-empty">Loading</p>';
      try {
        const r = await Promise.all(PARTS.map(([id]) => rpc('nbe_report', { p_id: id, p_branch: st.branch || null, p_from: st.from, p_to: st.to }))); if (mine !== turn) return; got = r;
        out.innerHTML = r.map((x, i) => K.card(PARTS[i][1], PARTS[i][2], table(x))).join(''); tools.forEach(b => { b.disabled = false; });
      } catch (e) { if (mine === turn) out.innerHTML = `<section class="dash-card ld-card"><p class="as-err" role="alert" style="margin:0">${esc(e.message)}</p></section>`; }
    };
    const miss = async () => {
      let s; try { s = await rpc('loan_sector_list', { p_branch: st.branch || null }); } catch (_) { return; } const p = box.querySelector('[data-miss]'); p.hidden = !s.rows.length; if (!s.rows.length) return;
      p.innerHTML = `${s.missing ? `<b>${s.missing}</b> loan${s.missing === 1 ? ' has' : 's have'} no sector yet, so ${s.missing === 1 ? 'it counts' : 'they count'} as Not recorded.` : 'Every open loan has a sector.'} <button type="button" class="as-btn${s.missing ? '' : ' alt'} sm" style="margin-left:6px">${s.missing ? 'Add the sectors' : 'Change a sector'}</button>`;
      p.querySelector('button').onclick = () => sectors(s, () => { miss(); load(); });
    };
    f.onsubmit = e => { e.preventDefault(); ['branch', 'from', 'to'].forEach(n => { if (f.elements[n]) st[n] = f.elements[n].value; }); load(); miss(); };
    box.querySelector('[data-csv]').onclick = () => K.download(`national-bank-${st.from}-to-${st.to}`, ['Figures for the National Bank', `${st.from} to ${st.to}`], got.flatMap((r, i) => [[], [PARTS[i][1]], r.columns.map(c => c[0]), ...r.rows, ...(r.total && r.rows.length ? [r.total] : [])].map(x => x.map(v => v ?? ''))));
    box.querySelector('[data-print]').onclick = () => K.printSheet('Figures for the National Bank', `${day(st.from)} to ${day(st.to)}. ${f.elements.branch?.selectedOptions[0]?.text || ''}`, { parts: got.map((r, i) => { const row = x => x.map((v, j) => show(v, r.columns[j][1])); return { title: PARTS[i][1], cols: r.columns.map(c => c[0]), rows: r.rows.map(row), foot: r.total && r.rows.length ? row(r.total) : null }; }) });
    load(); miss();
  };

  function sectors(s, done) {
    const list = window.vxOrg?.loan_sectors || [];
    const d = dialog('Sector of the loans', `<p class="as-sub" style="margin-bottom:12px">Choose what the money is used for. Each choice is saved at once.</p><div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Loan</th><th>Used for</th><th>Sector</th></tr></thead><tbody>${s.rows.map(r => `<tr><td><b>${esc(r.member)}</b><div class="as-sub">${esc(r.number)}, ${esc(r.product)}, ETB ${money(r.amount)}</div></td><td>${esc(r.purpose || 'Not written')}</td><td><select class="pay-input" data-loan="${esc(r.id)}" aria-label="Sector of ${esc(r.number)}" style="min-width:190px">${opts([...new Set([...list, ...(r.sector ? [r.sector] : [])])].map(x => [x, x]), r.sector || '', r.sector ? undefined : 'Choose')}</select></td></tr>`).join('')}</tbody></table></div>`);
    d.classList.add('ms-dialog'); let changed = false;
    d.addEventListener('change', async e => { const t = e.target; if (!t.dataset.loan || !t.value) return; t.disabled = true; try { await rpc('set_loan_sector', { p_loan: t.dataset.loan, p_sector: t.value }); changed = true; say('Sector saved'); } catch (x) { say(x.message, true); } t.disabled = false; });
    d.addEventListener('close', () => { if (changed) done(); });
  }

  /* ---------- the sector in the loan form ---------- */
  const USUAL = { Personal: 'Personal and household', Housing: 'Housing and construction', Vehicle: 'Transport' };
  let last = null;
  K.sectorChoice = p => {
    const e = document.getElementById('loanAppSector'); if (!e) return; const list = window.vxOrg?.loan_sectors || [], usual = USUAL[p?.data?.category], name = p?.name || ''; const keep = name === last ? e.value : list.includes(usual) ? usual : ''; last = name;
    e.innerHTML = opts(list.map(x => [x, x]), keep, 'Choose');
  };

  /* ---------- settings, in Admin, Transactions ---------- */
  K.sectorRules = (el, o) => {
    if (!Array.isArray(o.loan_sectors)) return; const box = document.createElement('form'); box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Sectors of loans</h2><div class="as-form"><label class="full">One sector on each line<textarea class="pay-input" name="sectors" rows="${Math.min(o.loan_sectors.length + 1, 14)}" required>${esc(o.loan_sectors.join('\n'))}</textarea><small>The loan form and the National Bank figures use this list. Loans keep the sector they have.</small></label></div><div class="as-row" style="margin-top:14px"><button class="as-btn">Save</button></div></section>`;
    el.appendChild(box); const err = box.querySelector('.as-err'), b = box.querySelector('.as-btn');
    box.onsubmit = async e => { e.preventDefault(); b.disabled = true; err.hidden = true; try { await rpc('save_loan_sectors', { p_list: box.elements.sectors.value.split('\n') }); K.applyOrg(await rpc('org_profile')); say('Sectors saved'); } catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); } b.disabled = false; };
  };
})();
