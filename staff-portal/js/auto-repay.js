// Automatic loan repayment: the agreement of the member in the repayment schedule of a loan, and the rules in
// Admin, Transactions. A batch job of the database takes the payments (auto_repay). Load after live-data.js.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K) return;
  const { esc, rpc, say, when, dialog, pill, etb } = K;

  // Called when the schedule of an open loan is on the screen.
  K.autoPay = async (d, loan) => {
    const box = document.createElement('section'); box.dataset.autopay = ''; box.style.cssText = 'margin:14px 0;padding:14px 16px;border-radius:12px;border:1px solid rgba(21,79,75,.16);background:#fff';
    const draw = a => {
      if (!a.can && !a.on) return box.remove();
      box.innerHTML = `<div class="as-row" style="justify-content:space-between;flex-wrap:wrap"><b>Automatic repayment</b>${pill(...(a.on ? ['On', 'ok'] : ['Off', '']))}</div>
        <p class="as-sub" style="margin:8px 0 0">${a.on ? `Each payment is taken from account ${esc(a.account)} on the payment day. ${a.source === 'app' ? 'The member agreed in the app' : `Paper ${esc(a.paper || '')}, recorded by ${esc(a.by || 'staff')}`}, ${esc(when(a.at))}.` : `The member pays each time. With a signed paper, each payment can be taken from account ${esc(a.account)} on the payment day.`}</p>
        ${a.may ? `<button type="button" class="as-btn alt sm" style="margin-top:10px">${a.on ? 'Turn off' : 'Turn on'}</button>` : ''}`;
      const b = box.querySelector('button'); if (b) b.onclick = () => ask(a);
    };
    const ask = a => dialog(a.on ? 'Turn off automatic repayment' : 'Turn on automatic repayment', a.on ? '<p class="as-sub">Nothing more is taken by itself. The member gets a message and pays the loan in the app or at the branch.</p>'
      : `<p class="as-sub" style="margin-bottom:12px">Only with the signature of the member. ${Number(a.due) ? `${etb(a.due)} is due now and is taken at the next run. ` : ''}The member gets a message and can stop it in the app.</p>
        <div class="as-form"><label class="full">Number of the signed paper<input class="pay-input" name="paper" required minlength="2" maxlength="60"></label></div>`, {
      save: a.on ? 'Turn off' : 'Turn on', onSave: async (_, f) => { draw(await rpc('staff_autopay', { p_loan: loan, p_on: !a.on, p_paper: f.get('paper') })); say(a.on ? 'Automatic repayment is off' : 'Automatic repayment is on'); }
    });
    try { const a = await rpc('staff_autopay', { p_loan: loan }); d.querySelector('.body .as-kv').after(box); draw(a); } catch (_) { /* the schedule is still useful without it */ }
  };

  /* ---------- settings, in Admin, Transactions ---------- */
  K.autoPayRules = (el, o) => {
    const r = o.auto_repay; if (!r) return;
    const box = document.createElement('form'), pick = (name, label, val, a, b, hint) => `<label>${label}<select class="pay-input" name="${name}"><option value="yes">${a}</option><option value="no" ${val === false ? 'selected' : ''}>${b}</option></select><small>${hint}</small></label>`;
    box.style.marginTop = '14px';
    box.innerHTML = `<p class="as-err" role="alert" hidden></p><section class="as-card"><h2>Automatic loan repayment</h2><div class="as-form">${pick('auto_on', 'Take loan payments from savings', r.on, 'Yes, when the member agreed', 'No', 'The time is in Settings, Batch Jobs.')}
      <label>Always stays in the account (ETB)<input class="pay-input" name="auto_keep" type="number" min="0" step="0.01" required value="${esc(r.keep)}"><small>This money is never taken for the loan</small></label>
      ${pick('auto_part', 'Not enough money for the payment', r.part, 'Take what is there', 'Take nothing', 'In both cases it tries again the next day.')}</div><div class="as-row" style="margin-top:14px"><button class="as-btn">Save</button></div></section>`;
    el.appendChild(box);
    const err = box.querySelector('.as-err'), btn = box.querySelector('.as-btn');
    box.onsubmit = async e => {
      e.preventDefault(); btn.disabled = true; err.hidden = true; const f = new FormData(box);
      try { await rpc('save_auto_repay', { p: { on: f.get('auto_on') === 'yes', keep: f.get('auto_keep'), part: f.get('auto_part') === 'yes' } }); K.applyOrg(await rpc('org_profile')); say('Rules for automatic repayment saved'); }
      catch (x) { err.textContent = x.message; err.hidden = false; err.scrollIntoView({ block: 'center' }); }
      btn.disabled = false;
    };
  };
})();
