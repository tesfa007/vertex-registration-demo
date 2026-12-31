// Finance > Ledger Entries (written by hand, approved by a second person) and Finance > Bank Check (the statement of a bank or wallet next to the ledger).
// The database checks and matches everything (record_entry, review_entry, add_bank_statement, match_bank, send_bank_statement, review_bank_statement). Load after tills.js and xlsx-lite.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !document.getElementById('finPaneBank')) return;
  const { esc, rpc, say, when, dialog, pill, opts } = K;
  if (typeof FIN_PANES === 'object') Object.assign(FIN_PANES, { bank: 'finPaneBank', entries: 'finPaneEntries' });
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), etb = v => 'ETB ' + money(v), num = v => Number(v || 0).toLocaleString('en-US'), cents = v => Math.round(Number(v) * 100);
  const day = v => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' });
  const again = () => { window.vxRefreshBadges?.(); window.renderAllFinanceModules(); };
  const facts = l => `<div class="as-kv">${l.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div>`;
  const grid = (cols, rows, none) => rows.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${cols.map(c => `<th${/ETB|Number of/.test(c) ? ' class="ld-r"' : ''}>${c}</th>`).join('')}</tr></thead><tbody>${rows.join('')}</tbody></table></div>` : `<p class="as-empty">${none}</p>`;
  const ask = (title, save, run) => dialog(title, '<div class="as-form"><label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>', { save, onSave: async (_, f) => { await run(f.get('note')); say('Saved'); again(); } });
  const GROUP = { Asset: 'What Vertex has', Liability: 'What Vertex owes', Capital: 'Capital', Income: 'Income', Expense: 'Costs' };
  const css = document.createElement('style');
  css.textContent = `.je-lines{display:grid;gap:8px}.je-line{display:grid;grid-template-columns:minmax(0,2fr) minmax(0,1fr) minmax(0,1fr) auto;gap:8px;align-items:center}.je-line .pay-input{margin:0;width:100%;box-sizing:border-box}.bk-two{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);gap:16px;align-items:start}.bk-list{display:grid;gap:6px;max-height:520px;overflow:auto;padding:2px}.bk-row{display:grid;grid-template-columns:auto minmax(0,1fr) auto;gap:10px;align-items:center;padding:9px 12px;border:1px solid rgba(21,79,75,.14);border-radius:10px;font-size:13px;cursor:pointer;background:#fff}.bk-row.off{cursor:default}.bk-row:has(input:checked){border-color:var(--pri);background:#EBF4F3}.bk-row input{accent-color:var(--pri);width:17px!important;height:17px;margin:0;appearance:auto}
    .bk-row b{display:block;overflow-wrap:anywhere}.bk-row small{color:var(--mut);overflow-wrap:anywhere}.bk-row strong{white-space:nowrap;font-variant-numeric:tabular-nums}.bk-row strong.out{color:#B42318}.bk-bar{position:sticky;bottom:0;z-index:2;display:flex;flex-wrap:wrap;gap:10px;align-items:center;margin-top:14px;padding:12px 14px;border-radius:12px;background:#EEF4F3;font-size:13px}.bk-bar span{flex:1 1 220px}.bk-map{max-height:230px;overflow:auto}@media(max-width:760px){.bk-two{grid-template-columns:minmax(0,1fr)}.je-line{grid-template-columns:minmax(0,1fr) minmax(0,1fr)}.je-line>:first-child{grid-column:1/-1}}`;
  document.head.appendChild(css);

  /* ================= ledger entries ================= */
  const EST = { Pending: ['Waits for approval', 'wait'], Completed: ['In the ledger', 'ok'], Rejected: ['Refused', 'bad'] };
  const lineTable = lines => grid(['Account', 'Debit (ETB)', 'Credit (ETB)'], lines.map(l => `<tr><td><b>${esc(l.head)}</b><div class="as-sub">${GROUP[l.class]}</div></td><td class="ld-r">${l.side === 'Debit' ? money(l.amount) : ''}</td><td class="ld-r">${l.side === 'Credit' ? money(l.amount) : ''}</td></tr>`), '');
  function write(d, from = {}) {
    const heads = sel => `<option value="">Choose the account</option>` + Object.keys(GROUP).map(g => { const l = d.heads.filter(h => h.class === g); return l.length ? `<optgroup label="${GROUP[g]}">${opts(l.map(h => [h.head, h.head]), sel)}</optgroup>` : ''; }).join('');
    const line = (l = {}) => `<div class="je-line"><select class="pay-input" data-k="head" aria-label="Account" required>${heads(l.head)}</select><input class="pay-input" data-k="Debit" type="number" min="0.01" step="0.01" placeholder="Debit" aria-label="Debit" value="${l.side === 'Debit' ? l.amount : ''}"><input class="pay-input" data-k="Credit" type="number" min="0.01" step="0.01" placeholder="Credit" aria-label="Credit" value="${l.side === 'Credit' ? l.amount : ''}"><button type="button" class="as-btn alt sm" data-drop aria-label="Remove this line">Remove</button></div>`;
    const w = dialog('New ledger entry', `<div class="as-form">${d.branches.length > 1 ? `<label>Branch<select class="pay-input" name="branch">${opts(d.branches.map(b => [b.id, b.name]), from.branch)}</select></label>` : ''}<label>Day<input class="pay-input" name="day" type="date" max="${d.today}" value="${from.day || d.today}" required></label><label>Number of the paper or bank reference<input class="pay-input" name="paper" maxlength="60" required value="${esc(from.paper || '')}"></label>
      <label class="full">Why is it needed<textarea class="pay-input" name="reason" rows="2" minlength="10" maxlength="300" required>${esc(from.reason || '')}</textarea></label></div><div class="je-lines" data-lines style="margin-top:14px">${(from.lines || [{}, {}]).map(line).join('')}</div><div class="as-row" style="margin-top:10px"><button type="button" class="as-btn alt sm" data-add>Add a line</button></div>
      <p role="status" data-sum style="margin:12px 0"></p><p class="as-sub">For money that came into a bank: debit the bank. For a cost: debit the cost and credit the bank. Savings, shares, loans and cash are changed on their own screens.</p>`, {
      save: 'Send for approval', onSave: async (_, f) => {
        const lines = read(); if (lines.some(l => l.both)) throw new Error('A line has a debit or a credit, not both');
        const r = await rpc('record_entry', { p: { branch: f.get('branch') || d.branches[0]?.id, day: f.get('day'), paper: f.get('paper'), reason: f.get('reason'), lines } }); again();
        K.finished('Entry sent for approval', [`${r.number} waits for the ${r.gm ? 'General Manager' : 'branch manager'}. It is in the ledger after the approval.`]);
      }
    });
    const box = w.querySelector('[data-lines]'), read = () => [...box.children].map(r => { const v = k => r.querySelector(`[data-k="${k}"]`).value; return { head: v('head'), side: v('Debit') ? 'Debit' : 'Credit', amount: v('Debit') || v('Credit'), both: !!v('Debit') && !!v('Credit') }; });
    const sum = () => { const l = read(), t = s => l.filter(x => x.side === s).reduce((a, x) => a + cents(x.amount || 0), 0), a = t('Debit'), b = t('Credit'); w.querySelector('[data-sum]').innerHTML = `Debit <b>${etb(a / 100)}</b>, credit <b>${etb(b / 100)}</b>. ${a && a === b ? pill('Equal', 'ok') : pill(`${money(Math.abs(a - b) / 100)} different`, 'wait')}`; };
    w.addEventListener('input', sum); w.addEventListener('click', e => { if (e.target.closest('[data-add]') && box.children.length < 20) box.insertAdjacentHTML('beforeend', line()); const x = e.target.closest('[data-drop]'); if (x && box.children.length > 2) x.parentNode.remove(); sum(); }); sum();
  }
  function openEntry(e, d) {
    const act = e.can && !e.own, w = dialog('Ledger entry ' + e.number, facts([['Day', day(e.day)], ['Branch', esc(e.branch)], ['Status', pill(...EST[e.status])], ['Paper', esc(e.paper)], ['Written by', `${esc(e.by || 'Not recorded')}, ${esc(when(e.at))}`], e.reviewed_at && [e.status === 'Rejected' ? 'Refused by' : 'Approved by', `${esc(e.reviewer || 'Not recorded')}, ${esc(when(e.reviewed_at))}`], e.reverses && ['Corrects', esc(e.reverses)], e.reversed && ['Corrected by', esc(e.reversed)]])
      + `<p style="margin:12px 0"><b>Why:</b> ${esc(e.reason)}</p>` + lineTable(e.lines) + (e.note ? `<p class="as-sub" style="margin-top:10px"><b>Note:</b> ${esc(e.note)}</p>` : '') + (e.status === 'Pending' && e.can && e.own ? '<p class="as-sub" style="margin-top:10px">You wrote this entry, so another person must approve it.</p>' : '')
      + `<div class="as-row" style="margin-top:14px">${act ? '<button type="button" class="as-btn sm" data-do="yes">Approve</button><button type="button" class="as-btn alt sm" data-do="no">Refuse</button>' : ''}${e.status === 'Pending' && e.mine && !act ? '<button type="button" class="as-btn alt sm" data-do="no">Take back</button>' : ''}${e.status === 'Completed' && e.write && !e.reverses && !e.reversed ? '<button type="button" class="as-btn alt sm" data-do="turn">Correct with the opposite entry</button>' : ''}</div>`);
    w.addEventListener('click', async ev => {
      const b = ev.target.closest('[data-do]'); if (!b) return; const k = b.dataset.do;
      if (k === 'yes') { b.disabled = true; try { await rpc('review_entry', { p_id: e.id, p_yes: true }); w.close(); say('Entry approved'); again(); } catch (x) { b.disabled = false; say(x.message, true); } return; }
      w.close(); if (k === 'no') return ask(act ? 'Refuse the entry' : 'Take the entry back', act ? 'Refuse' : 'Take back', n => rpc('review_entry', { p_id: e.id, p_yes: false, p_note: n }));
      dialog('Correct ' + e.number, `<p class="as-sub">The first entry stays. The same amounts are booked the other way round, after another person approves it.</p><div class="as-form"><label>Day<input class="pay-input" name="day" type="date" max="${d.today}" value="${d.today}" required></label><label>Number of the paper<input class="pay-input" name="paper" maxlength="60" required value="${esc(e.number)}"></label><label class="full">What was wrong<textarea class="pay-input" name="reason" rows="2" minlength="10" maxlength="300" required></textarea></label></div>`, { save: 'Send for approval', onSave: async (_, f) => { const r = await rpc('record_entry', { p: { reverses: e.id, ...Object.fromEntries(f) } }); say(`${r.number} waits for approval`); again(); } });
    });
  }
  K.ledgerEntries = async box => {
    const d = await rpc('entry_page'), wait = d.rows.filter(e => e.status === 'Pending'), month = d.today.slice(0, 7), now = d.rows.filter(e => e.status === 'Completed' && e.day.startsWith(month));
    box.innerHTML = K.tiles([['Waiting for approval', String(wait.length), etb(wait.reduce((s, e) => s + Number(e.amount), 0))], ['In the ledger this month', String(now.length), etb(now.reduce((s, e) => s + Number(e.amount), 0))]])
      + K.card('Ledger entries', 'For what no other screen books, such as interest from a bank or a correction. Another person approves every entry.', grid(['Entry', 'Why', 'Branch', 'Amount (ETB)', 'Status', ''], d.rows.map(e => `<tr><td><span class="cbs-code-chip">${esc(e.number)}</span><div class="as-sub">${day(e.day)}</div></td><td><b>${esc(e.reason)}</b><div class="as-sub">${esc(e.lines.map(l => `${l.side} ${l.head}`).join(', '))}</div></td><td>${esc(e.branch)}</td><td class="ld-r"><b>${money(e.amount)}</b></td><td>${pill(...EST[e.status])}${e.reversed ? '<div class="as-sub">Corrected later</div>' : e.reverses ? '<div class="as-sub">A correction</div>' : ''}</td><td><button type="button" class="as-btn${e.can && !e.own ? '' : ' alt'} sm" data-entry="${e.id}">${e.can && !e.own ? 'Decide' : 'Open'}</button></td></tr>`), 'No ledger entries yet.'), d.can_write ? '<button type="button" class="as-btn" data-new>New entry</button>' : '')
      + (d.admin ? K.card('Accounts for entries by hand', 'The banks, the kinds of costs and the usual income are always there. An account that is used cannot be renamed.', grid(['Account', 'Group', 'Status', ''], d.accounts.map(a => `<tr><td><b>${esc(a.name)}</b></td><td>${GROUP[a.class]}</td><td>${a.active ? pill('In use', 'ok') : pill('Not used', '')}</td><td><button type="button" class="as-btn alt sm" data-flip="${a.id}">${a.active ? 'Not used any more' : 'Use again'}</button></td></tr>`), 'None.'), '<button type="button" class="as-btn alt" data-acc>Add an account</button>') : '');
    box.onclick = async e => {
      const x = e.target.closest('[data-entry]'), f = e.target.closest('[data-flip]');
      if (x) openEntry(d.rows.find(r => r.id === x.dataset.entry), d); if (e.target.closest('[data-new]')) write(d);
      if (f) { const a = d.accounts.find(r => r.id === f.dataset.flip); try { await rpc('save_ledger_account', { p_id: a.id, p_name: null, p_class: null, p_active: !a.active }); say('Saved'); again(); } catch (q) { say(q.message, true); } }
      if (e.target.closest('[data-acc]')) dialog('Add an account', `<div class="as-form"><label>Name<input class="pay-input" name="n" required minlength="3" maxlength="60"></label><label>Group<select class="pay-input" name="c">${opts(Object.entries(GROUP))}</select></label></div>`, { save: 'Add', onSave: async (_, q) => { await rpc('save_ledger_account', { p_id: null, p_name: q.get('n'), p_class: q.get('c') }); say('Account added'); again(); } });
    };
  };

  /* ================= reading the file of a bank ================= */
  const MON = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 };
  const iso = (y, m, d) => { y = Number(y); if (y < 100) y += 2000; const t = new Date(Date.UTC(y, m - 1, d)); return y > 1999 && y < 2100 && t.getUTCMonth() === m - 1 && t.getUTCDate() === Number(d) ? t.toISOString().slice(0, 10) : null; };
  // order: dmy or mdy, for dates such as 03/04/2026.
  function readDay(v, order) {
    const s = String(v ?? '').trim(); let m;
    if (/^\d{5}(\.\d+)?$/.test(s)) return new Date(Date.UTC(1899, 11, 30) + Math.floor(Number(s)) * 864e5).toISOString().slice(0, 10);
    if ((m = s.match(/^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})/))) return iso(m[1], m[2], m[3]);
    if ((m = s.match(/^(\d{1,2})[-/. ]([A-Za-z]{3})[A-Za-z]*[-/., ]+(\d{2,4})/))) return MON[m[2].toLowerCase()] ? iso(m[3], MON[m[2].toLowerCase()], m[1]) : null;
    if ((m = s.match(/^([A-Za-z]{3})[A-Za-z]* (\d{1,2}),? (\d{4})/))) return MON[m[1].toLowerCase()] ? iso(m[3], MON[m[1].toLowerCase()], m[2]) : null;
    if ((m = s.match(/^(\d{1,2})[-/.](\d{1,2})[-/.](\d{2,4})/))) return order === 'mdy' ? iso(m[3], m[1], m[2]) : iso(m[3], m[2], m[1]);
    return null;
  }
  // "1,234.50", "(500.00)", "500-", "ETB 20 DR". Empty: 0. Anything else: NaN.
  function readMoney(v) {
    let s = String(v ?? '').replace(/ETB|Birr/gi, '').replace(/\s/g, ''); if (!s || s === '-') return 0;
    let neg = false; if (/^\(.*\)$/.test(s)) { neg = true; s = s.slice(1, -1); } if (/dr\.?$/i.test(s)) neg = true; s = s.replace(/(dr|cr)\.?$/i, ''); if (/-$/.test(s)) { neg = true; s = s.slice(0, -1); } if (/^[-+]/.test(s)) { neg = neg || s[0] === '-'; s = s.slice(1); }
    s = s.replace(/,(?=\d{3}(\D|$))/g, ''); if (!/^\d*(\.\d+)?([eE][-+]?\d+)?$/.test(s) || !s) return NaN; const n = Math.round(Number(s) * 100) / 100; return neg ? -n : n;
  }
  function csv(text) {
    text = text.replace(/^\uFEFF/, ''); const first = text.split(/\r?\n/).slice(0, 10).join('\n'), sep = [',', ';', '\t', '|'].sort((a, b) => first.split(b).length - first.split(a).length)[0], rows = [[]]; let cell = '', q = false;
    for (let i = 0; i < text.length; i++) { const c = text[i]; if (q) { if (c === '"') { if (text[i + 1] === '"') { cell += '"'; i++; } else q = false; } else cell += c; } else if (c === '"' && !cell) q = true; else if (c === sep) { rows.at(-1).push(cell); cell = ''; } else if (c === '\n') { rows.at(-1).push(cell.replace(/\r$/, '')); cell = ''; rows.push([]); } else cell += c; }
    rows.at(-1).push(cell); return rows;
  }
  async function readFile(f) {
    if (/\.xls$/i.test(f.name)) throw new Error('This is an old Excel file. Save it as .xlsx and choose it again');
    if (f.size > 10485760) throw new Error('This file is larger than 10 MB');
    const rows = /\.xlsx$/i.test(f.name) ? (await window.vxXlsx.read(f)).map(r => r.cells) : csv(await f.text()), clean = rows.map(r => Array.from(r, c => String(c ?? '').trim())).filter(r => r.some(Boolean));
    if (clean.length < 2) throw new Error('This file has no lines'); return clean;
  }
  const NAME = { day: /^(transaction |posting |book(ing)? |trans\.? |txn |value )?date$|^day$|date/i, text: /descr|narrat|detail|particular|remark|text|explanation/i, ref: /ref|cheque|check no|transaction id|txn id|receipt|ft ?no/i, inn: /credit|deposit|paid in|money in|^in$|^cr/i, out: /debit|withdraw|paid out|money out|^out$|^dr/i, amount: /^(transaction |txn )?amount/i, balance: /balance/i };
  function guess(rows) {
    for (let i = 0; i < Math.min(rows.length, 40); i++) {
      const find = k => rows[i].findIndex((c, n) => NAME[k].test(c) && !(k !== 'balance' && /balance/i.test(c)) && !(k === 'ref' && /date/i.test(c)) && n >= 0), m = {}; Object.keys(NAME).forEach(k => { m[k] = find(k); });
      if (m.day >= 0 && (m.amount >= 0 || m.inn >= 0 || m.out >= 0)) { if (m.inn >= 0 || m.out >= 0) m.amount = -1; return { head: i, ...m }; }
    }
    return { head: 0, day: 0, text: 1, ref: -1, inn: -1, out: -1, amount: -1, balance: -1 };
  }
  // Lines with a day and an amount. What has a day but no readable amount is reported and not skipped quietly.
  function toLines(rows, m, order) {
    const at = (r, k) => m[k] >= 0 ? r[m[k]] ?? '' : '', lines = [], bad = [];
    rows.slice(m.head + 1).forEach((r, i) => {
      const d = readDay(at(r, 'day'), order), v = m.amount >= 0 ? readMoney(at(r, 'amount')) : (a => a)(Math.abs(readMoney(at(r, 'inn'))) - Math.abs(readMoney(at(r, 'out')))), n = m.head + 2 + i;
      if (!d) { if (at(r, 'day') && (Number.isNaN(v) || v)) bad.push(`Line ${n}: the day "${at(r, 'day')}" cannot be read`); return; }
      if (Number.isNaN(v)) return bad.push(`Line ${n}: the amount cannot be read`); if (!v) return;
      const b = m.balance >= 0 ? readMoney(at(r, 'balance')) : NaN; lines.push({ day: d, text: at(r, 'text'), ref: at(r, 'ref'), amount: Math.round(v * 100) / 100, balance: Number.isNaN(b) || !at(r, 'balance') ? null : b });
    });
    // Some banks write the newest line first.
    if (lines.length > 1 && lines[0].day > lines.at(-1).day) lines.reverse(); return { lines, bad };
  }
  K.bankFile = { readDay, readMoney, csv, guess, toLines };

  function add(d) {
    let rows = null, map = null, lines = [], file = '';
    const w = dialog('Add a bank statement', `<div class="as-form"><label>Bank or wallet<select class="pay-input" name="channel">${opts(d.channels.map(c => [c, c === 'Bank Transfer' ? 'Bank account' : c]))}</select></label><label>Account of<select class="pay-input" name="branch">${opts([...(d.all ? [['', 'All branches together']] : []), ...d.branches.map(b => [b.id, b.name])])}</select></label>
      <label class="full">File of the bank<input class="pay-input" name="file" type="file" accept=".xlsx,.csv" required><small>Excel (.xlsx) or CSV, as you download it from the bank.</small></label></div><div data-more hidden><div class="as-form" data-map style="margin-top:14px"></div><div class="bk-map" data-see style="margin-top:12px"></div><p class="as-err" data-bad hidden style="margin-top:10px"></p>
      <div class="as-form" style="margin-top:14px"><label>First day<input class="pay-input" name="from" type="date" max="${d.today}"></label><label>Last day<input class="pay-input" name="to" type="date" max="${d.today}"></label><label>Balance at the start (ETB)<input class="pay-input" name="opening" type="number" step="0.01"></label><label>Balance at the end (ETB)<input class="pay-input" name="closing" type="number" step="0.01"></label></div><p role="status" data-sum style="margin:12px 0"></p></div>`, {
      save: 'Compare with the ledger', onSave: async () => {
        if (!rows) throw new Error('Choose the file of the bank'); if (!lines.length) throw new Error('No line with a day and an amount was found. Check the columns'); const E = w.querySelector('form').elements;
        if (toLines(rows, map, E.order.value).bad.length) throw new Error('Some lines cannot be read. Check the columns, or correct the file');
        const r = await rpc('add_bank_statement', { p: { channel: E.channel.value, branch: E.branch.value, from: E.from.value, to: E.to.value, opening: E.opening.value, closing: E.closing.value, file, lines: lines.map(({ day, text, ref, amount }) => ({ day, text, ref, amount })) } });
        again(); K.finished('Statement compared', [`${num(r.matched)} of ${num(r.lines)} lines were matched by the system.`], { more: ['Open it', () => work(r.id)] });
      }
    });
    w.classList.add('ms-dialog'); const q = s => w.querySelector(s), E = w.querySelector('form').elements, last = () => d.rows.filter(s => s.channel === E.channel.value && (E.branch.value ? s.branch === d.branches.find(b => b.id === E.branch.value)?.name : s.branch === 'All branches')).sort((a, b) => a.to < b.to ? 1 : -1)[0];
    const sum = () => { const t = lines.reduce((s, l) => s + cents(l.amount), 0), o = cents(E.opening.value || 0), z = cents(E.closing.value || 0), off = o + t - z; q('[data-sum]').innerHTML = `${num(lines.length)} lines. In <b>${etb(lines.filter(l => l.amount > 0).reduce((s, l) => s + l.amount, 0))}</b>, out <b>${etb(-lines.filter(l => l.amount < 0).reduce((s, l) => s + l.amount, 0))}</b>. ${off ? pill(`Does not add up: ${money(Math.abs(off) / 100)}`, 'bad') : pill('Adds up', 'ok')}`; };
    const draw = first => {
      const r = toLines(rows, map, E.order?.value || 'dmy'); lines = r.lines; const b = q('[data-bad]'); b.hidden = !r.bad.length; b.textContent = r.bad.slice(0, 3).join('. ') + (r.bad.length > 3 ? `. And ${r.bad.length - 3} more` : '');
      q('[data-see]').innerHTML = grid(['Day', 'Text', 'Reference', 'Amount (ETB)'], lines.slice(0, 6).map(l => `<tr><td>${day(l.day)}</td><td>${esc(l.text)}</td><td>${esc(l.ref)}</td><td class="ld-r">${money(l.amount)}</td></tr>`), 'No lines found with these columns.');
      if (first && lines.length) { const p = last(), f = lines[0], z = lines.at(-1), next = p && new Date(Date.parse(p.to) + 864e5).toISOString().slice(0, 10); E.from.value = next && next <= f.day ? next : f.day; E.to.value = z.day; E.opening.value = p ? p.closing : f.balance != null ? (cents(f.balance) - cents(f.amount)) / 100 : ''; E.closing.value = z.balance ?? ''; } sum();
    };
    const columns = () => {
      const cols = rows[map.head].map((c, i) => [i, c || `Column ${i + 1}`]), sel = (k, l, none) => `<label>${l}<select class="pay-input" data-col="${k}">${opts([...(none ? [[-1, none]] : []), ...cols], map[k])}</select></label>`;
      q('[data-map]').innerHTML = sel('day', 'Column with the day') + `<label>How the days are written<select class="pay-input" name="order">${opts([['dmy', 'Day first: 31/12/2026'], ['mdy', 'Month first: 12/31/2026']])}</select></label>` + sel('text', 'Column with the text', 'None') + sel('ref', 'Column with the reference', 'None') + sel('inn', 'Money in (credit)', 'None') + sel('out', 'Money out (debit)', 'None') + sel('amount', 'Or one column with + and -', 'None') + sel('balance', 'Column with the balance', 'None');
    };
    w.addEventListener('change', async e => {
      const t = e.target;
      if (t.name === 'file') { rows = null; q('[data-more]').hidden = true; const er = w.querySelector('.as-err'); er.hidden = true; try { const f = t.files[0]; if (!f) return; rows = await readFile(f); file = f.name; map = guess(rows); columns(); q('[data-more]').hidden = false; draw(true); } catch (x) { er.textContent = x.message; er.hidden = false; } }
      if (t.dataset.col && rows) { map[t.dataset.col] = Number(t.value); if (t.dataset.col === 'amount' && map.amount >= 0) { map.inn = map.out = -1; const o = E.order.value; columns(); E.order.value = o; } draw(true); } if (t.name === 'order' || (['channel', 'branch'].includes(t.name) && rows)) draw(true);
    });
    w.addEventListener('input', e => { if (['opening', 'closing'].includes(e.target.name)) sum(); });
  }

  /* ================= the bank next to the ledger ================= */
  const BST = { Open: ['In work', 'wait'], Waiting: ['Waits for approval', 'review'], Completed: ['Checked', 'ok'] }, amt = v => `<strong class="${v < 0 ? 'out' : ''}">${money(v)}</strong>`, name = c => c === 'Bank Transfer' ? 'Bank account' : c;
  let shown = null;
  const work = id => { shown = id; window.navTo('financeView'); window.openFinTab('bank'); };
  async function statement(box) {
    const s = await rpc('bank_statement', { p_id: shown }), f = s.figures, open = Number(f.bank_n) + Number(f.book_n);
    const bankRow = l => `<label class="bk-row${s.work ? '' : ' off'}">${s.work ? `<input type="checkbox" data-line="${l.id}" data-v="${l.amount}">` : '<span></span>'}<span><b>${esc(l.text || 'No text')}</b><small>${day(l.day)}${l.ref ? `, ${esc(l.ref)}` : ''}${l.old ? ', from an earlier statement' : ''}</small></span>${amt(l.amount)}</label>`;
    const bookRow = k => `<label class="bk-row${s.work ? '' : ' off'}">${s.work ? `<input type="checkbox" data-book="${esc(k.key)}" data-v="${k.amount}">` : '<span></span>'}<span><b>${esc(k.text || '')}</b><small>${day(k.day)}, ${esc(k.ref)}${k.paper ? `, paper ${esc(k.paper)}` : ''}${s.branch_id ? '' : `, ${esc(k.branch)}`}</small></span>${amt(k.amount)}</label>`;
    const side = l => l.map(x => `${esc(x.text || x.ref)}<div class="as-sub">${day(x.day)}${x.ref ? `, ${esc(x.ref)}` : ''}, ${money(x.amount)}</div>`).join('');
    box.innerHTML = `<div class="as-row" style="margin-bottom:12px"><button type="button" class="as-btn alt sm" data-do="list">Back to all statements</button></div>`
      + K.card(`${name(s.channel)}, ${s.number}`, `${s.branch}. ${day(s.from)} to ${day(s.to)}${s.file ? `. File ${s.file}` : ''}`, K.tiles([['Balance at the bank', etb(f.bank), `On ${day(s.to)}`], ['Balance in the ledger', etb(f.book), `On ${day(s.to)}`], ['Difference', etb(f.difference), Number(f.difference) ? 'Explained below' : 'Equal'], ['Matched lines', `${num(f.done)} of ${num(f.lines)}`, open ? `${num(open)} still open` : 'Nothing open']])
        + `<div style="margin-top:14px">${grid(['What explains the difference', 'Amount (ETB)'], [['Only at the bank: record it in Vertex', f.bank_only], ['Only in the ledger: not at the bank yet, or a mistake', -f.book_only], ...(Number(f.start) ? [['Difference from before the first statement', f.start]] : [])].map(r => `<tr><td>${r[0]}</td><td class="ld-r">${money(r[1])}</td></tr>`).concat(`<tr><td><b>Together</b></td><td class="ld-r"><b>${money(f.difference)}</b></td></tr>`), '')}</div>`
        + (s.review_note ? `<p class="${s.status === 'Open' ? 'as-err' : 'as-sub'}" style="margin-top:12px">${esc(s.reviewer || '')}: ${esc(s.review_note)}</p>` : '') + (s.note ? `<p class="as-sub" style="margin-top:12px"><b>Note:</b> ${esc(s.note)}</p>` : '')
        + `<div class="as-row" style="margin-top:14px">${s.work ? '<button type="button" class="as-btn sm" data-do="send">Send for approval</button><button type="button" class="as-btn alt sm" data-do="auto">Match again</button><button type="button" class="as-btn alt sm" data-do="drop">Delete this statement</button>' : ''}${s.can && !s.own ? '<button type="button" class="as-btn sm" data-do="yes">Approve</button><button type="button" class="as-btn alt sm" data-do="no">Send back</button>' : s.status === 'Waiting' && s.mine ? '<button type="button" class="as-btn alt sm" data-do="no">Take back</button>' : ''}<button type="button" class="as-btn alt sm" data-do="csv">Export what is open</button></div>${s.can && s.own ? '<p class="as-sub" style="margin-top:8px">You made this bank check, so another person must approve it.</p>' : ''}`)
      + `<section class="dash-card ld-card"><div class="dash-card-header"><div><h3 class="dash-card-title">Still open</h3><p class="dash-card-sub">${s.work ? 'Mark what belongs together on both sides, then press Match. The amounts must be equal.' : 'What was not matched.'}</p></div></div><div class="bk-two"><div><h4 style="margin:0 0 8px">Only at the bank (${s.bank.length})</h4><div class="bk-list">${s.bank.map(bankRow).join('') || '<p class="as-empty">Nothing.</p>'}</div></div><div><h4 style="margin:0 0 8px">Only in the ledger (${s.book.length})</h4><div class="bk-list">${s.book.map(bookRow).join('') || '<p class="as-empty">Nothing.</p>'}</div></div></div>${s.work && open ? '<div class="bk-bar"><span role="status" data-sum>Nothing marked.</span><button type="button" class="as-btn sm" data-do="match" disabled>Match</button><button type="button" class="as-btn alt sm" data-do="entry" disabled>Write a ledger entry for it</button></div>' : ''}</section>`
      + K.card('Matched', s.matches.length >= 500 ? 'The latest 500' : '', grid(['At the bank', 'In the ledger', 'Found by', ''], s.matches.map(m => `<tr><td>${side(m.bank) || 'Nothing'}</td><td>${side(m.book) || 'Nothing'}</td><td>${esc(m.how)}${m.how === 'By hand' && m.by ? `<div class="as-sub">${esc(m.by)}</div>` : ''}</td><td>${s.work ? `<button type="button" class="as-btn alt sm" data-undo="${m.id}">Undo</button>` : ''}</td></tr>`), 'Nothing is matched yet.'));
    const on = k => [...box.querySelectorAll(`[data-${k}]:checked`)], total = l => l.reduce((t, x) => t + cents(x.dataset.v), 0);
    box.onchange = () => {
      const a = on('line'), b = on('book'), x = total(a), y = total(b), bar = box.querySelector('.bk-bar'); if (!bar) return;
      bar.querySelector('[data-sum]').innerHTML = a.length + b.length ? `Bank <b>${money(x / 100)}</b>, ledger <b>${money(y / 100)}</b>. ${x === y ? pill('Equal', 'ok') : pill(`${money(Math.abs(x - y) / 100)} different`, 'wait')}` : 'Nothing marked.';
      bar.querySelector('[data-do=match]').disabled = !(a.length + b.length > 1 && x === y); bar.querySelector('[data-do=entry]').disabled = !(a.length === 1 && !b.length);
    };
    const run = async (p, msg) => { try { await p; if (msg) say(msg); again(); } catch (e) { say(e.message, true); } };
    box.onclick = async e => {
      const u = e.target.closest('[data-undo]'), b = e.target.closest('[data-do]'); if (u) return run(rpc('unmatch_bank', { p_id: s.id, p_match: u.dataset.undo }), 'Match undone'); if (!b) return;
      ({
        list: () => { shown = null; again(); }, match: () => run(rpc('match_bank', { p_id: s.id, p_lines: on('line').map(x => x.dataset.line), p_books: on('book').map(x => x.dataset.book) }), 'Matched'),
        auto: async () => { try { const n = await rpc('rematch_bank', { p_id: s.id }); say(n ? `${n} more matched` : 'Nothing more was found'); again(); } catch (x) { say(x.message, true); } },
        send: () => dialog('Send for approval', `<p>${open || Number(f.start) ? `${num(open)} still open. The difference is <b>${etb(f.difference)}</b>.` : 'Everything is matched.'}</p><div class="as-form"><label class="full">Note${open || Number(f.start) ? '' : ' (optional)'}<textarea class="pay-input" name="note" rows="3" maxlength="500" ${open || Number(f.start) ? 'required minlength="5"' : ''}></textarea>${open || Number(f.start) ? '<small>Write what explains what is still open.</small>' : ''}</label></div>`, { save: 'Send', onSave: async (_, d) => { await rpc('send_bank_statement', { p_id: s.id, p_note: d.get('note') || null }); say('Sent for approval'); again(); } }),
        yes: async () => { if (await K.sure('Approve this bank check?', { list: [['Statement', s.number], ['Balance at the bank', etb(f.bank)], ['Balance in the ledger', etb(f.book)], ['Difference', etb(f.difference)]], text: 'After this nothing can be matched differently in it.', yes: 'Approve', run: () => rpc('review_bank_statement', { p_id: s.id, p_yes: true }) })) { say('Bank check approved'); again(); } },
        no: () => ask(s.can && !s.own ? 'Send the bank check back' : 'Take the bank check back', s.can && !s.own ? 'Send back' : 'Take back', n => rpc('review_bank_statement', { p_id: s.id, p_yes: false, p_note: n })),
        drop: async () => { if (await K.sure('Delete this statement?', { list: [['Statement', s.number], ['Lines', num(f.lines)]], text: 'The lines and the matches are removed. The ledger does not change. You can add the file again.', yes: 'Delete', red: true, run: () => rpc('drop_bank_statement', { p_id: s.id }) })) { shown = null; say('Statement deleted'); again(); } },
        csv: () => K.download(`open-${s.number}`, ['Side', 'Day', 'Text', 'Reference', 'Amount'], [...s.bank.map(l => ['Bank', l.day, l.text, l.ref, l.amount]), ...s.book.map(k => ['Ledger', k.day, k.text, k.ref, k.amount])]),
        // A bank charge or bank interest is not in Vertex yet: the entry starts with the bank line.
        entry: async () => { const l = s.bank.find(x => x.id === on('line')[0].dataset.line), d = await rpc('entry_page').catch(x => say(x.message, true)); if (!d) return; const v = Math.abs(l.amount).toFixed(2), into = l.amount > 0; write(d, { branch: s.branch_id, day: l.day, paper: (l.ref || s.number).slice(0, 60), reason: `${into ? 'Money received' : 'Money taken'} at the bank: ${l.text}`.slice(0, 300), lines: [{ head: s.channel, side: into ? 'Debit' : 'Credit', amount: v }, { head: into ? 'Interest received from banks' : 'Bank charges', side: into ? 'Credit' : 'Debit', amount: v }] }); }
      })[b.dataset.do]();
    };
  }
  K.bankCheck = async box => {
    if (shown) { try { return await statement(box); } catch (e) { shown = null; say(e.message, true); } }
    const d = await rpc('bank_page');
    box.innerHTML = (d.books?.length ? K.card('Balances in the ledger', 'Compare them with the bank at least once a month.', grid(['Bank or wallet', 'Balance now (ETB)', 'Checked up to'], d.books.map(b => `<tr><td><b>${esc(name(b.channel))}</b></td><td class="ld-r">${money(b.balance)}</td><td>${b.checked ? day(b.checked) : pill('Never checked', 'wait')}</td></tr>`), '')) : '')
      + K.card('Bank statements', 'Add the file of the bank. The system finds the same payments in the ledger and shows what is missing on either side.', grid(['Statement', 'Account of', 'At the bank (ETB)', 'In the ledger (ETB)', 'Open', 'Status', ''], d.rows.map(s => `<tr><td><b>${esc(name(s.channel))}</b><div class="as-sub">${esc(s.number)}, ${day(s.from)} to ${day(s.to)}</div></td><td>${esc(s.branch)}</td><td class="ld-r">${money(s.figures.bank)}</td><td class="ld-r">${money(s.figures.book)}</td><td>${num(Number(s.figures.bank_n) + Number(s.figures.book_n))}</td><td>${pill(...BST[s.status])}</td><td><button type="button" class="as-btn${s.can || s.work ? '' : ' alt'} sm" data-open="${s.id}">${s.can ? 'Decide' : s.work ? 'Continue' : 'Open'}</button></td></tr>`), 'No bank statement yet.'), d.can ? '<button type="button" class="as-btn" data-add>Add a statement</button>' : '');
    box.onclick = e => { const o = e.target.closest('[data-open]'); if (o) { shown = o.dataset.open; again(); } if (e.target.closest('[data-add]')) add(d); };
  };
})();
