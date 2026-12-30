// The customer receipt of a finished payment, for the staff portal and the customer app.
// vxReceipt.open(reference) asks the database for the payment, so a receipt can only show what was really recorded.
(function () {
  'use strict';
  const art = new URL('../assets/receipt/', document.currentScript.src).href;
  const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const money = n => Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

  const ONES = 'Zero One Two Three Four Five Six Seven Eight Nine Ten Eleven Twelve Thirteen Fourteen Fifteen Sixteen Seventeen Eighteen Nineteen'.split(' ');
  const TENS = '0 0 Twenty Thirty Forty Fifty Sixty Seventy Eighty Ninety'.split(' ');
  function words(n) {
    if (n < 20) return ONES[n];
    if (n < 100) return TENS[Math.floor(n / 10)] + (n % 10 ? ' ' + ONES[n % 10] : '');
    for (const [size, name] of [[1e9, 'Billion'], [1e6, 'Million'], [1e3, 'Thousand'], [100, 'Hundred']]) if (n >= size) return words(Math.floor(n / size)) + ' ' + name + (n % size ? ' ' + words(n % size) : '');
  }
  function inWords(amount) {
    const cents = Math.round(Number(amount) * 100);
    return `ETB ${words(Math.floor(cents / 100))} & ${words(cents % 100)} cents`;
  }

  // Title of the table, who the member is in it, the name of the total, the reason when nothing else was written.
  const KIND = {
    deposit: ['Deposit', 'Depositor', 'Total amount deposited', 'Savings deposit'], withdrawal: ['Withdrawal', 'Account holder', 'Total amount withdrawn', 'Cash withdrawal'],
    transfer: ['Money Transfer', 'Sender', 'Total amount sent', 'Money transfer'], share_purchase: ['Share Purchase', 'Buyer', 'Total amount paid', 'Share capital purchase'],
    share_refund: ['Share Payment', 'Shareholder', 'Total amount paid to the member', 'Share payment'], loan_disbursement: ['Loan Disbursement', 'Borrower', 'Total amount received', 'Loan disbursement'],
    loan_repayment: ['Loan Repayment', 'Payer', 'Total amount repaid', 'Loan repayment'], fee: ['Fee Payment', 'Payer', 'Total amount paid', 'Fee'],
    savings_interest: ['Savings Interest', 'Receiver', 'Total amount received', 'Savings interest'], dividend: ['Dividend', 'Receiver', 'Total amount received', 'Dividend'], reversal: ['Correction', 'Member', 'Total amount corrected', 'Correction'],
    first: ['Payment', 'Payer', 'Total amount paid', 'Membership registration']
  };
  const kind = r => r.kind === 'transfer' && r.in ? ['Money Received', 'Receiver', 'Total amount received', 'Money transfer'] : KIND[r.kind] || ['Payment', 'Member', 'Total amount', 'Payment'];
  const inside = r => !r.channel || /^Vertex/.test(r.channel);
  function lines(r) {
    const own = r.account && `${r.account} (${r.account_type})`, k = kind(r), out = [], etb = n => money(n) + ' ETB';
    const add = (l, v) => { if (v !== null && v !== undefined && v !== '') out.push([l, String(v)]); };
    const bank = (desk, label, no) => { if (inside(r)) return; const cash = /cash/i.test(r.channel); add(cash ? desk : label, r.channel); if (!cash) add(no, r.channel_ref); };
    if (r.kind === 'transfer') {
      const other = r.other ? `${r.other.name}, ${r.other.account}` : '';
      add('Sender', r.in ? other : r.member); if (!r.in) add('From account', own);
      add('Receiver', r.in ? r.member : other); if (r.in) add('To account', own);
    } else {
      if (r.kind === 'loan_disbursement') add('Lender', r.org.short_name || r.org.name);
      add(k[1], r.member);
      if (['withdrawal', 'share_refund'].includes(r.kind)) bank('Paid out at', 'Paid out via', 'Payout FT No.'); else if (!r.in || ['deposit', 'first'].includes(r.kind)) bank('Paid at', 'Sender bank', 'Bank FT No.');
      if (['first', 'loan_repayment', 'share_purchase', 'fee'].includes(r.kind)) add('Receiver', r.org.short_name || r.org.name);
      add('Loan', r.loan); add(r.in ? 'To account' : 'From account', own);
    }
    add('Payment date & time', new Date(r.at).toLocaleString('en-GB', { timeZone: 'Africa/Addis_Ababa', day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit', hour12: true }));
    add('Vertex FT No.', r.ref); add('Reason / type of service', r.note || k[3]);
    if (r.kind === 'loan_repayment') r.lines.forEach(l => add(l.label, etb(l.amount)));
    else {
      if (r.payout) { add('Approved loan', etb(r.payout.approved)); add('Paid out so far, with this part', etb(r.payout.so_far)); if (Number(r.payout.left)) add('Still to be paid out', etb(r.payout.left)); }
      add({ withdrawal: 'Withdrawn amount', loan_disbursement: r.payout ? `Part ${r.payout.no} of the loan` : 'Loan amount' }[r.kind] || 'Transferred amount', etb(r.amount));
      r.lines.forEach(l => add(l.label, `${Number(l.amount) < 0 ? '- ' : ''}${etb(Math.abs(l.amount))}`));
    }
    // No charge and no VAT is taken on these; a fee is always a payment of its own.
    if (['deposit', 'withdrawal', 'transfer', 'first', 'share_purchase'].includes(r.kind)) { add('Service charge', '0.00 ETB'); add('15% VAT on service charge', '0.00 ETB'); }
    return out;
  }

  // ---- the drawing: the receipt design of Vertex, 860 points wide, drawn at double size for print ----
  const load = src => new Promise((ok, no) => { const i = new Image(); i.onload = () => ok(i); i.onerror = () => no(new Error('A picture of the receipt did not load. Check the connection and try again')); i.src = src; });
  const pic = v => /^data:image\/(png|jpeg);base64,[A-Za-z0-9+/=]+$/.test(v || '') ? v : '';
  let parts;
  const getParts = () => parts ||= (async () => {
    const face = (name, file, weight) => { const f = new FontFace(name, `url(${art}${file})`, { weight }); document.fonts.add(f); return f.load().catch(() => { }); };
    const [back, logo, stamp] = await Promise.all([load(art + 'background.svg'), load(art + 'logo.png'), load(art + 'stamp.png'), face('RcSG', 'text-400.woff2', '400'), face('RcSG', 'text-700.woff2', '700'), face('RcET', 'ethiopic-500.woff2', '500')]);
    return { back, logo, stamp };
  })().catch(e => { parts = null; throw e; });

  async function draw(r) {
    const P = await getParts(), o = r.org, ownLogo = pic(o.logo) && await load(o.logo), stamp = pic(o.stamp) ? await load(o.stamp) : P.stamp;
    const TL = /^#[0-9a-f]{6}$/i.test(o.color || '') ? o.color : '#154F4B', SG = '"RcSG",Helvetica,sans-serif', AR = '"Helvetica Now Display",Helvetica,Arial,"Noto Sans Ethiopic",sans-serif', ET = '"RcET",serif';
    const rows = [...lines(r), [kind(r)[2], money(r.total) + ' ETB']], n = rows.length, tt = 477 + 40 * Math.max(0, n - 2), end = tt + 48, W = 860, c = document.createElement('canvas'), x = c.getContext('2d');
    const say = ['']; x.font = `400 14px ${AR}`;
    inWords(r.total).split(' ').forEach(w => { const i = say.length - 1, next = say[i] ? say[i] + ' ' + w : w; if (say[i] && x.measureText(next).width > 493) say.push(w); else say[i] = next; });
    const boxH = Math.max(53, say.length * 20 + 22), ex = boxH - 53, H = end + 256 + ex;
    c.width = W * 2; c.height = H * 2; x.scale(2, 2);
    const text = (s, px, py, size, weight, color, font, align, max) => {
      x.fillStyle = color; x.textAlign = align || 'left';
      do x.font = `${weight} ${size}px ${font || AR}`; while (max && x.measureText(s).width > max && --size > 7);
      x.fillText(s, px, py, max);
    };
    const fill = (a, b, w, h, color) => { x.fillStyle = color; x.fillRect(a, b, w, h); };
    const box = (a, b, w, h, round, color) => { x.beginPath(); if (x.roundRect) x.roundRect(a, b, w, h, round); else x.rect(a, b, w, h); x.strokeStyle = color; x.lineWidth = 1.6; x.stroke(); };
    // Numbers and references stand in the letters of the brand.
    const face = v => /^(VTX|[A-Z]{2,5}-[A-Z0-9-]+$)|\d ETB$/.test(v) ? SG : AR;
    const fit = (i, a, b, w, h) => { const k = Math.min(w / i.naturalWidth, h / i.naturalHeight); x.drawImage(i, a + (w - i.naturalWidth * k) / 2, b + (h - i.naturalHeight * k) / 2, i.naturalWidth * k, i.naturalHeight * k); };

    fill(0, 0, W, H, '#fff'); x.drawImage(P.back, 0, 0, 860, 1181);
    fill(0, 0, W, 138, TL); fill(0, end + 222 + ex, W, 34, TL);
    if (ownLogo) { fill(74, 32, 203, 74, '#fff'); fit(ownLogo, 80, 37, 191, 64); } else x.drawImage(P.logo, 74, 39, 203, 203 * P.logo.naturalHeight / P.logo.naturalWidth);
    text('Customer Receipt', 774, 63, 36, 700, '#fff', SG, 'right');
    // The registered name and, below, the slogan: Amharic parts of the design.
    text('ቨርቴክስ ኃላፊነቱ የተወሰነ መሰረታዊ', 763, 89, 14, 500, '#d5e6e0', ET, 'right', 220); text('የቁጠባና ብድር ኅብረት ሥራ ማህበር', 763, 106, 14, 500, '#d5e6e0', ET, 'right', 220);
    const info = (head, list, px) => { text(head, px, 189, 17, 700, TL); list.forEach(([a, b], i) => { const y = 219 + i * 21.7; text(a, px, y, 13, 400, TL); text(b || '—', px + 119, y, 13, 400, TL, face(b || ''), 'left', 240); }); };
    const about = head(r); info('SACCO Information', about.sacco, 79); info('Member Information', about.member, 446);
    fill(79, 386, 703, 43, TL); text(kind(r)[0] + ' Information', 434, 416, 24, 700, '#fff', SG, 'center');
    rows.forEach(([a, b], i) => {
      if (i === n - 1) { fill(79, tt, 703, 48, '#f1f1f1'); fill(79, tt, 703, 1, TL); fill(79, tt + 48, 703, 1, TL); text(a, 122, tt + 31, 23, 700, TL, SG, 'left', 370); return text(b, 737, tt + 31, 23, 700, TL, SG, 'right', 235); }
      const y = 457 + i * 40; text(a, 122, y, 15, 400, TL); text(b, 737, y, 15, 400, TL, face(b), 'right', 380); fill(79, y + 20, 703, 1, TL);
    });
    text('Amount in words', 122, end + 54, 16, 400, TL); box(257, end + 29, 525, boxH, 6, TL);
    say.forEach((l, i) => text(l, 519, end + 29 + (boxH - say.length * 20) / 2 + 15 + i * 20, 14, 400, TL, AR, 'center', 500));
    if (signed(r)) text(signed(r), 782, end + 99 + ex, 11, 400, TL, AR, 'right', 660);
    box(121, end + 111 + ex, 661, 81, 10, '#1f5c36');
    const short = (o.short_name || o.name) + ' · ', slogan = 'አብረን እንደግ!'; x.font = `700 17px ${SG}`; const w1 = x.measureText(short).width; x.font = `500 17px ${ET}`; const sx = 452 - (w1 + x.measureText(slogan).width) / 2;
    text(short, sx, end + 142 + ex, 17, 700, '#1f5c36', SG); text(slogan, sx + w1, end + 142 + ex, 17, 500, '#1f5c36', ET);
    text(rights(r), 452, end + 170 + ex, 14, 400, TL, AR, 'center', 630);
    if (r.reversed || r.waiting) { x.save(); x.translate(430, 386 + (end - 386) * .5); x.rotate(-28 * Math.PI / 180); x.textBaseline = 'middle'; text(r.reversed ? 'REVERSED' : 'TO CONFIRM', 0, 0, 120, 700, r.reversed ? 'rgba(200,50,50,.26)' : 'rgba(21,79,75,.1)', AR, 'center', 760); x.restore(); }
    if (!r.reversed && !r.waiting) { x.globalAlpha = .85; fit(stamp, 325, 490 + Math.max(0, n - 8) * 20, 210, 210); x.globalAlpha = 1; }
    return c;
  }
  const head = r => ({
    sacco: [['Country:', 'Ethiopia'], ['City:', r.org.city], ['Address:', r.org.address], ['Tel:', (r.org.phones || []).slice(0, 2).join(', ')], ['Email:', r.org.email], ['TIN:', r.org.tin], ['Receipt No:', r.ref]],
    member: [['Member name:', r.member], ['Member No:', r.number || 'Pending'], ['Branch:', r.branch]]
  });
  const signed = r => [r.served_by && 'Served by ' + r.served_by, r.approved_by && 'Approved by ' + r.approved_by].filter(Boolean).join(' · ');
  const rights = r => `© ${new Date(r.at).toLocaleDateString('en-US', { timeZone: 'Africa/Addis_Ababa', year: 'numeric' })} ${String(r.org.name).replace(/\.$/, '')}. All rights reserved.`;

  // The picture, and the same words as text for screen readers and for copying.
  async function page(r, canvas) {
    const src = (canvas || await draw(r)).toDataURL('image/png'), tr = ([a, b]) => `<tr><th scope="row">${esc(a)}</th><td>${esc(b || '—')}</td></tr>`, h = head(r);
    return `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Receipt ${esc(r.ref)}</title><style>
@page{size:A4;margin:0}*{-webkit-print-color-adjust:exact;print-color-adjust:exact}html,body{margin:0;background:#fff}img{display:block;width:100%;height:auto}
.t{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}@media print{.t{display:none}img{max-height:296mm;object-fit:contain;object-position:top}}</style></head><body><img src="${src}" alt="">
<div class="t"><h1>Customer Receipt</h1><p>${esc(r.org.name)}</p>${r.reversed ? '<p>REVERSED. This payment was taken back and is not valid any more.</p>' : r.waiting ? '<p>To confirm</p>' : ''}<table><caption>SACCO Information</caption>${h.sacco.map(tr).join('')}</table><table><caption>Member Information</caption>${h.member.map(tr).join('')}</table>
<table><caption>${esc(kind(r)[0])} Information</caption>${lines(r).map(tr).join('')}${tr([kind(r)[2], money(r.total) + ' ETB'])}</table><p>Amount in words: ${esc(inWords(r.total))}</p><p>${esc(signed(r))}</p><p>${esc(rights(r))}</p></div></body></html>`;
  }

  async function save(r, canvas) {
    const c = canvas || await draw(r), b = await new Promise(ok => c.toBlob(ok, 'image/png')), a = document.createElement('a');
    a.href = URL.createObjectURL(b); a.download = `Vertex-SACCO-receipt-${String(r.ref).replace(/[^\w-]/g, '')}.png`; document.body.appendChild(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(a.href), 5000);
  }

  async function open(ref) {
    const { data, error } = await window.vertexSupabase.rpc('payment_receipt', { p_ref: ref });
    if (error) throw error;
    return show(data);
  }
  // r: what payment_receipt gives. The app shows its first payment with it, before the database knows the person.
  async function show(r) {
    const canvas = await draw(r), html = await page(r, canvas), ref = r.ref;
    document.getElementById('vxReceipt')?.remove();
    const back = document.activeElement, box = document.createElement('div');
    box.id = 'vxReceipt'; box.setAttribute('role', 'dialog'); box.setAttribute('aria-modal', 'true'); box.setAttribute('aria-label', 'Receipt ' + ref);
    box.style.cssText = 'position:fixed;inset:0;z-index:2147483647;background:rgba(7,35,32,.6);display:flex;align-items:center;justify-content:center;padding:12px';
    const btn = 'border-radius:9999px;padding:12px 18px;min-height:44px;font:700 13px/1.2 inherit;font-family:inherit;cursor:pointer;';
    box.innerHTML = `<div style="background:#fff;border-radius:16px;overflow:hidden;display:flex;flex-direction:column;width:min(800px,100%);height:min(1180px,100%)"><iframe title="Receipt" style="border:0;flex:1;width:100%;min-height:0"></iframe>
      <div style="display:flex;flex-wrap:wrap;gap:8px;justify-content:flex-end;padding:12px 14px;border-top:1px solid rgba(21,79,75,.14)"><button type="button" data-close style="${btn}background:#fff;color:#154F4B;border:1px solid rgba(21,79,75,.3)">Close</button><button type="button" data-save style="${btn}background:#fff;color:#154F4B;border:1px solid rgba(21,79,75,.3)">Download</button><button type="button" data-print style="${btn}background:#154F4B;color:#fff;border:0">Print or save as PDF</button></div></div>`;
    const frame = box.querySelector('iframe'), close = () => { box.remove(); removeEventListener('keydown', key, true); back?.focus?.(); };
    const key = e => { if (e.key === 'Escape') { e.stopPropagation(); close(); } };
    frame.srcdoc = html;
    // On a phone a tap on the receipt makes it large enough to read, a second tap shows all of it again.
    frame.onload = () => { const i = frame.contentDocument.images[0]; if (frame.clientWidth > 640) return; i.style.cursor = 'zoom-in'; i.onclick = () => { const big = i.style.width !== '220%'; i.style.width = big ? '220%' : '100%'; i.style.cursor = big ? 'zoom-out' : 'zoom-in'; }; };
    box.querySelector('[data-save]').onclick = () => save(r, canvas);
    box.querySelector('[data-close]').onclick = close; box.onclick = e => { if (e.target === box) close(); };
    box.querySelector('[data-print]').onclick = () => { frame.contentWindow.focus(); frame.contentWindow.print(); };
    addEventListener('keydown', key, true);
    document.body.appendChild(box); box.querySelector('[data-print]').focus();
  }
  window.vxReceipt = { open, show, save, page, inWords };
})();
