// Payments inside the app: the "Processing payment" screen and the receipt of the design, for the first payment of a
// new member (vxFirstPay) and for deposits, shares and loan payments (vxPayInside).
// Used for a bank or wallet that has no account of Vertex in Admin yet. The payment is then saved with a reference
// of the app and marked as direct in the database. No bank confirms it. The first payment waits for the ID check at the
// branch; the others are booked at once, and the member and the staff get a message.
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

  // The receipt as a picture. It says that the branch still confirms the payment.
  function picture(p) {
    const c = document.createElement('canvas'), g = c.getContext('2d'), rows = [['Member', p.member], ['For', p.what], ['Paid with', p.name], ['Reference', p.reference], ['Time', A.day(p.at, true)], ['Paid to', 'Vertex SACCO']];
    c.width = 900; c.height = 420 + rows.length * 78; const font = (w, s) => { g.font = `${w} ${s}px "Space Grotesk", system-ui, sans-serif`; };
    g.fillStyle = '#fff'; g.fillRect(0, 0, c.width, c.height); g.fillStyle = '#154F4B'; g.fillRect(0, 0, c.width, 120);
    g.fillStyle = '#fff'; font(700, 40); g.fillText('Vertex SACCO', 50, 76); g.fillStyle = '#0F2E2C'; font(600, 28); g.fillText(p.head, 50, 185); font(700, 56); g.fillText(A.etb(p.sum), 50, 252);
    rows.forEach(([k, v], i) => { const y = 330 + i * 78; g.strokeStyle = '#DDE6E2'; g.beginPath(); g.moveTo(50, y - 44); g.lineTo(850, y - 44); g.stroke(); g.fillStyle = '#5B706C'; font(500, 26); g.textAlign = 'left'; g.fillText(k, 50, y); g.fillStyle = '#0F2E2C'; font(700, 26); g.textAlign = 'right'; g.fillText(v, 850, y, 600); g.textAlign = 'left'; });
    g.fillStyle = '#5B706C'; font(500, 24); g.fillText(p.note, 50, c.height - 46);
    c.toBlob(b => { const a = document.createElement('a'); a.href = URL.createObjectURL(b); a.download = `Vertex-${p.reference}.png`; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 5000); });
  }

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
    window.closeTxReceipt = go.onclick = done; window.downloadReceipt = () => picture(p); sheet.classList.add('active');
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
      A.hide('regPayLater', true); receipt({ ...p, head: 'First payment', what: 'Membership registration', note: 'Your branch confirms this payment when it checks your ID.' }, next);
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
    receipt({ name, reference, id: r.tx_ref || 'TXN-' + reference.slice(3), at: new Date().toISOString(), sum: p.amount, member: A.data.name, head: 'Payment from the app', what: WHAT[p.purpose], note: done ? 'This payment is recorded in your account.' : 'Vertex checks this payment. After that your account changes.' }, async () => {
      await vxHome.reload();
      if (done) return vxHome.tell('Payment received', `${A.etb(p.amount)} ${p.purpose === 'loan' ? 'was paid on your loan' : p.purpose === 'shares' ? 'was received for your shares. Vertex approves the shares next' : 'is in your account'}. You also find a message in your notifications.`);
      vxHome.tell('Payment saved', `Vertex checks your payment of ${A.etb(p.amount)}. ${p.purpose === 'loan' ? 'The loan changes' : p.purpose === 'shares' ? 'You get the shares' : 'The balance changes'} after that, and you get a message here.`);
    });
  });
})();
