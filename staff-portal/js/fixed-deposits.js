// Transactions > Fixed Deposits: money of a member that stays for an agreed time at an agreed interest. Also in the profile of the member, and the rules in Admin, Transactions.
// The database checks and books every step (look_deposit, ask_deposit, review_deposit, ask_early_end, change_deposit, pay_deposit). Load after member-extras.js and live-data.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !K.card) return;
  const { esc, rpc, say, when, dialog, pill, opts } = K;
  if (typeof PAY_PANES === 'object') PAY_PANES.deposits = 'payPaneDeposits';
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), etb = v => 'ETB ' + money(v), day = v => v ? new Date(String(v).slice(0, 10) + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' }) : '', months = n => `${n} month${Number(n) === 1 ? '' : 's'}`;
  const INT = { end: 'On the last day', month: 'Every month' }, END = { pay: 'Pay it out', renew: 'Start again for the same time' }, ST = { Pending: ['Waits for approval', 'wait'], Active: ['Running', 'ok'], Ended: ['Ended', ''], Rejected: ['Refused', 'bad'] };
  const TASK = { pay: 'Pay out', renew: 'Start again', interest: 'Pay interest' };
  const state = r => r.early ? ['Early end asked', 'wait'] : r.task === 'interest' ? ['Interest to pay', 'review'] : r.task ? ['Last day reached', 'review'] : ST[r.status];
  const facts = list => `<div class="as-kv">${list.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${esc(v)}</div>`).join('')}</div>`, btn = (act, text, alt = 1) => `<button type="button" class="as-btn${alt ? ' alt' : ''} sm" data-fd="${act}">${text}</button>`;
  const table = (rows, act, member) => `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Deposit</th>${member ? '<th>Member</th>' : ''}<th class="ld-r">Amount (ETB)</th><th>Time and interest</th><th>Last day</th><th>Status</th><th></th></tr></thead><tbody>${rows.map(r => `<tr><td><b>${esc(r.number)}</b><div class="as-sub">${r.account ? 'Account ' + esc(r.account) : 'No account yet'}</div></td>${member ? `<td><b>${esc(r.member)}</b><div class="as-sub">${esc(r.branch)}</div></td>` : ''}<td class="ld-r"><b>${money(r.amount)}</b></td><td>${months(r.months)}, ${Number(r.rate)}%<div class="as-sub">${INT[r.interest]}</div></td><td>${r.ends ? day(r.ends) : ''}</td><td>${pill(...state(r))}${r.status === 'Ended' ? `<div class="as-sub">${esc(r.ended_how || '')}</div>` : ''}</td><td><button type="button" class="as-btn${r.can || (r.can_pay && r.task) ? '' : ' alt'} sm" data-${act}="fdopen" data-id="${esc(r.id)}">${r.can ? 'Decide' : r.can_pay && r.task ? TASK[r.task] : 'Open'}</button></td></tr>`).join('')}</tbody></table></div>`;

  // accounts: the open savings accounts of one member, when the form opens from the profile.
  function ask(D, done, accounts) {
    const from = accounts ? `<select class="pay-input" name="from" required>${opts(accounts.map(a => [a.number, `${a.number}, ${a.category}${a.balance == null ? '' : ', ' + etb(a.balance)}`]), accounts.length === 1 ? accounts[0].number : '', accounts.length === 1 ? undefined : 'Choose')}</select>` : '<input class="pay-input" name="from" inputmode="numeric" required autocomplete="off" placeholder="Account number">';
    const d = dialog('New fixed deposit', `<div class="as-form"><label>Money comes from${from}<small data-who></small></label><label>Amount (ETB)<input class="pay-input" name="amount" type="number" min="${D.rules.min}" step="0.01" required><small>${etb(D.rules.min)} or more</small></label>
      <label>How long<select class="pay-input" name="months" required>${opts(D.rules.terms.map(t => [t[0], `${months(t[0])}, ${t[1]}% a year`]), '', 'Choose')}</select></label><label>Interest is paid<select class="pay-input" name="interest">${opts(Object.entries(INT), 'end')}</select></label><label>On the last day<select class="pay-input" name="at_end">${opts(Object.entries(END), 'pay')}</select></label>
      <label>Number of the signed paper<input class="pay-input" name="paper" minlength="2" maxlength="60" required></label></div><div style="margin-top:12px" role="status" data-sum></div><p class="as-sub" style="margin-top:12px">Another person approves it. Then the system opens a time deposit account and moves the money. The money stays there until the last day. After an early end the interest is only ${Number(D.rules.early_rate)}% a year.</p>`, {
      save: 'Send for approval', onSave: async (_, f) => { const r = await rpc('ask_deposit', { p: Object.fromEntries(f) }); say(`${r.number} waits for approval`); window.vxRefreshBadges?.(); done(); }
    });
    const el = d.querySelector('form').elements, sum = d.querySelector('[data-sum]'), who = d.querySelector('[data-who]'); let turn = 0, timer;
    const look = async () => {
      const mine = ++turn; who.textContent = ''; sum.innerHTML = ''; if (!el.from.value.trim()) return;
      let r; try { r = await rpc('look_deposit', { p: { from: el.from.value, amount: el.amount.value, months: el.months.value } }); } catch (e) { r = { problem: e.message }; } if (mine !== turn) return;
      if (r.member) who.textContent = `${accounts ? '' : r.member + '. '}${etb(r.free)} free`;
      if (r.problem && el.amount.value && el.months.value || r.problem && !r.member) sum.innerHTML = `<p class="as-err" style="margin:0">${esc(r.problem)}.</p>`;
      else if (r.interest != null) sum.innerHTML = facts([['Last day', day(r.ends)], ['Interest for the whole time', etb(r.interest)], ['Together', etb(Number(r.interest) + Number(el.amount.value))]]);
    };
    [el.from, el.amount, el.months].forEach(i => i.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(look, 350); })); if (accounts?.length === 1) look();
  }

  function paper(r) {
    document.getElementById('vxSheet')?.remove(); const f = document.createElement('iframe'); f.id = 'vxSheet'; f.title = 'Printing'; f.style.cssText = 'position:fixed;width:0;height:0;border:0;right:0;bottom:0'; document.body.appendChild(f);
    const d = f.contentDocument, o = window.vxOrg || {}, line = (k, v) => v ? `<tr><th>${k}</th><td>${esc(v)}</td></tr>` : '', sign = t => `<div><p>${t}</p></div>`;
    d.head.innerHTML = `<title>${esc(r.number)}</title><style>@page{size:A4;margin:14mm}body{font:12.5px/1.5 Arial,sans-serif;color:#111;margin:0}header{display:flex;justify-content:space-between;gap:20px;border-bottom:2px solid #154f4b;padding-bottom:8px}h1{font-size:19px;margin:0;color:#154f4b}h2{font-size:16px;margin:0;text-align:right;color:#154f4b}header p{margin:2px 0 0}header div+div p{text-align:right}table{width:100%;border-collapse:collapse;margin-top:14px}th,td{border:1px solid #999;padding:7px 9px;text-align:left;vertical-align:top}th{width:36%;background:#eef4f3}.sum{margin-top:14px;border:2px solid #154f4b;padding:9px 11px;font-size:14px}.sum span{display:block;font-size:12px}h3{font-size:13px;margin:16px 0 4px;color:#154f4b}ul{margin:0;padding-left:18px}.s{display:grid;grid-template-columns:1fr 1fr;gap:34px 30px;margin-top:54px}.s p{margin:0;border-top:1px solid #111;padding-top:4px}footer{margin-top:26px;font-size:10.5px;color:#444}</style>`;
    d.body.innerHTML = `<header><div><h1>${esc(o.name || 'Vertex')}</h1><p>${esc([r.branch, o.address, o.phone].filter(Boolean).join(', '))}</p></div><div><h2>Fixed deposit contract</h2><p><b>${esc(r.number)}</b></p></div></header>
      <table>${line('Member', `${r.member}, ${r.member_number || ''}`)}${line('Time deposit account', r.account)}${line('Money came from account', r.from_no)}${line('First day', day(r.starts))}${line('Last day', day(r.ends))}${line('Time', months(r.months))}${line('Interest', `${Number(r.rate)}% a year, counted by days`)}${line('Interest is paid', INT[r.interest])}${line('On the last day', END[r.at_end])}${line('Signed paper', r.paper)}${line('Follows deposit', r.renewed_from)}</table>
      <p class="sum"><b>${etb(r.amount)}</b><span>${esc(K.inWords ? K.inWords(r.amount) : '')}</span></p><p>Interest for the whole time: <b>${etb(r.full_interest)}</b></p><h3>Rules</h3><ul><li>The money stays in the account until the last day.</li><li>After an early end the interest is counted again with the lower rate for an early end. Interest that was paid too much is taken back.</li><li>On the last day the money goes back to the savings account of the member, or the deposit starts again with the interest rate of that day.</li></ul>
      <div class="s">${sign('Member (name and signature)')}${sign('For the branch (name and signature)')}</div><footer>Printed on ${esc(day(new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Addis_Ababa' })))}.</footer>`;
    f.contentWindow.focus(); f.contentWindow.print();
  }

  const signed = '<label>Number of the signed paper<input class="pay-input" name="paper" minlength="2" maxlength="60" required></label>', whyBox = '<label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label>';
  function open(r, done) {
    const over = () => { window.vxRefreshBadges?.(); done(); }, run = r.status === 'Active', wait = r.status === 'Pending', back = Number(r.early_interest) - Number(r.paid);
    const pay = !run || !r.can_pay ? '' : r.task === 'interest' ? btn('interest', 'Pay interest', 0) : r.task ? btn('pay', 'Pay out', r.task !== 'pay') + btn('renew', 'Start again', r.task !== 'renew') : '';
    const d = dialog(`Fixed deposit ${r.number}`, facts([['Status', state(r)[0]], ['Member', `${r.member}, ${r.member_number || ''}`], ['Amount', etb(r.amount)], ['Money came from', r.from_no], r.account && ['Time deposit account', r.account], ['Time', months(r.months)], ['Interest', `${Number(r.rate)}% a year`], ['Interest is paid', INT[r.interest]], ['On the last day', END[r.at_end]], r.starts && ['First day', day(r.starts)], r.ends && ['Last day', day(r.ends)], ['Interest for the whole time', etb(r.full_interest)], run && ['Interest so far', etb(r.earned)], Number(r.paid) && ['Interest paid', etb(r.paid)], run && r.task && ['Interest to pay now', etb(r.due)], ['Signed paper', r.paper], r.renewed_from && ['Follows deposit', r.renewed_from], ['Asked by', `${r.by || 'Started again'}, ${when(r.at)}`], r.reviewer && ['Decided by', r.reviewer], r.ended_on && ['Ended', `${day(r.ended_on)}, ${r.ended_how || ''}`]])
      + (r.early ? `<p style="margin:12px 0 4px"><b>${esc(r.early_by || '')} asked to end it early:</b> ${esc(r.early_reason)} (paper ${esc(r.early_paper)})</p><p class="as-sub">The member gets ${etb(Number(r.amount) + back)}. ${back < 0 ? `${etb(-back)} of the monthly interest was too much and is taken back.` : `${etb(back)} of it is interest.`}</p>` : '') + (r.note ? `<p class="as-sub" style="margin-top:10px">${esc(r.note)}</p>` : '')
      + (pay && r.accounts?.length > 1 ? `<div class="as-form" style="margin-top:12px"><label>Pay into account<select class="pay-input" name="to">${opts(r.accounts.map(a => [a, a]), r.accounts[0])}</select></label></div>` : '')
      + `<div class="as-row" style="margin-top:14px">${r.can ? btn('yes', 'Approve', 0) + btn('no', 'Refuse') : r.mine ? btn('no', 'Take back') : ''}${pay}${run ? btn('print', 'Print contract') : ''}${run && r.can_change ? btn('change', 'Change the last day choice') + (r.task && r.task !== 'interest' ? '' : btn('early', 'End early')) : ''}</div>`);
    d.addEventListener('click', async e => {
      const b = e.target.closest('[data-fd]'); if (!b) return; const k = b.dataset.fd;
      if (k === 'print') return paper(r);
      if (['yes', 'interest', 'pay', 'renew'].includes(k)) {
        b.disabled = true;
        try {
          const x = k === 'yes' ? await rpc('review_deposit', { p_id: r.id, p_yes: true }) : await rpc('pay_deposit', { p_id: r.id, p_do: k, p_to: d.querySelector('[name=to]')?.value || null });
          d.close(); say(k === 'yes' ? wait ? `Approved. Account ${x.account} is open` : `Ended. ${etb(x.paid)} is back in savings` : k === 'renew' ? `Started again as ${x.number}, until ${day(x.ends)}` : `${etb(x.paid)} is in account ${x.account}`); over();
        } catch (x) { b.disabled = false; say(x.message, true); } return;
      }
      d.close();
      if (k === 'no') return dialog(r.can ? 'Refuse' : 'Take back', `<div class="as-form">${whyBox}</div>`, { save: 'Save', onSave: async (_, f) => { await rpc('review_deposit', { p_id: r.id, p_yes: false, p_note: f.get('note') }); say('Saved'); over(); } });
      if (k === 'early') return dialog(`End ${r.number} early`, `<p>Ended today, the member gets <b>${etb(Number(r.amount) + back)}</b>. ${back < 0 ? `${etb(-back)} of the monthly interest was too much and is taken back.` : `${etb(back)} of it is interest, at the lower rate for an early end.`}</p><p class="as-sub" style="margin:8px 0 12px">At the end of ${day(r.ends)} it would be ${etb(Number(r.amount) + Number(r.full_interest) - Number(r.paid))}. Another person approves the early end.</p><div class="as-form">${signed}${whyBox}</div>`, { save: 'Send for approval', onSave: async (_, f) => { await rpc('ask_early_end', { p_id: r.id, p_reason: f.get('note'), p_paper: f.get('paper') }); say('The early end waits for approval'); over(); } });
      dialog(`Last day of ${r.number}`, `<div class="as-form"><label>On ${day(r.ends)}<select class="pay-input" name="at_end">${opts(Object.entries(END), r.at_end === 'pay' ? 'renew' : 'pay')}</select></label>${signed}</div>`, { save: 'Save', onSave: async (_, f) => { await rpc('change_deposit', { p_id: r.id, p_at_end: f.get('at_end'), p_paper: f.get('paper') }); say('Saved'); over(); } });
    });
  }

  /* ---------- the page under Transactions ---------- */
  const st = { branch: '', show: 'open' };
  K.fixedDeposits = async box => {
    const branches = K.isSuper() ? await K.loadBranches().catch(() => []) : [], D = await rpc('deposit_list', { p_branch: st.branch || null }), again = () => window.renderAllFinanceModules();
    const on = D.rows.filter(r => r.status === 'Active'), due = on.filter(r => r.task), wait = D.rows.filter(r => r.status === 'Pending' || r.early), rows = st.show === 'all' ? D.rows : st.show === 'due' ? due : D.rows.filter(r => ['Pending', 'Active'].includes(r.status)), sum = (l, f) => l.reduce((s, r) => s + Number(f(r) || 0), 0);
    box.innerHTML = K.tiles([['Running', String(on.length), etb(sum(on, r => r.amount))], ['Waiting for approval', String(wait.length), 'By another person'], ['For Finance now', String(due.length), 'Pay interest, pay out or start again'], ['Interest not paid yet', etb(sum(on, r => Number(r.earned) - Number(r.paid))), 'Earned up to today']])
      + K.card('Fixed deposits', D.rules.on ? 'Money that stays for an agreed time at an agreed interest. Finance pays it out on the last day or starts it again.' : 'They are switched off in Admin, Transactions. Running deposits go on until their last day.',
        `<div class="as-tools">${branches?.length ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), st.branch, 'All branches')}</select></label>` : ''}<label class="ld-f">Show<select class="pay-input" name="show">${opts([['open', 'Open ones'], ['due', 'For Finance now'], ['all', 'All, with ended ones']], st.show)}</select></label></div>` + (rows.length ? table(rows, 'fd-row', true) : '<p class="as-empty">No fixed deposit here.</p>'), D.ask ? '<button type="button" class="as-btn sm" data-fd-new>New fixed deposit</button>' : '');
    box.onclick = e => { if (e.target.closest('[data-fd-new]')) return ask(D, again); const b = e.target.closest('[data-fd-row]'); if (b) open(D.rows.find(r => r.id === b.dataset.id), again); };
    box.onchange = e => { if (e.target.name in st) { st[e.target.name] = e.target.value; again(); } };
  };

  /* ---------- in the profile of a member, under the accounts ---------- */
  const free = P => P.accounts.filter(a => a.status === 'Verified' && a.category !== 'Time Deposit' && !P.joint?.mine.some(j => j.account === a.number));
  K.depositPart = P => {
    const D = P.deposits; if (!D) return ''; const may = D.ask && free(P).length; if (!D.rows.length && !may) return '';
    return `<h4 style="margin:22px 0 8px;font-size:13px;color:var(--pri)">Fixed deposits</h4>${may ? '<div class="as-row" style="margin-bottom:10px"><button type="button" class="as-btn alt sm" data-do="fd" data-id="">New fixed deposit</button></div>' : ''}` + (D.rows.length ? table(D.rows, 'do') : '<p class="as-empty">No fixed deposit.</p>');
  };
  if (K.extras) Object.assign(K.extras.DO, { fd: (_, P, load) => ask(P.deposits, load, free(P)), fdopen: (id, P, load) => open(P.deposits.rows.find(r => r.id === id), load) });

  /* ---------- settings, in Admin, Transactions ---------- */
  K.depositRules = (el, o) => {
    const r = o.deposit_rules; if (!r) return; const box = document.createElement('form'); box.style.marginTop = '14px';
    const row = t => `<div class="as-row" data-term style="margin-bottom:8px"><label class="ld-f">Months<input class="pay-input" type="number" min="1" max="120" step="1" required value="${esc(t[0])}" style="width:110px"></label><label class="ld-f">Interest a year (%)<input class="pay-input" type="number" min="0" max="99.99" step="0.01" required value="${esc(t[1])}" style="width:130px"></label><button type="button" class="as-btn alt sm" data-del>Remove</button></div>`;
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Fixed deposits</h2><div class="as-form"><label>Members can open a fixed deposit<select class="pay-input" name="fd_on">${opts([['true', 'Yes'], ['false', 'No']], String(r.on))}</select><small>Running deposits always go on</small></label><label>Smallest amount (ETB)<input class="pay-input" name="fd_min" type="number" min="0" step="0.01" required value="${esc(r.min)}"></label><label>Interest after an early end (% a year)<input class="pay-input" name="fd_early" type="number" min="0" max="99.99" step="0.01" required value="${esc(r.early_rate)}"></label></div><h4 style="margin:16px 0 8px;font-size:13px">Terms and interest</h4><div data-terms>${r.terms.map(row).join('')}</div><button type="button" class="as-btn alt sm" data-add>Add a term</button><p class="as-sub" style="margin-top:8px">A change counts for new deposits. A running deposit keeps its interest until its last day.</p><div class="as-row" style="margin-top:14px"><button class="as-btn">Save</button></div></section>`;
    el.appendChild(box); const err = box.querySelector('.as-err'), b = box.querySelector('.as-btn:not(.alt)'), list = box.querySelector('[data-terms]');
    box.onclick = e => { if (e.target.closest('[data-add]')) list.insertAdjacentHTML('beforeend', row(['', ''])); e.target.closest('[data-del]')?.closest('[data-term]').remove(); };
    box.onsubmit = async e => { e.preventDefault(); b.disabled = true; err.hidden = true; const f = new FormData(box); try { await rpc('save_deposit_rules', { p: { on: f.get('fd_on'), min: f.get('fd_min'), early_rate: f.get('fd_early'), terms: [...list.querySelectorAll('[data-term]')].map(t => [...t.querySelectorAll('input')].map(i => i.value)) } }); K.applyOrg(await rpc('org_profile')); say('Rules for fixed deposits saved'); } catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); } b.disabled = false; };
  };
})();
