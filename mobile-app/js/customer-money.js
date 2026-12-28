// Money that a member moves without the branch: a transfer to another member, instant credit and a new savings account.
// All of it runs in the database (find_member, send_to_member, take_instant_credit, open_saving_account), with its limits.
// The switch is in Admin, Transactions, "Serve members without waiting for the branch". When it is off, the windows open
// as designed and say that the service is not open yet. Load after customer-pay.js.
(function () {
  'use strict';
  const $ = id => document.getElementById(id), A = window.vxApp, { etb } = A;
  const on = () => !!A.settings()?.auto;
  // The same request keeps its key, so that a second try after a lost connection never pays twice.
  let last = null;
  const key = what => { if (last?.what !== what) last = { what, key: [...crypto.getRandomValues(new Uint8Array(16))].map(n => n.toString(16).padStart(2, '0')).join('') }; return last.key; };
  const finish = async (ref, title) => { last = null; await vxHome.reload(); openTxReceipt(ref); A.text('recHead', title); };
  const node = (tag, text, cls) => { const e = document.createElement(tag); if (text) e.textContent = text; if (cls) e.className = cls; return e; };
  const PAY_FIRST = ['Open your account first', 'Your savings account opens with your first payment. Press Deposit and pay in.', ['Deposit', () => openDepositModal('savings')]];

  /* ---------- transfer to another member ---------- */
  const COLORS = ['#FDE68A', '#B8F1BE', '#BAE6FD', '#DDD6FE'], initials = n => n.trim().split(/\s+/).slice(0, 2).map(w => w[0]).join('').toUpperCase();
  const asked = new Map();
  const find = async q => { const k = q.toLowerCase(); if (!asked.has(k)) asked.set(k, await A.rpc('find_member', { p_q: q })); return asked.get(k); };
  // Only a full name or a whole number is looked up. The list of members stays private.
  const whole = q => /^(vtx)?[\d\s+]{7,}$/i.test(q) || /^\S{2,}(\s+\S{2,})+$/.test(q);

  function transfer(known) {
    const d = document.createElement('div'), bal = appState.dashboard.savingsBalance, from = appState.member.accountId; let picked = null, timer = 0, turn = 0, sending = false;
    if (on() && !from) return vxHome.tell(...PAY_FIRST);
    d.className = 'sacco-drawer-backdrop vxp vxt';
    d.innerHTML = '<div class="sacco-drawer-sheet"><div class="sacco-drawer-handle"></div><div class="sacco-drawer-title-row"><span class="sacco-drawer-title">Transfer</span><button type="button" class="sheet-circle-btn" aria-label="Close">✕</button></div><input class="vxp-to" placeholder="Name, member ID or account number" aria-label="Recipient" autocomplete="off"><vxt-found aria-live="polite"></vxt-found><input class="vxp-amt" inputmode="decimal" maxlength="12" placeholder="Amount (ETB)" aria-label="Amount"><p class="vxp-sum"></p><div class="vxp-err" role="alert"></div><button type="button" class="vxp-go">Transfer</button></div>';
    $('modalReceipt').parentElement.appendChild(d);
    const q = s => d.querySelector(s), to = q('.vxp-to'), am = q('.vxp-amt'), err = q('.vxp-err'), found = q('vxt-found'), go = q('.vxp-go'), amount = () => Math.round((parseFloat(am.value) || 0) * 100) / 100;
    q('.vxp-sum').textContent = 'Available: ' + etb(bal);
    const say = t => found.replaceChildren(node('vxt-none', t));
    const check = () => { const v = amount(); err.textContent = v > bal ? 'Not enough savings balance.' : ''; go.disabled = sending || !(picked && v > 0 && v <= bal); };
    const card = (m, chosen) => {
      const c = node('vxt-card', '', chosen ? 'on' : ''), info = node('vxt-info');
      info.append(node('vxt-name', m.name), node('vxt-meta', `${m.number}, ${m.branch}`), node('vxt-meta', 'Account ' + m.account));
      c.append(node('vxt-av', initials(m.name)), info, node('vxt-tag', chosen ? '✓' : 'Select'));
      c.tabIndex = 0; c.setAttribute('role', 'button'); c.setAttribute('aria-label', (chosen ? 'Change recipient ' : 'Select ') + m.name);
      c.onclick = () => { if (chosen) { picked = null; to.value = ''; found.replaceChildren(); to.focus(); check(); } else pick(m); };
      c.onkeydown = e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); e.stopPropagation(); c.onclick(); } };
      return c;
    };
    const pick = m => { picked = m; to.value = m.name; found.replaceChildren(card(m, true)); check(); };
    to.oninput = () => {
      const v = to.value.trim(), mine = ++turn; clearTimeout(timer); picked = null; found.replaceChildren(); check();
      if (!on() || v.length < 3) return;
      if (!whole(v)) return say('Type the full name, or the whole member, phone or account number.');
      timer = setTimeout(async () => {
        let list; try { list = await find(v); } catch (e) { if (mine === turn) say(A.words(e)); return; }
        if (mine !== turn || !d.isConnected) return;
        if (list.length === 1) pick(list[0]); else if (list.length) found.replaceChildren(...list.map(m => card(m))); else say('No member found. Check the name, ID or account number.');
      }, 500);
    };
    am.oninput = () => { am.value = am.value.replace(/[^\d.]/g, '').replace(/(\..{0,2}).*/, '$1'); check(); };
    go.onclick = () => {
      const v = amount(), who = picked; if (go.disabled) return;
      vxPin(`Transfer ${etb(v)} to ${who.name}`, async () => {
        sending = true; check(); go.textContent = 'Sending…'; let r;
        try { r = await A.rpc('send_to_member', { p: { from, to: who.to, amount: v, key: key(`t|${from}|${who.to}|${v}`) } }); }
        catch (e) { sending = false; go.textContent = 'Transfer'; check(); err.textContent = A.words(e); return; }
        d.remove(); await finish(r.tx_ref, 'Transaction Successful');
      });
    };
    q('.sheet-circle-btn').onclick = () => d.remove(); d.onclick = e => { if (e.target === d) d.remove(); };
    d.addEventListener('keydown', e => { if (e.key === 'Enter' && e.target !== go) go.click(); });
    requestAnimationFrame(() => d.classList.add('active')); check(); if (known) pick(known);
    if (!on()) err.textContent = 'Transfers in the app are not open yet. Your branch can do them for you.';
  }
  window.openTransferModal = () => transfer();

  // Home shows the people the member sent money to. Until there are any, the row stands there as designed.
  const row = document.querySelector('#vxQuick .vx-people'); let people = [], seen = '';
  window.vxRecent = async () => {
    const now = A.data?.member?.number + '|' + appState.dashboard.transactions.length; if (!on() || !row || now === seen) return; seen = now;
    try { people = await A.rpc('find_member', { p_q: '' }); } catch (_) { return; }
    if (!people.length) return;
    const add = row.lastElementChild;
    row.replaceChildren(...people.map((m, i) => {
      const b = node('button', '', 'vx-person'), a = node('span', initials(m.name), 'vx-av'); b.type = 'button'; b.dataset.i = i;
      a.style.cssText = `display:grid;place-items:center;background:${COLORS[i % 4]}!important;color:#122214!important;font-weight:700;font-size:15px`; b.append(a, node('span', m.name.split(' ')[0], 'vx-name')); return b;
    }), add);
  };
  document.addEventListener('click', e => {
    const b = e.target.closest?.('#vxQuick .vx-person'); if (!b) return;
    e.preventDefault(); e.stopImmediatePropagation(); transfer(people[b.dataset.i]);
  }, true);

  /* ---------- instant credit ---------- */
  window.executeLoanDisbursement = () => {
    if (!A.data.member || !appState.dashboard.credit?.instant) { closeLoanModal(); return vxHome.later('Instant credit'); }
    const err = $('loanPayoutErr'), box = $('loanPayoutAcc'), g = selectedGateways.loan || { prefix: 'TB', name: 'Telebirr SuperApp' }, bank = g.prefix === 'CB', acc = box.value.trim();
    const amount = Math.round(Number($('loanRangeAmt').value)), months = parseInt($('loanRangeMonths').value, 10) || 3; err.textContent = '';
    if (!vxHome.canBorrow()) { closeLoanModal(); const why = vxHome.whyNot(); return /first payment/.test(why) ? vxHome.tell(...PAY_FIRST) : vxHome.tell('Instant credit', why); }
    if (!(bank ? /^\d{13}$/ : /^0[79]\d{8}$/).test(acc)) { err.textContent = bank ? 'Enter the 13-digit account number' : 'Enter a 10-digit number starting 09 or 07'; return box.focus(); }
    vxPin(`Send ${etb(amount, 0)} to ${acc}`, () => A.busy($('btnDisburseLoan'), 'loanPayoutErr', async () => {
      const r = await A.rpc('take_instant_credit', { p: { amount, months, provider: g.prefix, payout: acc, key: key(`c|${amount}|${months}|${g.prefix}|${acc}`) } });
      box.value = ''; closeLoanModal(); await finish(r.tx_ref, 'Transaction Successful');
    }));
  };
})();
