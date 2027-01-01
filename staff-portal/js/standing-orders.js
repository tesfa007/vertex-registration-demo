// Transactions > Standing Orders: a fixed transfer of a member that repeats every week or month. Also in the profile of the member, and the rules in Admin, Transactions.
// The database checks and sends (ask_standing, review_standing, change_standing; the batch job standing_orders). Load after member-extras.js and live-data.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K || !K.card) return;
  const { esc, rpc, say, when, dialog, pill, opts } = K;
  const money = v => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), day = v => v ? new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'short', year: 'numeric' }) : '';
  if (typeof PAY_PANES === 'object') PAY_PANES.standing = 'payPaneStanding';
  const DAYS = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'], often = r => r.every === 'week' ? `Every ${DAYS[r.day - 1]}` : `Every month on day ${r.day}`;
  const ST = { Pending: ['Waits for approval', 'wait'], Active: ['On', 'ok'], Paused: ['Paused', 'review'], Refused: ['Refused', 'bad'], Ended: ['Ended', ''] };
  const facts = list => `<div class="as-kv">${list.filter(Boolean).map(([k, v]) => `<div><span>${k}</span>${esc(v)}</div>`).join('')}</div>`, btn = (act, text, alt = 1) => `<button type="button" class="as-btn${alt ? ' alt' : ''} sm" data-so="${act}">${text}</button>`;
  const why = (title, save, run) => dialog(title, '<div class="as-form"><label class="full">Reason<textarea class="pay-input" name="note" rows="2" minlength="5" maxlength="300" required></textarea></label></div>', { save, onSave: async (_, f) => { await run(f.get('note')); } });
  const table = (rows, act, member) => `<div class="as-table-wrap"><table class="dash-table"><thead><tr>${member ? '<th>Member</th>' : ''}<th>From and to</th><th class="ld-r">Amount (ETB)</th><th>How often</th><th>Next</th><th>Status</th><th></th></tr></thead><tbody>${rows.map(r => `<tr>${member ? `<td><b>${esc(r.member)}</b><div class="as-sub">${esc(r.number)}</div></td>` : ''}<td>${esc(r.from_no)} to <b>${esc(r.to_no)}</b><div class="as-sub">${r.own ? 'Own account' : esc(r.to_name)}</div></td><td class="ld-r"><b>${money(r.amount)}</b></td><td>${often(r)}${r.last ? `<div class="as-sub">Until ${day(r.last)}</div>` : ''}</td><td>${r.next ? day(r.next) : ''}</td><td>${pill(...ST[r.status])}<div class="as-sub">${esc((r.status === 'Active' ? r.result : r.status === 'Pending' ? r.by : r.status_note) || '')}</div></td><td><button type="button" class="as-btn${r.can ? '' : ' alt'} sm" data-${act}="soopen" data-id="${esc(r.id)}">${r.can ? 'Decide' : 'Open'}</button></td></tr>`).join('')}</tbody></table></div>`;

  // accounts: the open accounts of one member, when the form opens from the profile.
  function ask(D, done, accounts) {
    const from = accounts ? `<select class="pay-input" name="from" required>${opts(accounts.map(a => [a.number, `${a.number}, ${a.category}${a.balance == null ? '' : ', ETB ' + money(a.balance)}`]), accounts.length === 1 ? accounts[0].number : '', accounts.length === 1 ? undefined : 'Choose')}</select>` : '<input class="pay-input" name="from" inputmode="numeric" required autocomplete="off" placeholder="Account number">';
    const d = dialog('New standing order', `<div class="as-form"><label>From account${from}<small data-from></small></label><label>To account<input class="pay-input" name="to" inputmode="numeric" required autocomplete="off" placeholder="Account number"><small data-to></small></label>
      <label>Amount (ETB)<input class="pay-input" name="amount" type="number" min="0.01" step="0.01" required></label><label>How often<select class="pay-input" name="every">${opts([['month', 'Every month'], ['week', 'Every week']], 'month')}</select></label><label>Payment day<select class="pay-input" name="day"></select><small data-hint></small></label>
      <label>First day<input class="pay-input" name="first" type="date" min="${D.today}" value="${D.today}" required></label><label>Last day (optional)<input class="pay-input" name="last" type="date" min="${D.today}"><small>Without a last day it runs until somebody ends it</small></label><label>Number of the signed paper<input class="pay-input" name="paper" minlength="2" maxlength="60" required></label><label class="full">Note for the statement (optional)<input class="pay-input" name="note" maxlength="80" placeholder="Rent"></label></div>
      <p class="as-err" data-problem role="status" hidden></p><p class="as-sub" style="margin-top:12px">Another person approves it. The member gets a message in the app, and again each time money is sent.</p>`, {
      save: 'Send for approval', onSave: async (_, f) => { const r = await rpc('ask_standing', { p: Object.fromEntries(f) }); say(`${r.number} waits for approval`); window.vxRefreshBadges?.(); done(); }
    });
    const el = d.querySelector('form').elements, q = s => d.querySelector(s); let turn = 0, timer;
    const days = () => { const w = el.every.value === 'week'; el.day.innerHTML = opts(w ? DAYS.map((x, i) => [i + 1, x]) : Array.from({ length: 31 }, (_, i) => [i + 1, i === 30 ? '31 (last day)' : String(i + 1)]), w ? 1 : Number(D.today.slice(8))); q('[data-hint]').textContent = w ? '' : 'A shorter month uses its last day'; };
    // Shows who owns both accounts before anything is saved.
    const look = async () => {
      const mine = ++turn, a = el.from.value.trim(), b = el.to.value.trim(); q('[data-from]').textContent = q('[data-to]').textContent = ''; q('[data-problem]').hidden = true; if (!a && !b) return;
      let r; try { r = await rpc('look_standing', { p_from: a, p_to: b, p_amount: el.amount.value }); } catch (e) { r = { problem: e.message }; } if (mine !== turn) return;
      q('[data-from]').textContent = accounts ? '' : r.from || ''; q('[data-to]').textContent = r.to || ''; const p = r.problem; if (!p || !a || !b || (!el.amount.value && /amount/.test(p))) return; q('[data-problem]').textContent = p; q('[data-problem]').hidden = false;
    };
    el.every.onchange = days; days(); [el.from, el.to, el.amount].forEach(i => { i.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(look, 400); }); });
  }

  async function open(r, done) {
    const over = async () => { window.vxRefreshBadges?.(); done(); };
    const d = dialog(`Standing order ${r.number}`, facts([['Status', ST[r.status][0]], ['Member', r.member], ['From', `${r.from_no}, ${r.from_kind}`], ['To', `${r.to_no}, ${r.to_name}`], ['Amount', 'ETB ' + money(r.amount)], ['How often', often(r)], ['First day', day(r.first)], ['Last day', r.last ? day(r.last) : 'No last day'], r.next && ['Next payment', day(r.next)], ['Sent so far', `${r.paid} time${r.paid === 1 ? '' : 's'}`], ['Signed paper', r.paper], r.note && ['Note', r.note], ['Asked by', `${r.by || ''}, ${when(r.at)}`], r.reviewer && ['Decided by', r.reviewer]])
      + (r.status_note ? `<p class="as-sub" style="margin-top:10px">${esc(r.status_note)}</p>` : '') + `<div class="as-row" style="margin-top:14px">${r.can ? btn('yes', 'Approve', 0) + btn('no', 'Refuse') : r.mine ? btn('no', 'Take back') : ''}${r.can_change ? (r.status === 'Active' ? btn('Paused', 'Pause') : btn('Active', 'Start again', 0)) + btn('Ended', 'End it') : ''}</div><div data-past></div>`);
    d.addEventListener('click', async e => {
      const b = e.target.closest('[data-so]'); if (!b) return; const k = b.dataset.so;
      if (k === 'yes' || k === 'Active') { b.disabled = true; try { await (k === 'yes' ? rpc('review_standing', { p_id: r.id, p_yes: true }) : rpc('change_standing', { p_id: r.id, p_to: 'Active' })); d.close(); say(k === 'yes' ? 'Approved' : 'It runs again'); over(); } catch (x) { b.disabled = false; say(x.message, true); } return; }
      d.close(); why({ no: r.can ? 'Refuse the standing order' : 'Take back the standing order', Paused: 'Pause the standing order', Ended: 'End the standing order' }[k], { no: 'Save', Paused: 'Pause', Ended: 'End it' }[k], async n => { await (k === 'no' ? rpc('review_standing', { p_id: r.id, p_yes: false, p_note: n }) : rpc('change_standing', { p_id: r.id, p_to: k, p_note: n })); say('Saved'); over(); });
    });
    if (!['Pending', 'Refused'].includes(r.status)) try { const l = await rpc('standing_history', { p_id: r.id }); d.querySelector('[data-past]').innerHTML = '<h4 style="margin:18px 0 8px;font-size:13px;color:var(--pri)">Payments</h4>' + (l.length ? `<div class="as-table-wrap"><table class="dash-table"><thead><tr><th>Payment day</th><th>Result</th><th>Reference</th></tr></thead><tbody>${l.map(x => `<tr><td>${day(x.due)}</td><td>${pill(x.result === 'Paid' ? 'Sent' : 'Missed', x.result === 'Paid' ? 'ok' : 'bad')}</td><td>${esc(x.ref || x.note || '')}<div class="as-sub">${esc(when(x.at))}</div></td></tr>`).join('')}</tbody></table></div>` : '<p class="as-empty">Nothing sent yet.</p>'); } catch (_) { /* the details above are still useful */ }
  }

  /* ---------- the page under Transactions ---------- */
  const st = { branch: '', show: 'open' };
  K.standingOrders = async box => {
    const branches = K.isSuper() ? await K.loadBranches().catch(() => []) : [], D = await rpc('standing_list', { p_branch: st.branch || null }), again = () => window.renderAllFinanceModules();
    const rows = D.rows.filter(r => st.show === 'all' || !['Refused', 'Ended'].includes(r.status)), on = D.rows.filter(r => r.status === 'Active'), n = s => D.rows.filter(r => r.status === s).length;
    box.innerHTML = K.tiles([['Running', String(on.length), 'Sent by the system'], ['Waiting for approval', String(n('Pending')), 'By another person'], ['Paused', String(n('Paused')), 'Nothing is sent'], ['Next payments', 'ETB ' + money(on.reduce((s, r) => s + Number(r.amount), 0)), 'One time each']])
      + K.card('Standing orders', `A fixed transfer that repeats by itself. ${!D.rules.on ? 'They are switched off in Admin, Transactions.' : D.job ? 'The system sends them every day. The time is in Settings, Batch Jobs.' : 'The batch job that sends them is not running. Start it in Settings, Batch Jobs.'}`,
        `<div class="as-tools">${branches?.length ? `<label class="ld-f">Branch<select class="pay-input" name="branch">${opts(branches.map(b => [b.id, b.name]), st.branch, 'All branches')}</select></label>` : ''}<label class="ld-f">Show<select class="pay-input" name="show">${opts([['open', 'Open ones'], ['all', 'All, with ended ones']], st.show)}</select></label></div>` + (rows.length ? table(rows, 'so-row', true) : '<p class="as-empty">No standing order yet.</p>'), D.ask && D.rules.on ? '<button type="button" class="as-btn sm" data-so-new>New standing order</button>' : '');
    box.onclick = e => { if (e.target.closest('[data-so-new]')) return ask(D, again); const b = e.target.closest('[data-so-row]'); if (b) open(D.rows.find(r => r.id === b.dataset.id), again); };
    box.onchange = e => { if (e.target.name in st) { st[e.target.name] = e.target.value; again(); } };
  };

  /* ---------- in the profile of a member, under the accounts ---------- */
  K.standingPart = P => {
    const D = P.standing; if (!D) return ''; const may = D.ask && D.rules.on && P.accounts.some(a => a.status === 'Verified'); if (!D.rows.length && !may) return '';
    return `<h4 style="margin:22px 0 8px;font-size:13px;color:var(--pri)">Standing orders</h4>${may ? '<div class="as-row" style="margin-bottom:10px"><button type="button" class="as-btn alt sm" data-do="so" data-id="">New standing order</button></div>' : ''}` + (D.rows.length ? table(D.rows, 'do') : '<p class="as-empty">No standing order.</p>');
  };
  if (K.extras) Object.assign(K.extras.DO, { so: (_, P, load) => ask(P.standing, load, P.accounts.filter(a => a.status === 'Verified' && a.category !== 'Time Deposit')), soopen: (id, P, load) => open(P.standing.rows.find(r => r.id === id), load) });

  /* ---------- settings, in Admin, Transactions ---------- */
  K.standingRules = (el, o) => {
    const r = o.standing_rules; if (!r) return; const box = document.createElement('form'); box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Standing orders</h2><div class="as-form"><label>Send standing orders<select class="pay-input" name="so_on">${opts([['true', 'Yes'], ['false', 'No']], String(r.on))}</select><small>The time is in Settings, Batch Jobs</small></label><label>Always stays in the account (ETB)<input class="pay-input" name="so_keep" type="number" min="0" step="0.01" required value="${esc(r.keep)}"><small>This money is never sent</small></label>
      <label>Days to try when money is missing<input class="pay-input" name="so_tries" type="number" min="1" max="6" required value="${esc(r.tries)}"><small>After that the payment is skipped and the member gets a message</small></label><label>Pause after this many missed in a row<input class="pay-input" name="so_misses" type="number" min="1" max="12" required value="${esc(r.misses)}"><small>The branch gets a message and can start it again</small></label></div><div class="as-row" style="margin-top:14px"><button class="as-btn">Save</button></div></section>`;
    el.appendChild(box); const err = box.querySelector('.as-err'), b = box.querySelector('.as-btn');
    box.onsubmit = async e => { e.preventDefault(); b.disabled = true; err.hidden = true; const f = new FormData(box); try { await rpc('save_standing_rules', { p: { on: f.get('so_on'), keep: f.get('so_keep'), tries: f.get('so_tries'), misses: f.get('so_misses') } }); K.applyOrg(await rpc('org_profile')); say('Rules for standing orders saved'); } catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); } b.disabled = false; };
  };
})();
