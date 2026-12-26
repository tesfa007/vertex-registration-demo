// The customer receipt of a finished payment, for the staff portal and the customer app.
// vxReceipt.open(reference) asks the database for the payment, so a receipt can only show what was really recorded.
(function () {
  'use strict';
  const base = new URL('../../../assets/', document.currentScript.src).href;
  const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const money = n => Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

  const ONES = 'Zero One Two Three Four Five Six Seven Eight Nine Ten Eleven Twelve Thirteen Fourteen Fifteen Sixteen Seventeen Eighteen Nineteen'.split(' ');
  const TENS = '0 0 Twenty Thirty Forty Fifty Sixty Seventy Eighty Ninety'.split(' ');
  function words(n) {
    if (n < 20) return ONES[n];
    if (n < 100) return TENS[Math.floor(n / 10)] + (n % 10 ? '-' + ONES[n % 10] : '');
    for (const [size, name] of [[1e9, 'Billion'], [1e6, 'Million'], [1e3, 'Thousand'], [100, 'Hundred']]) if (n >= size) return words(Math.floor(n / size)) + ' ' + name + (n % size ? ' ' + words(n % size) : '');
  }
  function inWords(amount) {
    const cents = Math.round(Number(amount) * 100);
    return `ETB ${words(Math.floor(cents / 100))} & ${words(cents % 100)} cents`;
  }

  // What the payment is called, who the member is in it, and the name of the total.
  const KIND = {
    deposit: ['Deposit', 'Depositor', 'Total amount deposited'], withdrawal: ['Withdrawal', 'Paid to', 'Total amount withdrawn'],
    transfer: ['Transfer', 'Sender', 'Total amount transferred'], share_purchase: ['Share Purchase', 'Shareholder', 'Total amount paid for shares'],
    share_refund: ['Share Payment', 'Shareholder', 'Total amount paid to the member'], loan_disbursement: ['Loan Payout', 'Borrower', 'Total amount received'],
    loan_repayment: ['Loan Repayment', 'Borrower', 'Total amount repaid'], fee: ['Fee', 'Member', 'Total fee paid'],
    savings_interest: ['Savings Interest', 'Member', 'Total interest paid'], dividend: ['Dividend', 'Shareholder', 'Total dividend paid'], reversal: ['Correction', 'Member', 'Total amount corrected']
  };
  function lines(r) {
    const own = `${r.account} (${r.account_type})`, k = KIND[r.kind] || ['Payment', 'Member', 'Total amount'], out = [];
    const add = (l, v) => { if (v !== null && v !== undefined && v !== '') out.push([l, v]); };
    if (r.kind === 'transfer') {
      const other = r.other ? `${r.other.name}, ${r.other.account}` : '';
      add('Sender', r.in ? other : r.member); if (!r.in) add('From account', own);
      add('Receiver', r.in ? r.member : other); if (r.in) add('To account', own);
    } else {
      add(k[1], r.member);
      if (r.kind === 'deposit') { add('Paid through', r.channel); add('Bank reference No.', r.channel_ref || 'None'); }
      if (r.kind === 'withdrawal') { add('Paid out through', r.channel); add('Bank reference No.', r.channel_ref || 'None'); }
      if (r.loan) add('Loan No.', r.loan);
      add(r.in ? 'To account' : 'From account', own);
    }
    add('Payment date & time', new Date(r.at).toLocaleString('en-GB', { timeZone: 'Africa/Addis_Ababa', day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', second: '2-digit' }));
    add('Vertex reference No.', r.ref);
    add('Reason / type of service', r.note || k[0]);
    if (r.kind === 'loan_repayment') r.lines.forEach(l => add(l.label, money(l.amount) + ' ETB'));
    else {
      if (r.payout) { add('Approved loan', money(r.payout.approved) + ' ETB'); add('Paid out so far, with this part', money(r.payout.so_far) + ' ETB'); if (Number(r.payout.left)) add('Still to be paid out', money(r.payout.left) + ' ETB'); }
      add({ deposit: 'Deposited amount', transfer: 'Transferred amount', withdrawal: 'Withdrawn amount', loan_disbursement: r.payout ? `Part ${r.payout.no} of the loan` : 'Loan amount' }[r.kind] || 'Amount', money(r.amount) + ' ETB');
      r.lines.forEach(l => add(l.label, `${Number(l.amount) < 0 ? '- ' : ''}${money(Math.abs(l.amount))} ETB`));
    }
    // No charge and no VAT is taken on these three; a fee is always a payment of its own.
    if (['deposit', 'withdrawal', 'transfer'].includes(r.kind)) { add('Service charge', '0.00 ETB'); add('VAT on service charge', '0.00 ETB'); }
    return out;
  }

  function page(r) {
    const o = r.org, k = KIND[r.kind] || ['Payment', 'Member', 'Total amount'], green = /^#[0-9a-f]{6}$/i.test(o.color || '') ? o.color : '#154F4B';
    const pic = v => /^data:image\/(png|jpeg);base64,[A-Za-z0-9+/=]+$/.test(v || '') ? v : '';
    const kv = list => list.filter(x => x[1]).map(([a, b]) => `<tr><th>${esc(a)}</th><td>${esc(b)}</td></tr>`).join('');
    const hex = [0, 1, 2, 3, 4, 5, 6, 7].map(i => `<path d="M${30 + (i % 4) * 52 + (i > 3 ? 26 : 0)} ${8 + (i > 3 ? 45 : 0)}l26 15v30l-26 15l-26 -15v-30z"/>`).join('');
    return `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Receipt ${esc(r.ref)}</title><style>
@page{size:A4;margin:10mm}*{box-sizing:border-box;-webkit-print-color-adjust:exact;print-color-adjust:exact}body{margin:0;font-family:"Plus Jakarta Sans",Arial,Helvetica,sans-serif;color:#10302D;font-size:13px;line-height:1.4;background:#fff}
.top{background:${green};color:#fff;display:flex;justify-content:space-between;align-items:center;gap:16px;padding:18px 26px}.top img{height:50px;max-width:46%;object-fit:contain}.top img.own{background:#fff;border-radius:8px;padding:5px}.top div{text-align:right}.top h1{font-size:22px;margin:0}.top p{margin:2px 0 0;font-size:12px}
.two{position:relative;display:grid;grid-template-columns:1fr 1fr;gap:26px;padding:18px 26px}.two svg{position:absolute;right:0;top:0;width:240px;stroke:${green};fill:none;opacity:.1}.two h2{font-size:14px;margin:0 0 6px;color:${green}}
table{width:100%;border-collapse:collapse}th{text-align:left;font-weight:500;color:#48625F;vertical-align:top}td{font-weight:700;overflow-wrap:anywhere;vertical-align:top}.two th{width:40%;padding:3px 8px 3px 0}.two td{padding:3px 0}
.body{padding:0 26px;position:relative}.bar{background:${green};color:#fff;font-weight:700;font-size:14px;padding:8px 14px}.pay th,.pay td{padding:8px 14px;border-bottom:1px solid ${green}55}.pay th{width:46%}.pay td{text-align:right}.pay tfoot th,.pay tfoot td{background:#E9EEED;border:0;font-weight:800;font-size:15px;color:#10302D}
.words{display:grid;grid-template-columns:auto 1fr;gap:14px;border:1px solid ${green}88;margin-top:14px;padding:10px 14px}.words b{text-align:right}
.sign{display:flex;justify-content:space-between;align-items:center;gap:20px;min-height:26px;margin-top:12px;font-size:12px;color:#48625F}.sign img{height:120px;max-width:180px;object-fit:contain}.sign b{color:#10302D}
.void{border:2px solid #B3261E;color:#B3261E;font-weight:800;text-align:center;padding:8px;margin-bottom:12px}
.foot{border:1px solid ${green}88;margin:14px 26px;padding:10px 14px;text-align:center;font-size:12px}.foot b{display:block;color:${green};font-size:13px}.end{height:16px;background:${green}}
@media screen and (max-width:560px){body{font-size:11.5px}.top{padding:14px}.top img{height:34px}.top h1{font-size:16px}.two{padding:14px;gap:14px;grid-template-columns:1fr}.body{padding:0 10px}.pay th,.pay td{padding:7px 8px}.foot{margin:12px 10px}.words{grid-template-columns:1fr;gap:2px}.words b{text-align:left}.sign img{height:90px}}
</style></head><body><div class="top"><img src="${esc(pic(o.logo) || base + 'logo-dark-transparent.png')}" ${pic(o.logo) ? 'class="own"' : ''} alt="${esc(o.name)}"><div><h1>Customer Receipt</h1><p>${esc(o.name)}</p></div></div>
<div class="two"><svg viewBox="0 0 240 120" aria-hidden="true">${hex}</svg><div><h2>SACCO Information</h2><table>${kv([['Country', 'Ethiopia'], ['City', o.city], ['Address', o.address], ['PO box', o.pobox], ['Tel.', (o.phones || []).join(', ')], ['Email', o.email], ['TIN', o.tin], ['VAT No.', o.vat], ['Receipt No.', r.ref]])}</table></div>
<div><h2>Member Information</h2><table>${kv([['Member name', r.member], ['Member No.', r.number], ['Branch', r.branch]])}</table></div></div>
<div class="body">${r.reversed ? '<div class="void">REVERSED. This payment was taken back and is not valid any more.</div>' : ''}<div class="bar">${esc(k[0])} Information</div>
<table class="pay"><tbody>${lines(r).map(([a, b]) => `<tr><th>${esc(a)}</th><td>${esc(b)}</td></tr>`).join('')}</tbody><tfoot><tr><th>${esc(k[2])}</th><td>${money(r.total)} ETB</td></tr></tfoot></table>
<div class="words"><span>Amount in words</span><b>${esc(inWords(r.total))}</b></div>
<div class="sign"><span>${[r.served_by && 'Served by <b>' + esc(r.served_by) + '</b>', r.approved_by && 'Approved by <b>' + esc(r.approved_by) + '</b>'].filter(Boolean).join('<br>')}</span>${pic(o.stamp) ? `<img src="${esc(o.stamp)}" alt="Stamp">` : ''}</div></div>
<div class="foot"><b>${esc(o.short_name || o.name)}${o.slogan ? ' · ' + esc(o.slogan) : ''}</b>&copy; ${new Date(r.at).toLocaleDateString('en-US', { timeZone: 'Africa/Addis_Ababa', year: 'numeric' })} ${esc(o.name)}. All rights reserved.</div><div class="end"></div></body></html>`;
  }

  async function open(ref) {
    const { data, error } = await window.vertexSupabase.rpc('payment_receipt', { p_ref: ref });
    if (error) throw error;
    document.getElementById('vxReceipt')?.remove();
    const back = document.activeElement, box = document.createElement('div');
    box.id = 'vxReceipt'; box.setAttribute('role', 'dialog'); box.setAttribute('aria-modal', 'true'); box.setAttribute('aria-label', 'Receipt ' + ref);
    box.style.cssText = 'position:fixed;inset:0;z-index:100000;background:rgba(7,35,32,.6);display:flex;align-items:center;justify-content:center;padding:12px';
    const btn = 'border-radius:9999px;padding:12px 22px;min-height:44px;font:700 13px/1.2 inherit;font-family:inherit;cursor:pointer;';
    box.innerHTML = `<div style="background:#fff;border-radius:16px;overflow:hidden;display:flex;flex-direction:column;width:min(800px,100%);height:min(1100px,100%)"><iframe title="Receipt" style="border:0;flex:1;width:100%;min-height:0"></iframe>
      <div style="display:flex;gap:10px;justify-content:flex-end;padding:12px 16px;border-top:1px solid rgba(21,79,75,.14)"><button type="button" data-close style="${btn}background:#fff;color:#154F4B;border:1px solid rgba(21,79,75,.3)">Close</button><button type="button" data-print style="${btn}background:#154F4B;color:#fff;border:0">Print or save as PDF</button></div></div>`;
    const frame = box.querySelector('iframe'), close = () => { box.remove(); removeEventListener('keydown', key, true); back?.focus?.(); };
    const key = e => { if (e.key === 'Escape') { e.stopPropagation(); close(); } };
    frame.srcdoc = page(data);
    box.querySelector('[data-close]').onclick = close; box.onclick = e => { if (e.target === box) close(); };
    box.querySelector('[data-print]').onclick = () => { frame.contentWindow.focus(); frame.contentWindow.print(); };
    addEventListener('keydown', key, true);
    document.body.appendChild(box); box.querySelector('[data-print]').focus();
  }
  window.vxReceipt = { open, page, inWords };
})();
