// Auditing > Money Laundering: payments the rules found, what staff checked, and the report to the authority. Two people for every report.
// The database finds the cases and checks every step (aml_page, aml_case, aml_act, save_aml_rule). The member is never told. Load after live-data.js and member-profile.js.
(function () {
  'use strict';
  const K = window.vxKit, pane = document.getElementById('auditPaneAml'); if (!K || !pane) return;
  const { esc, rpc, say, when, dialog, pill, opts, isSuper, can } = K;
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), day = v => v ? new Date(String(v).slice(0, 10) + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' }) : '';
  const grid = (cols, rows, none) => rows.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${cols.map(c => `<th${/ETB/.test(c) ? ' class="ld-r"' : ''}>${c}</th>`).join('')}</tr></thead><tbody>${rows.join('')}</tbody></table></div>` : `<p class="as-empty">${none}</p>`;
  const ST = { New: ['New', 'wait'], Suspicious: ['Suspicious, to confirm', 'bad'], 'To report': ['To report', 'bad'], Reported: ['Reported', ''], Cleared: ['No problem', 'ok'] }, state = { show: 'open', q: '' };
  let data = null;

  async function load() {
    if (!pane.childElementCount) pane.innerHTML = '<p class="as-empty">Loading</p>';
    try { data = await rpc('aml_page'); draw(); } catch (e) { pane.innerHTML = `<section class="dash-card ld-card"><p class="as-err" role="alert" style="margin:0">${esc(e.message)}</p></section>`; }
  }
  const again = () => { window.vxRefreshBadges?.(); return load(); };
  const SHOW = { open: ['Open cases', s => ['New', 'Suspicious', 'To report'].includes(s)], New: ['New'], Suspicious: ['Suspicious, to confirm'], 'To report': ['To report'], Reported: ['Reported'], Cleared: ['No problem'], all: ['All', () => true] };
  const rows = () => { const q = state.q.trim().toLowerCase(); return data.rows.filter(c => (SHOW[state.show][1] || (s => s === state.show))(c.status) && (!q || [c.member, c.member_number, c.number, c.paper].some(v => String(v || '').toLowerCase().includes(q)))); };
  const list = () => grid(['Case', 'Member', 'Found', 'Amount (ETB)', 'Status', ''], rows().map(c => `<tr><td><span class="cbs-code-chip">${esc(c.number)}</span><div class="as-sub">${day(c.day)}</div></td><td><b>${esc(c.member)}</b><div class="as-sub">${esc(c.member_number || '')}, ${esc(c.branch)}</div></td><td>${esc(c.rule)}<div class="as-sub">${esc(c.facts)}</div></td><td class="ld-r">${money(c.amount)}</td><td>${pill(...ST[c.status])}</td><td><button type="button" class="as-btn${SHOW.open[1](c.status) ? '' : ' alt'} sm" data-case="${c.id}">${SHOW.open[1](c.status) ? 'Check' : 'Open'}</button></td></tr>`), data.rows.length ? 'No case for this choice.' : 'The rules found nothing yet.');
  function draw() {
    const n = k => String(data.counts[k] || 0), says = r => ({ large_cash: `One cash payment of ${money(r.amount)} or more`, large_move: `One transfer, bank or wallet payment of ${money(r.amount)} or more, but not between the own accounts of a member`, many_cash: `${r.times} or more cash deposits within ${r.days} day${r.days === 1 ? '' : 's'}, together ${money(r.amount)} or more`, cash_total: `Cash of ${money(r.amount)} or more within ${r.days} days`, in_out: `${money(r.amount)} or more comes in, and ${r.percent}% of it goes out within ${r.days} days`, woke: `A payment of ${money(r.amount)} or more within ${r.days} days after the account was opened again`, new_member: `${money(r.amount)} or more paid in within ${r.days} days after joining` })[r.code];
    pane.innerHTML = K.tiles([['New', n('New'), 'To look at'], ['Suspicious', n('Suspicious'), 'A second person confirms'], ['To report', n('To report'), 'To the authority'], ['Finished', String(Number(n('Cleared')) + Number(n('Reported'))), `${n('Reported')} reported`]])
      + K.card('Payments worth a closer look', 'Never tell the member or other staff about a case. Every step is recorded with the name of the person.', `<form class="as-tools"><label class="ld-f">Show<select class="pay-input" name="show">${opts(Object.entries(SHOW).map(([k, v]) => [k, v[0]]), state.show)}</select></label><label class="ld-f grow">Member or case number<input class="pay-input" name="q" value="${esc(state.q)}"></label></form><div data-list>${list()}</div>`)
      + K.card('Rules', data.admin ? 'A change counts for payments from now on. Older payments can be looked at again.' : 'A Super Admin changes them.', grid(['Rule', 'Finds', 'In use', ...(data.admin ? [''] : [])], data.rules.map(r => `<tr><td><b>${esc(r.name)}</b></td><td>${says(r)}</td><td>${r.is_on ? pill('Yes', 'ok') : pill('No', '')}</td>${data.admin ? `<td><button type="button" class="as-btn alt sm" data-rule="${r.code}">Change</button></td>` : ''}</tr>`), ''), data.admin ? '<button type="button" class="as-btn alt" data-back>Look at older payments</button>' : '');
  }
  pane.addEventListener('submit', e => e.preventDefault());
  pane.addEventListener('input', e => { if (e.target.name in state) { state[e.target.name] = e.target.value; pane.querySelector('[data-list]').innerHTML = list(); } });
  pane.addEventListener('click', e => {
    const c = e.target.closest('[data-case]'), r = e.target.closest('[data-rule]');
    if (c) open(c.dataset.case).catch(x => say(x.message, true)); if (r) rule(data.rules.find(x => x.code === r.dataset.rule));
    if (e.target.closest('[data-back]')) dialog('Look at older payments', '<p class="as-sub">The rules of today are used. Payments that already have a case do not get a second one.</p><div class="as-form"><label>How many days back<input class="pay-input" name="d" type="number" min="1" max="366" value="90" required></label></div>', { save: 'Look again', onSave: async (_, f) => { const n = await rpc('aml_look_back', { p_days: Number(f.get('d')) }); say(`${n} payments are looked at`); await again(); } });
  });
  function rule(r) {
    const num = (k, l, v, more) => v == null ? '' : `<label>${l}<input class="pay-input" name="${k}" type="number" required value="${esc(v)}" ${more}></label>`;
    dialog(r.name, `<div class="as-form"><label>In use<select class="pay-input" name="on">${opts([['yes', 'Yes'], ['no', 'No']], r.is_on ? 'yes' : 'no')}</select></label>${num('amount', 'Amount (ETB)', r.amount, 'min="0.01" step="0.01"')}${num('times', 'Number of deposits', r.times, 'min="2" max="50"')}${num('days', 'Days', r.days, 'min="1" max="366"')}${num('percent', 'Part that goes out (%)', r.percent, 'min="1" max="100"')}</div>`, { save: 'Save', onSave: async (_, f) => { await rpc('save_aml_rule', { p_code: r.code, p: { ...Object.fromEntries(f), on: f.get('on') === 'yes' } }); say('Rule saved'); await again(); } });
  }
  const TYPE = { deposit: 'Deposit', withdrawal: 'Withdrawal', transfer: 'Transfer' };
  async function open(id) {
    const c = await rpc('aml_case', { p_id: id }), act = [], add = (k, t, alt) => act.push(`<button type="button" class="as-btn${alt ? ' alt' : ''} sm" data-do="${k}">${t}</button>`);
    if (c.status === 'New') { if (!c.maker) add('clear', 'No problem'); add('suspect', 'Suspicious', c.maker ? 0 : 1); }
    if (c.status === 'Suspicious' && !c.maker && !c.second) { add('confirm', 'Confirm, report it'); add('clear', 'No problem', 1); }
    if (c.status === 'To report') add('reported', 'Report was sent'); if (c.status === 'Cleared') add('reopen', 'Open again', 1); add('note', 'Add a note', 1);
    const w = dialog(`${c.rule}, ${c.number}`, `<div class="as-kv"><div><span>Status</span>${pill(...ST[c.status])}</div><div><span>Member</span>${esc(c.member)} (${esc(c.member_number || '')})</div><div><span>Phone</span>${esc(c.phone || '')}</div><div><span>Work</span>${esc([c.occupation, c.work].filter(Boolean).join(', ') || 'Not recorded')}</div><div><span>Monthly income</span>${c.income ? 'ETB ' + money(c.income) + (c.income_src ? ', ' + esc(c.income_src) : '') : 'Not recorded'}</div><div><span>Member since</span>${day(c.joined)}</div><div><span>Other cases</span>${c.others}</div><div><span>Branch</span>${esc(c.branch)}</div>${c.paper ? `<div><span>Report</span>${esc(c.paper)}, ${day(c.reported_on)}</div>` : ''}</div>
      <p style="margin:12px 0"><b>${esc(c.facts)}</b></p>${grid(['Payment', 'Paid through', 'Entered by', 'Amount (ETB)'], c.payments.map(p => `<tr><td><b>${TYPE[p.type] || esc(p.type)}${p.type === 'transfer' ? (p.in ? ' in' : ' out') : ''}</b><div class="as-sub">${esc(when(p.at))}, ${esc(p.ref)}</div>${p.text ? `<div class="as-sub">${esc(p.text)}</div>` : ''}</td><td>${esc(p.channel)}<div class="as-sub">${esc(p.branch)}</div></td><td>${esc(p.by || 'The app or the system')}</td><td class="ld-r">${money(p.amount)}</td></tr>`), '')}
      <h3 style="margin:16px 0 8px;font-size:14px">Steps</h3>${grid(['When', 'Who', 'What'], c.steps.map(s => `<tr><td>${esc(when(s.at))}</td><td>${esc(s.by || 'The system')}</td><td><b>${esc(s.action)}</b>${s.note ? `<div class="as-sub">${esc(s.note)}</div>` : ''}</td></tr>`), '')}
      ${c.maker && ['New', 'Suspicious'].includes(c.status) ? '<p class="as-sub" style="margin-top:10px">You entered or approved one of these payments, so another person must decide.</p>' : c.status === 'Suspicious' && c.second ? '<p class="as-sub" style="margin-top:10px">You marked this as suspicious, so another person must confirm it.</p>' : ''}<div class="as-row" style="margin-top:14px">${act.join('')}<button type="button" class="as-btn alt sm" data-do="member">Profile of the member</button></div>`); w.classList.add('ms-dialog');
    w.addEventListener('click', e => {
      const b = e.target.closest('[data-do]'); if (!b) return; const k = b.dataset.do; w.close();
      if (k === 'member') return window.vxMemberProfile(c.member_id, { tab: 'accounts' });
      const T = { clear: ['No problem found', 'What did you check, and why is it fine?'], suspect: ['Mark as suspicious', 'What makes it suspicious?'], confirm: ['Confirm and report', 'What did you check?'], reopen: ['Open the case again', 'Why?'], note: ['Add a note', 'Note'], reported: ['The report was sent', 'Note (optional)'] }[k];
      dialog(T[0], `<div class="as-form">${k === 'reported' ? `<label>Number of the report<input class="pay-input" name="paper" minlength="3" maxlength="60" required></label><label>Sent on<input class="pay-input" name="day" type="date" required></label>` : ''}<label class="full">${T[1]}<textarea class="pay-input" name="note" rows="4" maxlength="1000" ${k === 'reported' ? '' : 'minlength="10" required'}></textarea></label></div>${k === 'suspect' ? '<p class="as-sub" style="margin-top:10px">Another person must confirm it before it is reported.</p>' : ''}`, {
        save: 'Save', onSave: async (_, f) => { await rpc('aml_act', { p_id: id, p_action: k, p_note: f.get('note') || null, p_paper: f.get('paper') || null, p_day: f.get('day') || null }); say('Saved'); await again(); }
      });
    });
  }

  /* ---------- the tab ---------- */
  let gm = false;
  const full = () => isSuper() || can('audit.read_only'), mine = () => isSuper() || gm || can('aml.check'), old = window.openAuditTab;
  window.openAuditTab = function (tab, btn) {
    const own = document.querySelector('[data-audit-tab="aml"]'); own.hidden = !mine();
    // Who only works on these cases does not see the ticket checks.
    if (!full() && mine()) { tab = 'aml'; btn = own; document.querySelectorAll('#auditSubBar [data-audit-tab]').forEach(b => { b.hidden = b !== own; }); }
    if (tab !== 'aml') { pane.hidden = true; return old(tab, btn); }
    document.getElementById('auditPaneOverview').hidden = document.getElementById('auditPaneList').hidden = true; pane.hidden = false;
    document.querySelectorAll('#auditSubBar .pay-sub-btn').forEach(b => b.classList.toggle('active', b === own)); load();
  };
  // The General Manager decides about cases too, also when the group of the person has no right to audit. The access check hides the menu whenever it runs, so it is watched.
  const nav = document.getElementById('cbsNavAudit'), keep = () => { if (gm && nav.hidden) nav.hidden = false; }, ask = async () => { gm = false; if (window.vertexAuthProfile) { gm = !!await rpc('is_general_manager').catch(() => false); keep(); } };
  new MutationObserver(keep).observe(nav, { attributes: true, attributeFilter: ['hidden'] }); document.addEventListener('vx:access', ask); if (window.vxAccess) ask();
  const exp = window.ldAuditExport; window.ldAuditExport = () => pane.hidden ? exp() : data?.rows.length ? K.download('money-laundering-cases', ['Case', 'Day', 'Rule', 'Member', 'Member number', 'Branch', 'What', 'Amount', 'Status', 'Report'], rows().map(c => [c.number, c.day, c.rule, c.member, c.member_number, c.branch, c.facts, c.amount, c.status, c.paper])) : say('There is nothing to export', true);
})();
