// Member Management > Leaving Members: a member ends the membership, or a member died and the heirs are paid.
// The branch records it (or the member asks in the app), the branch manager or the General Manager agrees, and Finance pays.
// The database does the counting and the checks (exit_check, ask_exit, review_exit, pay_exit, return_member, exit_list). Load after costs.js.
(function () {
  'use strict';
  const K = window.vxKit, grid = document.getElementById('regHubGrid'), hub = document.getElementById('regHubWorkspace');
  if (!K || !K.tiles || !grid || !hub) return;
  const { esc, rpc, say, when, dialog, pill, opts, isSuper } = K;
  const num = n => Number(n || 0).toLocaleString('en-US'), money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), etb = v => 'ETB ' + money(v);
  const day = v => v ? new Date(v.length === 10 ? v + 'T00:00:00+03:00' : v).toLocaleDateString('en-GB', { timeZone: 'Africa/Addis_Ababa', day: 'numeric', month: 'short', year: 'numeric' }) : '';
  const facts = list => `<div class="as-kv">${list.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${v}</div>`).join('')}</div>`;
  const reason = label => `<div class="as-form"><label class="full">${label}<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>`;
  const STATUS = { Waiting: ['Waiting', 'wait'], Approved: ['To pay', 'review'], Paying: ['Partly paid', 'review'], Done: ['Left', 'ok'], Refused: ['Refused', 'bad'], 'Taken back': ['Taken back', ''] };
  const SHOW = { open: ['Open', r => ['Waiting', 'Approved', 'Paying'].includes(r.status)], done: ['Left', r => r.status === 'Done'], no: ['Refused and taken back', r => ['Refused', 'Taken back'].includes(r.status)], all: ['All', () => true] };
  const state = { branch: '', show: '' };
  let data = null, branches = [], turn = 0;

  const tile = document.createElement('button');
  tile.type = 'button'; tile.className = 'reg-hub-tile'; tile.dataset.regMod = 'leaving';
  tile.innerHTML = '<div class="reg-tile-top"><span class="reg-tile-count">Open</span><span class="pay-sub-badge" data-ld-badge="exits" hidden></span></div><div class="reg-tile-title">Leaving Members</div><div class="reg-tile-sub">Ending a membership, paying heirs</div>';
  tile.onclick = () => window.openRegModule('leaving', tile);
  grid.appendChild(tile);
  const pane = document.createElement('div'); pane.id = 'regHubLeavingPane'; pane.hidden = true; hub.appendChild(pane);
  const open = window.openRegModule;
  window.openRegModule = function (mod) {
    open.apply(this, arguments);
    pane.hidden = mod !== 'leaving';
    if (mod === 'leaving') { document.getElementById('regHubTablePane').hidden = true; load(); }
  };
  const again = () => { window.vxRefreshBadges?.(); return load(); };

  async function load() {
    const mine = ++turn; if (!data) pane.innerHTML = '<p class="as-empty">Loading</p>';
    try {
      const d = await rpc('exit_list', { p_branch: state.branch || null });
      if (d.can_choose && !branches.length) branches = await K.rows(window.vertexSupabase.from('branches').select('id, name').eq('is_active', true).order('name'));
      if (mine !== turn) return; data = d;
      if (!state.show) state.show = d.rows.some(SHOW.open[1]) || !d.rows.length ? 'open' : 'all';
      draw();
    } catch (x) { if (mine === turn) pane.innerHTML = `<p class="as-err" role="alert">${esc(x.message)}</p>`; }
  }
  const next = r => r.status === 'Waiting' ? r.can_decide && !r.blocked ? 'Decide' : 'View' : r.can_pay && r.ready && !r.blocked ? 'Pay' : 'View';
  function draw() {
    const list = data.rows.filter(SHOW[state.show][1]), waits = data.rows.filter(r => r.status === 'Waiting').length, pay = data.rows.filter(r => ['Approved', 'Paying'].includes(r.status)).length;
    pane.innerHTML = K.tiles([['To decide', num(waits), 'Requests waiting for an answer'], ['To pay', num(pay), 'Agreed, Finance pays'], ['Ended this year', num(data.left_year + data.died_year), `${num(data.left_year)} left, ${num(data.died_year)} died`], ['Paid out this year', etb(data.paid_year), 'To members and heirs']])
      + K.card('Leaving members', 'Loans are repaid first. Then savings, interest and shares are paid out and the accounts are closed.', `<form class="as-tools">${data.can_choose ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), state.branch, 'All branches')}</select></label>` : ''}<label class="ld-f">Show<select class="pay-input" name="show">${opts(Object.entries(SHOW).map(([k, v]) => [k, v[0]]), state.show)}</select></label></form>
        <div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Asked on</th><th>Member</th>${data.can_choose ? '<th>Branch</th>' : ''}<th>Why</th><th class="ld-r">To pay out (ETB)</th><th>Status</th><th></th></tr></thead><tbody>${list.map(r => `<tr><td>${day(r.at)}</td><td><b>${esc(r.name)}</b><div class="as-sub">${esc(r.member || '')}</div></td>${data.can_choose ? `<td>${esc(r.branch)}</td>` : ''}
          <td>${r.kind === 'died' ? 'Died' : 'Leaves'}<div class="as-sub">${r.app ? 'Asked in the app' : esc(r.number)}</div></td><td class="ld-r">${r.facts ? money(r.facts.pays) : ''}</td><td>${r.returned_at ? pill('Came back', '') : pill(...STATUS[r.status])}${r.status === 'Approved' && !r.ready ? `<div class="as-sub">From ${day(r.pay_from)}</div>` : r.status === 'Waiting' && r.facts?.blockers?.length ? '<div class="as-sub">Something is still open</div>' : ''}</td>
          <td><button type="button" class="as-btn sm${next(r) === 'View' ? ' alt' : ''}" data-exit="${r.id}">${next(r)}</button></td></tr>`).join('') || `<tr><td colspan="7" class="as-empty">${state.show === 'open' ? 'Nothing is open.' : 'Nothing to show.'}</td></tr>`}</tbody></table></div>`,
        data.can_ask ? '<button type="button" class="as-btn" data-new>Record a leaving member</button>' : '');
    pane.querySelector('form').onsubmit = e => e.preventDefault();
  }
  pane.onchange = e => { if (!(e.target.name in state)) return; state[e.target.name] = e.target.value; e.target.name === 'branch' ? load() : draw(); };
  pane.onclick = e => { const b = e.target.closest('[data-exit]'); if (b) return view(data.rows.find(r => r.id === b.dataset.exit)); if (e.target.closest('[data-new]')) record(); };

  // The sum that ends with what the member or the heirs get.
  function sum(f) {
    const line = (k, v, minus) => `<tr><td>${k}</td><td class="ld-r">${minus ? '- ' : ''}${money(v)}</td></tr>`;
    return `<div class="as-table-wrap"><table class="dash-table"><tbody>${line('Savings', f.savings)}${Number(f.interest) ? line('Savings interest up to now', f.interest) : ''}${line(`Shares (${num(f.shares)})`, f.share_amount)}${f.loans.map(l => line(`Loan ${esc(l.number)}`, l.owed, 1)).join('')}${Number(f.fee) ? line('Fee', f.fee, 1) : ''}<tr><td><b>To pay out (ETB)</b></td><td class="ld-r"><b>${money(f.pays)}</b></td></tr></tbody></table></div>`;
  }
  const stops = (f, text) => f.blockers?.length ? `<div class="gu-box"><b>${text}</b><ul style="margin:6px 0 0;padding-left:18px">${f.blockers.map(b => `<li>${esc(b)}.</li>`).join('')}</ul></div>` : '';
  const heirList = r => `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Heir</th><th class="ld-r">Part</th><th class="ld-r">Amount (ETB)</th><th>Paid</th></tr></thead><tbody>${r.heirs.map(h => `<tr><td><b>${esc(h.name)}</b><div class="as-sub">${esc(h.rel || '')}</div></td><td class="ld-r">${num(h.share)}%</td><td class="ld-r">${money(h.amount ?? Number(r.facts?.pays || 0) * h.share / 100)}</td><td>${h.at ? `${day(h.at)}<div class="as-sub">${esc(h.channel)}, ${esc(h.reference)}</div>` : 'Not yet'}</td></tr>`).join('')}</tbody></table></div>`;

  /* ---------- record ---------- */
  function find(text) {
    const s = text.trim().toLowerCase(), all = REG_CUSTOMERS.filter(c => c._dbId && !c.leftAt), exact = all.find(c => String(c.memberNumber || '').toLowerCase() === s);
    const l = exact ? [exact] : all.filter(c => [c.name, c.phone, c.memberNumber].some(v => String(v || '').toLowerCase().includes(s)));
    return l.length === 1 ? l[0] : l.length ? `${num(l.length)} members match. Write more, or the full member number.` : 'No member matches that.';
  }
  function record() {
    dialog('Record a leaving member', `<div class="as-form"><label class="full">Member<input class="pay-input" name="who" required autocomplete="off" placeholder="Member number, phone or name"></label></div>`, {
      save: 'Next', onSave: async (_, f) => { const c = find(f.get('who')); if (typeof c === 'string') throw new Error(c); const d = await rpc('exit_check', { p_member: c._dbId }); if (d.left_at) throw new Error('This member has already left.'); if (d.open) throw new Error('There is already an open request for this member.'); setTimeout(() => details(d), 0); }
    });
  }
  function details(d) {
    const heir = (h = {}) => `<div class="as-form" data-heir style="padding-bottom:12px;margin-bottom:12px;border-bottom:1px solid rgba(21,79,75,.12)"><label>Full name<input class="pay-input" data-k="name" maxlength="100" value="${esc(h.name || '')}"></label><label>Relationship<input class="pay-input" data-k="rel" maxlength="60" value="${esc(h.rel || '')}"></label><label>Part of the money (%)<input class="pay-input" data-k="share" type="number" min="0.01" max="100" step="0.01" value="${esc(h.share || '')}"></label><div class="full"><button type="button" class="as-btn alt sm" data-drop>Remove this heir</button></div></div>`;
    const w = dialog(`${d.name}, ${d.number || ''}`, `<div class="as-form"><label class="full">Why does the membership end?<select class="pay-input" name="kind">${opts([['left', 'The member wants to leave'], ...(d.person ? [['died', 'The member died']] : [])], 'left')}</select></label>
      <label class="full" data-for="left">Reason<textarea class="pay-input" name="reason" rows="2" maxlength="300"></textarea><small>${d.notice ? `The money is paid ${num(d.notice)} days after the request. The manager can choose another day.` : 'There is no waiting time.'}</small></label>
      <label data-for="died">Day of the death<input class="pay-input" name="died_on" type="date" max="${d.today}"></label><label data-for="died">Number of the death certificate or court paper<input class="pay-input" name="paper" maxlength="60"></label>
      <fieldset class="full" data-for="died"><legend>Heirs</legend><p class="as-sub">From the member record. Change them if a court paper says something else.</p><div data-heirs>${(d.heirs.length ? d.heirs : [{}]).map(heir).join('')}</div><button type="button" class="as-btn alt sm" data-add>Add an heir</button><small data-parts style="display:block;margin-top:8px" aria-live="polite"></small></fieldset></div><div data-sum style="margin-top:14px"></div>`, {
      save: 'Send for approval', onSave: async (_, f) => {
        const p = { member: d.id, kind: f.get('kind'), reason: f.get('reason'), died_on: f.get('died_on'), paper: f.get('paper'), heirs: heirs() }, r = await rpc('ask_exit', { p }); await again();
        K.finished('Sent for approval', [`${r.number} waits for the ${r.gm ? 'General Manager' : 'branch manager'}.`, ...(r.blockers.length ? ['Before that, this must be settled: ' + r.blockers.join('. ') + '.'] : [])]);
      }
    });
    const heirs = () => [...w.querySelectorAll('[data-heir]')].map(b => Object.fromEntries([...b.querySelectorAll('[data-k]')].map(i => [i.dataset.k, i.value.trim()]))).filter(h => h.name || h.share);
    const parts = () => { const t = Math.round(heirs().reduce((s, h) => s + Number(h.share || 0), 0) * 100) / 100; w.querySelector('[data-parts]').textContent = t === 100 ? 'The parts make 100%.' : `The parts make ${num(t)}%. They must make 100%.`; };
    const kind = w.querySelector('[name=kind]'), show = () => { w.querySelectorAll('[data-for]').forEach(x => { x.hidden = x.dataset.for !== kind.value; x.style.display = x.hidden ? 'none' : ''; }); const f = d[kind.value]; w.querySelector('[data-sum]').innerHTML = stops(f, 'This must be settled before the approval') + sum(f); parts(); };
    kind.onchange = show; show();
    w.addEventListener('input', e => { if (e.target.dataset.k) parts(); });
    w.addEventListener('click', e => { if (e.target.closest('[data-add]') && w.querySelectorAll('[data-heir]').length < 10) w.querySelector('[data-heirs]').insertAdjacentHTML('beforeend', heir()); else if (e.target.closest('[data-drop]')) e.target.closest('[data-heir]').remove(); else return; parts(); });
  }

  /* ---------- one request ---------- */
  function view(r) {
    const act = [], add = (k, t, alt) => act.push(`<button type="button" class="as-btn sm${alt ? ' alt' : ''}" data-do="${k}">${t}</button>`), clear = !r.facts?.blockers?.length;
    if (r.status === 'Waiting' && r.can_decide && !r.blocked && clear) add('yes', 'Approve');
    if (r.can_pay && r.ready && !r.blocked && clear) add('pay', r.kind === 'died' ? 'Pay the heirs' : 'Pay the member');
    if (r.status === 'Waiting' && r.own) add('no', 'Take back', 1); else if (r.can_decide) add('no', r.status === 'Approved' ? 'Stop this' : 'Refuse', 1);
    if (r.can_return) add('back', 'The member comes back', 1);
    const hint = r.status === 'Waiting' ? r.can_decide && r.blocked ? 'You recorded this, so another person must approve it.' : !r.can_decide ? `The ${r.facts?.gm ? 'General Manager' : 'branch manager'} decides.` : ''
      : r.status === 'Approved' && !r.ready ? `Finance can pay from ${day(r.pay_from)}.` : ['Approved', 'Paying'].includes(r.status) ? r.can_pay ? r.blocked ? 'You agreed to this, so another person must pay.' : '' : 'Finance pays this.' : '';
    const w = dialog(`${r.name}, ${r.number}`, facts([['Status', r.returned_at ? pill('Came back', '') : pill(...STATUS[r.status])], ['Member number', esc(r.member || '')], ['Why', r.kind === 'died' ? 'The member died' : 'The member leaves'], ['Branch', esc(r.branch)], r.died_on && ['Day of the death', day(r.died_on)], r.paper && ['Death certificate or court paper', esc(r.paper)],
        ['Asked by', `${r.app ? 'The member, in the app' : esc(r.by || 'Not recorded')}, ${esc(when(r.at))}`], r.wish && ['Wants the money by', esc(r.wish)], r.decided_at && [r.status === 'Refused' ? 'Refused by' : r.status === 'Taken back' ? 'Closed by' : 'Approved by', `${esc(r.decider || 'Not recorded')}, ${esc(when(r.decided_at))}`], ['Approved', 'Paying', 'Done'].includes(r.status) && ['Paid from', day(r.pay_from)], r.done_at && r.status === 'Done' && ['Paid by', `${esc(r.payer || 'Not recorded')}, ${esc(when(r.done_at))}`]])
      + `<p>${esc(r.reason)}</p>${r.note ? `<p class="as-sub">${esc(r.note)}</p>` : ''}${r.return_note ? `<p class="as-sub">Came back on ${day(r.returned_at)}. ${esc(r.return_note)}</p>` : ''}` + (['Waiting', 'Approved'].includes(r.status) ? stops(r.facts, 'This must be settled first') : '') + (r.facts ? sum(r.facts) : '') + (r.kind === 'died' ? heirList(r) : r.status === 'Done' && r.heirs[0]?.at ? `<p>Paid with ${esc(r.heirs[0].channel)}, ${esc(r.heirs[0].reference)}.</p>` : '')
      + (hint ? `<p class="as-sub">${hint}</p>` : '') + (act.length ? `<div class="as-row" style="margin-top:14px">${act.join('')}</div>` : ''));
    w.addEventListener('click', e => {
      const k = e.target.closest('[data-do]')?.dataset.do; if (!k) return; w.close();
      if (k === 'pay') return pay(r);
      if (k === 'yes') return dialog('Approve', `<p><b>${esc(r.name)}</b> ${r.kind === 'died' ? 'died. The heirs get' : 'leaves and gets'} about <b>${etb(r.facts.pays)}</b>. The exact amount is counted on the day of the payment.</p><div class="as-form"><label>Finance can pay from<input class="pay-input" name="from" type="date" required min="${data.today}" value="${r.pay_from < data.today ? data.today : r.pay_from}"></label><label class="full">Note (if needed)<textarea class="pay-input" name="note" rows="2" maxlength="300"></textarea></label></div>`, { save: 'Approve', onSave: async (_, f) => { await rpc('review_exit', { p_id: r.id, p_yes: true, p_note: f.get('note') || null, p_from: f.get('from') }); say('Approved. Finance pays it out'); await again(); } });
      if (k === 'back') return dialog('The member comes back', `<p><b>${esc(r.name)}</b> becomes a member again with the same number, ${esc(r.member || '')}. Open a new account and sell new shares after this.</p>${reason('Why?')}`, { save: 'Bring back', onSave: async (_, f) => { await rpc('return_member', { p_id: r.id, p_note: f.get('note') }); say(r.name + ' is a member again'); window.vertexHydrateMembers?.(); await again(); } });
      dialog(r.own && r.status === 'Waiting' ? 'Take back' : r.status === 'Approved' ? 'Stop this' : 'Refuse', `<p><b>${esc(r.name)}</b> stays a member.</p>${reason(r.kind === 'left' && !r.own ? 'Reason (the member reads it)' : 'Reason')}`, { save: r.own && r.status === 'Waiting' ? 'Take back' : r.status === 'Approved' ? 'Stop' : 'Refuse', onSave: async (_, f) => { await rpc('review_exit', { p_id: r.id, p_yes: false, p_note: f.get('note') }); say('Saved'); await again(); } });
    });
  }

  /* ---------- pay ---------- */
  function pay(r) {
    const heirs = r.heirs.map((h, i) => ({ ...h, i })).filter(h => !h.at), died = r.kind === 'died', none = !Number(r.facts.pays), first = r.status === 'Approved';
    const row = h => { const amt = h.amount ?? Math.round(Number(r.facts.pays) * h.share) / 100;
      return `<fieldset class="full" data-pay="${h.i}"><legend>${died ? `<label style="display:flex;gap:8px;align-items:center"><input type="checkbox" data-on ${heirs.length === 1 ? 'checked' : ''}> ${esc(h.name)}, ${num(h.share)}%, ${etb(amt)}</label>` : `${esc(h.name)}, ${etb(amt)}`}</legend><div class="as-form" data-more>${died ? '<label>ID number of the heir<input class="pay-input" data-k="id_paper" maxlength="60"></label>' : ''}<label>Paid with<select class="pay-input" data-k="channel">${opts(data.channels.map(c => [c, c]), data.channels.includes('Cash') ? 'Cash' : data.channels[0])}</select></label><label>Receipt or bank number<input class="pay-input" data-k="reference" maxlength="60"></label></div></fieldset>`; };
    const w = dialog(died ? 'Pay the heirs' : 'Pay the member', `${first ? sum(r.facts) : ''}${r.wish ? `<p>The member wants the money by: <b>${esc(r.wish)}</b></p>` : ''}${none ? '<p>There is no money to pay out. The accounts are closed.</p>' : `<div class="as-form">${heirs.map(row).join('')}</div>`}
      <p class="as-sub">${first ? 'This repays the loans, pays the shares back and closes the accounts. It cannot be undone.' : 'The heirs who are not chosen can be paid later.'}</p>`, {
      save: none ? 'Close the membership' : 'Money is paid', onSave: async () => {
        const lines = none ? [] : [...w.querySelectorAll('[data-pay]')].filter(b => !died || b.querySelector('[data-on]').checked).map(b => ({ i: b.dataset.pay, ...Object.fromEntries([...b.querySelectorAll('[data-k]')].map(i => [i.dataset.k, i.value.trim()])) }));
        if (!none && !lines.length) throw new Error('Choose at least one heir.');
        const x = await rpc('pay_exit', { p: { id: r.id, lines } }); window.vertexHydrateMembers?.(); await again();
        K.finished(x.status === 'Done' ? 'The membership has ended' : 'Paid', [`${etb(x.paid)} paid out.`, x.status === 'Done' ? `All accounts of ${r.name} are closed.` : `${num(x.open)} heir${x.open === 1 ? ' is' : 's are'} not paid yet.`]);
      }
    });
    const on = () => w.querySelectorAll('[data-pay]').forEach(b => { const c = b.querySelector('[data-on]'); if (c) { const m = b.querySelector('[data-more]'); m.hidden = !c.checked; m.style.display = c.checked ? '' : 'none'; } });
    w.addEventListener('change', on); on();
  }

  /* ---------- settings, in Admin, Transactions ---------- */
  K.exitRules = (el, o) => {
    const x = o.exit_rules || {}, box = document.createElement('form'), n = (name, label, val, more, hint) => `<label>${label}<input class="pay-input" name="${name}" type="number" required value="${esc(val)}" ${more}><small>${hint}</small></label>`;
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Leaving members</h2><div class="as-form">${n('notice', 'Days between the request and the payment', x.notice ?? 30, 'min="0" max="365"', 'The manager can choose another day. After a death there is no waiting time.')}${n('exit_gm', 'Savings and shares above this go to the General Manager (ETB)', x.gm_above ?? 50000, 'min="0" step="0.01"', 'Smaller amounts are approved by the branch manager.')}${n('exit_fee', 'Fee for ending the membership (ETB)', x.fee ?? 0, 'min="0" step="0.01"', 'Not taken after a death.')}</div><div class="as-foot"><button class="as-btn">Save</button></div></section>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true; const f = new FormData(box);
      try { await rpc('save_exit_rules', { p: { notice: f.get('notice'), gm_above: f.get('exit_gm'), fee: f.get('exit_fee') } }); K.applyOrg(await rpc('org_profile')); say('Rules for leaving members saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  };
})();
