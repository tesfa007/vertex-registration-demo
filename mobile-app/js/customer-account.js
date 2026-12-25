// Real sign-up, sign-in, membership and account pages of the customer app. Load after auth-rbac.js, before customer-messages.js.
(function () {
  'use strict';
  const $ = id => document.getElementById(id), pane = $('paneStepAccount'), auth = window.vertexCustomerAuth, sb = () => window.vertexSupabase;
  if (!pane) return;
  const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const etb = n => 'ETB ' + Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const day = (d, t) => new Date(d).toLocaleString('en-GB', { timeZone: 'Africa/Addis_Ababa', dateStyle: 'medium', ...(t ? { timeStyle: 'short' } : {}) });
  // An older version of this app kept sample details, also a typed password, in the browser.
  try { localStorage.removeItem('vertex_sacco_member_state'); } catch (_) { }

  const css = document.createElement('style');
  css.textContent = `#paneStepAccount label{display:block;font-size:12.5px;font-weight:700;color:var(--ink);margin-bottom:12px}#paneStepAccount .video-input-field{margin-top:5px;font-size:16px}#paneStepAccount label small{display:block;font-weight:500;color:var(--ink-sub);margin-top:4px;line-height:1.4}
#paneStepAccount .two{display:grid;grid-template-columns:1fr 1fr;gap:10px}#paneStepAccount .two>*{min-width:0}#paneStepAccount .err{background:#FDECEA;color:#9B2417;border-radius:12px;padding:10px 12px;font-size:12.5px;font-weight:600;line-height:1.45;margin-bottom:12px}
#paneStepAccount .link{display:block;width:100%;background:none;border:0;padding:12px 4px 2px;font:600 13px inherit;font-family:inherit;color:#154F4B;text-decoration:underline;cursor:pointer}#paneStepAccount .sheet-guide-text{font-size:13px;line-height:1.5}
#paneStepAccount .video-select-card{width:100%;text-align:left;font-family:inherit}#paneStepAccount .video-select-card b{display:block;font-size:14px;color:var(--pri)}#paneStepAccount .video-select-card span{font-size:12px;color:var(--ink-sub);line-height:1.4}
#paneStepAccount dl{margin:0 0 14px;background:#fff;border:1px solid rgba(21,79,75,.12);border-radius:14px;padding:4px 12px;font-size:12.5px}#paneStepAccount dl div{display:flex;justify-content:space-between;gap:12px;padding:7px 0;border-bottom:1px solid rgba(21,79,75,.07)}#paneStepAccount dl div:last-child{border:0}#paneStepAccount dt{color:var(--ink-sub)}#paneStepAccount dd{margin:0;font-weight:700;text-align:right;overflow-wrap:anywhere}
#paneStepAccount .check{display:flex;gap:10px;align-items:flex-start;line-height:1.45}#paneStepAccount .check input{width:18px;height:18px;flex:none;margin:0}#paneStepAccount .code{text-align:center;letter-spacing:.14em;text-transform:uppercase;font-size:20px!important}
.vx-card{background:#fff;border:.5px solid rgba(21,79,75,.14);border-radius:18px;padding:14px;margin-bottom:10px;color:#0A1C1A;font-size:12px}.vx-card h4{margin:0;font-size:13px}
.vx-more{display:block;width:100%;margin-top:10px;padding:13px;border:1px solid rgba(21,79,75,.25);border-radius:9999px;background:#fff;color:#154F4B;font:inherit;font-size:13px;font-weight:700;cursor:pointer}.vx-card .r{display:flex;justify-content:space-between;gap:10px;align-items:center}.vx-card .m{color:#5F7A77;font-size:11.5px;margin-top:4px}.vx-card .a{font:800 22px 'Space Grotesk',sans-serif;margin:6px 0}
.vx-tag{font-size:10.5px;font-weight:700;padding:3px 9px;border-radius:99px;background:#EDF1F0;color:#3E5956;white-space:nowrap}.vx-tag.ok{background:#E3F6EC;color:#0B6B3A}.vx-note{background:#FFF6E0;border:1px solid #F1D48A;color:#6B4A00;border-radius:14px;padding:11px 13px;font-size:12.5px;line-height:1.45;margin-bottom:12px}
.vx-hide,body:has(.sacco-drawer-backdrop.active) .sacco-floating-ai-btn{display:none!important}`;
  document.head.appendChild(css);

  /* ---------- small helpers ---------- */
  const SAY = {
    invalid_credentials: 'The email or the password is not correct.', email_not_confirmed: 'Please open the email we sent you and confirm your address first.',
    user_already_exists: 'This email already has a sign-in. Log in instead.', email_exists: 'This email already has a sign-in. Log in instead.',
    over_email_send_rate_limit: 'Too many emails were sent just now. Please try again in an hour.', over_request_rate_limit: 'Too many tries. Please wait a few minutes.',
    email_address_not_authorized: 'The email could not be sent, because the email service of the app is not set up yet. Please tell your branch.',
    email_address_invalid: 'This email address is not accepted.', weak_password: 'This password is too easy to guess. Choose a longer one.', same_password: 'Choose a password that you did not use before.',
    signup_disabled: 'New sign-ins are switched off at the moment. Please contact your branch.', unexpected_failure: 'The server could not do this now. Please try again later.'
  };
  const words = e => SAY[e?.code] || (/fetch|network/i.test(e?.message || '') ? 'No connection. Check your internet and try again.' : e?.message || 'Something went wrong. Please try again.');
  const run = async p => { const r = await p; if (r.error) throw r.error; return r.data; };
  const rpc = async (n, a) => { const r = await sb().rpc(n, a); if (r.error) throw r.error.code === 'PGRST202' ? new Error('This is not available yet. Please try again later.') : r.error; return r.data; };
  const inp = (label, name, attrs = '', help = '') => `<label>${label}<input class="video-input-field" name="${name}" ${attrs}>${help ? `<small>${help}</small>` : ''}</label>`;
  const sel = (label, name, opts) => `<label>${label}<select class="video-input-field" name="${name}" required><option value="">Choose</option>${opts.map(([v, t]) => `<option value="${esc(v)}">${esc(t)}</option>`).join('')}</select></label>`;
  const go = t => `<button class="btn-sheet-submit"><span>${t}</span></button>`;
  const link = (view, t) => `<button type="button" class="link" data-go="${view}">${t}</button>`;
  let now = null, data = null, email = '', draft = {}, branches = [], sending = false;

  /* ---------- screens before the account ---------- */
  const NEWPW = 'type="password" required minlength="8" maxlength="72" autocomplete="new-password"';
  const VIEWS = {
    signup: { title: 'Create your sign-in', step: 1, html: () => `<p class="sheet-guide-text">Your email and password open the app. Membership is the next step.</p>
        ${inp('Full name', 'name', 'required maxlength="120" autocomplete="name"')}${inp('Email', 'email', 'type="email" required autocomplete="email"')}
        ${inp('Password', 'pw', NEWPW, 'At least 8 characters')}${inp('Password again', 'pw2', NEWPW)}${go('Create sign-in')}${link('signin', 'I already have a sign-in')}`,
      async send(f) {
        if (f.pw !== f.pw2) throw new Error('The two passwords are different.');
        email = f.email.trim(); const r = await run(auth.signUp(email, f.pw, f.name.trim()));
        if (r.session) return enter(); show('sent');
      } },
    sent: { title: 'Check your email', step: 1, html: () => `<p class="sheet-guide-text">We sent an email to <b>${esc(email)}</b>. Open the link in it, then log in here.</p><p class="sheet-guide-text">Nothing there? Look in the spam folder. If this email already had a sign-in, no new email is sent: log in, or set a new password.</p>
        <button type="button" class="btn-sheet-submit" data-go="signin"><span>Log in</span></button><button type="button" class="link" data-again>Send the email again</button>`,
      open() { pane.querySelector('[data-again]').onclick = e => busy(e.target, async () => { await run(sb().auth.resend({ type: 'signup', email, options: { emailRedirectTo: location.origin + location.pathname } })); showToast('Email sent again'); }); } },
    signin: { title: 'Log in', html: () => `${inp('Email', 'email', `type="email" required autocomplete="username" value="${esc(email)}"`)}${inp('Password', 'pw', 'type="password" required autocomplete="current-password"')}${go('Log in')}${link('forgot', 'I forgot my password')}${link('signup', 'Create a new sign-in')}`,
      async send(f) {
        email = f.email.trim();
        try { await run(auth.signIn(email, f.pw)); } catch (e) { if (e.code === 'email_not_confirmed') { show('sent'); } throw e; }
        await enter();
      } },
    forgot: { title: 'New password', back: 'signin', html: () => `<p class="sheet-guide-text">We send you a link to choose a new password.</p>${inp('Email', 'email', `type="email" required autocomplete="username" value="${esc(email)}"`)}${go('Send the link')}`,
      async send(f) { email = f.email.trim(); await run(sb().auth.resetPasswordForEmail(email, { redirectTo: location.origin + location.pathname })); show('forgotSent'); } },
    forgotSent: { title: 'Check your email', back: 'signin', html: () => `<p class="sheet-guide-text">If <b>${esc(email)}</b> has a sign-in, a link is on its way. Open it on this phone.</p>${link('signin', 'Back to log in')}` },
    newpw: { title: 'Choose a new password', html: () => `${inp('New password', 'pw', NEWPW, 'At least 8 characters')}${inp('Password again', 'pw2', NEWPW)}${go('Save password')}`,
      async send(f) { if (f.pw !== f.pw2) throw new Error('The two passwords are different.'); await run(sb().auth.updateUser({ password: f.pw })); showToast('Password saved'); await enter(); } },
    retry: { title: 'Vertex SACCO', html: () => `<button type="button" class="btn-sheet-submit" data-retry><span>Try again</span></button>${link('out', 'Sign out')}`, open() { pane.querySelector('[data-retry]').onclick = e => busy(e.target.closest('button'), enter); } },

    /* membership */
    choose: { title: 'Your membership', step: 2, html: () => `<p class="sheet-guide-text">Welcome, ${esc(data?.name)}. Are you already a member of Vertex SACCO?</p>
        <button type="button" class="video-select-card" data-go="code"><div><b>I am already a member</b><span>Connect my accounts with a code from my branch</span></div></button>
        <button type="button" class="video-select-card" data-go="apply1"><div><b>I want to become a member</b><span>Send an application to a branch</span></div></button>${link('out', 'Sign out')}` },
    code: { title: 'Connect my accounts', step: 3, back: 'choose', html: () => `<p class="sheet-guide-text">Ask your branch for a mobile app code. Bring your ID. The code works once, for 24 hours.</p>${inp('Code from your branch', 'code', 'class="video-input-field code" required maxlength="12" autocomplete="off" autocapitalize="characters" spellcheck="false" placeholder="XXXX-XXXX"').replace('class="video-input-field" ', '')}${go('Connect')}`,
      async send(f) { const r = await rpc('connect_member', { p_code: f.code }); if (!r.ok) throw new Error(r.error); showToast('Your accounts are connected'); await enter(); } },
    apply1: { title: 'About you', step: 3, back: 'choose', html: () => `${inp('Full name', 'full_name', 'required maxlength="120" autocomplete="name"', 'As it is written on your ID')}
        <div class="two">${sel('Gender', 'gender', [['Male', 'Male'], ['Female', 'Female']])}${inp('Date of birth', 'date_of_birth', 'type="date" required min="1900-01-01"')}</div>
        ${inp('Mobile number', 'phone', 'type="tel" required autocomplete="tel" placeholder="0911 22 33 44"')}${inp('Fayda number (FAN), if you have one', 'fan', 'inputmode="numeric" maxlength="19" placeholder="16 digits"')}${inp('Occupation, optional', 'occupation', 'maxlength="120"')}${go('Next')}`,
      async send(f) {
        if (!/\S+\s+\S+/.test(f.full_name)) throw new Error("Enter your full name, with your father's name.");
        if (!phone(f.phone)) throw new Error('Enter a valid Ethiopian mobile number.');
        if (f.fan && f.fan.replace(/[\s-]/g, '').length !== 16) throw new Error('The Fayda number (FAN) has 16 digits.');
        if (!branches.length) branches = await run(sb().from('branches').select('id, name, city').eq('is_active', true).order('name'));
        if (!branches.length) throw new Error('No branch is open for applications at the moment.');
        show('apply2');
      } },
    apply2: { title: 'Branch, address, nominee', step: 4, back: 'apply1', html: () => `${sel('Your branch', 'branch_id', branches.map(b => [b.id, b.name + (b.city ? ', ' + b.city : '')]))}
        <div class="two">${inp('City', 'city', 'required maxlength="120"')}${inp('Sub-city or zone', 'subcity', 'required maxlength="120"')}</div>${inp('Woreda, optional', 'woreda', 'maxlength="120"')}
        ${inp('Nominee, full name', 'nominee_name', 'required maxlength="120"', 'The person who receives your savings if something happens to you')}
        <div class="two">${sel('Your nominee is your', 'nominee_relationship', [['Spouse', 'Spouse'], ['Parent', 'Parent'], ['Sibling', 'Sibling'], ['Child', 'Child'], ['Other', 'Other']])}${inp('Nominee, mobile', 'nominee_phone', 'type="tel" required placeholder="0911 22 33 44"')}</div>${go('Next')}`,
      async send(f) { if (!phone(f.nominee_phone)) throw new Error('Enter a valid mobile number of your nominee.'); show('apply3'); } },
    apply3: { title: 'Check and send', step: 5, back: 'apply2', html: () => `<dl>${[['Name', draft.full_name], ['Gender', draft.gender], ['Born', day(draft.date_of_birth)], ['Mobile', draft.phone], ['Fayda number', draft.fan || 'Not given'], ['Occupation', draft.occupation || 'Not given'], ['Branch', branches.find(b => b.id === draft.branch_id)?.name],
        ['Address', [draft.subcity, draft.woreda, draft.city].filter(Boolean).join(', ')], ['Nominee', `${draft.nominee_name} (${draft.nominee_relationship}), ${draft.nominee_phone}`]].map(([k, v]) => `<div><dt>${k}</dt><dd>${esc(v)}</dd></div>`).join('')}</dl>
        <label class="check"><input type="checkbox" required><span>These details are true, and Vertex SACCO may check them.</span></label>${go('Send application')}`,
      async send() { await rpc('register_as_member', { p: draft }); draft = {}; await load(); show('done'); } },
    done: { title: 'Application sent', step: 5, html: () => `<p class="sheet-guide-text">Your member number is <b>${esc(data.member.number)}</b>. Visit <b>${esc(data.member.branch)}</b> with your ID and pay your shares and first savings there. The app tells you when you are verified.</p><button type="button" class="btn-sheet-submit" data-go="home"><span>Open my account</span></button>` }
  };
  const phone = v => /^(\+?251|00251|0)?[79]\d{8}$/.test(String(v || '').replace(/[\s().-]/g, ''));

  function problem(text) { pane.querySelector('.err')?.remove(); if (!text) return; const p = document.createElement('p'); p.className = 'err'; p.setAttribute('role', 'alert'); p.textContent = text; pane.prepend(p); p.scrollIntoView({ block: 'nearest' }); }
  async function busy(btn, fn) {
    if (sending) return; sending = true; if (btn) btn.disabled = true; problem('');
    try { await fn(); } catch (e) { problem(words(e)); } finally { sending = false; if (btn) btn.disabled = false; }
  }
  function show(name) {
    if (name === 'out') return signOut();
    if (name === 'home') return openDashboardSheet();
    const v = VIEWS[name]; now = name;
    pane.innerHTML = v.send ? `<form>${v.html()}</form>` : v.html();
    pane.querySelectorAll('[data-go]').forEach(b => { b.onclick = () => show(b.dataset.go); });
    const f = pane.querySelector('form');
    if (f) {
      if (name.startsWith('apply')) [...f.elements].forEach(e => { if (e.name && draft[e.name] !== undefined) e.value = draft[e.name]; });
      f.onsubmit = e => { e.preventDefault(); const o = Object.fromEntries(new FormData(f)); if (name.startsWith('apply')) Object.assign(draft, o); busy(f.querySelector('.btn-sheet-submit'), () => v.send(o)); };
    }
    appState.progress = v.step || 0;
    openStepSheet('stepAccount');
    $('sheetTitle').textContent = v.title; $('sheetBackBtn').style.visibility = v.back ? 'visible' : 'hidden'; $('sheetCard').scrollTop = 0;
    v.open?.();
  }

  /* ---------- signed in ---------- */
  async function load() {
    const { data: s } = await sb().auth.getSession();
    if (!s?.session) { data = null; return null; }
    data = await rpc('my_account'); data.email = s.session.user.email;
    if (data.role !== 'customer') { data = null; await auth.signOut(); throw new Error('This is a staff account. Please use the staff portal.'); }
    return data;
  }
  async function enter() {
    if (!await load()) return show('signin');
    document.dispatchEvent(new Event('vx:customer'));
    if (!data.member) { draft.full_name ??= data.name && !data.name.includes('@') ? data.name : ''; return show('choose'); }
    openDashboardSheet();
  }
  async function signOut() { try { await auth.signOut(); } catch (_) { } try { sessionStorage.removeItem('vx-customer-auth'); } catch (_) { } location.replace(location.pathname); }

  const KYC = { pending: 'Waiting for the ID check', kyc_waiting: 'Waiting for the ID check', verified: 'Verified member', rejected: 'Not accepted' };
  const KIND = { deposit: ['Deposit', 'savings'], withdrawal: ['Withdrawal', 'savings'], transfer: ['Transfer', 'savings'], fee: ['Fee', 'savings'], reversal: ['Correction', 'savings'], loan_interest: ['Loan interest', 'loans'], savings_interest: ['Savings interest', 'savings'], dividend: ['Dividend', 'shares'], share_purchase: ['Shares bought', 'shares'], share_refund: ['Shares paid back', 'shares'], loan_disbursement: ['Loan received', 'loans'], loan_repayment: ['Loan repayment', 'loans'] };
  const ICON = { savings: '<line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/>', shares: '<circle cx="12" cy="12" r="10"/><polyline points="12 6 12 12 16 14"/>', loans: '<polygon points="13 2 3 14 12 14 11 22 21 10 12 10 13 2"/>' };
  const text = (id, v) => { const e = $(id); if (e) e.textContent = v ?? ''; };
  const tag = s => `<span class="vx-tag ${/^(Verified|Active|Completed|Up to date)$/.test(s) ? 'ok' : ''}">${esc(s === 'Verified' ? 'Active' : s)}</span>`;
  const box = (tab, id) => { let b = $(id); if (!b) { const t = $(tab); [...t.children].slice(1).forEach(c => c.classList.add('vx-hide')); b = document.createElement('div'); b.id = id; t.appendChild(b); } return b; };

  function paint() {
    const m = data.member, open = data.accounts.filter(a => a.status !== 'Closed'), shares = data.shares.filter(s => s.status === 'Verified'), first = data.name.trim().split(/\s+/)[0], hour = +new Date().toLocaleString('en-GB', { timeZone: 'Africa/Addis_Ababa', hour: '2-digit', hour12: false });
    const kyc = KYC[m.kyc] || m.kyc, d = appState.dashboard;
    d.savingsBalance = open.reduce((n, a) => n + Number(a.balance), 0); d.sharesCount = shares.reduce((n, s) => n + s.count, 0); d.sharesTotal = shares.reduce((n, s) => n + Number(s.total), 0);
    d.transactions = data.transactions.map(t => ({ ...t, title: t.type === 'transfer' ? (t.into ? 'Transfer received' : 'Transfer sent') : (KIND[t.type] || [t.type])[0], category: (KIND[t.type] || [0, 'savings'])[1] }));
    Object.assign(appState.member, { fullName: data.name, memberNumber: m.number, phone: m.phone });
    text('dashGreetingTime', hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening'); text('dashGreetingName', first); ['dashAvatarInitial', 'profAvatarInitial'].forEach(i => text(i, first[0]?.toUpperCase()));
    document.querySelector('.sacco-verified-glyph')?.classList.toggle('vx-hide', m.kyc !== 'verified');
    text('profName', data.name); text('profMemberId', m.number); text('profPhone', m.phone); text('profNominee', `${m.nominee} (${m.nominee_relationship})`); $('profNominee').previousElementSibling.textContent = m.kind && m.kind !== 'individual' ? 'Contact person:' : 'Nominee:'; text('profBranch', m.branch); text('profEmail', data.email); text('profKyc', kyc);
    text('pbName', data.name); text('pbNum', m.number); text('pbCertNum', ''); text('pbBranch', m.branch); text('pbKyc', `${kyc}, since ${day(m.since)}`);

    let note = $('vxNote');
    if (!note) { note = document.createElement('div'); note.id = 'vxNote'; note.className = 'vx-note'; note.setAttribute('role', 'status'); $('dashTabHome').prepend(note); }
    note.hidden = m.kyc === 'verified';
    note.textContent = m.kyc === 'rejected' ? `${m.branch} did not accept your ID check. Please contact the branch.` : `${m.branch} still has to check your ID. Bring it to the branch if you did not do that yet.`;

    const sv = data.saving;
    box('dashTabAccounts', 'vxAccounts').innerHTML = (sv ? `<div class="vx-card"><div class="r"><h4>Monthly saving</h4>${tag(Number(sv.behind) ? 'Behind' : 'Up to date')}</div><div class="m">${etb(sv.monthly)} each month.${Number(sv.behind) ? ` Still to pay: ${etb(sv.behind)}.` : ''}</div></div>` : '') + (data.accounts.map(a => `<div class="vx-card"><div class="r"><h4>${esc(a.category)}</h4>${tag(a.status)}</div><div class="a acc-bal-mask">${etb(a.balance)}</div><div class="r m"><span>${esc(a.number)}</span><span>${Number(a.rate)}% per year</span></div>${a.matures ? `<div class="m">Locked until ${day(a.matures + 'T00:00:00+03:00')}</div>` : ''}${Number(a.reserved) ? `<div class="m">Reserved: ${etb(a.reserved)}</div>` : ''}</div>`).join('')
      || '<div class="vx-card">You have no savings account yet. Your branch opens it for you.</div>')
      + data.shares.map(s => `<div class="vx-card"><div class="r"><h4>${Math.abs(s.count)} ${Math.abs(s.count) === 1 ? 'share' : 'shares'}${s.count < 0 ? ' given up' : ''}</h4>${s.count < 0 ? '' : tag(s.status)}</div><div class="a acc-bal-mask">${etb(Math.abs(s.total))}</div><div class="m">${day(s.at)}</div></div>`).join('');
    accAmountsHidden = false; $('accEyeBtn').style.opacity = 1;
    box('dashTabLoans', 'vxLoans').innerHTML = (data.loans.map(l => `<div class="vx-card"><div class="r"><h4>${esc(l.product)}</h4>${tag(l.status)}</div>${['Active', 'Closed'].includes(l.status) ? `<div class="a">${etb(l.outstanding)}</div><div class="m">Still to pay, of ${etb(l.principal)}</div>${Number(l.interest_due) ? `<div class="m">Interest due today: ${etb(l.interest_due)}</div>` : ''}${Number(l.overdue) ? `<div class="m" style="color:#9B2417;font-weight:700">Late, please pay now: ${etb(l.overdue)}${Number(l.penalty_due) ? `, of which penalty ${etb(l.penalty_due)}` : ''}</div>` : ''}` : `<div class="a">${etb(l.principal)}</div>`}<div class="r m"><span>${esc(l.number)}</span><span>${l.months} months, ${Number(l.rate)}%</span></div></div>`).join('')
      || '<div class="vx-card">You have no loans.</div>') + '<button type="button" class="btn-sheet-submit" onclick="vxOpenChat()"><span>Ask my branch about a loan</span></button><button type="button" class="vx-more" onclick="openLoanCatalogModal()">See our loans</button>';
    refreshDashboardBalances();
  }

  window.refreshDashboardBalances = () => {
    if (!data?.member) return;
    const d = appState.dashboard, sav = d.activeHeroCard === 'savings', n = data.accounts.filter(a => a.status !== 'Closed').length;
    $('heroTabSavings').classList.toggle('active', sav); $('heroTabShares').classList.toggle('active', !sav);
    text('dashHeroLabel', sav ? 'Savings balance' : 'Share capital'); text('dashHeroBalance', d.isBalanceHidden ? 'ETB ••••••' : etb(sav ? d.savingsBalance : d.sharesTotal));
    text('dashHeroSubText', sav ? `${n} ${n === 1 ? 'account' : 'accounts'}` : `${d.sharesCount} ${d.sharesCount === 1 ? 'share' : 'shares'}`); text('dashHeroStatusPill', KYC[data.member.kyc]); text('dashHeroMaskedNum', data.member.number);
    renderDashboardTransactions();
  };
  window.renderDashboardTransactions = () => {
    const l = appState.dashboard.transactions.filter(t => currentTxFilter === 'all' || t.category === currentTxFilter);
    $('dashTxList').innerHTML = l.map(t => `<div class="sacco-tx-row" onclick="openTxReceipt('${esc(t.ref)}')"><div class="sacco-tx-left"><div class="sacco-tx-icon ${{ savings: 'deposit', shares: 'shares', loans: 'loan' }[t.category]}"><svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5">${ICON[t.category]}</svg></div>
      <div class="sacco-tx-meta"><span class="sacco-tx-title">${esc(t.title)}</span><span class="sacco-tx-sub">${esc(day(t.at, true))}${t.status === 'Completed' ? '' : ' · ' + esc(t.status)}</span></div></div>
      <div class="sacco-tx-right"><span class="sacco-tx-amt ${t.into ? 'positive' : 'neutral'}">${sign(t)}${etb(t.amount)}</span></div></div>`).join('') || '<div style="text-align:center;padding:16px;font-size:12px;color:var(--ink-sub)">Nothing here yet.</div>';
  };
  const sign = t => t.status !== 'Completed' ? '' : t.into ? '+ ' : '- ';
  window.openTxReceipt = ref => {
    const t = appState.dashboard.transactions.find(x => x.ref === ref); if (!t) return;
    text('recAmt', sign(t) + etb(t.amount)); text('recTitle', t.title); text('recHead', t.status === 'Completed' ? 'Completed' : t.status === 'Pending' ? 'Waiting for approval' : t.status); text('recMethod', t.channel || 'Internal'); text('recRef', t.ref); text('recTime', day(t.at, true)); text('recAccount', t.account); $('recOpen').hidden = t.status !== 'Completed'; $('recOpen').style.display = t.status === 'Completed' ? '' : 'none';
    $('modalReceipt').classList.add('active');
  };
  window.openDashboardSheet = () => { if (!data?.member) return enter().catch(e => { show('retry'); problem(words(e)); }); paint(); appState.progress = 0; switchDashTab('home'); openStepSheet('stepDashboard'); setTimeout(initAdCarousel, 300); };

  function statement() {
    const cell = v => { v = String(v ?? ''); if (/^[=+@\t\r-]/.test(v)) v = "'" + v; return `"${v.replace(/"/g, '""')}"`; };
    const lines = [['Date', 'Type', 'Account', 'Reference', 'Status', 'In (ETB)', 'Out (ETB)'], ...appState.dashboard.transactions.map(t => [day(t.at, true), t.title, t.account, t.ref, t.status, t.into ? t.amount : '', t.into ? '' : t.amount])];
    save(lines.map(l => l.map(cell).join(',')).join('\r\n'), 'text/csv', `vertex-statement-${data.member.number}.csv`);
  }
  const receipt = async () => { try { await window.vxReceipt.open($('recRef').textContent); closeTxReceipt(); } catch (e) { showToast('The receipt could not be opened. ' + words(e)); } };
  function save(body, type, name) { const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob(['\ufeff' + body], { type })); a.download = name; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 5000); }

  /* ---------- services that only pretended to work ----------
     Take a name out of this list when the real service is connected. */
  const NOT_YET = { openDepositModal: 'Paying in with the app', openScanModal: 'Scan and pay', openLoanModal: 'Applying for a loan in the app', submitOfficialLoanApp: 'Applying for a loan in the app', openSavingsAccountsModal: 'Opening an account in the app', openNewSavingSheet: 'Opening an account in the app', openWinAndEarnModal: 'Win & Earn', openAppsModal: 'Mini apps' };
  Object.entries(NOT_YET).forEach(([fn, what]) => { window[fn] = () => {
    $('vxLater')?.remove(); const s = document.createElement('div'); s.id = 'vxLater'; s.className = 'sacco-drawer-backdrop active'; s.onclick = e => { if (e.target === s) s.remove(); };
    s.innerHTML = `<div class="sacco-drawer-sheet"><div class="sacco-drawer-handle"></div><div class="sacco-drawer-title-row"><span class="sacco-drawer-title">${esc(what)}</span></div><p style="font-size:13px;line-height:1.5;margin:0 0 14px;color:#3E5956">This is not open yet. Your branch can do it for you.</p><button type="button" class="btn-sheet-submit" data-w><span>Write to my branch</span></button><button type="button" data-c style="width:100%;border:0;background:none;padding:13px;font:600 13px inherit;font-family:inherit;color:#154F4B">Close</button></div>`;
    s.querySelector('[data-w]').onclick = () => { s.remove(); vxOpenChat(); }; s.querySelector('[data-c]').onclick = () => s.remove(); $('modalNotif').parentElement.appendChild(s);
  }; });
  // The loans of the staff portal, read again each time the list is opened.
  const showLoans = window.openLoanCatalogModal;
  window.openLoanCatalogModal = async () => {
    try { setLoanProducts(await rpc('loan_catalogue')); showLoans(); }
    catch (e) { showToast('The loans could not be loaded. ' + words(e)); }
  };
  const tiles = [...document.querySelectorAll('.sacco-service-item')], tile = (label, act, badge) => { const t = tiles.find(x => x.querySelector('.sacco-service-label').textContent.trim() === label); if (!t) return; if (act) t.onclick = act; const b = t.querySelector('.sacco-service-badge'); b.textContent = badge; b.classList.toggle('vx-hide', !badge); };
  ['Deposit', 'Instant Credit', 'Win & Earn', 'Apps'].forEach(l => tile(l, null, 'Soon')); tile('Loans', () => switchDashTab('loans'), ''); tile('Savings', () => switchDashTab('accounts'), '');
  // Invented approvals, levels and answers.
  [document.querySelector('.sacco-loan-card'), $('profTabBtn_ranking'), $('loanEyeBtn')].forEach(e => e?.classList.add('vx-hide'));

  /* ---------- assistant: help about the app and the products, only after sign-in ---------- */
  const bot = window.vxAssistant?.create('customer'), fab = $('saccoFloatingAiBtn'), openChatWindow = window.openAiAssistantModal;
  fab?.classList.add('vx-hide');
  document.addEventListener('vx:customer', () => fab?.classList.toggle('vx-hide', !bot || !data?.member));
  const bubble = (who, t) => { const d = document.createElement('div'); d.className = 'ai-msg ' + who; d.innerHTML = '<div class="ai-msg-bubble" style="white-space:pre-line"></div>'; d.firstChild.textContent = t; $('aiChatThread').append(d); $('aiChatThread').scrollTop = 1e6; };
  const chips = l => { $('aiChips').replaceChildren(...l.map(t => { const b = document.createElement('button'); b.type = 'button'; b.className = 'ai-chip-pill'; b.textContent = t; b.onclick = () => askBot(t); return b; })); $('aiChatThread').scrollTop = 1e6; };
  let asking = false;
  async function askBot(q) {
    if (!q || asking) return;
    asking = true; bubble('user', q);
    try { if (!data?.member) throw new Error('Log in first. The assistant works only after you log in.'); const r = await bot.ask(q); bubble('bot', r.text); chips(r.more.length ? r.more : bot.starters); }
    catch (e) { bubble('bot', words(e)); } finally { asking = false; }
  }
  window.submitAiChat = () => { const i = $('aiChatInput'), q = i.value.trim(); i.value = ''; askBot(q); };
  window.openAiAssistantModal = () => { if (!bot || !data?.member) return show('signin'); openChatWindow(); if (!$('aiChatThread').children.length) { bubble('bot', bot.hello); chips(bot.starters); } };
  fab?.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); window.openAiAssistantModal(); } });

  /* ---------- start ---------- */
  window.vxAccount = { start: () => data ? enter() : show('signup'), signIn: () => data ? enter() : show('signin'), signOut, statement, receipt, back: () => { const b = VIEWS[now]?.back; b ? show(b) : closeStepSheet(); } };
  // A forgotten phone or tab closes by itself after ten minutes.
  let last = Date.now(); ['pointerdown', 'keydown', 'touchstart'].forEach(e => addEventListener(e, () => { last = Date.now(); }, { passive: true }));
  const idle = () => { if (data && Date.now() - last > 600000) signOut(); };
  setInterval(idle, 15000);
  document.addEventListener('visibilitychange', async () => {
    if (document.hidden) return; idle();
    if (data?.member) try { if (await load() && data.member) paint(); } catch (_) { }
  });
  (async () => {
    const link = window.vertexAuthLink || {};
    if (link.error) { show('signin'); return problem('This link does not work any more. Log in, or ask for a new link.'); }
    try {
      const { data: s } = await sb().auth.getSession(); if (!s?.session) return;
      if (link.type === 'recovery') return show('newpw');
      await enter();
    } catch (e) { show('retry'); problem(words(e)); }
  })();
})();
