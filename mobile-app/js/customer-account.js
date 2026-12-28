// Sign-in, membership application and password help of the customer app, with the real database.
// Load after customer-client.js and the scripts in js/app. customer-home.js fills the pages after sign-in.
(function () {
  'use strict';
  const $ = id => document.getElementById(id), pane = $('paneStepAccount'), auth = window.vertexCustomerAuth, sb = () => window.vertexSupabase;
  if (!pane) return;
  const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const etb = (n, d = 2) => 'ETB ' + Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: d, maximumFractionDigits: 2 });
  const day = (d, t) => new Date(d).toLocaleString('en-GB', { timeZone: 'Africa/Addis_Ababa', dateStyle: 'medium', ...(t ? { timeStyle: 'short' } : {}) });
  // An older version of this app kept sample details, also a typed password, in the browser.
  try { ['vertex_sacco_member_state', 'vtxProfileEdit', 'vxiClaimed'].forEach(k => localStorage.removeItem(k)); } catch (_) { }

  const css = document.createElement('style');
  css.textContent = `#phoneStage .vx-textbtn{display:block;width:100%;min-height:44px;margin-top:8px;padding:10px;border:0;background:none;color:var(--vs-sub,#ACB6AD);font:600 13.5px/1.3 "Plus Jakarta Sans",sans-serif;text-decoration:underline;text-underline-offset:3px;cursor:pointer}
#paneStepAccount .vx-opt{width:100%;text-align:left;font-family:inherit}#paneStepAccount .code input{text-align:center;letter-spacing:.14em;text-transform:uppercase}#phoneStage .vx-off{display:none!important}`;
  document.head.appendChild(css);

  /* ---------- small helpers ---------- */
  const SAY = {
    invalid_credentials: 'The email or the password is not correct.', email_not_confirmed: 'Please open the email we sent you and confirm your address first.',
    user_already_exists: 'This email already has a sign-in. Log in instead.', email_exists: 'This email already has a sign-in. Log in instead.',
    over_email_send_rate_limit: 'Too many emails were sent just now. Please try again in an hour.', over_request_rate_limit: 'Too many tries. Please wait a few minutes.',
    email_address_not_authorized: 'The email could not be sent. Please tell your branch.',
    email_address_invalid: 'This email address is not accepted.', weak_password: 'This password is too easy to guess. Choose a longer one.', same_password: 'Choose a password that you did not use before.',
    signup_disabled: 'New sign-ins are switched off at the moment. Please contact your branch.', unexpected_failure: 'The server could not do this now. Please try again later.'
  };
  const words = e => SAY[e?.code] || (/fetch|network/i.test(e?.message || '') ? 'No connection. Check your internet and try again.' : e?.message || 'Something went wrong. Please try again.');
  const run = async p => { const r = await p; if (r.error) throw r.error; return r.data; };
  const rpc = async (n, a) => { if (!sb()) throw new Error('No connection. Check your internet and try again.'); const r = await sb().rpc(n, a); if (r.error) throw r.error.code === 'PGRST202' ? new Error('This is not available yet. Please try again later.') : r.error; return r.data; };
  const phone = v => /^(\+?251|00251|0)?[79]\d{8}$/.test(String(v || '').replace(/[\s().-]/g, ''));
  const tidy = v => '0' + String(v).replace(/\D/g, '').slice(-9);
  const text = (id, v) => { const e = $(id); if (e) e.textContent = v ?? ''; };
  // Hides for sure, also where the look has stronger rules.
  const hide = (e, off) => { if (typeof e === 'string') e = $(e); if (!e) return; e.classList.toggle('vx-off', !!off); if (off) e.style.setProperty('display', 'none', 'important'); else if (e.style.display === 'none') e.style.removeProperty('display'); };
  const mark = (id, bad, say) => { const e = $(id); if (say) e.textContent = say; e.classList.toggle('show', !!bad); return !bad; };
  const m = appState.member;
  let data = null, settings = null, email = '', now = null, sending = false;

  // One request at a time. The button waits, and a problem is shown in the red line next to it.
  async function busy(btn, err, fn) {
    if (sending) return; sending = true; if (btn) btn.disabled = true; mark(err, false);
    try { await fn(); } catch (e) { mark(err, true, words(e)); $(err).scrollIntoView({ block: 'nearest' }); } finally { sending = false; if (btn) btn.disabled = false; }
  }

  /* ---------- share price, branches and payment accounts from the settings ---------- */
  async function ready() {
    if (settings) return settings;
    settings = await rpc('app_settings');
    window.vxTerms = settings.terms || {};
    settings.payment_accounts.forEach(a => { VERTEX_BANK_ACCOUNTS[a.provider] = { name: a.name, acc: a.number }; });
    document.querySelectorAll('.gateway-opt').forEach(b => { const code = (b.getAttribute('onclick') || '').match(/'(\w+)', this\)/)?.[1]; if (code) hide(b, code !== 'CH' && !VERTEX_BANK_ACCOUNTS[code] && !settings.direct_pay); });
    const least = Number(settings.monthly), chips = [...$('savingsGrid').children];
    m.shares = settings.min_shares; m.monthlySavings = least; m.sharePrice = Number(settings.share_price);
    text('sharePriceLine', `${etb(settings.share_price, 0)} per share. A new member buys at least ${settings.min_shares}.`); text('shareVal', m.shares);
    chips.forEach((c, i) => { const v = (least || 500) * [1, 2, 4, 10][i]; c.textContent = v.toLocaleString('en-US'); c.setAttribute('onclick', `pickSavings(${v}, this)`); });
    $('customSavingsInput').min = least; $('customSavingsInput').placeholder = 'Min ' + least; pickSavings(least || 500, chips[0]);
    $('regBranch').innerHTML = '<option value="">Choose a branch</option>' + settings.branches.map(b => `<option value="${esc(b.id)}">${esc(b.name + (b.city && !b.name.includes(b.city) ? ', ' + b.city : ''))}</option>`).join('');
    return settings;
  }

  /* ---------- application, step by step ---------- */
  const fee = () => Number(settings?.reg_fee || 0), total = () => m.shares * m.sharePrice + fee() + Number(m.monthlySavings);
  window.proceedToVerification = async () => {
    try { await ready(); } catch (e) { return showToast(words(e)); }
    if (!settings.branches.length) return showToast('No branch is open for applications at the moment');
    selectChannel(appState.channel || 'fayda'); openStepSheet('stepVerify');
  };
  window.saveVerifyStep = () => {
    const fayda = appState.channel === 'fayda', v = $(fayda ? 'fanInput' : 'phoneInput').value;
    if (!mark(fayda ? 'fanErr' : 'phoneErr', fayda ? v.replace(/\D/g, '').length !== 16 : !phone(v))) return;
    m.fan = fayda ? v.replace(/\D/g, '') : ''; if (!fayda) m.phone = tidy(v);
    $('regPhoneBox').hidden = !fayda;
    if (!$('regName').value && data?.name && !data.name.includes('@')) $('regName').value = data.name;
    openStepSheet('stepPersonal');
  };
  window.savePersonalStep = () => {
    const name = $('regName').value.trim().replace(/\s+/g, ' '), dob = $('regDob').value, fayda = appState.channel === 'fayda', adult = new Date(); adult.setFullYear(adult.getFullYear() - 18);
    const ok = [mark('regNameErr', !/\S+ \S+/.test(name), "Enter your full name, with your father's name"),
      mark('regDobErr', !dob || new Date(dob) > adult, dob ? 'You must be 18 or older. Please visit a branch' : 'Enter your date of birth'),
      mark('regPhoneErr', fayda && !phone($('regPhone').value))].every(Boolean);
    if (!ok) return;
    if (fayda) m.phone = tidy($('regPhone').value);
    Object.assign(m, { fullName: name, gender: $('regGender').value, dob, occupation: $('regOcc').value.trim() });
    openStepSheet('stepAddress');
  };
  window.pickCity = (name, el) => { $('cityGrid').querySelectorAll('.vx-chip').forEach(c => c.classList.toggle('active', c === el)); m.city = name; $('regCityBox').hidden = name !== 'Other'; };
  window.saveAddressStep = () => {
    const v = id => $(id).value.trim(), other = m.city === 'Other';
    const ok = [mark('regBranchErr', !v('regBranch')), mark('regCityErr', other && !v('regCity')), mark('regSubcityErr', !v('regSubcity')), mark('nomNameErr', !v('nomName')), mark('nomPhoneErr', !phone(v('nomPhone')))].every(Boolean);
    if (!ok) return;
    Object.assign(m, { branch: v('regBranch'), cityName: other ? v('regCity') : m.city, subcity: v('regSubcity'), nomineeName: v('nomName'), nomineeRel: $('nomRel').value, nomineePhone: tidy(v('nomPhone')) });
    calcCBS(); openStepSheet('stepShares');
  };
  window.alterShares = d => { m.shares = Math.min(100000, Math.max(settings?.min_shares || 1, m.shares + d)); text('shareVal', m.shares); calcCBS(); };
  window.calcCBS = () => { text('cbsSharesCount', m.shares); text('cbsSharesAmount', etb(m.shares * m.sharePrice, 0)); text('cbsFeeAmount', etb(fee(), 0)); hide('cbsFeeRow', !fee()); text('cbsSavingsAmount', etb(m.monthlySavings, 0)); text('cbsGrandTotal', etb(total(), 0)); };
  window.pickSavings = (v, el) => { $('savingsGrid').querySelectorAll('.vx-chip').forEach(c => c.classList.toggle('active', c === el)); $('customSavingsInput').value = v; mark('customSavingsErr', false); m.monthlySavings = v; calcCBS(); };
  window.setCustomSavings = v => { $('savingsGrid').querySelectorAll('.vx-chip').forEach(c => c.classList.remove('active')); m.monthlySavings = Number(v) || 0; mark('customSavingsErr', v !== '' && low()); calcCBS(); };
  const low = () => m.monthlySavings < Number(settings?.monthly || 0) && ($('customSavingsErr').textContent = `The least is ${etb(settings.monthly, 0)}`);
  window.saveSharesStep = () => {
    if (!mark('customSavingsErr', low() || !(m.monthlySavings >= 0))) return;
    text('revName', m.fullName); text('revPayable', etb(total(), 0)); if (!$('sigInput').value) $('sigInput').value = m.fullName;
    openStepSheet('stepAuthorize');
  };
  window.goToRegistrationPayment = () => {
    m.signname = $('sigInput').value.trim(); text('payRevName', m.fullName); text('payRevTotal', etb(total(), 0)); const some = settings.payment_accounts.length > 0 || !!settings.direct_pay;
    ['bankPayInfoCard', 'regFtInputBox'].forEach(id => hide(id, !some)); hide('regPayLater', !some || paid()); selectPaymentGateway('reg', '', '', null);
    text('regPayText', some ? 'Choose how you pay.' : `Pay ${etb(total(), 0)} at your branch when you bring your ID.`); text('bankPayAmountBadge', etb(total(), 0));
    const first = some && $('regGatewayGrid').querySelector('.gateway-opt:not(.vx-off)'); if (first) first.click();
    openStepSheet('stepPayment');
  };
  // A payment that ran inside the app counts as long as the sum stays the same.
  const paid = () => !!(m.paid?.at && m.paid.sum === total());
  window.processRegistrationPayment = () => {
    m.pay = null; mark('regPaySendErr', false); const g = selectedGateways.reg;
    if (paid() || settings.direct_pay && g.prefix && !VERTEX_BANK_ACCOUNTS[g.prefix]) {
      if (!paid()) {
        if (settings.max_deposit && !mark('regPaySendErr', total() > Number(settings.max_deposit), `The app can take up to ${etb(settings.max_deposit, 0)}. Please pay at your branch.`)) return;
        m.paid = { name: g.name, provider: g.prefix, sum: total(), member: m.fullName, branch: settings.branches.find(b => b.id === m.branch)?.name };
      }
      const p = m.paid; return vxFirstPay(p, () => { m.pay = { provider: p.provider, reference: p.reference, direct: true }; afterPayment(); });
    }
    if (selectedGateways.reg.prefix === 'CH') return vxChapa('reg', 'registration', total(), reference => { m.pay = { provider: 'CH', reference }; afterPayment(); });
    if (settings.payment_accounts.length) {
      const ref = $('regPayAccount').value.trim(); if (!mark('regPayErr', ref.replace(/\s/g, '').length < 4)) return;
      m.pay = { provider: selectedGateways.reg.prefix, reference: ref };
    }
    afterPayment();
  };
  window.payAtBranch = () => { m.pay = null; mark('regPayErr', false); afterPayment(); };
  // Who is signed in already has a password, and sends the application from here.
  const afterPayment = () => data ? busy($('btnPayAndActivate'), 'regPaySendErr', send) : openStepSheet('stepPassword');

  window.savePasswordStep = () => {
    if (data) return busy($('btnRegSend'), 'regSendErr', send);
    email = $('regEmail').value.trim().toLowerCase(); const pw = $('pass1').value;
    const ok = [mark('regEmailErr', !/^\S+@\S+\.\S+$/.test(email)), mark('pass1Err', pw.length < 8), mark('pass2Err', pw !== $('pass2').value)].every(Boolean);
    if (ok) busy($('btnRegSend'), 'regSendErr', async () => {
      const r = await run(auth.signUp(email, pw, m.fullName));
      if (!r.session) { keep(); return view('sent'); }
      if (!await load()) throw new Error('The sign-in could not be opened. Please log in.');
      $('regEmailBox').hidden = true; ['pass1', 'pass2'].forEach(i => { $(i).value = ''; $(i).parentElement.hidden = true; });
      await send();
    });
  };
  const answers = () => ({ full_name: m.fullName, gender: m.gender, date_of_birth: m.dob, phone: m.phone, fan: m.fan, occupation: m.occupation, branch_id: m.branch, city: m.cityName, subcity: m.subcity,
    nominee_name: m.nomineeName, nominee_relationship: m.nomineeRel, nominee_phone: m.nomineePhone, shares: m.shares, monthly: m.monthlySavings, signname: m.signname });
  async function send(kept) {
    const p = kept?.p || answers(), pay = kept ? kept.pay : m.pay, sum = kept ? kept.sum : total();
    // One step in the database: the application and its payment are saved together.
    const r = await rpc('register_and_pay', { p, p_pay: pay ? { ...pay, amount: sum } : null }); drop();
    const paid = !pay ? '' : !r.paid ? ` Your payment was not saved (${r.why}). Please show the reference ${pay.reference} at the branch.` : pay.direct ? ` Your payment of ${etb(sum, 0)} is saved with the reference ${pay.reference}.` : ' It also checks your payment.';
    await load(); remember(); document.dispatchEvent(new Event('vx:customer'));
    // The first payment opened the account at once, or the branch opens it after the ID check.
    text('passText', r.open ? `Your account is open. You have ${p.shares} shares and your first saving of ${etb(p.monthly, 0)}. Next, add your ID in the app. Credit and transfers open after ${data.member.branch} has checked it.` : `Bring your ID to ${data.member.branch}. The branch checks it and opens your membership.${paid}`);
    const pass = $('paneStepPassbook'), title = r.open ? 'Membership activated' : 'Application sent'; pass.querySelector('h3').textContent = title; pass.querySelector('.vxs-ok').lastChild.textContent = r.open ? 'Active' : 'Waiting';
    text('passName', data.name); text('passAccount', data.member.number); text('passBranch', data.member.branch); text('passCode', p.shares);
    appState.sheetHistory = []; openStepSheet('stepPassbook'); text('sheetTitle', title);
  }
  // While the email waits to be confirmed, the answers stay in this tab only. The password is never kept.
  const DRAFT = 'vx-application';
  const keep = () => { try { sessionStorage.setItem(DRAFT, JSON.stringify({ email, p: answers(), pay: m.pay, sum: total() })); } catch (_) { } };
  const drop = () => { try { sessionStorage.removeItem(DRAFT); } catch (_) { } };
  const kept = () => { try { const d = JSON.parse(sessionStorage.getItem(DRAFT)); return d && d.email === data?.email?.toLowerCase() ? d : null; } catch (_) { return null; } };

  /* ---------- log in ---------- */
  const LAST = 'vx-last-member';
  const last = () => { try { return JSON.parse(localStorage.getItem(LAST)); } catch (_) { return null; } };
  const remember = () => { const l = last(), same = l?.number === data.member.number; try { localStorage.setItem(LAST, JSON.stringify({ name: data.name, number: data.member.number, email: data.email, photo: same ? l.photo : undefined, own: same ? l.own : undefined })); } catch (_) { } };
  // The sign-in page shows the photo of the member this phone remembers: the chosen one, or else the photo at Vertex.
  // Nobody is signed in there, so it comes from the phone and never from the database.
  const face = (src, own) => { const l = last(); if (!data?.member || l?.number !== data.member.number || (l.own && !own) || !/^data:image\//.test(src || '')) return; const i = new Image(); i.onload = () => { const c = document.createElement('canvas'), k = Math.min(i.width, i.height); c.width = c.height = 224; c.getContext('2d').drawImage(i, (i.width - k) / 2, (i.height - k) / 2, k, k, 0, 0, 224, 224);
    const now = last(); if (now?.number !== l.number || (now.own && !own)) return; try { localStorage.setItem(LAST, JSON.stringify({ ...now, photo: c.toDataURL('image/jpeg', .85), own: !!own })); } catch (_) { } }; i.src = src; };
  const showFace = l => {
    let p = l?.photo; if (l) try { p = JSON.parse(localStorage.getItem('vx-look-' + l.number))?.photo || p; } catch (_) { }
    if (l && !/^data:image\/[a-z]+;base64,[A-Za-z0-9+/=]+$/.test(p || '')) p = 'data:image/svg+xml;utf8,' + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 96"><rect width="96" height="96" fill="#79FB8F"/><text x="48" y="64" text-anchor="middle" font-family="sans-serif" font-size="44" font-weight="700" fill="#0A140B">${esc((l.name || '').trim()[0]?.toUpperCase() || '')}</text></svg>`);
    const box = document.querySelector('#paneStepLogin .returning-login-box'); box.classList.toggle('vx-face', !!l); if (l) box.style.setProperty('--vx-face', `url("${p}")`); else box.style.removeProperty('--vx-face');
  };
  window.openMemberLoginSheet = window.openMemberLoginScreen = () => {
    if (data) return enter().catch(retry);
    const l = last(); showFace(l);
    text('loginName', l ? l.name : 'Vertex SACCO'); text('loginTag', l ? 'Member # ' + l.number : ''); $('loginTag').hidden = !l; $('loginEmailBox').hidden = !!l; $('btnLoginOther').hidden = !l;
    $('loginEmail').value = l ? l.email : email; $('loginPass').value = ''; mark('loginErr', false);
    openStepSheet('stepLogin');
  };
  window.authReturningMember = () => {
    email = $('loginEmail').value.trim().toLowerCase(); const pw = $('loginPass').value;
    if (!mark('loginErr', !email || !pw, email ? 'Enter your password' : 'Enter your email and password')) return;
    busy($('btnLogin'), 'loginErr', async () => {
      try { await run(auth.signIn(email, pw)); } catch (e) { if (e.code === 'email_not_confirmed') { view('sent'); return; } throw e; } finally { $('loginPass').value = ''; }
      await enter();
    });
  };
  ['loginPass', 'loginEmail'].forEach(i => $(i).addEventListener('keydown', e => { if (e.key === 'Enter') { e.preventDefault(); authReturningMember(); } }));
  window.triggerFingerprintAuth = () => showToast('Fingerprint is not open yet. Use your password');
  window.lockSessionPrompt = () => signOut();

  /* ---------- password help and connecting an existing member ---------- */
  const fld = (name, attrs, cls = '') => `<div class="vx-field ${cls}"><input class="vx-input" name="${name}" ${attrs}></div>`;
  const go = t => `<button class="btn-sheet-submit">${t}</button>`;
  const link = (v, t) => `<button type="button" class="vx-textbtn" data-go="${v}">${t}</button>`;
  const opt = (v, icon, t, s) => `<button type="button" class="vx-opt" data-go="${v}"><div class="vx-opt-ico"><svg class="vi" width="22" height="22" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><use href="#vi-${icon}"/></svg></div><div class="vx-opt-txt"><b>${t}</b><span>${s}</span></div></button>`;
  const NEWPW = 'type="password" required minlength="8" maxlength="72" autocomplete="new-password"';
  const same = f => { if (f.pw !== f.pw2) throw new Error("Passwords don't match"); };
  const VIEWS = {
    sent: { title: 'Check your email', html: () => `<h3 class="vx-h">Open the email</h3><p class="vx-p">We sent a link to ${esc(email)}. Open it, then log in here. Nothing there? Look in the spam folder.</p><button type="button" class="btn-sheet-submit" data-go="login">Log in</button><button type="button" class="vx-textbtn" data-again>Send the email again</button>`,
      open() { pane.querySelector('[data-again]').onclick = e => busy(e.target, 'accErr', async () => { await run(sb().auth.resend({ type: 'signup', email, options: { emailRedirectTo: location.origin + location.pathname } })); showToast('Email sent again'); }); } },
    join: { title: 'Create your sign-in', back: 'login', html: () => `<h3 class="vx-h">Your details</h3><p class="vx-p">For members who have a code from their branch.</p>${fld('name', 'required minlength="3" maxlength="120" autocomplete="name" placeholder="Full name" aria-label="Full name"')}${fld('email', 'type="email" required placeholder="Email" aria-label="Email" autocomplete="username"')}${fld('pw', NEWPW + ' placeholder="Password" aria-label="Password"')}${fld('pw2', NEWPW + ' placeholder="Confirm password" aria-label="Confirm password"')}${go('Next')}`,
      async send(f) { same(f); email = f.email.trim().toLowerCase(); const r = await run(auth.signUp(email, f.pw, f.name.trim())); if (!r.session) return view('sent'); await enter(); if (!data?.member) view('code'); } },
    forgot: { title: 'New password', back: 'login', html: () => `<h3 class="vx-h">Forgot password</h3><p class="vx-p">We send you a link to choose a new one.</p>${fld('email', `type="email" required placeholder="Email" aria-label="Email" autocomplete="username" value="${esc($('loginEmail').value || email)}"`)}${go('Send the link')}`,
      async send(f) { email = f.email.trim(); await run(sb().auth.resetPasswordForEmail(email, { redirectTo: location.origin + location.pathname })); view('forgotSent'); } },
    forgotSent: { title: 'Check your email', back: 'login', html: () => `<h3 class="vx-h">Check your email</h3><p class="vx-p">If ${esc(email)} has a sign-in, a link is on its way. Open it on this phone.</p>${link('login', 'Back to log in')}` },
    newpw: { title: 'New password', html: () => `<h3 class="vx-h">Set a new password</h3><p class="vx-p">Use 8 or more characters.</p>${fld('pw', NEWPW + ' placeholder="New password" aria-label="New password"')}${fld('pw2', NEWPW + ' placeholder="Confirm password" aria-label="Confirm password"')}${go('Save password')}`,
      async send(f) { same(f); await run(sb().auth.updateUser({ password: f.pw })); showToast('Password saved'); await enter(); } },
    retry: { title: 'Vertex SACCO', html: () => `<h3 class="vx-h">Try again</h3><p class="vx-p">Your account could not be opened.</p><button type="button" class="btn-sheet-submit" data-retry>Try again</button>${link('out', 'Sign out')}`, open() { pane.querySelector('[data-retry]').onclick = e => busy(e.target, 'accErr', enter); } },
    choose: { title: 'Your membership', html: () => `<h3 class="vx-h">Your membership</h3><p class="vx-p">Are you a member of Vertex SACCO already?</p>${opt('code', 'badge-check', 'I am a member', 'Connect with a code from my branch')}${opt('apply', 'user', 'I want to become a member', 'Send an application')}${link('out', 'Sign out')}` },
    code: { title: 'Connect my accounts', back: 'choose', html: () => `<h3 class="vx-h">Enter your code</h3><p class="vx-p">Ask your branch for a mobile app code and bring your ID. It works once, for 24 hours.</p>${fld('code', 'required maxlength="12" autocomplete="off" autocapitalize="characters" spellcheck="false" placeholder="XXXX-XXXX" aria-label="Code from your branch"', 'code')}${go('Connect')}`,
      async send(f) { const r = await rpc('connect_member', { p_code: f.code }); if (!r.ok) throw new Error(r.error); showToast('Your accounts are connected'); await enter(); } }
  };
  function view(name) {
    if (name === 'out') return signOut();
    if (name === 'login') return openMemberLoginSheet();
    if (name === 'apply') { appState.sheetHistory = []; return openStepSheet('stepChannel'); }
    const v = VIEWS[name]; now = name;
    pane.innerHTML = (v.send ? `<form>${v.html()}</form>` : v.html()) + '<div class="sheet-err-msg" id="accErr" role="alert"></div>';
    pane.querySelectorAll('[data-go]').forEach(b => { b.onclick = () => view(b.dataset.go); });
    const f = pane.querySelector('form');
    if (f) f.onsubmit = e => { e.preventDefault(); busy(f.querySelector('.btn-sheet-submit'), 'accErr', () => v.send(Object.fromEntries(new FormData(f)))); };
    appState.sheetHistory = []; openStepSheet('stepAccount');
    text('sheetTitle', v.title); $('sheetBackBtn').style.visibility = v.back ? 'visible' : 'hidden'; $('sheetCard').scrollTop = 0;
    v.open?.();
  }
  const goBack = window.navigateBackSheet;
  window.navigateBackSheet = () => { if (appState.currentPane === 'stepAccount' && VIEWS[now]?.back) return view(VIEWS[now].back); goBack(); };
  const retry = e => { view('retry'); mark('accErr', true, words(e)); };

  /* ---------- signed in ---------- */
  async function load() {
    const { data: s } = await sb().auth.getSession();
    if (!s?.session) { data = null; return null; }
    const d = await rpc('my_account');
    if (d.role !== 'customer') { data = null; await auth.signOut(); throw new Error('This is a staff account. Please use the staff portal.'); }
    d.email = s.session.user.email; return data = window.vxApp.data = d;
  }
  async function enter() {
    if (!await load()) return openMemberLoginSheet();
    document.dispatchEvent(new Event('vx:customer'));
    if (!data.member) {
      const d = kept(); view('choose');
      if (d) await busy(null, 'accErr', () => send(d));
      return;
    }
    remember(); await ready().catch(() => { }); openDashboardSheet();
  }
  async function signOut() { try { await auth.signOut(); } catch (_) { } try { sessionStorage.removeItem('vx-customer-auth'); drop(); } catch (_) { } location.replace(location.pathname); }

  // The name of a bank or wallet as the buttons of the app call it.
  const payName = code => [...document.querySelectorAll('#regGatewayGrid .gateway-opt')].map(b => (b.getAttribute('onclick') || '').match(/'reg', '([^']+)', '(\w+)'/)).find(x => x?.[2] === code)?.[1] || code;
  window.vxApp = { payName, esc, etb, day, words, run, rpc, text, hide, busy, mark, load, ready, data: null, settings: () => settings, sb };
  window.vxAccount = { face, enter: () => enter().catch(retry), signIn: openMemberLoginSheet, signOut, view, other: () => { try { localStorage.removeItem(LAST); } catch (_) { } $('loginEmail').value = email = ''; openMemberLoginSheet(); } };

  // A forgotten phone or tab closes by itself after ten minutes.
  let seen = Date.now(); ['pointerdown', 'keydown', 'touchstart'].forEach(e => addEventListener(e, () => { seen = Date.now(); }, { passive: true }));
  const idle = () => { if (data && Date.now() - seen > 600000) signOut(); };
  setInterval(idle, 15000);
  document.addEventListener('visibilitychange', async () => {
    if (document.hidden) return; idle();
    if (data?.member && appState.currentPane === 'stepDashboard') try { if (await load() && data.member) window.vxHome.paint(); } catch (_) { }
  });
  addEventListener('load', async () => {
    const l = window.vertexAuthLink || {};
    if (l.error) { openMemberLoginSheet(); return mark('loginErr', true, 'This link does not work any more. Log in, or ask for a new link.'); }
    try {
      const { data: s } = await sb().auth.getSession(); if (!s?.session) return void ready().catch(() => { });
      if (l.type === 'recovery') return view('newpw');
      await enter();
    } catch (e) { retry(e); }
  });
})();
