// Payments inside the app: the "Processing payment" screen and the receipt of the design, for the first payment of a
// new member (vxFirstPay) and for deposits, shares and loan payments (vxPayInside).
// Used for a bank or wallet that has no account of Vertex in Admin yet. The payment is then saved with a reference
// of the app and marked as direct in the database. No bank confirms it. All of them are booked at once, and the member and
// the staff get a message. The first payment opens the account, or waits for the ID check when that is switched off in Admin.
// Admin, Transactions has the switch. When a real payment service is connected, turn the switch off there and use
// vxServices.payWithChapa in customer-verify.js. Load after customer-verify.js.
(function () {
  'use strict';
  const $ = id => document.getElementById(id), A = window.vxApp, nap = ms => new Promise(r => setTimeout(r, ms));
  const code = () => { const L = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; return 'VX-' + [...crypto.getRandomValues(new Uint8Array(10))].map(n => L[n % 32]).join(''); };

  async function processing(name) {
    const stage = $('phoneStage'), light = stage.classList.contains('vx-light') || stage.dataset.theme === 'light', host = document.createElement('div');
    host.id = 'vxReceiptHost'; host.style.cssText = 'position:absolute;inset:0;z-index:2147483647;border-radius:inherit;overflow:hidden';
    const r = host.attachShadow({ mode: 'open' });
    r.innerHTML = `<style>*{box-sizing:border-box;margin:0;font-family:"Space Grotesk",system-ui,sans-serif}.w{height:100%;display:flex;flex-direction:column;padding:56px 22px 26px;background:${light ? '#fff;color:#0F2E2C' : '#070F08;color:#fff'}}
      .c{margin:auto;text-align:center}.s{width:76px;height:76px;margin:0 auto 22px;border-radius:50%;border:6px solid rgba(98,240,137,.2);border-top-color:#2FBF66;animation:t .8s linear infinite}@keyframes t{to{transform:rotate(360deg)}}
      h2{font-size:22px}p{font-size:13px;opacity:.65;margin-top:6px}@media(prefers-reduced-motion:reduce){.s{animation-duration:2.4s}}</style><div class="w" role="status"><div class="c"><div class="s"></div><h2>Processing payment</h2><p></p></div></div>`;
    const say = r.querySelector('p'); say.textContent = `Connecting to ${name}…`; stage.appendChild(host);
    await nap(1100); say.textContent = 'Checking your payment…'; await nap(1300); host.remove();
  }

  // The receipt of the design. A booked payment comes from the database. Before that (the first payment of an application,
  // or a payment that staff still check) the app draws it with what it knows.
  const KIND = { savings: 'deposit', shares: 'share_purchase', loan: 'loan_repayment' };
  const paper = p => p.tx ? vxReceipt.open(p.tx) : vxReceipt.show({ kind: KIND[p.purpose] || 'first', org: { ...A.settings().org }, member: p.member, number: A.data?.member?.number, branch: p.branch || A.data?.member?.branch, at: p.at, ref: p.reference, channel: p.name,
    amount: p.sum, total: p.sum, in: p.purpose !== 'loan', lines: p.purpose === 'loan' ? [{ label: 'Loan payment', amount: p.sum }] : [], waiting: !!p.wait });

  function receipt(p, next) {
    const sheet = $('modalReceipt'), account = $('recAccount'), label = account.previousElementSibling, open = $('recOpen'), old = { parent: sheet.parentNode, after: sheet.nextSibling, z: sheet.style.zIndex, label: label.textContent, close: window.closeTxReceipt, download: window.downloadReceipt, style: open.getAttribute('style') };
    const text = A.text; text('recHead', 'Payment Successful'); text('recAmt', A.etb(p.sum)); text('recTitle', p.what); text('recId', p.id); text('recMethod', p.name); text('recRef', p.reference); text('recTime', A.day(p.at, true));
    label.textContent = 'Paid to'; account.textContent = 'Vertex SACCO'; A.hide(open, false);
    const fit = document.createElement('style'), P = 'html body #phoneStage#phoneStage#phoneStage #modalReceipt ';
    fit.textContent = `${P}.rc-hero{padding:0 0 10px!important;margin:0!important}${P}.rc-check{margin-bottom:6px!important}${P}.rc-row{padding:9px 0!important}${P}.rc-rows{margin-bottom:10px!important;flex:none!important}${P}.btn-sheet-submit{position:static!important;margin:0!important;flex:none!important;min-height:46px!important;height:46px!important}`;
    const go = document.createElement('button'), bar = document.createElement('div'); go.type = 'button'; go.className = 'btn-sheet-submit'; go.id = 'recNext'; go.textContent = 'Continue';
    bar.style.cssText = 'display:flex;flex-direction:column;gap:8px;flex:none'; open.before(bar); bar.append(open, go); document.head.appendChild(fit);
    $('phoneStage').appendChild(sheet); sheet.style.zIndex = 2147483000;
    // Continue, the X and a tap next to the window all go on: the payment is done.
    const done = () => {
      sheet.classList.remove('active'); fit.remove(); bar.before(open); bar.remove(); open.setAttribute('style', old.style || ''); label.textContent = old.label; sheet.style.zIndex = old.z; old.parent.insertBefore(sheet, old.after);
      window.closeTxReceipt = old.close; window.downloadReceipt = old.download; next();
    };
    window.closeTxReceipt = go.onclick = done; window.downloadReceipt = () => paper(p).catch(e => showToast(A.words(e))); sheet.classList.add('active');
  }

  // The banks stand in one row that a finger moves. The wheel of a mouse moves it too, so all of them can be reached on a computer.
  $('regGatewayGrid').addEventListener('wheel', e => {
    const g = e.currentTarget, before = g.scrollLeft; if (Math.abs(e.deltaY) <= Math.abs(e.deltaX)) return;
    g.style.scrollSnapType = 'none'; g.scrollLeft += e.deltaY; if (g.scrollLeft !== before) e.preventDefault();
  }, { passive: false });

  // p: { name, provider, sum, member }. After the payment it also has reference, id and at. A payment that was made is only shown again.
  let busy = false;
  window.vxFirstPay = async function (p, next) {
    if (busy) return; busy = true;
    try {
      if (!p.at) {
        const bar = $('chapaProgressBar'), chapa = p.provider === 'CH'; if (chapa) { bar.style.width = '35%'; A.text('chapaStatusText', 'Connecting to Chapa...'); }
        await processing(p.name); p.reference = code(); p.id = 'TXN-' + p.reference.slice(3); p.at = new Date().toISOString();
        if (chapa) { bar.style.width = '100%'; A.text('chapaStatusText', 'Payment confirmed'); }
      }
      A.hide('regPayLater', true); receipt({ ...p, wait: !A.settings()?.auto, what: 'Membership registration' }, next);
    } finally { busy = false; }
  };

  // A deposit, shares or a loan payment of a signed-in member. p goes to send_payment_notice. The receipt comes only
  // after the database saved the payment. ui: { btn, err, close }. A second try after a lost connection keeps the
  // reference, so that the same payment is never saved twice.
  const WHAT = { savings: 'Savings deposit', shares: 'Share purchase', loan: 'Loan payment' }; let last = null;
  window.vxPayInside = (p, ui) => A.busy($(ui.btn), ui.err, async () => {
    const key = JSON.stringify(p), name = A.payName(p.provider); if (last?.key !== key) last = { key, reference: code() };
    const { reference } = last; await processing(name);
    const r = await A.rpc('send_payment_notice', { p: { ...p, reference, direct: true } }), done = r.status === 'accepted';
    last = null; ui.close();
    receipt({ name, reference, id: r.tx_ref || 'TXN-' + reference.slice(3), at: new Date().toISOString(), sum: p.amount, member: A.data.name, what: WHAT[p.purpose], purpose: p.purpose, tx: done && r.tx_ref, wait: !done }, async () => {
      await vxHome.reload();
      if (done) return vxHome.tell('Payment received', `${A.etb(p.amount)} ${p.purpose === 'loan' ? 'was paid on your loan' : p.purpose === 'shares' ? A.settings().auto ? 'was paid for your shares. They are in your account' : 'was received for your shares. Vertex approves the shares next' : 'is in your account'}. You also find a message in your notifications.`);
      vxHome.tell('Payment saved', `Vertex checks your payment of ${A.etb(p.amount)}. ${p.purpose === 'loan' ? 'The loan changes' : p.purpose === 'shares' ? 'You get the shares' : 'The balance changes'} after that, and you get a message here.`);
    });
  });
})();
