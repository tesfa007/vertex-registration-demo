// Loan module -> Supabase: applications, committee votes (quorum enforced server-side),
// disbursement and repayment. The lists the form uses (products, collateral) are kept in live-data.js.
(function () {
  'use strict';
  const sbc = () => window.vertexSupabase;
  const live = () => !!(sbc() && window.vertexAuthProfile);
  const note = (m, bad) => { try { if (typeof showModuleNotice === 'function') return showModuleNotice(m); } catch (_) {} if (typeof showToast === 'function') showToast(m, !!bad); };
  const key = p => p + '-' + Date.now() + '-' + Math.random().toString(36).slice(2, 8);
  const STAGE = { Pending: 'Committee Review', Approved: 'Ready for Finance to pay out', Active: 'Disbursed', Rejected: 'Committee Rejected', Closed: 'Fully repaid', 'Written off': 'Written off' };

  const kit = p => !!window.vxKit && (window.vxKit.isSuper() || window.vxKit.can(p));

  async function loadLoans() {
    if (!live()) return;
    let data = [];
    for (let from = 0; ; from += 1000) {
      const r = await sbc().from('loans').select('id, loan_number, product_type, principal, paid_out, payout_ended_on, outstanding_balance, term_months, status, created_at, purpose, interest_rate, policy_notes, from_app, branch_approved_at, gm_approved_at, gm_needed, approved_by, members(full_name, member_number), accounts(account_number), branches(name), loan_committee_votes(vote)').order('created_at', { ascending: false }).order('id').range(from, from + 999);
      if (r.error) return note('Could not load loans: ' + r.error.message, true);
      data.push(...r.data);
      if (r.data.length < 1000) break;
    }
    // What is missing today, not what was missing when the member asked.
    const today = data.some(l => l.status === 'Pending') ? await window.vxKit.rpc('waiting_loan_policy').catch(() => null) || {} : {};
    const rows = (data || []).map(l => {
      const approves = (l.loan_committee_votes || []).filter(v => v.vote === 'approve').length;
      // Instant credit from the app is decided by the branch, not by the committee. After that both kinds go to the General Manager and to Finance.
      const ask = l.status === 'Pending' && l.from_app && l.product_type === 'Instant Credit';
      return {
        id: l.loan_number || 'LN-' + String(l.id).slice(0, 8).toUpperCase(),
        customer: `${l.members?.full_name || 'Member'} (${l.members?.member_number || ''})`,
        product: l.product_type, reqAmt: Number(l.principal),
        disbursed: ['Active', 'Closed', 'Written off'].includes(l.status) ? Number(l.paid_out ?? l.principal) : 0,
        // Approved money that finance can still pay out.
        toCome: l.status === 'Approved' ? Number(l.principal) : l.status === 'Active' && !l.payout_ended_on ? Math.round((l.principal - (l.paid_out ?? l.principal)) * 100) / 100 : 0,
        stage: ask ? (!l.branch_approved_at ? 'Waiting for the branch manager' : l.gm_approved_at || l.gm_needed === false ? STAGE.Approved : 'Waiting for the General Manager') : l.status === 'Pending' ? `Committee Review (${approves} approval${approves === 1 ? '' : 's'})` : l.status === 'Approved' && !l.gm_approved_at ? 'Waiting for the General Manager' : l.status === 'Rejected' && l.approved_by ? 'Refused by the General Manager' : l.status === 'Active' && !l.payout_ended_on && Number(l.paid_out ?? l.principal) < Number(l.principal) ? 'Partly disbursed' : (STAGE[l.status] || l.status),
        status: ask ? 'Requested' : l.status, ready: !!l.gm_approved_at, _dbId: l.id, _outstanding: Number(l.outstanding_balance), _acct: l.accounts?.account_number, purpose: l.purpose, app: l.from_app, at: l.created_at, branch: l.branches?.name, rate: Number(l.interest_rate), term: l.term_months, notes: today[l.id] || l.policy_notes || []
      };
    });
    LOAN_FILES.splice(0, LOAN_FILES.length, ...rows);
    renderLoanTables();
    window.vxRefreshBadges?.();
  }
  window.vertexLoadLoans = loadLoans;

  // ---- render: add real actions + real KPI ----
  const origRender = window.renderLoanTables;
  window.renderLoanTables = function () {
    const r = origRender.apply(this, arguments);
    if (!live()) return r;
    const tb = document.getElementById('loanFilesTbody');
    if (tb) {
      const head = tb.closest('table')?.querySelector('thead tr');
      if (head && !head.querySelector('[data-vx-act]')) { const th = document.createElement('th'); th.dataset.vxAct = '1'; th.style.textAlign = 'right'; th.textContent = 'Action'; head.appendChild(th); }
      const q = (document.getElementById('loanFileSearch')?.value || '').trim().toLowerCase();
      const shown = q ? LOAN_FILES.filter(f => f.id.toLowerCase().includes(q) || f.customer.toLowerCase().includes(q)) : LOAN_FILES;
      [...tb.rows].forEach((tr, i) => {
        const f = shown[i];
        if (!f) return;
        if (f.app) tr.cells[0].insertAdjacentHTML('beforeend', '<div style="font-size:11.5px;color:var(--mut)">From the app</div>');
        const td = document.createElement('td'); td.style.textAlign = 'right';
        if (f && f.status === 'Approved') td.innerHTML = `<button type="button" class="btn-table-action" onclick="openLoanTab('steps')">${f.ready ? 'Pay Out' : 'Open'}</button> <button type="button" class="btn-table-action" data-vx-loan="plan" data-lid="${f._dbId}">Schedule</button>`;
        else if (f && ['Active', 'Written off'].includes(f.status)) td.innerHTML = `<button type="button" class="btn-table-action" data-vx-loan="repay" data-lid="${f._dbId}">Record Repayment</button> <button type="button" class="btn-table-action" data-vx-loan="plan" data-lid="${f._dbId}">Schedule</button> ${f.toCome ? `${kit('finance.disburse_loan') ? `<button type="button" class="btn-table-action" data-vx-loan="disburse" data-lid="${f._dbId}">Pay Next Part</button> ` : ''}${kit('finance.disburse_loan') || kit('loans.extend') ? `<button type="button" class="btn-table-action" data-vx-loan="end" data-lid="${f._dbId}">End Payout</button> ` : ''}` : ''}<div style="font-size:11px;color:var(--mut);margin-top:4px">${f.toCome ? `Still to pay out: ETB ${f.toCome.toLocaleString()}. ` : ''}Owed: ETB ${(f._outstanding || 0).toLocaleString()}</div>`;
        else if (f && f.status === 'Closed') td.innerHTML = `<button type="button" class="btn-table-action" data-vx-loan="plan" data-lid="${f._dbId}">Schedule</button>`;
        else if (f.status === 'Requested') td.innerHTML = '<button type="button" class="btn-table-action" onclick="openLoanTab(\'requests\')">Open Request</button>';
        else td.textContent = '—';
        tr.appendChild(td);
      });
    }
    const wait = LOAN_FILES.filter(f => f.status === 'Pending');
    if (wait.length) [...document.getElementById('loanCommTbody').rows].forEach((tr, i) => {
      if (wait[i]?.app) tr.cells[0].insertAdjacentHTML('beforeend', '<div style="font-size:11.5px;color:var(--mut)">From the app</div>');
      if (wait[i]) tr.cells[4].insertAdjacentHTML('beforeend', `<div style="margin-top:4px"><button type="button" class="pol-link${wait[i].notes.length ? '' : ' ok'}" data-policy="${wait[i]._dbId}">${wait[i].notes.length ? `${wait[i].notes.length} policy condition${wait[i].notes.length === 1 ? '' : 's'} not met. What to do` : 'Loan policy met'}</button></div>`);
    });
    return r;
  };
  const origDetail = window.viewLoanCommDetail;
  window.viewLoanCommDetail = function (id) {
    origDetail.apply(this, arguments);
    const f = LOAN_FILES.find(x => x.id === id), { esc } = window.vxKit;
    if (f) document.getElementById('detModalBody').insertAdjacentHTML('afterbegin', `<div class="lv-info" data-loan="${esc(f._dbId)}" style="margin:0"><p><b>Term:</b> ${f.term} months. <b>Interest:</b> ${f.rate}% per year.${f.purpose ? ` <b>Purpose:</b> ${esc(f.purpose)}` : ''}</p>${f.notes.length ? `<h5>Loan policy: conditions not met</h5><ul>${f.notes.map(n => `<li>${esc(n)}</li>`).join('')}</ul>` : ''}${f.status === 'Pending' ? `<button type="button" class="as-btn alt sm" data-policy="${esc(f._dbId)}">Loan policy and guarantee</button>` : ''}</div>`);
    if (f?._dbId) window.vxKit.rpc('loan_credit', { p_loan: f._dbId }).then(c => {
      const at = document.querySelector('#detModalBody .lv-info'); if (!c || !at || at.dataset.loan !== f._dbId) return;
      const why = { id: 'no limit, the ID is not checked', late: 'no limit, a loan is late', months: 'no limit yet, a saver for too short' }[c.reason] || `borrowing limit ETB ${etb(c.credit_limit)}`;
      at.insertAdjacentHTML('beforeend', `<p data-credit><b>Credit score today:</b> ${Math.round(c.points / 10)} of 100, ${esc(c.level)}, ${why}. This only advises the committee.</p>`);
    }).catch(() => { });
  };

  const etb = v => Number(v).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const date = v => new Date(v + 'T00:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', day: '2-digit', month: 'short', year: 'numeric' });
  function showPlan(f, p) {
    const { dialog, esc } = window.vxKit;
    const d = dialog('Repayment schedule ' + f.id, `<div class="as-kv"><div><span>Member</span>${esc(f.customer)}</div><div><span>Each month</span>ETB ${etb(p.payment)}</div><div><span>Loan still owed</span>ETB ${etb(p.outstanding)}</div><div><span>Interest due today</span>ETB ${etb(p.interest_due)}</div>${Number(p.penalty_due) ? `<div><span>Penalty</span>ETB ${etb(p.penalty_due)}</div>` : ''}${p.late.days ? `<div><span>Late by ${p.late.days} days, to pay now</span>ETB ${etb(p.late.overdue)}</div>` : ''}</div>
      ${p.parts.length > 1 || Number(p.to_come) || p.payout_ended_on ? `<div class="as-table-wrap" style="margin-top:12px"><table class="dash-table" data-parts><thead><tr><th>Part</th><th>Paid out on</th><th class="ld-r">ETB</th><th>Reference</th><th>Paid by</th></tr></thead><tbody>${p.parts.map(x => `<tr><td>${x.no}</td><td style="white-space:nowrap">${date(x.on)}</td><td class="ld-r">${etb(x.amount)}</td><td>${esc(x.ref || '')}</td><td>${esc(x.by || '')}</td></tr>`).join('')}</tbody></table></div>
      <p class="as-sub" style="margin:12px 0">ETB ${etb(p.paid_out)} of the approved ETB ${etb(p.approved)} is paid out. ${Number(p.to_come) ? `ETB ${etb(p.to_come)} can still be paid out. The plan below counts only the money paid out so far.` : p.payout_ended_on ? `The rest is not paid out. The payout ended on ${date(p.payout_ended_on)}.` : ''}</p>` : ''}
      <p class="as-sub" style="margin:12px 0">${p.started ? `${p.parts.length > 1 ? 'First paid' : 'Paid'} out on ${date(p.started)}.` : 'Not paid out yet, so the dates start from today.'} ${p.interest_on ? `Interest ${Number(p.rate)}% per year on what is still owed.` : 'Without interest.'}</p>
      <div class="as-table-wrap"><table class="dash-table"><thead><tr><th>No.</th><th>Date</th><th class="ld-r">Loan</th><th class="ld-r">Interest</th><th class="ld-r">To pay</th><th class="ld-r">Left</th></tr></thead><tbody>${p.rows.map(r => `<tr><td>${r[0]}</td><td style="white-space:nowrap">${date(r[1])}</td>${r.slice(2).map(v => `<td class="ld-r">${etb(v)}</td>`).join('')}</tr>`).join('')}</tbody></table></div>`);
    if (f.status === 'Active') window.vxKit.autoPay?.(d, f._dbId);
  }
  // The same window for the page of the instant credit requests.
  window.vxLoanSchedule = async f => showPlan(f, await window.vxKit.rpc('loan_schedule', { p_loan: f._dbId }));
  async function afterMoney() {
    await loadLoans();
    if (window.vertexFinanceOps?.refresh) window.vertexFinanceOps.refresh();
    if (window.vertexLoadLedger) window.vertexLoadLedger();
  }
  // Pays out the whole loan (the usual case) or a part of it. The charges are taken once, from the first part.
  async function openPayout(f) {
    const { dialog, esc } = window.vxKit, first = f.status === 'Approved', paid = first ? 0 : f.disbursed, id = key('disb');
    let fees = [];
    if (first) {
      const { data: ch, error: cerr } = await sbc().from('register_items').select('kind, name, status, data').order('code');
      if (cerr) return note(cerr.message, true);
      const prod = ch.filter(c => c.kind === 'loan_product' && c.name === f.product && c.data.commission && c.data.commission_at_payout === 'Yes').sort((x, y) => x.status.localeCompare(y.status))[0];
      fees = [...ch.filter(c => c.kind === 'charge' && c.status === 'Active' && c.data.at_payout === 'Yes'), ...(prod ? [{ name: 'Loan commission', data: { type: 'Percentage', amount: prod.data.commission } }] : [])].map(c => [c.name, Math.round((c.data.type === 'Percentage' ? f.reqAmt * c.data.amount / 100 : Number(c.data.amount)) * 100) / 100]).filter(c => c[1] > 0);
    }
    // A top-up pays the percent charges again, from the new money.
    const more = first ? [] : await window.vxKit.rpc('topup_fees', { p_loan: f._dbId }).catch(() => []), first_fees = fees;
    const feesOf = v => first ? first_fees : more.map(c => [c[1], Math.round(v * c[2]) / 100]);
    dialog((first ? 'Pay out loan ' : 'Next part of loan ') + f.id, `<div class="as-kv"><div><span>Member</span>${esc(f.customer)}</div><div><span>Approved</span>ETB ${etb(f.reqAmt)}</div><div><span>Paid out so far</span>ETB ${etb(paid)}</div><div><span>Left to pay out</span>ETB ${etb(f.toCome)}</div></div>
      <div class="as-form" style="margin-top:12px"><label class="full">Pay out now (ETB)<input class="pay-input" name="amount" type="number" step="0.01" min="0.01" max="${f.toCome}" value="${f.toCome}" required><small>Enter less to pay the loan out in parts</small></label></div>
      <div class="as-sub" data-payout-sum aria-live="polite" style="margin-top:12px"></div>`, {
      save: 'Pay out',
      onOpen: d => {
        const inp = d.querySelector('[name=amount]'), box = d.querySelector('[data-payout-sum]');
        const show = () => {
          const v = Number(inp.value) || 0, rest = Math.round((f.toCome - v) * 100) / 100;
          if (v <= 0 || rest < 0) { box.textContent = rest < 0 ? `Only ETB ${etb(f.toCome)} is left to pay out.` : ''; return; }
          const fees = feesOf(v), cost = fees.reduce((a, c) => a + c[1], 0);
          box.innerHTML = (fees.length ? `<p>Taken from it once: ${fees.map(c => `${esc(c[0])} ETB ${etb(c[1])}`).join(', ')}.</p>` : '') + (v < cost ? '<p><b>The charges are higher than this part. Pay out more now.</b></p>' : `<p><b>The member receives ETB ${etb(v - cost)}.</b></p>`) +
            (rest ? `<p>ETB ${etb(rest)} stays to be paid out later. Interest counts only on the money already paid out.</p>` : '');
        };
        inp.addEventListener('input', show); show();
      },
      onSave: async (_, d) => {
        const v = Number(d.get('amount')), tx = await window.vxKit.rpc('pay_loan_part', { p_idempotency_key: id, p_loan_id: f._dbId, p_amount: v, p_paid_before: paid, p_gateway: 'Internal' });
        note(v < f.toCome ? `ETB ${etb(v)} of ${f.id} paid to the member's account` : `${f.id} disbursed to the member's account`);
        await afterMoney(); window.vxLoanDeskPaint?.();
        if (tx) window.vxShowReceipt(tx);
      }
    });
  }
  window.vxLoanPayout = openPayout;
  function openEnd(f) {
    window.vxKit.dialog('End the payout of loan ' + f.id, `<p class="as-sub" style="margin-bottom:12px">ETB ${etb(f.disbursed)} is paid out. The remaining ETB ${etb(f.toCome)} will not be paid out any more, and the member does not owe it. This cannot be taken back. For more money the member needs a new loan application.</p>
      <div class="as-form"><label class="full">Reason<textarea class="pay-input" name="reason" rows="3" minlength="5" maxlength="200" required></textarea></label></div>`, {
      save: 'End payout', onSave: async (_, d) => { await window.vxKit.rpc('end_loan_payout', { p_loan: f._dbId, p_reason: d.get('reason') }); note(`The payout of ${f.id} has ended`); await loadLoans(); }
    });
  }
  document.addEventListener('click', async e => {
    const b = e.target.closest('[data-vx-loan]');
    if (!b || !live()) return;
    const f = LOAN_FILES.find(x => x._dbId === b.dataset.lid);
    if (!f) return;
    b.disabled = true;
    try {
      if (b.dataset.vxLoan === 'disburse') return await openPayout(f);
      if (b.dataset.vxLoan === 'end') return openEnd(f);
      const { data: p, error: perr } = await sbc().rpc('loan_schedule', { p_loan: f._dbId });
      if (perr) return note(perr.message, true);
      if (b.dataset.vxLoan === 'plan') return showPlan(f, p);
      const v = parseFloat(prompt(`Repayment amount (ETB). To pay in full today: ${etb(Number(p.outstanding) + Number(p.interest_due) + Number(p.penalty_due))}${Number(p.interest_due) ? `, of which interest ${etb(p.interest_due)}` : ''}${Number(p.penalty_due) ? `, penalty ${etb(p.penalty_due)}` : ''}.${p.late.days ? ` Late, to pay now: ${etb(p.late.overdue)}.` : ''} Usual monthly payment: ${etb(p.payment)}`) || '');
      if (!(v > 0)) return;
      const { data: tx, error } = await sbc().rpc('repay_loan', { p_idempotency_key: key('rep'), p_loan_id: f._dbId, p_amount: v });
      if (error) return note('Repayment failed: ' + error.message, true);
      note(`Repayment of ETB ${v.toLocaleString()} recorded for ${f.id}`);
      if (tx) window.vxShowReceipt(tx);
      await afterMoney();
    } finally { b.disabled = false; }
  });

  // ---- create application ----
  window.submitLoanApp = async function () {
    if (!live()) return note('Sign in first. Nothing was saved.');
    const q = (document.getElementById('loanAppMem')?.value || '').trim().toLowerCase();
    const prod = document.getElementById('loanAppProd')?.value || '';
    if (!prod) return note('Choose a loan product');
    // The database takes the rate from the product. Only an agreed rate is typed in.
    const rate = document.getElementById('loanAppRateBox').hidden ? null : parseFloat(document.getElementById('loanAppRate').value) || null;
    const amt = parseFloat(document.getElementById('loanAppAmt')?.value) || 0;
    const term = parseInt(document.getElementById('loanAppTerm')?.value, 10) || 0;
    if (!q) return note('Enter the member number, phone or name');
    if (amt <= 0) return note('Enter a valid loan amount');
    if (term < 1) return note('Enter a valid term in months');
    const sector = document.getElementById('loanAppSector')?.value || '';
    if (!sector) return note('Choose the sector, what the money is used for');
    // An exact match first; a part of the number only when it fits one member.
    const part = REG_CUSTOMERS.filter(c => String(c.id).toLowerCase().includes(q) || c.accounts?.some(a => a.no === q));
    const cust = REG_CUSTOMERS.find(c => [c.id, c.phone, c.name].some(x => String(x || '').toLowerCase() === q)) || (part.length === 1 ? part[0] : null);
    if (!cust) return note('No single member matches that. Enter the full member number.');
    const { data: accs, error: aerr } = await sbc().from('accounts').select('id, status').eq('member_id', cust._dbId).eq('status', 'Verified').neq('category', 'Time Deposit').order('created_at').limit(1);
    if (aerr) return note(aerr.message, true);
    if (!accs || !accs.length) return note('This member has no active (Verified) savings account to link the loan to.');
    const { data: made, error } = await sbc().rpc('create_loan_application', { p_account_id: accs[0].id, p_product_type: prod, p_principal: amt, p_term_months: term, p_interest_rate: rate,
      p_purpose: (document.getElementById('loanAppPurpose')?.value || '').trim() || null, p_collateral: document.getElementById('loanAppCol')?.value || null });
    if (error) return note('Could not submit application: ' + error.message, true);
    const { error: serr } = await sbc().rpc('set_loan_sector', { p_loan: made.id, p_sector: sector });
    if (serr) note('The application is saved, but not its sector: ' + serr.message, true);
    note(`Application for ${cust.name} submitted to the Credit Committee at ${made.rate}% per year` + (made.notes.length ? `. Conditions not met: ${made.notes.length}. The committee will see them` : ''));
    ['loanAppMem', 'loanAppRate', 'loanAppAmt', 'loanAppTerm', 'loanAppPurpose'].forEach(id => { const x = document.getElementById(id); if (x) x.value = ''; });
    await loadLoans();
    openLoanTab('committee');
  };

  // ---- committee vote ----
  window.decideLoanApp = async function (id, approve) {
    const f = LOAN_FILES.find(x => x.id === id);
    if (!live() || !f) return note('Reload the page and try again. Nothing was saved.');
    // Collateral that is not in order stops the loan. The committee cannot make an exception, so the window with the details opens.
    const stop = approve && f.notes.filter(n => /^Collateral .*(waits for the approval|was refused)/.test(n) || /^Collateral .*papers are missing/.test(n) && window.vxKit.colRules().papers === 'stop');
    if (stop && stop.length) { note(`This loan cannot be approved yet. ${stop[0]}`, true); return window.vxLoanPolicy(f._dbId).catch(x => note(x.message, true)); }
    const said = await window.vxKit.sure(approve ? 'Vote to approve this loan?' : 'Vote to refuse this loan?', {
      list: [['Loan', f.id], ['Member', f.customer], ['Amount', 'ETB ' + etb(f.reqAmt)]], text: 'A vote cannot be changed later.',
      html: approve && f.notes.length ? `<p style="margin-top:12px"><b>Loan policy: not met yet</b></p><ul style="margin:4px 0 0;padding-left:18px">${f.notes.map(n => `<li>${window.vxKit.esc(n)}</li>`).join('')}</ul>` : '',
      check: approve && f.notes.length ? 'I know this and approve the loan as an exception.' : undefined, yes: approve ? 'Yes, approve' : 'Refuse', red: !approve, reason: approve ? undefined : 'The other committee members read this.', optional: true
    });
    if (!said) return;
    const comment = said.note || null;
    const { data, error } = await sbc().rpc('cast_loan_committee_vote', { p_loan_id: f._dbId, p_vote: approve ? 'approve' : 'reject', p_comment: comment });
    if (error) return note(/duplicate|unique/i.test(error.message) ? 'You have already voted on this application.' : error.message, true);
    window.vxKit.finished(data === 'Approved' ? 'Loan approved' : data === 'Rejected' ? 'Loan refused' : 'Vote recorded', data === 'Approved' ? `The committee approved ${id}. The General Manager decides now, then Finance pays it out.` : data === 'Rejected' ? `The committee refused ${id}.` : `Your vote on ${id} is recorded. More committee votes are needed.`, { no: data === 'Rejected' });
    await loadLoans();
  };

  const origTab = window.openLoanTab;
  window.openLoanTab = function () { const r = origTab.apply(this, arguments); loadLoans(); return r; };
  const origNav = window.navTo;
  window.navTo = function (t) { const r = origNav.apply(this, arguments); if (t === 'loanView') loadLoans(); return r; };
  window.addEventListener('focus', () => { if (live()) loadLoans(); });
  const iv = setInterval(() => { if (live()) { clearInterval(iv); loadLoans(); } }, 800);
})();
