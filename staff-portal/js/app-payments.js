// Transaction > App Payments: members pay from their bank or wallet and send the reference; an officer checks it here. Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit, nav = document.getElementById('paySubNav'), last = document.getElementById('payPanePending');
  if (!K || !nav || !last) return;
  const { esc, say, rpc, dialog, pill, etb, when } = K;
  const BANK = { TB: 'Telebirr', CBE: 'CBE Birr', CB: 'Commercial Bank of Ethiopia', AW: 'Awash Bank', AM: 'Dashen Amole', BOA: 'Bank of Abyssinia', HB: 'Hibret Bank', ZB: 'Zemen Bank' };
  const FOR = { savings: 'Savings', shares: 'Shares', loan: 'Loan repayment', registration: 'First payment of a new member' }, STATUS = { waiting: ['Waiting', 'wait'], accepted: ['Accepted', 'ok'], refused: ['Refused', 'bad'] };
  window.vxBanks = BANK;
  const NAME = { ...BANK, CH: 'Chapa' };

  const tab = document.createElement('button'), pane = document.createElement('div');
  tab.type = 'button'; tab.className = 'pay-sub-btn'; tab.dataset.payTab = 'app'; tab.innerHTML = 'App Payments <span class="pay-sub-badge" data-ld-badge="notices" hidden></span>';
  tab.onclick = () => window.openPayTab('app', tab);
  nav.querySelector('[data-pay-tab="authorize"]').before(tab);
  pane.id = 'payPaneApp'; pane.className = 'pay-pane'; pane.hidden = true; last.after(pane);
  PAY_PANES.app = pane.id;
  const open = window.openPayTab;
  window.openPayTab = function (t) { const r = open.apply(this, arguments); if (t === 'app') load(); return r; };
  const go = window.navTo;
  window.navTo = function (t) { const r = go.apply(this, arguments); if (t === 'paymentView' && !pane.hidden) load(); return r; };

  let turn = 0;
  async function load() {
    const mine = ++turn;
    if (!pane.childElementCount) pane.innerHTML = '<p class="as-empty">Loading</p>';
    try { const l = await rpc('payment_notice_list'); if (mine === turn) draw(l); }
    catch (e) { if (mine === turn) pane.innerHTML = `<p class="as-err" role="alert">${esc(e.message)}</p>`; }
  }
  const what = r => FOR[r.purpose] + (r.purpose === 'shares' ? `, ${r.shares}` : r.loan ? `, ${r.loan}` : '');
  function draw(list) {
    const n = list.filter(r => r.status === 'waiting').length;
    pane.innerHTML = `<div class="dash-card"><div class="dash-card-header"><div><h3 class="dash-card-title">Payments sent from the app</h3><p class="dash-card-sub">${n ? `${n} waiting. ` : ''}Look for the reference in the bank or wallet statement of Vertex before you accept a payment. Payments made inside the app are booked at once, without a bank.</p></div></div><div data-list></div></div>`;
    K.table(pane.querySelector('[data-list]'), list, [
      ['Sent', r => r.at, r => esc(when(r.at))],
      ['Member', r => `${r.member} ${r.number || ''}`, r => `<b>${esc(r.member)}</b><br><small>${esc(r.number || 'New')}, ${esc(r.branch)}</small>`],
      ['For', what, r => `${esc(what(r))}${r.account ? `<br><small>${esc(r.account)}</small>` : ''}`],
      ['Amount (ETB)', r => r.amount, r => `<b>${esc(Number(r.amount).toLocaleString('en-US', { minimumFractionDigits: 2 }))}</b>`],
      ['Paid to', r => `${NAME[r.provider] || r.provider} ${r.paid_to}`, r => `${esc(NAME[r.provider] || r.provider)}<br><small>${esc(r.direct ? 'Paid in the app, not confirmed by the bank' : r.paid_to)}</small>`],
      ['Reference', r => r.reference, r => `<span class="cbs-code-chip">${esc(r.reference)}</span>`],
      ['Status', r => STATUS[r.status][0], r => `${pill(...STATUS[r.status])}${r.direct && r.status === 'accepted' && !r.by ? `<br><small>Booked by the app, ${esc(r.tx_ref || '')}</small>` : ''}${r.by ? `<br><small>${esc(r.by)}${r.tx_ref ? ', ' + esc(r.tx_ref) : ''}</small>` : ''}${r.reason ? `<br><small>${esc(r.reason)}</small>` : ''}`]
    ], {
      name: 'app-payments', filters: [['statuses', r => STATUS[r.status][0]], ['banks', r => NAME[r.provider] || r.provider]], empty: 'No member has sent a payment from the app yet.',
      actions: r => [...(r.can ? [['yes', 'Accept', ' '], ['no', 'Refuse']] : []), ['view', 'View']],
      onAction: (a, r) => a === 'view' ? view(r) : decide(r, a === 'yes')
    });
  }
  const view = r => K.detail('Payment from the app', [['Member', `${r.member} (${r.number || 'New'})`], ['Branch', r.branch], ['Amount', etb(r.amount)], ['For', what(r)], ['Account', r.account], ['Paid to', NAME[r.provider] || r.provider], ['Number', r.direct ? '' : r.paid_to], ['Reference', r.reference], ['Transaction', r.tx_ref]], [
    [r.direct ? 'Paid in the app' : 'Sent by the member', when(r.at)],
    r.status === 'waiting' ? ['Waits for the check', r.direct ? 'Not confirmed by the bank' : 'Look for the reference in the statement of Vertex', 'now']
      : [r.status === 'accepted' ? r.by ? 'Accepted' : 'Booked by the app' : 'Refused', [r.by, r.decided_at && when(r.decided_at)].filter(Boolean).join(', '), r.status === 'refused' ? 'no' : '', r.reason]]);
  function decide(r, yes) {
    const kv = [['Member', `${r.member} ${r.number || ''}`], ['Amount', etb(r.amount)], ['For', what(r)], ['Paid to', `${NAME[r.provider] || r.provider}, ${r.paid_to}`], ['Reference', r.reference]];
    dialog(yes ? 'Accept this payment' : 'Refuse this payment', `<div class="as-kv">${kv.map(([k, v]) => `<div><span>${k}</span>${esc(v)}</div>`).join('')}</div>
      ${yes ? `<div class="as-form" style="margin-top:14px"><label class="as-check full"><input type="checkbox" required> <span>${r.direct ? 'I checked this payment with the member' : 'I found this reference and this amount in the statement of Vertex'}<small>${r.direct ? `${esc(NAME[r.provider] || r.provider)} is not connected yet, so no bank confirmed this payment. ` : ''}The money is then recorded as a deposit, and the member gets a message.</small></span></label></div>`
        : '<div class="as-form" style="margin-top:14px"><label class="full">Reason<textarea class="pay-input" name="reason" rows="2" minlength="5" maxlength="300" required></textarea><small>The member reads this in the app.</small></label></div>'}`, {
      save: yes ? 'Accept payment' : 'Refuse payment',
      onSave: async (form, f) => {
        const d = await rpc('decide_payment_notice', { p_id: r.id, p_accept: yes, p_reason: yes ? null : f.get('reason') });
        say(!yes ? 'Payment refused. The member was told' : [d.tx_status === 'Completed' ? `Payment recorded, ${d.tx_ref}` : `Deposit ${d.tx_ref} waits for a second person under Authorize Trxns`, d.next].filter(Boolean).join('. '));
        load(); window.vxRefreshBadges?.(); window.vertexSyncFinancialData?.();
      }
    });
  }
})();
