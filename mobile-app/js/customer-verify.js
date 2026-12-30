// Steps that wait for an outside server: the 6-digit code of Fayda or SMS, Chapa and the other languages.
// They work as designed with the code 123456. The PIN pad asks the database for the PIN of the member (check_my_pin). Load after customer-home.js and before customer-future.js.
//
// TO CONNECT THE REAL SERVERS LATER, change only vxServices below:
//   sendCode(kind, number)         kind is 'fayda' or 'phone'. Ask your server to send the code.
//   checkCode(kind, number, code)  return { ok: true }. For Fayda also return person: { name, dob, gender, phone } and the form is filled in.
//   payWithChapa(purpose, amount)  open the Chapa page and return { ok: true, reference } after Chapa confirmed the payment.
// Call them through a Supabase Edge Function: the keys of Fayda, SMS and Chapa must never be in this file.
// Until then nothing here proves who somebody is: the branch still checks the ID, and no money moves.
(function () {
  'use strict';
  const $ = id => document.getElementById(id), A = window.vxApp, CODE = '123456';
  window.vxServices = {
    sendCode: async () => { },
    checkCode: async (kind, number, code) => ({ ok: code === CODE }),
    payWithChapa: async () => ({ ok: false })
  };

  /* ---------- the 6-digit code ---------- */
  const KIND = { fayda: ['f', 'fanInput', 'fanErr', 'faydaSendAction', 'faydaOtpFields', 'faydaOtpErr'], phone: ['p', 'phoneInput', 'phoneErr', 'phoneSendAction', 'phoneOtpFields', 'phoneOtpErr'] };
  const boxes = k => [1, 2, 3, 4, 5, 6].map(i => $(KIND[k][0] + i));
  function restart(k) { const [, , , send, box, err] = KIND[k]; boxes(k).forEach(b => { b.value = ''; }); $(send).hidden = false; $(box).hidden = true; A.mark(err, false); }
  async function send(k) {
    const [, input, err, sendBox, box] = KIND[k], v = $(input).value;
    if (!A.mark(err, k === 'fayda' ? v.replace(/\D/g, '').length !== 16 : !/^(\+?251|0)?[79]\d{8}$/.test(v.replace(/[\s().-]/g, '')))) return;
    try { await vxServices.sendCode(k, v); } catch (e) { return A.mark(err, true, A.words(e)); }
    $(sendBox).hidden = true; $(box).hidden = false; boxes(k)[0].focus();
  }
  let checking = false;
  async function check(k) {
    const code = boxes(k).map(b => b.value).join(''), err = KIND[k][5]; if (checking) return;
    if (!A.mark(err, code.length < 6, 'Enter the 6 digits')) return;
    checking = true;
    try {
      const r = await vxServices.checkCode(k, $(KIND[k][1]).value, code);
      if (!r.ok) { boxes(k).forEach(b => { b.value = ''; }); boxes(k)[0].focus(); return A.mark(err, true, 'Wrong code'); }
      const p = r.person; if (p) { $('regName').value = p.name || ''; $('regDob').value = p.dob || ''; if (p.gender) $('regGender').value = p.gender; if (p.phone) $('regPhone').value = p.phone; }
      saveVerifyStep();
    } catch (e) { A.mark(err, true, A.words(e)); } finally { checking = false; }
  }
  window.sendFaydaOtp = () => send('fayda'); window.verifyFaydaOtp = () => check('fayda');
  window.sendPhoneOtp = () => send('phone'); window.verifyPhoneOtp = () => check('phone');
  window.focusNext = (el, next) => { el.value = el.value.replace(/\D/g, ''); if (el.value && next) { $(next).focus(); $(next).select(); } };
  window.handleOtpKey = (e, prev) => { if (e.key === 'Backspace' && !e.target.value && prev) { $(prev).value = ''; $(prev).focus(); } };
  Object.keys(KIND).forEach(k => {
    $(KIND[k][1]).addEventListener('input', () => restart(k));
    boxes(k).forEach(b => b.addEventListener('paste', e => {
      const d = (e.clipboardData.getData('text') || '').replace(/\D/g, '').slice(0, 6); if (d.length < 2) return;
      e.preventDefault(); boxes(k).forEach((x, i) => { x.value = d[i] || ''; }); if (d.length === 6) check(k); else boxes(k)[d.length].focus();
    }));
  });
  const verify = window.proceedToVerification;
  window.proceedToVerification = () => { Object.keys(KIND).forEach(restart); return verify(); };

  /* ---------- the PIN pad before something is sent to Vertex ---------- */
  window.vxPin = function (summary, done) {
    if (document.querySelector('.vxp-lock')) return;
    const fp = $('btnFingerprintUnlock').querySelector('svg'), line = 'fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"';
    const keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', 'del', '0', 'fp'].map(k => k === 'fp' ? `<button type="button" data-k="fp" aria-label="Use fingerprint"><svg width="36" height="36" viewBox="${fp.getAttribute('viewBox')}" ${line} stroke-width="1.8">${fp.innerHTML}</svg></button>`
      : k === 'del' ? `<button type="button" data-k="del" aria-label="Delete"><svg width="30" height="30" viewBox="0 0 24 24" ${line} stroke-width="1.6"><path d="M9 5h10a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H9l-7-7zM11.5 9.5l5 5M16.5 9.5l-5 5"/></svg></button>` : `<button type="button" data-k="${k}"><b>${k}</b></button>`).join('');
    const d = document.createElement('div'); d.className = 'sacco-drawer-backdrop vxp vxp-lock';
    const real = !!A.data?.pin, SAY = { wrong: 'Wrong PIN. Try again.', wait: 'Too many wrong tries. Try again in 15 minutes.', closed: 'This PIN is closed after too many wrong tries. Sign out and press Forgot PIN.' };
    d.innerHTML = `<div class="sacco-drawer-sheet"><div class="sacco-drawer-handle"></div><div class="sacco-drawer-title-row"><span class="sacco-drawer-title">Enter your PIN or use a fingerprint</span><button type="button" class="sheet-circle-btn" aria-label="Close">✕</button></div>
      <p class="vxp-sum"></p><div class="vxp-dots" aria-live="polite">${'<i></i>'.repeat(6)}</div><div class="vxp-pad">${keys}</div><div class="vxp-err" role="alert"></div>${real ? '' : `<div style="text-align:center;margin-top:8px"><em class="vx-demo">Demo ${CODE}</em></div>`}</div>`;
    $('phoneStage').appendChild(d); requestAnimationFrame(() => d.classList.add('active'));
    const dots = d.querySelector('.vxp-dots'), err = d.querySelector('.vxp-err'); let pin = '', busy = false;
    d.querySelector('.vxp-sum').textContent = summary; d.querySelectorAll('.vxp-pad button').forEach((b, n) => b.style.setProperty('--n', n));
    const paint = () => dots.querySelectorAll('i').forEach((x, n) => x.classList.toggle('on', n < pin.length));
    const press = k => {
      if (busy) return; dots.classList.remove('bad'); err.textContent = '';
      if (k === 'fp') { err.textContent = 'Fingerprint is not open yet. Use your PIN.'; return; }
      pin = k === 'del' ? pin.slice(0, -1) : (pin + k).slice(0, 6); paint(); if (pin.length < 6) return;
      busy = true;
      setTimeout(async () => {
        let r = pin === CODE ? 'ok' : 'wrong'; if (real) try { r = await A.rpc('check_my_pin', { p_pin: pin }); } catch (e) { r = A.words(e); }
        if (!d.isConnected) return;
        if (r === 'ok') { dots.classList.add('ok'); return setTimeout(() => { d.remove(); window.vxLoader?.show(900); done(); }, 350); }
        busy = false; pin = ''; paint(); dots.classList.add('bad'); err.textContent = SAY[r] || r;
      }, 150);
    };
    d.querySelector('.vxp-pad').onclick = e => { const b = e.target.closest('button'); if (b) press(b.dataset.k); };
    d.querySelector('.sheet-circle-btn').onclick = () => d.remove(); d.onclick = e => { if (e.target === d) d.remove(); };
    d.tabIndex = -1; setTimeout(() => d.focus(), 300);
    d.addEventListener('keydown', e => { if (/^\d$/.test(e.key)) press(e.key); else if (e.key === 'Backspace') press('del'); });
  };

  /* ---------- Chapa ---------- */
  const PLACE = { reg: ['chapaProgressBar', 'chapaStatusText', 'btnPayAndActivate'], deposit: ['depChapaBar', 'depChapaStatus', 'btnDoDeposit'] };
  window.vxChapa = async function (where, purpose, amount, done) {
    const [bar, say, btn] = (PLACE[where] || []).map($), step = (w, t) => { if (bar) bar.style.width = w; if (say) say.textContent = t; };
    if (btn) btn.disabled = true; step('35%', 'Connecting to Chapa...');
    let r = { ok: false };
    try { [r] = await Promise.all([vxServices.payWithChapa(purpose, amount), new Promise(f => setTimeout(f, 700))]); } catch (e) { showToast(A.words(e)); }
    if (btn) btn.disabled = false;
    if (r.ok) { step('100%', 'Payment confirmed'); return done(r.reference); }
    step('0%', 'Not open yet'); vxHome.later('Chapa');
  };

  /* ---------- language ---------- */
  const NAME = { en: 'English', am: 'Amharic', om: 'Afaan Oromoo' };
  window.setAppLanguage = lang => { if (lang === 'en') return showToast('Language set to English · የእንግሊዝኛ ቋንቋ'); vxHome.later('The app in ' + NAME[lang]); };

  /* ---------- reset: this phone forgets everything; the accounts at Vertex stay ---------- */
  window.demoResetFreshUser = () => vxHome.tell('Reset this phone', 'You are signed out and this phone forgets the member and all choices. Your accounts at Vertex stay as they are.', ['Reset', () => {
    try { Object.keys(localStorage).filter(k => /^(vx-|vxiClaimed|VERTEX_)/.test(k)).forEach(k => localStorage.removeItem(k)); } catch (_) { }
    vxAccount.signOut();
  }]);

  /* ---------- new saving account ---------- */
  window.openNewSavingSheet = function () {
    $('customSavingSheet')?.remove();
    const s = document.createElement('div'), rates = Object.values(SAVINGS_PLANS); s.id = 'customSavingSheet';
    const list = [...rates.map(p => [p.name, `${p.name} (${p.apy}% p.a.)`]), ...["Women's Savings", 'Kids Future Savings', 'Education Fund', 'Wedding Goal', 'Hajj / Umrah Savings'].map(n => [n, n])];
    s.style.cssText = 'position:absolute;inset:0;background:rgba(18,34,20,0.45);z-index:260;display:flex;align-items:flex-end;justify-content:center';
    s.innerHTML = `<div class="vxr-panel"><div class="vxr-handle"></div><div class="vxr-head"><div><b class="vxr-title">New Saving Account</b></div><button type="button" class="sheet-circle-btn" aria-label="Close" data-x>✕</button></div>
      <div style="display:flex;flex-direction:column;gap:10px;margin-bottom:14px"><select id="newSavTypeInp" class="video-input-field" style="width:100%" aria-label="Kind of saving">${list.map(([v, t]) => `<option value="${A.esc(v)}">${A.esc(t)}</option>`).join('')}</select>
      <input id="newSavAmtInp" type="number" min="0" class="video-input-field" placeholder="Initial Deposit (ETB)" aria-label="Initial deposit in ETB"><input id="newSavPledgeInp" type="number" min="0" class="video-input-field" placeholder="Monthly Pledge (ETB)" aria-label="Monthly pledge in ETB"></div>
      <button type="button" class="btn-sheet-submit" id="newSavBtn" style="border-radius:9999px">Create Saving Account</button><div class="sheet-err-msg" id="newSavErr" role="alert"></div></div>`;
    s.onclick = e => { if (e.target === s || e.target.closest('[data-x]')) s.remove(); };
    $('phoneStage').appendChild(s);
    $('newSavBtn').onclick = () => {
      const n = id => parseFloat($(id).value) || 0, name = $('newSavTypeInp').value, first = n('newSavAmtInp'), month = n('newSavPledgeInp');
      if (!A.mark('newSavErr', !(first > 0) && !(month > 0) || first < 0 || month < 0, 'Enter the first deposit or the monthly pledge')) return;
      if (A.settings()?.auto && A.data.member?.kyc === 'verified') return vxPin('Open ' + name, () => A.busy($('newSavBtn'), 'newSavErr', async () => {
        // A goal such as Wedding is a Voluntary Saving with this wish; the kinds of Vertex keep their name.
        const kind = ['Compulsory Saving', 'Voluntary Saving', 'Regular Saving', 'Kids Saving', 'Time Deposit'].find(k => k === name) || (/kid|child/i.test(name) ? 'Kids Saving' : 'Voluntary Saving');
        const r = await A.rpc('open_saving_account', { p_category: kind, p_wish: `${name}. First deposit ${A.etb(first)}, monthly ${A.etb(month)}.` });
        s.remove(); await vxHome.reload(); vxHome.tell('Account opened', `${kind}, account ${r.number}. Make your first deposit to start saving.`, ['Deposit', () => openDepositModal(r.number)]);
      }));
      vxPin('Ask for ' + name, () => A.busy($('newSavBtn'), 'newSavErr', async () => {
        await A.rpc('write_to_branch', { p_body: `Please open a savings account for me: ${name}. First deposit: ${A.etb(first)}. Monthly pledge: ${A.etb(month)}.` });
        s.remove(); vxHome.tell('Request sent', 'Your branch opens the account and tells you when it is ready.');
      }));
    };
  };
})();
