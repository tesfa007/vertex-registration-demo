// Reports > Daily Reports: the report the system makes for each person every day, its approval, and the week, month,
// quarter and year added up from the approved ones (daily_reports_page, daily_report, submit_daily_report,
// decide_daily_report, report_book). Leaders send the same for a branch or a department (unit_report, submit_unit_report,
// decide_unit_report). Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !K.card) return;
  const { esc, rpc, say, dialog, pill, card, tiles, opts, act, download, isSuper } = K;
  const money = n => Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), num = n => Number(n || 0).toLocaleString('en-US');
  const fmt = (v, o) => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', ...o });
  const day = v => fmt(v, { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' }), short = v => fmt(v, { day: 'numeric', month: 'short', year: 'numeric' }), month = v => fmt(v, { month: 'long', year: 'numeric' });
  const time = v => new Date(v).toLocaleTimeString('en-GB', { timeZone: 'Africa/Addis_Ababa', hour: '2-digit', minute: '2-digit' }), move = (v, n) => new Date(Date.parse(v) + n * 864e5).toISOString().slice(0, 10);
  const moment = v => v ? new Date(v).toLocaleString('en-GB', { timeZone: 'Africa/Addis_Ababa', day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' }) : '';
  const DEPT = { finance_officer: 'Finance', loan_officer: 'Loans', customer_service_officer: 'Customer Service', staff_officer: 'Front Office', branch_manager: 'Branch Management', auditor: 'Audit', branch_admin: 'Branch Administration', super_admin: 'Administration' };
  const dept = (d, unit) => unit || DEPT[d] || K.roleName(d);
  const STATUS = { Draft: ['Not submitted', 'wait'], Submitted: ['Waiting for approval', 'review'], Approved: ['Approved', 'ok'], Returned: ['Sent back', 'bad'] };
  const KIND = [['day', 'Day'], ['week', 'Week'], ['month', 'Month'], ['quarter', 'Quarter'], ['year', 'Year']];
  // Every line of a report, in the order it is shown.
  const LINES = [
    ['Cash', [['cash_in', 'Cash received'], ['cash_out', 'Cash paid out']]],
    ['Transactions entered', [['tx_deposit', 'Deposits'], ['tx_withdrawal', 'Withdrawals'], ['tx_transfer', 'Transfers'], ['tx_share_purchase', 'Share purchases'], ['tx_share_refund', 'Share refunds'], ['tx_loan_disbursement', 'Loans paid out'], ['tx_loan_repayment', 'Loan repayments'], ['tx_loan_interest', 'Loan interest and penalty'], ['tx_fee', 'Fees'], ['tx_savings_interest', 'Savings interest'], ['tx_dividend', 'Dividends'], ['tx_reversal', 'Reversals'], ['tx_wait', 'Not yet approved that day'], ['tx_refused', 'Refused']]],
    ['Work of other people decided', [['ok_tx', 'Transactions approved'], ['no_tx', 'Transactions refused'], ['ok_member', 'Members verified'], ['no_member', 'Members refused'], ['ok_account', 'Accounts approved'], ['ok_share', 'Share requests approved'], ['vote', 'Committee votes'], ['ok_loan', 'Loans approved'], ['no_loan', 'Loans refused'], ['app_payment', 'Payments from the app checked'], ['ticket', 'Tickets audited']]],
    ['New records', [['new_member', 'New members'], ['new_account', 'New accounts'], ['new_share', 'Share requests'], ['new_loan', 'Loan applications'], ['late_step', 'Steps for late loans'], ['other', 'Other records added or changed']]]
  ];
  const LABEL = Object.fromEntries(LINES.flatMap(g => g[1])), ENTERED = LINES[1][1].map(x => x[0]).filter(k => !/wait|refused/.test(k)), DECIDED = LINES[2][1].map(x => x[0]);
  const ui = { kind: 'day', at: null, branch: '' };
  const again = () => { window.vxRefreshBadges?.(); window.renderAllFinanceModules(); };

  const table = (cols, list) => `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${cols.map(([l, r]) => `<th${r ? ' class="ld-r"' : ''}>${l}</th>`).join('')}</tr></thead><tbody>${list.map(r => `<tr>${r.map((c, i) => `<td${cols[i][1] ? ' class="ld-r"' : ''}>${c}</td>`).join('')}</tr>`).join('')}</tbody></table></div>`;
  // Adds up lines of many reports: {key: {n, a}}.
  const add = lists => { const t = {}; lists.flat().forEach(x => { const y = t[x.k] ||= { n: 0, a: null }; y.n += Number(x.n); if (x.a !== null) y.a = (y.a || 0) + Number(x.a); }); return t; };
  const count = (t, keys) => keys.reduce((s, k) => s + (t[k]?.n || 0), 0);
  const lines = t => { const list = LINES.map(([g, l]) => [g, l.filter(([k]) => t[k])]).filter(g => g[1].length);
    return list.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>What</th><th class="ld-r">Number</th><th class="ld-r">Amount (ETB)</th></tr></thead>${list.map(([g, l]) => `<tbody><tr class="dr-group"><th colspan="3" scope="colgroup">${g}</th></tr>${l.map(([k, label]) => `<tr><td>${label}</td><td class="ld-r">${num(t[k].n)}</td><td class="ld-r">${t[k].a === null ? '' : money(t[k].a)}</td></tr>`).join('')}</tbody>`).join('')}</table></div>` : '<p class="as-sub">No work was recorded.</p>'; };
  const period = (kind, a, b) => {
    if (kind === 'day') return day(a); if (kind === 'month') return month(a);
    if (kind === 'week') return a.slice(0, 7) === b.slice(0, 7) ? `${Number(a.slice(8))} to ${short(b)}` : `${fmt(a, { day: 'numeric', month: 'short', ...(a.slice(0, 4) === b.slice(0, 4) ? {} : { year: 'numeric' }) })} to ${short(b)}`;
    if (kind === 'year' && a.slice(5) === '01-01') return a.slice(0, 4);
    return `${fmt(a, { month: 'short', ...(a.slice(0, 4) === b.slice(0, 4) ? {} : { year: 'numeric' }) })} to ${fmt(b, { month: 'short', year: 'numeric' })}`;
  };

  /* ---------- one report: read, submit, approve ---------- */
  const actName = e => e.type ? (e.key === 'tx' ? '' : 'Decided: ') + ({ fee: 'Fee', transfer: 'Transfer', reversal: 'Reversal' }[e.type] || (LABEL['tx_' + e.type] || e.type).replace(/s$/, '')) : e.action;
  async function open(id) {
    let r; try { r = await rpc('daily_report', { p_id: id }); } catch (x) { return say(x.message, true); }
    const kv = [['Person', esc(r.name)], ['Department', esc(dept(r.department, r.unit))], ['Branch', esc(r.branch)], ['Status', pill(...STATUS[r.status])], ...(r.submitted_at ? [['Submitted', moment(r.submitted_at)]] : []), ...(r.reviewer ? [[r.status === 'Approved' ? 'Approved by' : 'Checked by', esc(r.reviewer)]] : [])];
    const form = r.can_submit ? `<label class="full">Note for the checker<textarea class="pay-input" name="note" rows="3" maxlength="1000">${esc(r.note || '')}</textarea><small>Not needed. For example what is still open, or why something is different today.</small></label>`
      : r.can_check ? `<label class="full">Decision<select class="pay-input" name="d" required><option value="">Choose</option><option value="yes">Approve and register</option><option value="no">Send back for correction</option></select></label><label class="full">Note<textarea class="pay-input" name="note" rows="2" maxlength="300"></textarea><small>Needed when you send it back</small></label>` : '';
    dialog(`Daily report, ${day(r.day)}`, `<div class="as-kv dr-kv">${kv.map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div>
      ${r.review_note ? `<div class="gu-box" style="margin-bottom:12px"><b>${r.status === 'Approved' ? 'Note of the checker' : 'To correct'}</b><br>${esc(r.review_note)}</div>` : ''}${!r.can_submit && r.note ? `<div class="gu-box" style="margin-bottom:12px"><b>Note of ${esc(r.name)}</b><br>${esc(r.note)}</div>` : ''}
      ${lines(add([r.figures]))}
      ${r.entries.length ? `<details class="as-acc" style="margin-top:12px"><summary>See every action (${r.entries.length}${r.entries.length === 200 ? ', the latest' : ''})</summary><div>${table([['Time'], ['Action'], ['Reference'], ['Amount (ETB)', 1]], r.entries.map(e => [esc(time(e.at)), `${esc(actName(e))}${e.member ? `<br><small>${esc(e.member)}</small>` : ''}`, esc(e.reference || ''), e.amount === null ? '' : money(e.amount) + (e.key === 'tx' && e.status !== 'Completed' ? `<br><small>${e.status === 'Pending' ? 'waiting' : 'refused'}</small>` : '')]))}</div></details>` : ''}
      ${form ? `<div class="as-form" style="margin-top:14px">${form}</div>` : ''}`, !form ? {} : {
      save: r.can_submit ? 'Submit report' : 'Save decision', onSave: async (_, f) => {
        if (r.can_submit) { await rpc('submit_daily_report', { p_id: r.id, p_note: f.get('note') }); again(); return K.finished('Report submitted', [`Your report of ${short(r.day)} waits for approval. You get a message when it is approved or sent back.`]); }
        const yes = f.get('d') === 'yes'; await rpc('decide_daily_report', { p_id: r.id, p_yes: yes, p_note: f.get('note'), p_seen: r.seen }); again();
        K.finished(yes ? 'Report approved' : 'Report sent back', [yes ? `The report of ${r.name} for ${short(r.day)} is registered and counts in the week, month, quarter and year.` : `${r.name} gets a message with your note.`], { no: !yes });
      }
    });
  }

  /* ---------- the report of a branch or a department ---------- */
  const unitName = u => u.unit === 'branch' ? u.name + ' branch' : u.name, inIt = u => `${num(u.counted)} of ${num(u.people)} staff reports approved`;
  async function openUnit(id) {
    let r; try { r = await rpc('unit_report', { p_id: id }); } catch (x) { return say(x.message, true); }
    const missing = r.staff.filter(p => p.status !== 'Approved'), kv = [[r.unit === 'branch' ? 'Branch' : 'Department', esc(r.name)], ...(r.branch ? [['Staff of', esc(r.branch)]] : []), ['In this report', inIt(r)], ['Status', pill(...STATUS[r.status])], ...(r.sender ? [['Sent by', `${esc(r.sender)}<br><small>${esc(moment(r.submitted_at))}</small>`]] : []), ...(r.reviewer ? [[r.status === 'Approved' ? 'Approved by' : 'Checked by', esc(r.reviewer)]] : [])];
    const form = r.can_submit ? `<label class="full">Note for the checker<textarea class="pay-input" name="note" rows="3" maxlength="1000">${esc(r.note || '')}</textarea><small>${missing.length ? 'Needed while a staff report is missing: write why.' : 'Not needed. For example what happened in the branch today.'}</small></label>`
      : r.can_check ? `<label class="full">Decision<select class="pay-input" name="d" required><option value="">Choose</option><option value="yes">Approve and register</option><option value="no">Send back for correction</option></select></label><label class="full">Note<textarea class="pay-input" name="note" rows="2" maxlength="300"></textarea><small>Needed when you send it back</small></label>` : '';
    const d = dialog(`Daily report of ${unitName(r)}, ${day(r.day)}`, `<div class="as-kv dr-kv">${kv.map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div>
      ${r.review_note ? `<div class="gu-box" style="margin-bottom:12px"><b>${r.status === 'Approved' ? 'Note of the checker' : 'To correct'}</b><br>${esc(r.review_note)}</div>` : ''}${!r.can_submit && r.note ? `<div class="gu-box" style="margin-bottom:12px"><b>Note of ${esc(r.sender || 'the leader')}</b><br>${esc(r.note)}</div>` : ''}
      <h4 class="dr-h">Staff</h4>${table([['Person'], ['Daily report'], ['']], r.staff.map(p => [`<b>${esc(p.name)}</b><br><small>${esc(dept(p.department, p.unit))}</small>`, pill(...STATUS[p.status]), `<button type="button" class="as-btn sm${p.can_check ? '' : ' alt'}" data-staff="${p.id}">${p.can_check ? 'Check' : 'Open'}</button>`]))}
      <h4 class="dr-h">Added up from the approved reports</h4>${r.counted ? lines(add([r.figures])) : '<p class="as-sub">No staff report is approved yet.</p>'}
      ${form ? `<div class="as-form" style="margin-top:14px">${form}</div>` : ''}`, !form ? {} : {
      save: r.can_submit ? 'Send report' : 'Save decision', onSave: async (_, f) => {
        if (r.can_submit) { await rpc('submit_unit_report', { p_id: r.id, p_note: f.get('note') }); again(); return K.finished('Report sent', [`The report of ${unitName(r)} for ${short(r.day)} waits for approval. You get a message when it is approved or sent back.`]); }
        const yes = f.get('d') === 'yes'; await rpc('decide_unit_report', { p_id: r.id, p_yes: yes, p_note: f.get('note'), p_seen: r.seen }); again();
        K.finished(yes ? 'Report approved' : 'Report sent back', [yes ? `The report of ${unitName(r)} for ${short(r.day)} is registered.` : 'The leader gets a message with your note.'], { no: !yes });
      }
    });
    d.addEventListener('click', e => { const b = e.target.closest('[data-staff]'); if (b) { d.close(); open(b.dataset.staff); } });
  }

  /* ---------- registered reports ---------- */
  function book(b, d) {
    const total = add(b.people.map(p => p.lines)), n = b.people.reduce((s, p) => s + p.reports, 0), ok = b.people.reduce((s, p) => s + p.approved, 0), wait = b.people.reduce((s, p) => s + p.waiting, 0), branches = new Set(b.people.map(p => p.branch)).size > 1;
    const cells = (p, t) => [num(count(t, ENTERED)), money(t.cash_in?.a), money(t.cash_out?.a), num(count(t, DECIDED))], HEAD = [['Entries', 1], ['Cash received (ETB)', 1], ['Cash paid out (ETB)', 1], ['Decisions', 1]];
    const state = p => p.reports === p.approved ? pill(p.reports === 1 ? 'Approved' : `${num(p.reports)} approved`, 'ok') : pill(`${num(p.approved)} of ${num(p.reports)} approved`, 'wait');
    // One block for each department, with its people below it.
    const groups = []; b.people.forEach((p, i) => { const key = (branches ? p.branch + ', ' : '') + dept(p.department, p.unit); let g = groups.find(x => x.key === key); if (!g) groups.push(g = { key, list: [] }); g.list.push([p, i]); });
    const span = b.kind === 'day' ? 'day' : b.kind, controls = `<div class="as-tools dr-tools"><div class="ld-seg" role="group" aria-label="Period">${KIND.map(([k, l]) => `<button type="button" data-kind="${k}" aria-pressed="${k === b.kind}">${l}</button>`).join('')}</div>
      <div class="dr-step"><button type="button" class="as-btn alt sm" data-go="${move(b.from, -1)}" aria-label="Earlier ${span}">&lsaquo;</button><b>${esc(period(b.kind, b.from, b.to))}</b><button type="button" class="as-btn alt sm" data-go="${move(b.to, 1)}" aria-label="Later ${span}" ${b.to >= d.today ? 'disabled' : ''}>&rsaquo;</button></div>
      ${d.branches.length > 1 ? `<select class="pay-input" data-branch aria-label="Branch">${opts(d.branches.map(x => [x.id, x.name]), ui.branch, 'All branches')}</select>` : ''}${n ? '<button type="button" class="as-btn alt" data-csv>Export CSV</button>' : ''}</div>`;
    const people = `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Department and person</th><th>Daily reports</th>${HEAD.map(h => `<th class="ld-r">${h[0]}</th>`).join('')}<th></th></tr></thead>${groups.map((g, gi) => { const t = add(g.list.map(([p]) => p.lines)), s = { reports: g.list.reduce((x, [p]) => x + p.reports, 0), approved: g.list.reduce((x, [p]) => x + p.approved, 0) };
      return `<tbody><tr class="dr-dept"><td><b>${esc(g.key)}</b></td><td>${state(s)}</td>${cells(s, t).map(c => `<td class="ld-r"><b>${c}</b></td>`).join('')}<td><button type="button" class="as-btn alt sm" data-dept="${gi}">Open</button></td></tr>
        ${g.list.map(([p, i]) => `<tr><td class="dr-in">${esc(p.name)}</td><td>${p.status ? pill(...STATUS[p.status]) : state(p)}</td>${cells(p, add([p.lines])).map(c => `<td class="ld-r">${c}</td>`).join('')}<td><button type="button" class="as-btn alt sm" data-person="${i}">Open</button></td></tr>`).join('')}</tbody>`; }).join('')}</table></div>`;
    const units = b.units.length ? `<h4 class="dr-h">Reports of branches and departments</h4>` + table([['Name'], [b.kind === 'day' ? 'Report' : 'Daily reports'], ...HEAD, ['']], b.units.map((x, i) => [`<b>${esc(x.name)}</b><br><small>${x.unit === 'branch' ? 'Branch' : 'Department, ' + esc(x.branch)}</small>`, x.status ? pill(...STATUS[x.status]) : state(x), ...cells(x, add([x.lines])), `<button type="button" class="as-btn alt sm" data-unit="${i}">Open</button>`])) : '';
    const html = card('Registered reports', 'Only approved daily reports are added up.', controls + (n ? tiles([['Daily reports approved', `${num(ok)} of ${num(n)}`, ok === n ? 'Complete' : [wait && `${num(wait)} waiting for approval`, n - ok - wait && `${num(n - ok - wait)} not submitted`].filter(Boolean).join(', ')], ['Entries', num(count(total, ENTERED)), 'Completed'], ['Cash received', 'ETB ' + money(total.cash_in?.a), ''], ['Cash paid out', 'ETB ' + money(total.cash_out?.a), '']]) + units + (units ? '<h4 class="dr-h">Staff</h4>' : '') + people
        + (b.parts.length > 1 ? `<h4 class="dr-h">${{ week: 'Day by day', month: 'Week by week', quarter: 'Month by month', year: 'Quarter by quarter' }[b.kind]}</h4>` + table([['Period'], ['Daily reports'], ...HEAD, ['']], b.parts.map(p => [esc(period(p.kind, p.from, p.to)), state(p), ...cells(p, add([p.lines])), `<button type="button" class="as-btn alt sm" data-part="${p.kind}|${p.from}">Open</button>`])) : '')
        + `<details class="as-acc" style="margin-top:14px"><summary>All figures added up</summary><div>${lines(total)}</div></details>` : `<p class="as-empty">There are no daily reports for this ${span} yet.</p>`));
    const show = (title, list) => dialog(`${title}, ${period(b.kind, b.from, b.to)}`, `<p class="as-sub" style="margin-bottom:12px">Added up from ${num(list.reduce((s, p) => s + p.approved, 0))} approved daily reports.</p>${lines(add(list.map(p => p.lines)))}`);
    const wire = (el, reload) => {
      el.onclick = e => {
        const t = e.target.closest('button'); if (!t) return;
        if (t.dataset.kind) { ui.kind = t.dataset.kind; ui.at = b.to > d.today ? d.today : b.kind === 'day' ? b.from : b.to; reload(); }
        else if (t.dataset.go) { ui.at = t.dataset.go; reload(); } else if (t.dataset.part) { [ui.kind, ui.at] = t.dataset.part.split('|'); reload(); }
        else if (t.dataset.unit) { const x = b.units[t.dataset.unit]; if (x.id) openUnit(x.id); else show(unitName(x), [x]); }
        else if (t.dataset.person) { const p = b.people[t.dataset.person]; if (p.id) open(p.id); else show(p.name, [p]); } else if (t.dataset.dept) { const g = groups[t.dataset.dept]; show(g.key, g.list.map(x => x[0])); }
        else if (t.hasAttribute('data-csv')) download(`report-${b.kind}-${b.from}`, ['From', 'To', 'Branch', 'Department', 'Person', 'Approved reports', 'All reports', 'Group', 'What', 'Number', 'Amount (ETB)'],
          b.people.flatMap(p => { const s = add([p.lines]), base = [b.from, b.to, p.branch, dept(p.department, p.unit), p.name, p.approved, p.reports], l = LINES.flatMap(([g, list]) => list.filter(([k]) => s[k]).map(([k, label]) => [...base, g, label, s[k].n, s[k].a ?? ''])); return l.length ? l : [[...base, '', '', '', '']]; }));
      };
      el.onchange = e => { if (e.target.matches('[data-branch]')) { ui.branch = e.target.value; reload(); } };
    };
    return { html, wire };
  }

  window.vxDailyReports = async box => {
    const d = await rpc('daily_reports_page'), s = d.settings, todo = d.mine.filter(r => r.status === 'Draft' || r.status === 'Returned'), rest = d.mine.filter(r => !todo.includes(r));
    ui.at ||= d.today; if (ui.branch && !d.branches.some(b => b.id === ui.branch)) ui.branch = '';
    const today = d.has_today ? '' : s.on ? `<div class="dr-line"><span>Today's report is made at <b>${esc(s.time)}</b>. You get a notification.</span><button type="button" class="as-btn alt sm" data-make>Make it now</button></div>` : '<p class="as-sub">Daily reports are switched off by a Super Admin.</p>';
    box.innerHTML = card('My daily report', 'The system writes down what you entered and decided. Check it, add a note and submit it.',
        todo.map(r => `<div class="dr-line"><span><b>${esc(day(r.day))}</b> ${pill(...STATUS[r.status])}${r.status === 'Returned' ? `<br><small>${esc(r.review_note)}</small>` : ''}</span><button type="button" class="as-btn sm" data-open="${r.id}">Check and submit</button></div>`).join('') + today
        + (rest.length ? `<details class="as-acc" style="margin-top:12px"><summary>My last reports</summary><div>${table([['Day'], ['Status'], ['']], rest.map(r => [esc(day(r.day)), pill(...STATUS[r.status]), `<button type="button" class="as-btn alt sm" data-open="${r.id}">Open</button>`]))}</div></details>` : ''))
      + (d.leads || d.units.length ? card('Report of my branch or department', 'The approved reports of your staff are added up to one report. Check it and send it.', (!d.units.length && d.has_unit_today ? '<p class="as-sub">The report of today is sent.</p>' : '') + d.units.map(u => `<div class="dr-line"><span><b>${esc(unitName(u))}</b>, ${esc(day(u.day))} ${pill(...STATUS[u.status])}<br><small>${esc(inIt(u))}${u.status === 'Returned' ? '. ' + esc(u.review_note) : ''}</small></span><button type="button" class="as-btn sm" data-openunit="${u.id}">Check and send</button></div>`).join('')
        + (d.leads && s.on && !d.has_unit_today ? `<div class="dr-line"><span>The report of today is made at <b>${esc(s.time)}</b>, together with the reports of the staff.</span><button type="button" class="as-btn alt sm" data-makeunit>Make it now</button></div>` : '')) : '')
      + (d.waiting.length + d.units_waiting.length ? card('Waiting for your approval', 'Compare the figures and the note, then approve the report or send it back.', table([['Report of'], ['Day'], ['Submitted'], ['']], [...d.units_waiting.map(u => [`<b>${esc(unitName(u))}</b><br><small>${esc(u.sender || '')}, ${esc(inIt(u))}</small>`, esc(day(u.day)), esc(moment(u.submitted_at)), `<button type="button" class="as-btn sm" data-openunit="${u.id}">Check</button>`]), ...d.waiting.map(r => [`<b>${esc(r.name)}</b><br><small>${esc(dept(r.department, r.unit))}, ${esc(r.branch)}</small>`, esc(day(r.day)), esc(moment(r.submitted_at)), `<button type="button" class="as-btn sm" data-open="${r.id}">Check</button>`])])) : '')
      + '<div data-book><p class="as-empty">Loading</p></div>'
      + (isSuper() ? card('Settings', 'A Super Admin decides when the reports are made.', `<form class="as-form" data-set><label class="as-check full"><input type="checkbox" name="on" ${s.on ? 'checked' : ''}> <span>Make a daily report for each person</span></label><label>Time of the day<input class="pay-input" type="time" name="time" required value="${esc(s.time)}"><small>Ethiopian time. Work done later that day is added after midnight.</small></label>
        <label class="as-check full"><input type="checkbox" name="empty" ${s.empty ? 'checked' : ''}> <span>Also for staff who recorded nothing that day, when their branch is open</span></label><div class="full"><button class="as-btn">Save</button></div><p class="as-sub full" style="margin:0">Quarters and years follow the financial year, which is set in Finance, Closing. Departments, their leaders and staff are set up in Admin, Departments.</p></form>`) : '');
    const el = box.querySelector('[data-book]');
    let turn = 0;
    const load = async () => {
      const mine = ++turn;
      try { const b = await rpc('report_book', { p_kind: ui.kind, p_day: ui.at, p_branch: ui.branch || null }); if (mine !== turn) return; const v = book(b, d); el.innerHTML = v.html; v.wire(el, load); }
      catch (x) { if (mine === turn) el.innerHTML = card('Registered reports', '', `<p class="as-err" role="alert">${esc(x.message)}</p>`); }
    };
    box.onclick = async e => {
      const uo = e.target.closest('[data-openunit]'), um = e.target.closest('[data-makeunit]');
      if (uo) openUnit(uo.dataset.openunit);
      if (um) { um.disabled = true; try { if (await rpc('make_my_unit_reports')) say('The report of today is ready'); else say('The report of today is already made. It shows the approved staff reports as they are now'); again(); } catch (x) { say(x.message, true); um.disabled = false; } }
      const o = e.target.closest('[data-open]'), m = e.target.closest('[data-make]');
      if (o) open(o.dataset.open);
      if (m) { m.disabled = true; try { const id = await rpc('make_my_daily_report'); again(); open(id); } catch (x) { say(x.message, true); m.disabled = false; } }
    };
    const set = box.querySelector('[data-set]');
    if (set) set.onsubmit = async e => { e.preventDefault(); const f = new FormData(set); if (await act(() => rpc('save_daily_reports', { p: { on: f.has('on'), time: f.get('time'), empty: f.has('empty') } }), 'Settings saved')) again(); };
    await load();
  };
})();
