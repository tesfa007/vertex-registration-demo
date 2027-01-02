// Transaction > Back Date Posting: a deposit or withdrawal of an earlier day, always checked by a second person. Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K || !K.card) return;
  const { esc, say, rpc, rows, pill, card, isSuper, isTop, can } = K, sb = () => window.vertexSupabase;
  const money = n => Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const day = v => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: '2-digit', month: 'short', year: 'numeric' });
  const before = (v, n) => new Date(Date.parse(v + 'T00:00:00Z') - n * 864e5).toISOString().slice(0, 10);
  const when = v => new Date(v).toLocaleString('en-GB', { timeZone: 'Africa/Addis_Ababa', dateStyle: 'medium', timeStyle: 'short' });
  const STATUS = { Pending: ['Waiting', 'wait'], Completed: ['Booked', 'ok'], Rejected: ['Refused', 'bad'] }, TYPE = { deposit: 'Deposit', withdrawal: 'Withdrawal' };
  const CHANNELS = [['Cash', 'Cash desk'], ['Bank Transfer', 'Bank transfer'], ['Telebirr SuperApp', 'Telebirr'], ['CBE Birr', 'CBE Birr'], ['AwashBirr', 'AwashBirr'], ['Dashen Amole', 'Dashen Amole'], ['Chapa Gateway', 'Chapa']];

  // Admin > Transactions: how many days back are possible.
  K.backDays = (el, o) => {
    if (!('back_days' in o)) return;
    const box = document.createElement('form'); box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Entries with an earlier date</h2><p class="as-sub" style="margin-bottom:12px">For a deposit or withdrawal that was forgotten on its day. A second person always approves it. Closed periods and months with paid savings interest stay as they are.</p>
      <div class="as-form"><label>How many days back<input class="pay-input" name="days" type="number" min="0" max="366" step="1" required value="${esc(o.back_days)}"><small>0 switches it off.</small></label></div></section><button class="as-btn">Save earlier dates</button>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      const n = Number(box.elements.days.value);
      try { await rpc('save_back_days', { p_days: n }); K.applyOrg(await rpc('org_profile')); say(n ? `Saved. Entries can be up to ${n} day${n === 1 ? '' : 's'} back` : 'Saved. Entries with an earlier date are switched off'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  };

  K.backDate = async box => {
    const d = await rpc('back_date_list'), open = d.days > 0 && d.first < d.today, last = before(d.today, 1), types = Object.keys(TYPE).filter(t => isSuper() || can('finance.' + t)), chan = window.vxOrg?.channels, key = crypto.randomUUID();
    const why = !d.days ? `Entries with an earlier date are switched off. ${isTop() ? 'You can switch them on in Admin, Transactions.' : 'A Super Admin can switch them on in Admin, Transactions.'}`
      : !open ? 'No earlier day is open now. A closed period and a month with paid savings interest stay as they are.' : `Open days: ${day(d.first)} to ${day(last)}. The entry counts for the day you choose, in all reports and for the interest. Another person approves it under Authorize Trxns.`;
    box.innerHTML = card('Post with an earlier date', 'For a deposit or withdrawal that was forgotten on its day.', `<p class="ld-note">${esc(why)}</p>
      ${open && d.can && types.length ? `<form data-form style="margin-top:14px"><p class="as-err" role="alert" hidden></p><div class="as-form">
        <label>Account number<input class="pay-input" name="account" autocomplete="off" required><small data-who>Type the full account number.</small></label>
        <label>Day<input class="pay-input" name="day" type="date" min="${d.first}" max="${last}" required></label>
        <label>Type<select class="pay-input" name="type">${types.map(t => `<option value="${t}">${TYPE[t]}</option>`).join('')}</select></label>
        <label>Amount (ETB)<input class="pay-input" name="amount" type="number" min="0.01" step="0.01" required></label>
        <label>Payment mode<select class="pay-input" name="channel">${CHANNELS.filter(c => !chan || chan.includes(c[0])).map(c => `<option value="${c[0]}">${c[1]}</option>`).join('')}</select></label>
        <label>Reference number<input class="pay-input" name="ref" maxlength="60" autocomplete="off" ${window.vxOrg?.reference_required ? 'required' : ''}></label>
        <label class="full">Why is the date earlier<input class="pay-input" name="reason" minlength="5" maxlength="120" required></label></div>
        <button class="as-btn" style="margin-top:14px">Send for approval</button></form>` : ''}`) + '<section class="dash-card ld-card" style="margin-top:14px"><h3 class="dash-card-title">Entries with an earlier date</h3><div data-list style="margin-top:12px"></div></section>';
    K.table(box.querySelector('[data-list]'), d.rows, [
      ['Reference', r => r.ref, r => `<span class="cbs-code-chip">${esc(r.ref)}</span>`],
      ['Day', r => r.day, r => `<b>${esc(day(r.day))}</b>`],
      ['Entered', r => r.entered, r => `${esc(when(r.entered))}<br><small>${esc(r.by || '')}</small>`],
      ['Member', r => `${r.member} ${r.number || ''} ${r.account}`, r => `<b>${esc(r.member)}</b><br><small>${esc(r.account)}, ${esc(r.branch)}</small>`],
      ['Type', r => TYPE[r.type], r => `${TYPE[r.type]}<br><small>${esc(r.channel || '')}</small>`],
      ['Amount (ETB)', r => r.amount, r => `<b>${money(r.amount)}</b>`],
      ['Status', r => STATUS[r.status][0], r => `${pill(...STATUS[r.status])}${r.checker ? `<br><small>${esc(r.checker)}</small>` : ''}`],
      ['Note', r => r.note || '']
    ], { name: 'earlier-date-entries', filters: [['statuses', r => STATUS[r.status][0]]], empty: 'No entries with an earlier date yet.' });

    const form = box.querySelector('[data-form]'); if (!form) return;
    const E = form.elements, who = box.querySelector('[data-who]'), err = form.querySelector('.as-err'), btn = form.querySelector('.as-btn');
    let acc = null, turn = 0;
    const find = async () => {
      const mine = ++turn, no = E.account.value.trim(); acc = null;
      if (!no) { who.textContent = 'Type the full account number.'; return; }
      const [a] = await rows(sb().from('accounts').select('id, account_number, category, status, member_id').eq('account_number', no));
      if (mine !== turn) return;
      const m = a && REG_CUSTOMERS.find(c => c._dbId === a.member_id);
      acc = a || null; who.textContent = a ? `${m?.name || 'Member'}, ${a.category}, ${a.status}` : 'This account was not found.';
    };
    E.account.onchange = () => { err.hidden = true; return find().catch(x => { who.textContent = x.message; }); };
    form.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true;
      try {
        await find(); if (!acc) throw new Error('This account was not found');
        const r = await rpc('request_back_dated', { p_type: E.type.value, p_key: key, p_account_id: acc.id, p_amount: Number(E.amount.value), p_day: E.day.value, p_gateway: E.channel.value, p_gateway_ref: E.ref.value.trim() || null, p_reason: E.reason.value });
        say(`${TYPE[E.type.value]} ${r.tx_ref} for ${day(E.day.value)} waits for approval under Authorize Trxns`); window.vertexSyncFinancialData?.(); window.vxRefreshBadges?.(); window.renderAllFinanceModules();
      } catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'nearest' }); btn.disabled = false; }
    };
  };
})();
