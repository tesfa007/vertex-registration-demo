// Transaction > Mass Transfer: many transfers from one Excel or CSV file, approved by another person. Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K || !K.card) return;
  const { esc, say, rpc, dialog, pill, card } = K, MAX = 500;
  const money = n => Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const when = v => v ? new Date(v).toLocaleString('en-GB', { timeZone: 'Africa/Addis_Ababa', dateStyle: 'medium', timeStyle: 'short' }) : '';
  const STATUS = { Pending: ['Waiting', 'wait'], Completed: ['Booked', 'ok'], Rejected: ['Refused', 'bad'] };
  const HEAD = [['From account', 'from'], ['To account', 'to'], ['Amount', 'amount'], ['Note', 'note']];
  const plural = (n, w) => `${n} ${w}${n === 1 ? '' : 's'}`, wrap = (head, body) => `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${head.map(h => `<th${/ETB/.test(h) ? ' class="ld-r"' : ''}>${h}</th>`).join('')}</tr></thead><tbody>${body}</tbody></table></div>`;

  // A CSV file as the same list the Excel reader gives. Commas or semicolons, with quotes.
  function csv(text) {
    text = text.replace(/^\uFEFF/, '');
    const first = text.split(/\r?\n/, 1)[0], sep = first.split(';').length > first.split(',').length ? ';' : ',', out = []; let row = [], cell = '', q = false;
    const end = () => { row.push(cell.trim()); out.push(row); row = []; cell = ''; };
    for (let i = 0; i < text.length; i++) {
      const c = text[i];
      if (q) { if (c !== '"') cell += c; else if (text[i + 1] === '"') { cell += c; i++; } else q = false; }
      else if (c === '"') q = true; else if (c === sep) { row.push(cell.trim()); cell = ''; } else if (c === '\n') end(); else cell += c;
    }
    if (cell || row.length) end();
    return out.map((cells, i) => ({ row: i + 1, cells })).filter(r => r.cells.some(Boolean));
  }
  // Excel keeps long numbers as 1.000123E+12 and sums as 1500.1000000000001.
  const account = v => { v = v.replace(/\s/g, ''); const n = /^\d+(\.\d+)?E\+?\d+$/i.test(v) ? Number(v) : NaN; return Number.isSafeInteger(n) ? String(n) : v.replace(/^(\d+)\.0+$/, '$1'); };
  const amount = v => { v = v.replace(/^ETB|[\s,]/gi, ''); const n = Number(v); return v && Number.isFinite(n) && Math.abs(n * 100 - Math.round(n * 100)) < 1e-6 ? n.toFixed(2) : v; };

  K.fileTools = { csv, account, amount };

  async function readFile(f) {
    if (f.size > 2 * 1024 * 1024) throw new Error('The file is larger than 2 MB');
    if (/\.xls$/i.test(f.name)) throw new Error('This is an old Excel file. Save it as .xlsx and choose it again');
    const list = /\.(csv|txt)$/i.test(f.name) ? csv(await f.text()) : await window.vxXlsx.read(f);
    const heads = (list.shift()?.cells || []).map(c => c.toLowerCase().replace(/\s+/g, ' ')), at = HEAD.map(h => heads.indexOf(h[0].toLowerCase()));
    if (at[2] < 0 || (at[0] < 0 && at[1] < 0)) throw new Error('The first row must have the headings of the template: From account, To account, Amount, Note');
    const rows = list.map(r => { const g = i => at[i] < 0 ? '' : r.cells[at[i]] || ''; return { line: r.row, from: account(g(0)), to: account(g(1)), amount: amount(g(2)), note: g(3) }; });
    if (!rows.length) throw new Error('The file has no rows under the headings');
    if (rows.length > MAX) throw new Error(`One file can have up to ${MAX} rows. This one has ${rows.length}. Split it into more files`);
    return rows;
  }

  function template() {
    const a = document.createElement('a');
    a.href = URL.createObjectURL(window.vxXlsx.write([HEAD.map(h => h[0])], 'Transfers')); a.download = 'transfers-template.xlsx'; a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  }

  const lines = (rows, last) => wrap(['Row', 'From', 'To', 'Amount (ETB)', 'Note', ...(last ? [last] : [])], rows.map(r => `<tr><td>${esc(r.line)}</td><td><b>${esc(r.from_name || '')}</b><br><small>${esc(r.from)}</small></td><td><b>${esc(r.to_name || '')}</b><br><small>${esc(r.to)}</small></td><td class="ld-r">${r.amount === null ? '' : money(r.amount)}</td><td>${esc(r.note || '')}</td>
    ${!last ? '' : `<td>${last === 'Check' ? (r.problem ? `<span class="as-err" style="padding:0;background:none;border:0">${esc(r.problem)}</span>` : pill('Ready', 'ok')) : r.ref ? `<span class="cbs-code-chip">${esc(r.ref)}</span>` : ''}</td>`}</tr>`).join(''));

  K.massTransfer = async box => {
    const d = await rpc('transfer_file_list');
    box.innerHTML = (d.can_send ? card('Transfers from a file', 'Pay many members at once, for example salaries of a company or a group payment.', `<ol class="as-sub" style="margin:0 0 14px;padding-left:18px"><li>Download the template and fill in one transfer per row.</li><li>Choose the file. You see every row before anything is sent.</li><li>Another person approves the file. All transfers are booked together, or none of them.</li></ol>
        <div class="as-form" style="margin-bottom:12px"><label>Paying account for empty rows<input class="pay-input" data-from autocomplete="off"><small>When one account pays all. Leave "From account" empty in the file.</small></label><label>Receiving account for empty rows<input class="pay-input" data-to autocomplete="off"><small>When one account receives all. Leave "To account" empty in the file.</small></label></div>
        <div class="as-row"><button type="button" class="as-btn alt" data-tpl>Download template</button><input type="file" accept=".xlsx,.csv" class="pay-input" style="width:auto;max-width:100%" aria-label="Excel or CSV file"><button type="button" class="as-btn alt" data-clear>Clear</button></div>
        <p class="as-err" role="alert" style="margin-top:12px" hidden></p><div data-prev hidden style="margin-top:14px"></div>`) : '')
      + `<section class="dash-card ld-card" style="margin-top:14px"><h3 class="dash-card-title">Transfer files</h3><div data-list style="margin-top:12px"></div></section>`;
    K.table(box.querySelector('[data-list]'), d.rows, [
      ['Number', r => r.number, r => `<span class="cbs-code-chip">${esc(r.number)}</span>`],
      ['File', r => r.file, r => `<b>${esc(r.file)}</b><br><small>${esc(r.branch)}</small>`],
      ['Transfers', r => r.lines], ['Total (ETB)', r => r.total, r => `<b>${money(r.total)}</b>`],
      ['Sent', r => r.at, r => `${esc(when(r.at))}<br><small>${esc(r.by || '')}</small>`],
      ['Status', r => STATUS[r.status][0], r => `${pill(...STATUS[r.status])}${r.reviewer ? `<br><small>${esc(r.reviewer)}</small>` : ''}${r.note ? `<br><small>${esc(r.note)}</small>` : ''}`]
    ], { name: 'transfer-files', filters: [['statuses', r => STATUS[r.status][0]]], empty: 'No transfer files yet.',
      actions: r => [['show', r.can && !r.own ? 'Check' : 'Show rows'], ...(r.status === 'Pending' && (r.own || r.can) ? [['no', r.own ? 'Take back' : 'Refuse', 'alt']] : [])],
      onAction: (a, r) => a === 'show' ? show(r) : refuse(r) });
    const done = m => { say(m); window.vertexSyncFinancialData?.(); window.vxRefreshBadges?.(); window.renderAllFinanceModules(); };

    async function show(r) {
      let l; try { l = await rpc('transfer_file_rows', { p_id: r.id }); } catch (x) { return say(x.message, true); }
      const yes = r.can && !r.own;
      dialog(`${r.number}, ${r.file}`, `<p>${plural(r.lines, 'transfer')}, together <b>ETB ${money(r.total)}</b>.${yes ? ' All of them are booked when you approve.' : ''}</p>${lines(l, r.status === 'Completed' ? 'Reference' : '')}`, yes ? { save: `Approve ${plural(r.lines, 'transfer')}`, onSave: async () => { await rpc('review_transfer_file', { p_id: r.id, p_approve: true }); done(`${r.number} approved, ${plural(r.lines, 'transfer')} booked`); } } : {});
    }
    function refuse(r) {
      dialog(r.own ? 'Take the file back' : 'Refuse this file', `<p>${esc(r.number)}, ${plural(r.lines, 'transfer')}, ETB ${money(r.total)}. No money moves.</p><div class="as-form"><label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>`,
        { save: r.own ? 'Take back' : 'Refuse', onSave: async (_, f) => { await rpc('review_transfer_file', { p_id: r.id, p_approve: false, p_note: f.get('note') }); done(`${r.number} ${r.own ? 'taken back' : 'refused'}`); } });
    }

    if (!d.can_send) return;
    const file = box.querySelector('[type=file]'), prev = box.querySelector('[data-prev]'), err = box.querySelector('.as-err'), from = box.querySelector('[data-from]'), to = box.querySelector('[data-to]');
    const fail = m => { err.textContent = m; err.hidden = !m; };
    let raw = null, turn = 0;
    const reset = () => { turn++; raw = null; prev.hidden = true; prev.innerHTML = ''; fail(''); };
    box.querySelector('[data-tpl]').onclick = template;
    box.querySelector('[data-clear]').onclick = () => { file.value = ''; from.value = to.value = ''; reset(); };
    async function check() {
      const mine = ++turn; fail('');
      prev.hidden = false; prev.innerHTML = '<p class="as-empty">Checking the rows</p>';
      const rows = raw.map(r => ({ ...r, from: r.from || account(from.value.trim()), to: r.to || account(to.value.trim()) })), key = crypto.randomUUID();
      let c; try { c = await rpc('check_transfer_file', { p_rows: rows }); } catch (x) { if (mine === turn) { prev.hidden = true; fail(x.message); } return; }
      if (mine !== turn) return;
      const show = [...c.rows].sort((a, b) => !!b.problem - !!a.problem);
      prev.innerHTML = `<h3 class="dash-card-title">${plural(c.rows.length, 'transfer')}, ETB ${money(c.total)}${c.bad ? `, ${plural(c.bad, 'problem')}` : ', all ready'}</h3><div style="max-height:380px;overflow:auto;margin:12px 0">${lines(show, 'Check')}</div>
        <div data-again hidden style="margin-bottom:12px"><label class="as-check"><input type="checkbox"> <span>Send the same transfers again</span></label></div><button type="button" class="as-btn" data-send ${c.bad ? 'disabled' : ''}>Send ${plural(c.rows.length, 'transfer')} for approval</button>`;
      if (c.bad) fail('Fix the rows with problems in the file, then choose it again. Nothing has been sent.');
      const send = prev.querySelector('[data-send]'), again = prev.querySelector('[data-again]');
      send.onclick = async () => {
        send.disabled = true; fail('');
        try { const r = await rpc('send_transfer_file', { p_key: key, p_file: file.files[0]?.name || 'file', p_rows: rows, p_again: again.querySelector('input').checked }); done(`${r.number} sent. Another person approves it now`); }
        catch (x) { fail(x.message); if (/already sent as/.test(x.message)) again.hidden = false; send.disabled = false; }
      };
    }
    file.onchange = async () => { reset(); const f = file.files[0], mine = turn; if (!f) return; try { const r = await readFile(f); if (mine !== turn) return; raw = r; await check(); } catch (x) { if (mine === turn) fail(x.message); } };
    from.onchange = to.onchange = () => { if (raw) check(); };
  };
})();
