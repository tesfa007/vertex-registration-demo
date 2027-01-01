// Scan and pay, and the Merchant window. A member pays a shop with its QR code. The owner of a shop shows the code and sees
// the payments. An agent takes in cash or pays out cash, and the member says yes or no to cash taken out.
// The database checks and books everything (look_shop, pay_shop, my_partners, agent_take, agent_ask, answer_cash_out).
// Load after customer-money.js, customer-future.js and modules/shared/js/qr.js.
(function () {
  'use strict';
  const $ = id => document.getElementById(id), A = window.vxApp, { esc, rpc, etb } = A, P = 'html body #phoneStage#phoneStage ';
  const css = document.createElement('style');
  css.textContent = `${P}.vxq-say{min-height:18px;margin:14px 0 0;text-align:center;font-size:13px;line-height:1.45;color:#DDE7DE!important}${P}.vxq-type{display:flex;gap:8px;margin-top:12px}${P}.vxq-type input{flex:1;min-width:0;height:48px;box-sizing:border-box;padding:0 16px;border-radius:14px;border:1px solid rgba(255,255,255,.28)!important;background:rgba(255,255,255,.07)!important;color:#fff!important;-webkit-text-fill-color:#fff;font-size:16px;font-family:inherit}
    ${P}.vxq-type input::placeholder{color:rgba(255,255,255,.62)!important;-webkit-text-fill-color:rgba(255,255,255,.62)}${P}.vxq-type button{flex:none;min-height:48px;padding:0 20px;border:0;border-radius:14px;background:#53FE7A!important;color:#071509!important;-webkit-text-fill-color:#071509;font:700 14px inherit;font-family:inherit;cursor:pointer}
    ${P}.vx-scan-frame video{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;border-radius:inherit}${P}.vx-scan-frame :is(.c,.vx-scan-beam){z-index:1}
    ${P}.vxq-l{display:block;margin:12px 0 6px;font-size:12.5px;font-weight:600}${P}.vxq-h{margin:18px 0 2px;font-size:13px;font-weight:700}${P}.vxq-two{display:flex;gap:8px;margin-top:14px}${P}.vxq-two>*{flex:1;min-height:48px;margin:0}
    ${P}.vxq-code{width:min(100%,230px);margin:4px auto 8px;padding:8px;border-radius:18px;background:#fff;border:1px solid rgba(128,140,130,.3)}${P}.vxq-code svg{display:block;width:100%;height:auto}${P}.vxq-num{margin:0 0 10px;text-align:center;font-size:17px;font-weight:700;letter-spacing:.08em}
    ${P}.vxq-big{margin:6px 0 10px;text-align:center;font-size:28px;font-weight:700}${P}.vxi-row b.vxq-left{display:block;text-align:left}${P}.vxi-row .vxq-no{color:#E5484D}`;
  document.head.appendChild(css);

  let last = null;
  const key = what => { if (last?.what !== what) last = { what, key: [...crypto.getRandomValues(new Uint8Array(16))].map(n => n.toString(16).padStart(2, '0')).join('') }; return last.key; };
  const num = v => v.replace(/[^\d.]/g, '').replace(/(\..{0,2}).*/, '$1');
  const field = (label, attrs, hint) => `<label class="vxq-l">${label}<input class="vxr-field" style="display:block;width:100%;box-sizing:border-box;margin:6px 0 0" ${attrs}></label>${hint ? `<small style="display:block;margin-top:4px;opacity:.75">${hint}</small>` : ''}`;
  const money = 'inputmode="decimal" maxlength="12" autocomplete="off" placeholder="0.00"';
  const row = (l, v) => `<div class="vxi-row"><span>${l}</span><b>${v}</b></div>`;
  const err = (p, t) => { const e = p.querySelector('.vxi-err'); e.textContent = t; if (t) e.scrollIntoView({ block: 'nearest' }); };
  const ready = () => { if (A.data?.member && appState.member.accountId) return true; vxHome.tell('Open your account first', 'Your savings account opens with your first payment. Press Deposit and pay in.', ['Deposit', () => openDepositModal('savings')]); return false; };
  // Sends once: the button stays closed while the answer is on the way.
  async function send(p, b, fn) { const t = b.textContent; b.disabled = true; b.textContent = 'Please wait…'; err(p, ''); try { return await fn(); } catch (e) { b.disabled = false; b.textContent = t; err(p, A.words(e)); return null; } }

  /* ---------- paying a shop ---------- */
  async function shop(got, still) {
    const s = await rpc('look_shop', { p_code: got.code }); if (!still()) return;
    closeScanModal();
    const free = appState.dashboard.savingsBalance;
    const p = box('Pay ' + s.name, `${s.place ? `<p class="vxi-p">${esc(s.place)}</p>` : ''}${row('Shop code', esc(s.code))}${row('Your savings', etb(free))}
      ${got.amount ? row('Amount', etb(got.amount)) + (got.bill ? row('Bill', esc(got.bill)) : '') : field('Amount (ETB)', 'data-amt ' + money, `Up to ${etb(s.move_max)} for one payment`) + field('Bill number (not required)', 'data-bill maxlength="30" autocomplete="off"')}
      <p class="vxi-err" role="alert"></p><button type="button" class="vxr-pay" data-ok>Pay</button>`);
    const am = p.querySelector('[data-amt]'), bill = p.querySelector('[data-bill]'), go = p.querySelector('[data-ok]');
    if (am) am.oninput = () => { am.value = num(am.value); };
    go.onclick = () => {
      const v = got.amount || +am.value, b = got.amount ? got.bill : bill.value.trim();
      if (!(v > 0)) return err(p, 'Enter the amount.'); if (v > free) return err(p, 'You do not have enough savings for this payment.'); if (v > s.move_max) return err(p, `One payment can be up to ${etb(s.move_max)}.`); err(p, '');
      vxPin(`Pay ${etb(v)} to ${s.name}`, async () => {
        const r = await send(p, go, () => rpc('pay_shop', { p: { key: key(`p|${s.code}|${v}|${b}`), code: s.code, amount: String(v), from: appState.member.accountId, bill: b } })); if (!r) return;
        last = null; p.remove(); await vxHome.reload(); receipt(r.tx_ref, 'Payment Successful', 'Paid at ' + s.name);
      });
    };
  }

  /* ---------- the scan window ---------- */
  const win = $('modalScan'), frame = win.querySelector('.vx-scan-frame'), [torch, , upload] = win.querySelectorAll('.vx-scan-tools button');
  win.querySelector('.vx-scan-tools').insertAdjacentHTML('afterend', '<p class="vxq-say" role="status"></p><form class="vxq-type"><input maxlength="7" autocomplete="off" autocapitalize="characters" spellcheck="false" placeholder="Or type the shop code" aria-label="Shop code"><button type="submit">Next</button></form>');
  const say = t => { win.querySelector('.vxq-say').textContent = t; }, type = win.querySelector('.vxq-type');
  let stream = null, turn = 0, light = false;
  const stop = () => { turn++; light = false; stream?.getTracks().forEach(t => t.stop()); stream = null; frame.querySelector('video')?.remove(); };
  const take = async text => {
    const got = window.vxQr.parse(text); if (!got) { say('This is not the code of a Vertex shop.'); return false; }
    // The window may be closed while the shop is looked up. Then nothing opens.
    stop(); const mine = turn, still = () => mine === turn; say('One moment…'); try { await shop(got, still); if (still()) say(''); } catch (e) { if (still()) say(A.words(e)); } return true;
  };
  async function camera() {
    stop(); const mine = turn; say('Hold the camera over the code of the shop.');
    let s; try { if (!navigator.mediaDevices?.getUserMedia) throw 0; s = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment' }, audio: false }); }
    catch (_) { if (mine === turn) say('The camera cannot be used. Allow it for this page, choose a picture, or type the shop code.'); return; }
    if (mine !== turn || !win.classList.contains('active')) return s.getTracks().forEach(t => t.stop());
    stream = s; const v = document.createElement('video'); v.muted = true; v.playsInline = true; v.setAttribute('playsinline', ''); v.srcObject = s; frame.prepend(v); try { await v.play(); } catch (_) { }
    const look = async () => {
      if (mine !== turn) return; let t = null; try { t = await window.vxQr.read(v, 640); } catch (e) { if (mine === turn) say(e.message); return; }
      if (mine !== turn) return; if (t && await take(t)) return; setTimeout(look, 220);
    };
    look();
  }
  const open = window.openScanModal, close = window.closeScanModal;
  window.openScanModal = () => { if (!ready()) return; type.reset(); open(); camera(); };
  window.closeScanModal = () => { stop(); say(''); close(); };
  window.simulateQRScan = camera;
  document.addEventListener('visibilitychange', () => { if (document.hidden && stream) { stop(); say('The camera is off. Press the green button to start it again.'); } });
  torch.onclick = async () => {
    const t = stream?.getVideoTracks()[0]; if (!t) return say('Start the camera first with the green button.');
    try { if (!t.getCapabilities?.().torch) throw 0; await t.applyConstraints({ advanced: [{ torch: !light }] }); light = !light; } catch (_) { say('The flashlight of this phone cannot be used here.'); }
  };
  const file = document.createElement('input'); file.type = 'file'; file.accept = 'image/*'; file.hidden = true; win.append(file);
  upload.onclick = () => file.click();
  file.onchange = async () => {
    const f = file.files[0]; file.value = ''; if (!f) return; stop(); say('Reading the picture…');
    const url = URL.createObjectURL(f), i = new Image();
    try { i.src = url; await i.decode(); const t = await window.vxQr.read(i, 1400); t ? await take(t) : say('No code was found in this picture.'); } catch (e) { say(/connection/i.test(e.message) ? e.message : 'This picture cannot be read.'); } finally { URL.revokeObjectURL(url); }
  };
  type.onsubmit = e => { e.preventDefault(); const c = type.querySelector('input').value.trim().toUpperCase(); /^S\d{6}$/.test(c) ? take('VXP:' + c) : say('A shop code is the letter S and 6 numbers.'); };

  /* ---------- merchant: requests, agent desk and shop ---------- */
  const STATE = { Done: '', Waiting: 'Waits for the member', Refused: 'The member said no', 'No answer': 'No answer', 'Taken back': 'Taken back' }, WHAT = { in: 'Cash in', out: 'Cash out', pay: 'Payment' };
  const rows = x => x.rows.length ? x.rows.map(r => `<div class="vxi-row"><div><b class="vxq-left">${esc(r.who)}</b><span>${WHAT[r.kind]}${r.bill ? ', bill ' + esc(r.bill) : ''}, ${A.day(r.at, true)}${STATE[r.status] ? `. <span class="${r.status === 'Waiting' ? '' : 'vxq-no'}">${STATE[r.status]}</span>` : ''}</span></div><b>${etb(r.amount)}</b></div>`).join('') : '<p class="vxi-p">Nothing yet.</p>';
  const fail = e => vxHome.tell('Merchant', A.words(e));
  // What was wrong is forgotten as soon as something is typed.
  const box = (title, html) => { const p = vxPanel(title, html); p.addEventListener('input', () => { const e = p.querySelector('.vxi-err'); if (e) e.textContent = ''; }, true); return p; };
  const receipt = (ref, head, title) => { openTxReceipt(ref); A.text('recHead', head); A.text('recTitle', title); };

  async function merchant() {
    if (!ready()) return; let d; try { d = await rpc('my_partners'); } catch (e) { return fail(e); }
    if (d.asked.length) return ask(d.asked[0]);
    if (!d.list.length) return vxHome.tell('Merchant', 'Pay shops with Scan and pay. Do you have a shop, or do you want to take in and pay out cash for Vertex SACCO? Your branch can open this for you.', ['Scan and pay', () => openScanModal()]);
    if (d.list.length === 1) return desk(d.list[0], d);
    const p = box('Merchant', d.list.map((x, i) => `<div class="vxi-row"><div><b class="vxq-left">${esc(x.name)}</b><span>${x.kind === 'shop' ? 'Shop' : 'Agent'} ${esc(x.code)}${x.status === 'Paused' ? ', paused' : ''}</span></div><button type="button" class="vxi-btn" data-i="${i}">Open</button></div>`).join(''));
    p.addEventListener('click', e => { const b = e.target.closest('[data-i]'); if (b) desk(d.list[b.dataset.i], d); });
  }
  const closed = (x, d) => !d.on ? 'This is switched off now. Your branch can help you.' : x.status === 'Paused' ? 'This is paused. Please ask your branch.' : '';
  const desk = (x, d) => x.kind === 'shop' ? store(x, d) : agent(x, d);

  function agent(x, d) {
    const no = closed(x, d);
    const p = box(x.name, `<p class="vxi-p">Agent ${esc(x.code)}${x.place ? ', ' + esc(x.place) : ''}</p>${row('On your account', etb(x.free))}${row('Today', `${x.today_n} payments, ${etb(x.today)}`)}${row('Still possible today', etb(x.left))}${row('Commission to be paid', etb(x.earned))}
      ${no ? `<p class="vxi-p" style="margin-top:14px">${no}</p>` : '<div class="vxq-two"><button type="button" class="vxr-pay" data-in>Take cash in</button><button type="button" class="vxi-btn" data-out>Pay cash out</button></div>'}<div class="vxq-h">Last payments</div>${rows(x)}`);
    if (no) return; p.querySelector('[data-in]').onclick = () => cash(x, d, true); p.querySelector('[data-out]').onclick = () => cash(x, d, false);
  }
  function cash(x, d, into) {
    let who = null, n = 0, timer = 0;
    const p = box(into ? 'Take cash in' : 'Pay cash out', `<p class="vxi-p">${into ? 'Count the cash first. The amount goes from your account to the member.' : 'The member says yes in the own app. Give the cash only after that.'}</p>${field('Member', 'data-to placeholder="Full name, member ID or phone" autocomplete="off" maxlength="80"')}<div data-found aria-live="polite" class="vxi-p" style="margin:8px 0 0"></div>
      ${field('Amount (ETB)', 'data-amt ' + money, `Up to ${etb(Math.min(x.move_max, x.left, into ? x.free : Infinity))}`)}<p class="vxi-err" role="alert"></p><button type="button" class="vxr-pay" data-ok>${into ? 'Cash received' : 'Ask the member'}</button>`);
    const q = s => p.querySelector(s), to = q('[data-to]'), am = q('[data-amt]'), out = q('[data-found]'), go = q('[data-ok]'), name = m => `${m.name}, ${m.number}, ${m.branch}`;
    const pick = m => { who = m; err(p, ''); out.textContent = name(m); };
    to.oninput = () => {
      const v = to.value.trim(), mine = ++n; who = null; out.textContent = ''; clearTimeout(timer); if (v.length < 3) return;
      if (!/^(vtx)?[\d\s+]{7,}$/i.test(v) && !/^\S{2,}(\s+\S{2,})+$/.test(v)) { out.textContent = 'Type the full name, or the whole member ID, phone or account number.'; return; }
      timer = setTimeout(async () => {
        let list; try { list = await rpc('find_member', { p_q: v }); } catch (e) { if (mine === n) out.textContent = A.words(e); return; }
        if (mine !== n) return; if (!list.length) { out.textContent = 'No member found. Check the name or number.'; return; }
        if (list.length === 1) return pick(list[0]);
        out.replaceChildren(...list.map(m => { const b = document.createElement('button'); b.type = 'button'; b.className = 'vxi-btn'; b.style.cssText = 'display:block;width:100%;margin-top:6px;text-align:left'; b.textContent = name(m); b.onclick = () => pick(m); return b; }));
      }, 500);
    };
    am.oninput = () => { am.value = num(am.value); };
    go.onclick = () => {
      const v = +am.value; if (!who) return err(p, 'Choose the member first.'); if (!(v > 0)) return err(p, 'Enter the amount.'); if (into && v > x.free) return err(p, 'You do not have enough on your account for this amount.'); err(p, '');
      const m = who, body = { agent: x.id, to: m.to, amount: String(v) };
      vxPin(into ? `Take in ${etb(v)} for ${m.name}` : `Ask ${m.name} for ${etb(v)}`, async () => {
        const r = await send(p, go, () => rpc(into ? 'agent_take' : 'agent_ask', { p: { ...body, key: key(`${into}|${x.id}|${m.to}|${v}`) } })); if (!r) return;
        last = null; if (!into) return wait(r, v, m.name, d.minutes);
        p.remove(); await vxHome.reload(); receipt(r.tx_ref, 'Cash taken in', 'For ' + m.name);
      });
    };
  }
  // The agent waits here until the member answers.
  function wait(r, v, name, minutes) {
    const p = box('Waiting for the member', `<div class="vxq-big">${etb(v)}</div><p class="vxi-p" role="status" style="text-align:center">${esc(name)} now says yes or no in the app, under Merchant. The request is open for ${+minutes} minutes. Do not give any cash yet.</p><p class="vxi-err" role="alert"></p>`), line = p.querySelector('[role=status]'), title = p.querySelector('.vxr-title');
    const look = async () => {
      if (!p.isConnected) return; let d = null; try { if (!document.hidden) d = await rpc('my_partners'); } catch (_) { }
      if (!p.isConnected) return; const s = d?.list.flatMap(x => x.rows).find(x => x.id === r.id)?.status;
      if (s && s !== 'Waiting') {
        title.textContent = s === 'Done' ? 'Pay out the cash now' : 'Do not pay out'; line.textContent = s === 'Done' ? `${name} said yes (${r.number}). The money is on your account.` : s === 'Refused' ? `${name} said no.` : 'There was no answer in time. You can ask again.';
        if (s === 'Done') vxHome.reload(); return;
      }
      setTimeout(look, 4000);
    };
    setTimeout(look, 3000);
  }

  function store(x, d) {
    const no = closed(x, d);
    const p = box(x.name, `<p class="vxi-p">Shop${x.place ? ', ' + esc(x.place) : ''}</p>${no ? `<p class="vxi-p">${no}</p>` : `<div class="vxq-code" data-qr></div><div class="vxq-num">${esc(x.code)}</div><p class="vxi-p" style="text-align:center" data-with>The customer scans this code and types the amount.</p>${field('Amount (ETB, not required)', 'data-amt ' + money)}${field('Bill number (not required)', 'data-bill maxlength="30" autocomplete="off"')}<p class="vxi-err" role="alert"></p>`}
      <div data-sums></div><div class="vxq-h">Last payments</div><div data-rows></div>`), q = s => p.querySelector(s);
    const fill = y => { q('[data-sums]').innerHTML = row('Today', `${y.today_n} payments, ${etb(y.today)}`) + row('Fee for a payment', +y.percent ? `${+y.percent}%` : 'None'); q('[data-rows]').innerHTML = rows(y); };
    fill(x); if (no) return;
    const am = q('[data-amt]'), bill = q('[data-bill]'); let n = 0;
    const draw = async () => {
      const mine = ++n, v = +am.value, b = v > 0 ? bill.value.trim() : ''; let s; try { s = await window.vxQr.svg(window.vxQr.shop(x.code, v > 0 ? v : 0, b)); } catch (e) { return err(p, e.message); }
      if (mine !== n) return; q('[data-qr]').innerHTML = s; q('[data-with]').textContent = v > 0 ? `This code asks for ${etb(v)}${b ? ', bill ' + b : ''}.` : 'The customer scans this code and types the amount.';
    };
    am.oninput = () => { am.value = num(am.value); err(p, v_ok(+am.value)); draw(); }; bill.oninput = draw; draw();
    const v_ok = v => v > x.move_max ? `One payment can be up to ${etb(x.move_max)}.` : '';
    // New payments show by themselves while the window is open.
    let top = x.rows[0]?.id;
    const look = async () => {
      if (!p.isConnected) return;
      if (!document.hidden) try { const y = (await rpc('my_partners')).list.find(z => z.id === x.id); if (y && p.isConnected) { if (y.rows[0] && y.rows[0].id !== top) { top = y.rows[0].id; showToast(`${etb(y.rows[0].amount)} received from ${y.rows[0].who}`); am.value = bill.value = ''; draw(); } fill(y); } } catch (_) { }
      setTimeout(look, 7000);
    };
    setTimeout(look, 7000);
  }

  // Cash at an agent: the member decides.
  function ask(a) {
    const p = box('Do you want to take out cash?', `<div class="vxq-big">${etb(a.amount)}</div>${row('Agent', `${esc(a.agent)} (${esc(a.code)})`)}${a.place ? row('Place', esc(a.place)) : ''}${row('From your account', esc(a.account))}${row('Open until', A.day(a.until, true))}
      <p class="vxi-p" style="margin-top:12px">Say yes only when you are at the agent. Then the agent gives you the cash.</p><p class="vxi-err" role="alert"></p><div class="vxq-two"><button type="button" class="vxi-btn" data-no>No</button><button type="button" class="vxr-pay" data-yes>Yes</button></div>`);
    const no = p.querySelector('[data-no]'), yes = p.querySelector('[data-yes]');
    no.onclick = async () => { const r = await send(p, no, () => rpc('answer_cash_out', { p_id: a.id, p_yes: false })); if (r) { p.remove(); showToast('You said no. No money was moved.'); } };
    yes.onclick = () => vxPin(`Take out ${etb(a.amount)} at ${a.agent}`, async () => {
      const r = await send(p, yes, () => rpc('answer_cash_out', { p_id: a.id, p_yes: true })); if (!r) return;
      p.remove(); await vxHome.reload(); receipt(r.tx_ref, 'Take your cash now', 'Cash from ' + a.agent);
    });
  }
  window.openMerchant = merchant;

  // A request that waits opens by itself once when Home is drawn.
  const before = window.vxRecent, shown = new Set(); let at = 0;
  window.vxRecent = async () => {
    before?.(); if (!A.data?.member || !appState.member.accountId || !A.settings()?.auto || Date.now() - at < 15000) return; at = Date.now();
    try { const a = (await rpc('my_partners')).asked.find(x => !shown.has(x.id)); if (a && !$('vxPanel') && !document.querySelector('.vxp-lock')) { shown.add(a.id); ask(a); } } catch (_) { }
  };
})();
